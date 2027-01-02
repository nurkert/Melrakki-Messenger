// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../sender/sender_check.dart';
import '../sending/mail_writer.dart';
import '../sending/recipients.dart';
import '../server/wire.dart';
import '../store/mail_entries.dart';
import '../store/mail_news.dart';
import '../store/mail_values.dart';
import '../talks/conversation_values.dart';
import '../view/mail_view.dart';
import 'failures.dart';
import 'in_turn.dart';
import 'moves.dart';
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

  /// Reads all of it again, such as with other addresses of the user.
  Future<void> reload() => _isClosed ? Future.value() : _loadAndTell();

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

  @override
  Future<bool> reach(String mailId) => _guard(() async {
    bool isHere() => mails.any((mail) => mail.id == mailId);
    if (isHere()) return true;
    final id = int.tryParse(mailId);
    final count = id == null
        ? null
        : await _held.box.conversations.countTo(_id, id);
    if (count == null) return false;
    // With some before it, so that it does not stand at the edge.
    _shown = max(_shown, count + _page ~/ 2);
    await load();
    _tell();
    return isHere();
  });

  FiledMail _mail(String mailId) =>
      _filed.where((one) => '${one.mail.id}' == mailId).firstOrNull ??
      (throw const MailException(MailFailure.gone));

  @override
  Future<Uint8List> source(String mailId) => _guard(() async {
    final mail = _mail(mailId).mail;
    final bytes = await _held.line.source(mail.id);
    // The reader does not wait for a name server.
    unawaited(_held.look(mail.id, CheckOccasion.opening));
    return bytes;
  });

  @override
  Future<void> checkSender(String mailId) =>
      _guard(() => _held.look(_mail(mailId).mail.id, CheckOccasion.request));

  late final _unsubscriber = Unsubscriber(
    _desk,
    _held,
    (mailId) => _held.look(mailId, CheckOccasion.request),
  );

  @override
  Future<UnsubscribeOffer> unsubscribeWays(String mailId) =>
      _guard(() async => _unsubscriber.offer(await _one(mailId), asks: true));

  @override
  Future<MailStep?> unsubscribe(String mailId, UnsubscribeWay way) =>
      _guard(() async => _unsubscriber.go(await _one(mailId), way));

  /// Another conversation can have taken this one in since it was opened.
  Future<bool> _isHere(FiledMail? filed) async =>
      filed != null &&
      (filed.conversationId == _id ||
          filed.conversationId ==
              (await _held.box.conversations.conversation(_id))?.id);

  /// A mail of this conversation, also one that is not in [mails].
  Future<int> _one(String mailId) async {
    final id = int.tryParse(mailId);
    final filed = id == null ? null : await _held.box.conversations.mail(id);
    if (!await _isHere(filed)) {
      throw const MailException(MailFailure.gone);
    }
    return id!;
  }

  @override
  Future<MailItem?> find(String mailId, {String? messageId}) =>
      _guard(() async {
        final id = int.tryParse(mailId);
        final conversations = _held.box.conversations;
        var filed = id == null ? null : await conversations.mail(id);
        if (!await _isHere(filed)) filed = null;
        if (filed == null && messageId != null) {
          filed = await conversations.calling(_id, messageId);
        }
        return filed == null
            ? null
            : (await _held.items.items([filed])).singleOrNull;
      });

  @override
  Future<void> answer(
    String mailId,
    String text, {
    required String to,
    List<String>? others,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<MailFileToSend> files = const [],
  }) => _guard(() async {
    final mail = (await _held.box.conversations.mail(await _one(mailId)))!.mail;
    final head = await _held.items.headOf(mail);
    final person = head?.answersTo;
    if (head == null || person == null) {
      throw const MailException(MailFailure.invalidAddress);
    }
    // The last look before anything leaves, whatever the screen has shown.
    final seen = {mailContact(to)}, now = {mailContact(person.address)};
    if (others != null) {
      seen.addAll(others.map(mailContact));
      now.addAll(head.others.map((one) => mailContact(one.address)));
    }
    if (seen.length != now.length || !seen.containsAll(now)) {
      throw const MailException(MailFailure.otherRecipient);
    }
    final writer = _held.writer(from ?? _held.items.answersFrom(head));
    final author = mail.from;
    final people = Recipients.of(
      to: [person],
      cc: [if (others != null) ...head.others, ...cc.map(MailContact.new)],
      bcc: bcc,
    );
    final draft = MailDraft(
      from: writer.contact,
      to: people.to,
      cc: people.cc,
      subject: answerSubject(mail.subject),
      text: withQuote(
        withSignature(text, writer.signature),
        author: author == null || author.name.isEmpty
            ? author?.address ?? person.address
            : author.name,
        written: mail.written ?? mail.received,
        quote: await _wordsOf(mail),
      ),
      written: _desk.now(),
      answersTo: mail.messageId,
      references: head.references,
      files: files,
    );
    await _desk.compose(_held, draft, text, blind: people.bcc);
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

  /// Mails that are looked at together when something is done with all.
  static const _portion = 1000;

  /// Every mail of the conversation from the newest one or [newest] on, also
  /// those that are not loaded, with its copies and where all of them lie.
  Stream<(BriefMail, Map<int, List<MailPlace>>)> _all({
    MailCursor? newest,
    bool isUnread = false,
  }) async* {
    // The cursor itself is the first one.
    var older = newest == null ? null : (time: newest.time, id: newest.id + 1);
    while (true) {
      final some = await _held.box.conversations.brief(
        _id,
        older: older,
        isUnread: isUnread,
        limit: _portion,
      );
      final places = await _held.box.placesOfAll([
        for (final one in some) ...[one.cursor.id, ...one.copies],
      ]);
      for (final one in some) {
        yield (
          one,
          {
            for (final id in [one.cursor.id, ...one.copies]) id: ?places[id],
          },
        );
      }
      if (some.length < _portion) return;
      older = some.last.cursor;
    }
  }

  @override
  Future<void> markRead({
    String? upTo,
    bool Function(MailContact? from)? whose,
  }) => _guard(() async {
    // What came after the last look was not seen.
    final newest = (upTo == null ? _filed.firstOrNull : _mail(upTo))?.cursor;
    if (newest == null || (talk?.unread ?? 0) == 0) return;
    final work = <(int, EntryWork)>[];
    await for (final (one, places) in _all(newest: newest, isUnread: true)) {
      final from = one.from;
      if (whose != null &&
          !whose(from == null ? null : MailContact(from.address, from.name))) {
        continue;
      }
      for (final mail in places.keys) {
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
        final shelves = Shelves(await _held.box.folders(isCounted: false));
        final target = shelves.target(shelf);
        final moves = <Move>[];
        var count = 0;
        void move(Map<int, List<MailPlace>> places) {
          final before = moves.length;
          for (final MapEntry(key: mail, value: here) in places.entries) {
            moves.addAll(shelves.fromTalk(mail, shelf, target, here));
          }
          if (moves.length > before) count++;
        }

        if (mailId == null) {
          await for (final (one, places) in _all()) {
            if (shelf != MailShelf.spam || !one.isOwn) move(places);
          }
        } else {
          final one = _mail(mailId);
          if (shelf != MailShelf.spam || !one.isOwn) {
            move(await _held.box.placesOfAll([one.mail.id, ...one.copies]));
          }
        }
        final step = await PutAway.begin(_desk, _held, moves, count: count);
        await load();
        _tell();
        return step;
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
