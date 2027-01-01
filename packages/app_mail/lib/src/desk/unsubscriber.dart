// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../sending/mail_writer.dart';
import '../server/wire.dart';
import '../store/mail_values.dart';
import '../store/unsubscribed.dart';
import '../talks/hidden_senders.dart';
import '../unsubscribe/one_click.dart';
import 'failures.dart';
import 'vault_mail_desk.dart';

/// Takes the user off the list of a sender, after a press.
///
/// Whoever unsubscribes says that the address is real and read. So nothing is
/// sent unless the sender is confirmed and the mail is outside spam. Where nobody
/// can confirm him, as with much that was passed on, the user can open his page.
final class Unsubscriber {
  const Unsubscriber(this._desk, this._held, this._check);

  final VaultMailDesk _desk;
  final HeldAccount _held;

  /// Looks at the sender as after a press, and loads the whole mail for it.
  final Future<void> Function(int mailId) _check;

  /// With [asks] a sender at whom nobody has looked yet is looked at first.
  Future<UnsubscribeOffer> offer(int mailId, {required bool asks}) async {
    final checks = _held.box.checks;
    var known = await checks.toCheck(mailId);
    if (known == null) throw const MailException(MailFailure.gone);
    final head = await _held.items.headOf(known.mail);
    final ways = head?.ways ?? const <UnsubscribeWay>[];
    if (ways.isEmpty || known.mail.wasSent) return const UnsubscribeOffer([]);
    // First of all: then no name server hears of it either.
    if (known.isSpam) {
      return const UnsubscribeOffer.doubtful(UnsubscribeDoubt.spam);
    }
    if (asks && _isWorthALook(known.mail.verdict, ways)) {
      await _look(known.mail);
      known = await checks.toCheck(mailId);
      if (known == null) throw const MailException(MailFailure.gone);
    }
    final StoredMail(:verdict) = known.mail;
    final page = ways.whereType<UnsubscribeOnPage>().firstOrNull;
    return switch (verdict?.result) {
      null => UnsubscribeOffer.doubtful(UnsubscribeDoubt.notNow, [?page]),
      VerdictResult.failed => const UnsubscribeOffer.doubtful(
        UnsubscribeDoubt.falseSender,
      ),
      VerdictResult.unverified => UnsubscribeOffer.doubtful(
        verdict!.reasons.contains(VerdictReason.noAnswer)
            ? UnsubscribeDoubt.notNow
            : UnsubscribeDoubt.notConfirmed,
        [?page],
      ),
      VerdictResult.verified => UnsubscribeOffer([
        for (final way in ways)
          if (switch (way) {
            UnsubscribeByClick() => verdict!.coversUnsubscribe,
            UnsubscribeByMail() => _keepsHidden(known.mail, way),
            UnsubscribeOnPage() => true,
          })
            way,
      ]),
    };
  }

  /// Nobody has looked yet, something was missing, or the provider has confirmed
  /// the sender and only the whole mail can say what was signed.
  static bool _isWorthALook(
    SenderVerdict? verdict,
    List<UnsubscribeWay> ways,
  ) =>
      verdict == null ||
      verdict.reasons.contains(VerdictReason.noAnswer) ||
      verdict.result == VerdictResult.verified &&
          verdict.covered.isEmpty &&
          ways.any((way) => way is UnsubscribeByClick);

  Future<void> _look(StoredMail mail) async {
    final isConfirmed = mail.verdict?.result == VerdictResult.verified;
    try {
      // What was confirmed by the headers alone never asks for the rest.
      if (isConfirmed) await _held.line.source(mail.id);
      await _check(mail.id);
    } on MailFault {
      // The other ways do not need the rest.
      if (!isConfirmed) rethrow;
    }
  }

  /// A mail that came through "Hide My Email" is answered through the relay. A
  /// mail to any other address would show the sender the real one.
  static bool _keepsHidden(StoredMail mail, UnsubscribeByMail way) {
    final isHidden =
        hiddenSender(mail.from?.address ?? '') != null ||
        [
          ...mail.to,
          ...mail.cc,
        ].any((one) => isHiddenAddress(one.address, one.name));
    return !isHidden || hiddenSender(way.address) != null;
  }

  Future<MailStep?> go(int mailId, UnsubscribeWay way) async {
    // It may have changed since it was shown, and nothing else is ever sent.
    final now = await offer(mailId, asks: false);
    if (!now.ways.contains(way)) {
      throw const MailException(MailFailure.refused);
    }
    switch (way) {
      case UnsubscribeByClick(:final address):
        switch (await _desk.oneClick(address)) {
          case OneClickEnd.done:
            await _note(mailId);
            return null;
          case OneClickEnd.refused:
            throw const MailException(MailFailure.refused);
          case OneClickEnd.noAnswer:
            throw const MailException(MailFailure.noConnection);
        }
      case UnsubscribeByMail(:final address, :final subject, :final text):
        final account = _held.account;
        final until = _desk.now().add(_desk.undo);
        final sent = await _desk.compose(
          _held,
          MailDraft(
            from: MailContact(account.address, account.name),
            to: [MailContact(address)],
            subject: subject,
            text: text,
            written: _desk.now(),
          ),
          text,
        );
        await _note(mailId, sent: sent);
        return _Sent(_desk, account.id, sent, until);
      case UnsubscribeOnPage():
        return null;
    }
  }

  Future<void> _note(int mailId, {int? sent}) async {
    final mail = await _held.box.mail(mailId);
    if (mail == null) return;
    final key = Unsubscribed.keyOf(
      mail.from?.address,
      (await _held.items.headOf(mail))?.listId,
    );
    if (key != null) {
      await _held.box.unsubscribed.note(mailId, key, sent: sent);
    }
  }
}

final class _Sent implements MailStep {
  const _Sent(this._desk, this._accountId, this._mailId, this.until);

  final VaultMailDesk _desk;
  final String _accountId;
  final int _mailId;

  @override
  int get count => 1;

  @override
  final DateTime until;

  @override
  Future<void> takeBack() =>
      asMailFailure(() async => _desk.takeBackMail(_accountId, '$_mailId'));
}
