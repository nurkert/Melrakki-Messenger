// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../content/mail_reader.dart';
import '../content/stored_content.dart';
import '../desk/failures.dart';
import '../desk/vault_mail_desk.dart' show HeldAccount;
import '../server/imap.dart';
import '../store/mail_limits.dart';
import '../store/mail_values.dart';

/// What the server has found in one folder, the newest first.
final class _Found {
  _Found(this.held, this.folder, this.uidValidity, this.uids)
    : _mailbox = held.mailbox;

  final HeldAccount held;
  final String _mailbox;

  /// The account reads from another mailbox by now. There the same numbers can
  /// name other mails, as a server may begin to count anywhere.
  bool get isFormer => held.mailbox != _mailbox;

  final MailFolder folder;
  final int uidValidity;

  /// Those that were not shown yet.
  final List<int> uids;
}

typedef _Mail = ({_Found at, int uid, int size, MailItem item});

/// Mails on the servers that are older than those of this device. Nothing of
/// them is written anywhere: between them others are missing, and wherever mails
/// are stored nobody could see that.
final class FoundAtServers implements MailsAtServer {
  FoundAtServers(this._accounts, SearchQuery query, this._isDeskClosed)
    : _words = wordsFor(query) {
    unawaited(_begin());
  }

  final List<HeldAccount> _accounts;
  final List<String> _words;
  final bool Function() _isDeskClosed;
  final _found = <_Found>[];
  final _mails = <String, _Mail>{};

  /// The Message-ID and the size of what is shown: one mail can lie in several
  /// folders.
  final _seen = <(String, int)>{};
  final _updates = StreamController<void>.broadcast();
  var _isClosed = false;

  /// Of each folder at once. Their header blocks stay below what one command may
  /// cost.
  static const _page = 30;
  static const _longestHead = MailLimits.head + 1;
  static const _mostWords = 10;

  /// As somebody has typed them, because the server has rules of its own. Two
  /// that stand in quotation marks are two here: not every server can do more.
  static List<String> wordsFor(SearchQuery query) => query.text
      .split(RegExp('[\\s"\u201C\u201D\u201E\u00AB\u00BB\u0000-\u001F\u007F]+'))
      .where((word) => word.isNotEmpty && word.length <= 200)
      .where((word) => SearchQuery(word).expression.isNotEmpty)
      .take(_mostWords)
      .toList();

  @override
  List<MailItem> mails = const [];

  @override
  bool isReading = true;

  @override
  final failures = <String, MailFailure>{};

  @override
  bool get hasOlder => _found.any((one) => one.uids.isNotEmpty);

  @override
  Stream<void> get updates => _updates.stream;

  void _tell() {
    if (!_updates.isClosed) _updates.add(null);
  }

  /// One after the other would let a slow one keep all others.
  Future<void> _each(
    Iterable<HeldAccount> accounts,
    Future<void> Function(HeldAccount held) work,
  ) => Future.wait([
    for (final held in accounts)
      asMailFailure(
        () => work(held),
        isClosed: () => _isClosed || _isDeskClosed(),
      ).onError<MailException>((error, _) {
        failures[held.account.id] = error.failure;
      }),
  ]);

  Future<void> _begin() async {
    await _each(_accounts, (held) async {
      for (final folder in foldersIn(await held.box.folders())) {
        if (_isClosed || _words.isEmpty) return;
        final found = await held.line.ask(
          (session) => _search(session, held, folder),
        );
        if (found != null) _found.add(found);
      }
      await _readNext(held);
    });
    isReading = false;
    _tell();
  }

  /// Those that conversations are made of. Who has no archive puts mails into the
  /// folder with all of them.
  static List<MailFolder> foldersIn(List<MailFolder> all) {
    MailFolder? of(FolderRole role) =>
        all.where((one) => one.role == role && one.canOpen).firstOrNull;
    return [
      ?of(FolderRole.inbox),
      ?of(FolderRole.sent),
      ?of(FolderRole.archive) ?? of(FolderRole.all),
    ];
  }

  Future<_Found?> _search(
    ImapSession session,
    HeldAccount held,
    MailFolder folder,
  ) async {
    final mailbox = held.mailbox;
    final opened = await session.select(folder.path);
    if (opened.count == 0) return null;
    final known = opened.uidValidity == folder.uidValidity
        ? (await held.box.knownUids(folder.id)).keys.firstOrNull
        : null;
    // All of it is here, and was searched here.
    if (known == 1) return null;
    final uids = await session.uidsWithWords(_words, before: known);
    return uids.isEmpty || held.mailbox != mailbox
        ? null
        : _Found(
            held,
            folder,
            opened.uidValidity,
            uids..sort((a, b) => b.compareTo(a)),
          );
  }

  Future<void> _readNext(HeldAccount held) async {
    for (final found in [..._found]) {
      if (found.held != held || found.uids.isEmpty || _isClosed) continue;
      await held.line.ask((session) => _read(session, found));
      _show();
    }
  }

  Future<void> _read(ImapSession session, _Found found) async {
    if (found.isFormer) return;
    final some = found.uids.take(_page).toList();
    final opened = await session.select(found.folder.path);
    if (opened.uidValidity != found.uidValidity) {
      // They name other mails now.
      found.uids.clear();
      return;
    }
    final told = {
      for (final mail in await session.mailsWith(some))
        if (mail.size != null) mail.uid!: mail,
    };
    final heads = told.isEmpty
        ? const <int, Uint8List>{}
        : await session.heads([...told.keys], longest: _longestHead);
    final uids = [...heads.keys];
    final read = await readHeads([for (final uid in uids) heads[uid]!]);
    final box = found.held.box;
    final fresh = <(int, NewMail)>[
      for (final (i, uid) in uids.indexed)
        if (read[i] case final head?)
          (
            uid,
            head.toNewMail(
              head: heads[uid]!,
              size: told[uid]!.size!,
              received: told[uid]!.received ?? head.date ?? DateTime(1970),
            ),
          ),
    ];
    // One can lie in another folder too, and be here from there.
    final here = await box.words.known([
      for (final (_, mail) in fresh)
        if (mail.messageId case final id?) (id, mail.size),
    ]);
    if (found.isFormer) return;
    found.uids.removeRange(0, some.length);
    for (final (uid, mail) in fresh) {
      if (mail.messageId case final id?) {
        final name = (id, mail.size);
        if (here.contains(name) || !_seen.add(name)) continue;
      }
      final id = '${found.held.account.id}:${found.folder.id}:$uid';
      final isOwn =
          found.folder.role == FolderRole.sent &&
          mail.from != null &&
          box.checks.isOfUser(mail.from!.address);
      MailContact of(MailAddress one) => MailContact(one.address, one.name);
      _mails[id] = (
        at: found,
        uid: uid,
        size: mail.size,
        item: MailItem(
          id: id,
          laneId: id,
          subject: mail.subject,
          time: mail.received,
          size: mail.size,
          from: mail.from == null ? null : of(mail.from!),
          to: mail.to.map(of).toList(),
          cc: mail.cc.map(of).toList(),
          peopleCount: mail.peopleCount,
          isOwn: isOwn,
          // Nobody looks at the sender of a mail that is not stored.
          mark: isOwn ? SenderMark.none : SenderMark.notChecked,
          messageId: mail.messageId,
        ),
      );
    }
  }

  /// Lets go of what lies in a mailbox from which its account reads no more.
  void dropFormer() {
    if (_isClosed || !_found.any((one) => one.isFormer)) return;
    _found.removeWhere((one) => one.isFormer);
    _mails.removeWhere((_, mail) => mail.at.isFormer);
    _show();
  }

  void _show() {
    // Many can come in one second. Within a folder the later one has the larger
    // number.
    final all = [..._mails.values]
      ..sort((a, b) {
        final times = b.item.time.compareTo(a.item.time);
        if (times != 0) return times;
        final folders = a.at.folder.id.compareTo(b.at.folder.id);
        return folders != 0 ? folders : b.uid.compareTo(a.uid);
      });
    mails = List.unmodifiable([for (final one in all) one.item]);
    _tell();
  }

  @override
  Future<void> loadOlder() async {
    if (isReading || !hasOlder || _isClosed) return;
    isReading = true;
    failures.clear();
    _tell();
    await _each({for (final one in _found) one.held}, _readNext);
    isReading = false;
    _tell();
  }

  _Mail _mail(String mailId) =>
      _mails[mailId] ?? (throw const MailException(MailFailure.gone));

  @override
  String accountOf(String mailId) => _mail(mailId).at.held.account.id;

  @override
  Future<Uint8List> source(String mailId) => asMailFailure(() {
    if (_isClosed) throw const MailException(MailFailure.closed);
    final (:at, :uid, :size, item: _) = _mail(mailId);
    return at.held.line.sourceAt(
      at.folder,
      uidValidity: at.uidValidity,
      uid: uid,
      size: size,
      isFormer: () => at.isFormer,
    );
  }, isClosed: () => _isClosed || _isDeskClosed());

  /// What was found out could be kept nowhere.
  @override
  Future<void> checkSender(String mailId) =>
      Future.error(const MailException(MailFailure.refused));

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await _updates.close();
  }
}
