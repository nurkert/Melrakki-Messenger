// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../media/chosen_files.dart';
import '../start/local_store.dart';
import 'mail_copies.dart';
import 'mail_providers.dart';

/// Whom an answer was begun for, as the user has seen it above the field. What
/// arrives afterwards changes nothing of it.
@immutable
final class AnswerNote {
  const AnswerNote({
    required this.mailId,
    this.messageId,
    required this.to,
    this.others = const [],
    this.isToAll = false,
    this.mark = SenderMark.none,
    required this.from,
    this.isFromChosen = false,
  });

  /// An answer to [mail] as it stands there now.
  AnswerNote.of(
    MailItem mail, {
    this.isToAll = false,
    String? from,
    bool? isFromChosen,
  }) : mailId = mail.id,
       messageId = mail.messageId,
       to = mail.answersTo?.address ?? '',
       others = [for (final one in mail.others) one.address],
       mark = mail.mark,
       from = from ?? mail.answersFrom,
       isFromChosen = isFromChosen ?? from != null;

  /// The number of the answered mail in the vault, and what it calls itself: the
  /// number is another one if the mail has come anew.
  final String mailId;
  final String? messageId;

  /// Where the answer goes, and who else gets it with [isToAll].
  final String to;
  final List<String> others;
  final bool isToAll;

  /// What was known of the sender.
  final SenderMark mark;

  /// The address of the user from which it goes out, and whether he has chosen
  /// it.
  final String from;
  final bool isFromChosen;

  AnswerNote withAll({required bool isToAll}) => _with(isToAll: isToAll);
  AnswerNote withFrom(String from) => _with(from: from, isFromChosen: true);

  AnswerNote _with({bool? isToAll, String? from, bool? isFromChosen}) =>
      AnswerNote(
        mailId: mailId,
        messageId: messageId,
        to: to,
        others: others,
        isToAll: isToAll ?? this.isToAll,
        mark: mark,
        from: from ?? this.from,
        isFromChosen: isFromChosen ?? this.isFromChosen,
      );

  static Set<String> _people(Iterable<String> addresses) =>
      addresses.map(mailContact).toSet();

  /// Whether an answer to [mail] goes to the same people as when this was noted.
  bool goesAsTo(MailItem mail) =>
      mail.answersTo != null &&
      mailContact(mail.answersTo!.address) == mailContact(to) &&
      (!isToAll ||
          setEquals(
            _people(others),
            _people(mail.others.map((one) => one.address)),
          ));

  /// Whether more speaks against the sender of [mail] than then. That somebody
  /// has confirmed him meanwhile changes nothing for the user.
  bool isWorse(MailItem mail) =>
      mail.mark.index >= SenderMark.notConfirmed.index &&
      mail.mark.index > mark.index;

  Map<String, Object?> _toJson() => {
    'mail': mailId,
    'message': ?messageId,
    'to': to,
    if (others.isNotEmpty) 'others': others,
    if (isToAll) 'toAll': true,
    'mark': mark.name,
    'from': from,
    if (isFromChosen) 'isFromChosen': true,
  };

  static AnswerNote? _of(Object? kept) => switch (kept) {
    {
      'mail': final String mailId,
      'to': final String to,
      'from': final String from,
    } =>
      AnswerNote(
        mailId: mailId,
        messageId: switch (kept['message']) {
          final String id => id,
          _ => null,
        },
        to: to,
        others: _texts(kept['others']),
        isToAll: kept['toAll'] == true,
        // Of one that nobody knows here every doubt counts as new.
        mark: SenderMark.values.asNameMap()[kept['mark']] ?? SenderMark.none,
        from: from,
        isFromChosen: kept['isFromChosen'] == true,
      ),
    _ => null,
  };
}

List<String> _texts(Object? kept) => [
  if (kept case final List<Object?> some) ...some.whereType<String>(),
];

/// Why a text that was begun cannot go out before the user has looked at it.
enum AnswerTrouble {
  /// The mail is still being looked for. It is over in a moment.
  isSought,

  /// Nobody knows for whom it was begun.
  unclear,

  /// The mail that it answers is not here any more.
  gone,

  /// It would go to somebody else than when it was begun.
  otherRecipient,

  /// The sender of the mail is in doubt now, and was not then.
  doubt,

  /// The user cannot write from that address any more.
  from,

  /// Its files were only in memory.
  files,
}

/// What was begun in a conversation by mail, with everything that belongs to it.
@immutable
final class BegunText {
  const BegunText(
    this.text, {
    this.note,
    this.copies = noCopies,
    this.files = const [],
    this.isChoosing = false,
    this.home,
  });

  final String text;

  /// Null if nobody knows for whom it was, such as a text of an older version:
  /// the user has to say it.
  final AnswerNote? note;
  final MailCopies copies;

  /// The names of the files that go along. Their bytes are in memory only.
  final List<String> files;

  /// Files are being chosen for it, so [note] counts already.
  final bool isChoosing;

  /// In which conversation it was begun, if it lies with another one now.
  final String? home;

  bool get isEmpty =>
      text.isEmpty &&
      !isChoosing &&
      files.isEmpty &&
      copies.cc.isEmpty &&
      copies.bcc.isEmpty &&
      !(note?.isToAll ?? false) &&
      !(note?.isFromChosen ?? false);

  BegunText _from(String home) => BegunText(
    text,
    note: note,
    copies: copies,
    files: files,
    isChoosing: isChoosing,
    home: this.home ?? home,
  );

  String _encode() => jsonEncode({
    'begun': text,
    'answer': ?note?._toJson(),
    if (copies.cc.isNotEmpty) 'cc': copies.cc,
    if (copies.bcc.isNotEmpty) 'bcc': copies.bcc,
    if (files.isNotEmpty) 'files': files,
    if (isChoosing) 'isChoosing': true,
    'home': ?home,
  });
}

Object? _read(String? kept) {
  try {
    return kept == null ? null : jsonDecode(kept);
  } on FormatException {
    return null;
  }
}

/// Of earlier versions: who got a copy, and from where it went.
String _besides(String talkId) => 'mail_answer:$talkId';

/// What was begun in the conversation [talkId] and not sent yet. Null without
/// anything.
BegunText? begunIn(LocalStore store, String talkId) {
  final kept = store[mailDraftName(talkId)];
  if (_read(kept) case {'begun': final String text} && final all) {
    return BegunText(
      text,
      note: AnswerNote._of(all['answer']),
      copies: (cc: _texts(all['cc']), bcc: _texts(all['bcc'])),
      files: _texts(all['files']),
      isChoosing: all['isChoosing'] == true,
      home: switch (all['home']) {
        final String home => home,
        _ => null,
      },
    );
  }
  final besides = _read(store[_besides(talkId)]);
  final begun = BegunText(
    kept ?? '',
    copies: besides is Map<String, Object?>
        ? (cc: _texts(besides['cc']), bcc: _texts(besides['bcc']))
        : noCopies,
  );
  return begun.isEmpty ? null : begun;
}

/// The same for a line of the list: only the words, in one line.
String begunWords(LocalStore store, String talkId) =>
    (begunIn(store, talkId)?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// The texts that were begun in conversations by mail. Each is one value in the
/// vault, so nothing of it is ever there without the rest.
///
/// Conversations are joined and parted, by the user and by themselves. A text
/// always lies where the mail stands that it answers, or where it was begun.
final class BegunTexts {
  BegunTexts(this._store, this._desk, this._files);

  final LocalStore _store;
  final MailDesk? _desk;
  final WaitingFiles _files;
  final _moved = StreamController<String>.broadcast(sync: true);

  /// The conversations whose field is on the screen, by how many there are.
  final _open = <String, int>{};
  bool _isClosed = false;

  /// The conversations whose text has come or gone by something else than typing.
  Stream<String> get moved => _moved.stream;

  BegunText? of(String talkId) => begunIn(_store, talkId);

  void keep(String talkId, BegunText? begun) {
    _store[mailDraftName(talkId)] = begun == null || begun.isEmpty
        ? null
        : begun._encode();
    _store[_besides(talkId)] = null;
  }

  void enter(String talkId) =>
      _open.update(talkId, (count) => count + 1, ifAbsent: () => 1);

  /// The field is gone. A text that has waited for that can come now.
  void leave(String talkId) {
    final left = (_open[talkId] ?? 1) - 1;
    left == 0 ? _open.remove(talkId) : _open[talkId] = left;
    unawaited(settle());
  }

  Future<void> _settling = Future.value();

  /// Brings each text to where it belongs now. Where another one stands already
  /// it waits, and comes another time. Into a field on the screen it comes only
  /// with [byHand], when the user has joined or parted something: nobody is to
  /// send what has just slipped below his fingers.
  Future<void> settle({bool byHand = false}) =>
      _settling = _settling.then((_) => _settle(byHand: byHand));

  Future<void> _settle({required bool byHand}) async {
    final desk = _desk;
    if (desk == null) return;
    final prefix = mailDraftName('');
    // One can have to leave before another one comes.
    for (var isDone = false; !isDone;) {
      isDone = true;
      for (final name in _store.namesWith(mailDraftName(MailTalk.idPrefix))) {
        final talkId = name.substring(prefix.length);
        final before = _store[name];
        final begun = of(talkId);
        if (begun == null) continue;
        final String? home;
        try {
          home = await desk.talkNow(
            begun.home ?? talkId,
            mailId: begun.note?.mailId,
          );
        } on MailException {
          return;
        }
        if (_isClosed) return;
        if (home == null ||
            home == talkId ||
            // Somebody has written on meanwhile.
            _store[name] != before ||
            of(home) != null ||
            _files.value?.chatId == home ||
            !byHand && (_open.containsKey(home) || _open.containsKey(talkId))) {
          continue;
        }
        keep(home, begun._from(talkId));
        keep(talkId, null);
        _moved
          ..add(talkId)
          ..add(home);
        // Afterwards: each field notes its files, with the words that it has.
        _files.follow(talkId, home);
        isDone = false;
      }
    }
  }

  void close() {
    _isClosed = true;
    unawaited(_moved.close());
  }
}

final begunTextsProvider = Provider<BegunTexts>((ref) {
  final texts = BegunTexts(
    ref.watch(localStoreProvider),
    ref.watch(mailDeskProvider),
    ref.watch(waitingFilesProvider),
  );
  ref.onDispose(texts.close);
  return texts;
});

/// Watched by the home screen: what the store joins or parts by itself takes the
/// texts along.
final begunTextsSettleProvider = Provider<void>((ref) {
  final texts = ref.watch(begunTextsProvider);
  ref.listen(
    mailNowProvider,
    (_, _) => unawaited(texts.settle()),
    fireImmediately: true,
  );
});
