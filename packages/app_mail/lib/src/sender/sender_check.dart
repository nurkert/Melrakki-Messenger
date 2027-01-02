// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart';

import '../content/run_apart.dart';
import '../store/mail_box.dart';
import '../store/mail_checks.dart';
import '../store/mail_limits.dart' show millisOf, timeOf;
import '../store/mail_values.dart';
import 'examine.dart';
import 'key_records.dart';
import 'sender_limits.dart';
import 'server_proposals.dart';

/// Why somebody looks at the sender of a mail. It decides whether the name
/// server of the sender may be asked, who can learn from that when it was.
enum CheckOccasion {
  /// The mail has come to this device, or something was missing before.
  arrival,

  /// The user opens it.
  opening,

  /// The user has pressed the button for it.
  request,
}

enum CheckEnd {
  /// There is a verdict now, or there was one already.
  judged,

  /// The whole mail has to be loaded first. Once `MailBox.saveRaw` has stored
  /// it, it is due again.
  needsWhole,

  /// Nobody was asked. A button can offer it, see [CheckOccasion.request].
  waitsForUser,

  /// The same, but there is no button: the mail is in the spam folder.
  isSpam,

  /// It is from the user, and needs no verdict.
  isFromUser,

  /// The mail is gone.
  isGone,
}

typedef CheckResult = ({CheckEnd end, SenderVerdict? verdict});

/// Finds out who really sent the mails of one account, and stores it with them.
final class SenderCheck {
  SenderCheck(
    this._box,
    this._account, {
    required this._keys,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final MailBox _box;

  /// As it is at the moment: the user can change it any time.
  final Future<MailAccount> Function() _account;
  final KeyRecords _keys;
  final DateTime Function() _now;

  /// Looks at everything that waits, one mail after the other, until nothing is
  /// left or [isWanted] says no. Returns the mails that have to be loaded whole.
  Future<Set<int>> checkDue({bool Function()? isWanted}) async {
    final needed = <int>{};
    final seen = <int>{};
    while (true) {
      final due = await _box.checks.due(_now(), limit: 50, except: seen);
      if (due.isEmpty) return needed;
      for (final id in due) {
        seen.add(id);
        if (!(isWanted?.call() ?? true)) return needed;
        try {
          final (:end, verdict: _) = await check(id, CheckOccasion.arrival);
          if (end == CheckEnd.needsWhole) needed.add(id);
        } on AccountException {
          rethrow;
        } on Object {
          // One mail must not keep the others from their turn. It has the next
          // one in another round.
        }
      }
    }
  }

  /// Looks at one mail. Throws only what `MailBox` throws when it is closed.
  Future<CheckResult> check(int mailId, CheckOccasion occasion) async {
    final known = await _box.checks.toCheck(mailId);
    if (known == null) return _end(CheckEnd.isGone);
    final mail = known.mail;
    if (mail.wasSent) return _end(CheckEnd.isFromUser);
    if (!known.isOpen && occasion != CheckOccasion.request) {
      return (end: CheckEnd.judged, verdict: mail.verdict);
    }
    final account = await _account();
    final raw = await _bytesOf(mail);
    if (raw == null) return _end(CheckEnd.isGone);

    final odd = switch (mail.from) {
      null => const <VerdictReason>{},
      final from => await _box.checks.oddNames(from, ownNames: [account.name]),
    };
    final trusted = account.trustedServers;
    // The user can change whom he trusts meanwhile.
    Future<bool> isOutdated() async =>
        !trustsSame((await _account()).trustedServers, trusted);
    var finding = await _examine(raw, trusted, const {});
    if (finding is NeedsWhole && mail.size > SenderLimits.mail) {
      finding = const Found(VerdictResult.unverified, [VerdictReason.tooMuch]);
    } else if (finding is NeedsWhole && odd.isEmpty) {
      if (await isOutdated()) return check(mailId, occasion);
      await _box.checks.rest(mailId);
      return (end: CheckEnd.needsWhole, verdict: mail.verdict);
    }
    if (finding case NeedsKeys(:final names) when odd.isEmpty) {
      final refusal = await _refusal(known, account, occasion);
      if (refusal != null) {
        if (await isOutdated()) return check(mailId, occasion);
        // Whoever opens a mail before its turn must not take that from it.
        if (refusal == CheckEnd.waitsForUser &&
            occasion == CheckOccasion.arrival) {
          await _box.checks.rest(mailId);
        }
        return (end: refusal, verdict: mail.verdict);
      }
      final answers = await _keys.of(names);
      finding = await _examine(raw, trusted, answers);
    }
    if (await isOutdated()) return check(mailId, occasion);
    return _save(known, finding, odd, occasion);
  }

  static bool trustsSame(List<TrustedServer> a, List<TrustedServer> b) =>
      a.length == b.length && a.every(b.contains);

  static CheckResult _end(CheckEnd end) => (end: end, verdict: null);

  /// Why the name server must not be asked, or null if it may be.
  Future<CheckEnd?> _refusal(
    MailToCheck known,
    MailAccount account,
    CheckOccasion occasion,
  ) async {
    if (known.isSpam) return CheckEnd.isSpam;
    final mail = known.mail;
    final isAllowed = switch (occasion) {
      CheckOccasion.request => true,
      CheckOccasion.opening =>
        mail.from != null && await _box.checks.hasWrittenTo(mail.from!.address),
      CheckOccasion.arrival =>
        account.checksSenders &&
            !known.isHidden &&
            _now().difference(mail.received) < SenderLimits.arrival,
    };
    return isAllowed ? null : CheckEnd.waitsForUser;
  }

  /// The whole mail if it is here and not too large, otherwise its headers.
  Future<({Uint8List bytes, bool isWhole})?> _bytesOf(StoredMail mail) async {
    if (await _box.raw(mail.id) case final stored?
        when stored.length <= SenderLimits.mail) {
      try {
        final bytes = await stored.read(0, stored.length);
        if (bytes.length == stored.length) return (bytes: bytes, isWhole: true);
      } on AccountException catch (error) {
        // It can go at any time to make room.
        if (error.reason != RefusalReason.notFound) rethrow;
      }
    }
    final head = await _box.head(mail.id);
    return head == null ? null : (bytes: head, isWhole: false);
  }

  Future<Finding> _examine(
    ({Uint8List bytes, bool isWhole}) raw,
    List<TrustedServer> trusted,
    Map<String, TxtAnswer> keys,
  ) async {
    final (:isInTime, :answer) = await runApart(
      raw.bytes,
      _work(raw.isWhole, trusted, keys),
      SenderLimits.time,
    );
    return answer ??
        // The time is real time, so a device that slept can pass it.
        Found(VerdictResult.unverified, [
          isInTime ? VerdictReason.oddStructure : VerdictReason.tooMuch,
        ], isForNow: !isInTime);
  }

  /// Apart, so that nothing of this object goes to the other isolate.
  static Finding Function(Uint8List) _work(
    bool isWhole,
    List<TrustedServer> trusted,
    Map<String, TxtAnswer> keys,
  ) =>
      (raw) => examine(raw, isWhole: isWhole, trusted: trusted, keys: keys);

  Future<CheckResult> _save(
    MailToCheck known,
    Finding finding,
    Set<VerdictReason> odd,
    CheckOccasion occasion,
  ) async {
    final mail = known.mail;
    final now = _now();
    final found = switch (finding) {
      Found() => finding,
      // Only with an odd name, and then nothing more is asked for.
      NeedsKeys() || NeedsWhole() => const Found(VerdictResult.unverified, []),
    };
    final isConfirmed = found.result == VerdictResult.verified && odd.isEmpty;
    // What was confirmed before does not get worse by a silent name server.
    if (found.isForNow && mail.verdict?.result == VerdictResult.verified) {
      return (end: CheckEnd.judged, verdict: mail.verdict);
    }
    final verdict = SenderVerdict(
      found.result == VerdictResult.verified && !isConfirmed
          ? VerdictResult.unverified
          : found.result,
      basis: found.basis,
      domain: found.domain,
      reasons: [
        ...odd,
        ...found.reasons,
        if (mail.from case final from?
            when !isConfirmed && _box.checks.isOfUser(from.address))
          VerdictReason.saysItIsYou,
      ],
      covered: found.covered,
      // As it is stored.
      checked: timeOf(millisOf(now)),
      wasAskedFor: occasion == CheckOccasion.request,
    );
    try {
      final again = found.isForNow ? _again(mail, now) : null;
      if (occasion == CheckOccasion.request) {
        await _box.saveVerdict(mail.id, verdict, again: again);
      } else if (!await _box.saveVerdictAfter(
        mail.verdict,
        mail.id,
        verdict,
        again: again,
      )) {
        // The user has asked meanwhile, and got an answer.
        final now = await _box.mail(mail.id);
        return (end: CheckEnd.judged, verdict: now?.verdict);
      }
    } on AccountException catch (error) {
      if (error.reason != RefusalReason.notFound) rethrow;
      return _end(CheckEnd.isGone);
    }
    return (end: CheckEnd.judged, verdict: verdict);
  }

  /// The longer the mail is here, the longer it waits, and never beyond the time
  /// in which it counts as just arrived.
  static DateTime? _again(StoredMail mail, DateTime now) {
    final age = now.difference(mail.received);
    final wait = age < SenderLimits.again ? SenderLimits.again : age;
    return age + wait < SenderLimits.arrival ? now.add(wait) : null;
  }

  /// A server that the user can be asked to trust, by the mails that are here.
  /// Null if there is none, or one is trusted already.
  Future<ServerProposal?> proposal() async {
    final account = await _account();
    if (account.trustedServers.isNotEmpty) return null;
    final heads = await _box.checks.newestHeads();
    return heads.length < fewestMails
        ? null
        : proposeServer(heads, account.incoming.host);
  }
}
