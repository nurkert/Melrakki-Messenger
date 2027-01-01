// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../sender/sender_check.dart';
import '../sending/mail_writer.dart';
import '../server/wire.dart';
import '../store/mail_entries.dart';
import '../store/mail_news.dart';
import '../store/mail_values.dart';
import '../talks/conversation_values.dart';
import '../view/mail_view.dart';
import 'failures.dart';
import 'in_turn.dart';
import 'unsubscriber.dart';
import 'vault_mail_desk.dart';

/// A conversation on the screen. It reads itself again with every change.
final class OpenTalk implements OpenMailTalk {
  OpenTalk(this._desk, this._held, this._id, this._onClose);

  final VaultMailDesk _desk;
  final HeldAccount _held;
  final int _id;
  final void Function(OpenTalk talk) _onClose;
  final _updates = StreamController<void>.broadcast();

  static const _page = 50;
  var _shown = _page;
  var _hasMoreHere = false;
  var _isClosed = false;
  Timer? _soon;
  List<FiledMail> _filed = const [];

  String get accountId => _held.account.id;

  @override
  MailTalk? talk;

  @override
  List<MailItem> mails = const [];

  @override
  bool hasOlder = false;

  @override
  Stream<void> get updates => _updates.stream;

  void hear(MailChange change) {
    if (change.accountId != accountId || _isClosed) return;
    final shown = {for (final one in _filed) one.mail.id};
    if (!change.conversations.contains(_id) &&
        !change.mails.any(shown.contains) &&
        change.entries.isEmpty) {
      return;
    }
    _soon ??= Timer(const Duration(milliseconds: 50), () {
      _soon = null;
      unawaited(_loadAndTell());
    });
  }

  Future<void> _loadAndTell() async {
    try {
      await load();
    } on AccountException {
      // The vault closes, or the account goes.
      return;
    }
    _tell();
  }

  void _tell() {
    if (!_updates.isClosed) _updates.add(null);
  }

  late final load = InTurn(_loadOnce);

  Future<void> _loadOnce() async {
    final found = <FiledMail>[];
    var hasMore = true;
    while (hasMore && found.length < _shown) {
      final page = await _held.box.conversations.mails(
        _id,
        older: found.lastOrNull?.cursor,
        limit: (_shown - found.length).clamp(1, 200),
      );
      found.addAll(page.mails);
      hasMore = page.hasOlder && page.mails.isNotEmpty;
    }
    final sends = await _held.items.sends();
    final conversation = await _held.box.conversations.conversation(_id);
    final items = await _held.items.items(found, sends: sends);
    final line = conversation == null
        ? null
        : await _held.items.talk(conversation, sends: sends);
    final mayHaveOlder = hasMore || await _held.line.mayHaveOlder;
    _filed = found;
    _hasMoreHere = hasMore;
    mails = List.unmodifiable(items);
    talk = line;
    hasOlder = mayHaveOlder;
  }

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() {
    if (_isClosed) throw const MailException(MailFailure.closed);
    return work();
  }, isClosed: () => _isClosed);

  @override
  Future<void> loadOlder() => _guard(() async {
    if (!hasOlder) return;
    final before = mails.length;
    _shown += _page;
    if (_hasMoreHere) {
      await load();
      return _tell();
    }
    // The server is asked for the folders as a whole, because a gap in them
    // would never be filled. Not for ever: the next call goes on.
    for (var i = 0; i < 5; i++) {
      final isMore = await _held.line.loadOlder();
      await load();
      if (!isMore || mails.length > before) break;
    }
    _tell();
  });

  FiledMail _mail(String mailId) =>
      _filed.where((one) => '${one.mail.id}' == mailId).firstOrNull ??
      (throw const MailException(MailFailure.gone));

  @override
  Future<Uint8List> source(String mailId) => _guard(() async {
    final mail = _mail(mailId).mail;
    final bytes = await _held.line.source(mail.id);
    // The reader does not wait for a name server.
    unawaited(_check(mail.id, CheckOccasion.opening));
    return bytes;
  });

  Future<void> _check(int mailId, CheckOccasion occasion) async {
    try {
      final (:end, verdict: _) = await _held.check.check(mailId, occasion);
      if (end != CheckEnd.needsWhole) return;
      await _held.line.source(mailId);
      await _held.check.check(mailId, occasion);
    } on Exception {
      // Nobody knows who sent it, as before.
      if (occasion == CheckOccasion.request) rethrow;
    }
  }

  @override
  Future<void> checkSender(String mailId) =>
      _guard(() => _check(_mail(mailId).mail.id, CheckOccasion.request));

  late final _unsubscriber = Unsubscriber(
    _desk,
    _held,
    (mailId) => _check(mailId, CheckOccasion.request),
  );

  @override
  Future<UnsubscribeOffer> unsubscribeWays(String mailId) =>
      _guard(() async => _unsubscriber.offer(await _one(mailId), asks: true));

  @override
  Future<MailStep?> unsubscribe(String mailId, UnsubscribeWay way) =>
      _guard(() async => _unsubscriber.go(await _one(mailId), way));

  /// A mail of this conversation, also one that is not in [mails].
  Future<int> _one(String mailId) async {
    final id = int.tryParse(mailId);
    final filed = id == null ? null : await _held.box.conversations.mail(id);
    if (filed?.conversationId != _id) {
      throw const MailException(MailFailure.gone);
    }
    return id!;
  }

  @override
  Future<void> answer(
    String mailId,
    String text, {
    bool toAll = false,
    List<MailFileToSend> files = const [],
  }) => _guard(() async {
    final mail = _mail(mailId).mail;
    final head = await _held.items.headOf(mail);
    final to = head?.answersTo;
    if (head == null || to == null) {
      throw const MailException(MailFailure.invalidAddress);
    }
    final account = _held.account;
    final from = mail.from;
    final draft = MailDraft(
      from: MailContact(account.address, account.name),
      to: [to],
      cc: toAll ? head.others : const [],
      subject: answerSubject(mail.subject),
      text: withQuote(
        text,
        author: from == null || from.name.isEmpty
            ? from?.address ?? to.address
            : from.name,
        written: mail.written ?? mail.received,
        quote: await _wordsOf(mail),
      ),
      written: _desk.now(),
      answersTo: mail.messageId,
      references: head.references,
      files: files,
    );
    await _desk.compose(_held, draft, text);
    await load();
    _tell();
  });

  /// What [mail] says, without what it quotes itself. Empty if it cannot be had
  /// now: an answer does not wait for a connection.
  Future<String> _wordsOf(StoredMail mail) async {
    try {
      final bytes = await _held.line
          .source(mail.id)
          .timeout(const Duration(seconds: 5));
      final view = (await viewMail(bytes)).view;
      return withoutQuote(view?.text ?? '');
    } on TimeoutException {
      return '';
    } on MailFault {
      return '';
    } on MailException {
      return '';
    }
  }

  /// Every mail of the conversation, also those that are not loaded, with the
  /// copies of own ones.
  Future<List<FiledMail>> _all() async {
    final all = <FiledMail>[];
    while (true) {
      final page = await _held.box.conversations.mails(
        _id,
        older: all.lastOrNull?.cursor,
        limit: 200,
      );
      all.addAll(page.mails);
      if (!page.hasOlder || page.mails.isEmpty) return all;
    }
  }

  @override
  Future<void> markRead({
    String? upTo,
    bool Function(MailContact? from)? whose,
  }) => _guard(() async {
    final newest = (upTo == null ? _filed.firstOrNull : _mail(upTo))?.cursor;
    if (newest == null || (talk?.unread ?? 0) == 0) return;
    final work = <(int, EntryWork)>[];
    for (final one in await _all()) {
      // What came after the last look was not seen.
      final (:time, :id) = one.cursor;
      if (time > newest.time || time == newest.time && id > newest.id) continue;
      if (one.flags.has(MailFlag.seen)) continue;
      final from = one.mail.from;
      if (whose != null &&
          !whose(from == null ? null : MailContact(from.address, from.name))) {
        continue;
      }
      for (final mail in [one.mail.id, ...one.copies]) {
        if ((await _held.box.placesOf(mail)).isEmpty) continue;
        work.add((mail, const FlagWork(add: MailFlags.seen)));
      }
    }
    if (work.isEmpty) return;
    await _held.box.enqueue(work);
    _held.line.hurry();
    await _desk.readNow();
  });

  @override
  Future<void> markUnread({String? mailId}) => _guard(() async {
    final shown = mailId == null
        ? _filed.where((one) => !one.isOwn).firstOrNull
        : _mail(mailId);
    if (shown == null) return;
    // What is shown can be from before it was read, a moment ago.
    final one = await _held.box.conversations.mail(shown.mail.id);
    if (one == null || !one.flags.has(MailFlag.seen)) return;
    final work = <(int, EntryWork)>[
      for (final mail in [one.mail.id, ...one.copies])
        if ((await _held.box.placesOf(mail)).isNotEmpty)
          (mail, const FlagWork(remove: MailFlags.seen)),
    ];
    if (work.isEmpty) return;
    await _held.box.enqueue(work);
    _held.line.hurry();
    await _desk.readNow();
  });

  @override
  Future<MailStep> putAway(MailShelf shelf, {String? mailId}) =>
      _guard(() async {
        final folders = await _held.box.folders();
        MailFolder? inRole(FolderRole role) =>
            folders.where((folder) => folder.role == role).firstOrNull;
        final target = switch (shelf) {
          // Some providers have only a folder with all mails, and to archive
          // means to take a mail out of the inbox.
          MailShelf.archive =>
            inRole(FolderRole.archive) ?? inRole(FolderRole.all),
          MailShelf.trash => inRole(FolderRole.trash),
        };
        if (target == null) throw const MailException(MailFailure.noFolder);
        final hidden = {
          for (final folder in folders)
            if (const {
              FolderRole.trash, FolderRole.junk, FolderRole.drafts, //
            }.contains(folder.role))
              folder.id,
        };
        final inbox = inRole(FolderRole.inbox)?.id;
        final work = <(int, MoveWork)>[];
        final moved = <int>{};
        for (final one in mailId == null ? await _all() : [_mail(mailId)]) {
          for (final mail in [one.mail.id, ...one.copies]) {
            final from = {
              for (final place in await _held.box.placesOf(mail))
                if (!place.isLeaving &&
                    place.folderId != target.id &&
                    !hidden.contains(place.folderId) &&
                    // What was sent stays where it is.
                    (shelf == MailShelf.trash || place.folderId == inbox))
                  place.folderId,
            };
            for (final folder in from) {
              work.add((mail, MoveWork(from: folder, to: target.id)));
              moved.add(one.mail.id);
            }
          }
        }
        final until = _desk.now().add(_desk.undo);
        final ids = work.isEmpty
            ? const <int>[]
            : await _held.box.enqueue(work, due: until);
        _held.line.hurry();
        await load();
        _tell();
        return _Step(this, work, ids, count: moved.length, until: until);
      });

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _soon?.cancel();
    _onClose(this);
    await _updates.close();
  }
}

final class _Step implements MailStep {
  _Step(
    this._talk,
    this._work,
    this._ids, {
    required this.count,
    required this.until,
  });

  final OpenTalk _talk;
  final List<(int, MoveWork)> _work;
  final List<int> _ids;
  var _isTakenBack = false;

  @override
  final int count;

  @override
  final DateTime until;

  /// Works also after the conversation was closed, which is often what follows
  /// when it was put away.
  @override
  Future<void> takeBack() => asMailFailure(() async {
    if (_isTakenBack) return;
    _isTakenBack = true;
    final box = _talk._held.box;
    final back = <(int, EntryWork)>[];
    for (final (i, id) in _ids.indexed) {
      try {
        await box.cancel([id]);
      } on AccountException catch (error) {
        if (error.reason != RefusalReason.notFound &&
            error.failure != AccountFailure.wrongState) {
          rethrow;
        }
        // It has begun or is done. This comes behind it.
        final (mail, MoveWork(:from, :to)) = _work[i];
        back.add((mail, MoveWork(from: to, to: from)));
      }
    }
    if (back.isNotEmpty) await box.enqueue(back);
    _talk._held.line.hurry();
  });
}
