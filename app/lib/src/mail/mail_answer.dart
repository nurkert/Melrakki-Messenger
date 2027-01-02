// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show isSameHouse;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/chosen_files.dart';
import '../start/local_store.dart';
import 'begun_text.dart';
import 'mail_copies.dart';
import 'mail_draft.dart';
import 'mail_files.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_write_dialog.dart';

/// What belongs to an answer besides its text.
final class MailAnswer {
  /// Whom it is for. Set by a press or with the first letter: what arrives
  /// afterwards must not change where a text goes. Null while nothing was begun,
  /// and where nobody knows it.
  AnswerNote? note;

  /// Something was begun, and the user has to say for whom: it is of an older
  /// version, or was put together from two.
  bool isUnclear = false;

  /// The user has chosen the mail himself, so it stays also without a text.
  bool isPressed = false;

  /// Who gets a copy besides those of the mail that is answered.
  MailCopies copies = noCopies;

  /// The names of the files that go along, also of those that are gone.
  List<String> files = const [];

  /// See [BegunText.home].
  String? home;

  void clear() {
    note = null;
    isUnclear = isPressed = false;
    copies = noCopies;
    files = const [];
    home = null;
  }

  /// What was sent from here, for whoever takes it back.
  final sent =
      <String, ({AnswerNote note, MailCopies copies, ChosenFiles? files})>{};
}

/// The field for answers in a conversation by mail, in its own view and beside
/// the chats of the same person. Whatever goes out of it is a mail.
mixin MailAnswering<T extends ConsumerStatefulWidget>
    on ConsumerState<T>, MailFiles<T> {
  /// The conversation that is answered. Null until it is there.
  OpenMailTalk? get openMail;
  MailTalk? get answeredTalk;

  /// The mails that somebody can see now, the newest first.
  List<MailItem> get answerable;
  MailAnswer get answer;

  /// Whether this is what the user writes to now, asked right before something
  /// goes out.
  bool get maySendMail => true;

  /// From which own address it goes, where that has to be said.
  String? get ownAddress => null;

  void onMailStored(MailItem sent);

  /// The last mail was taken back, so the conversation is gone. Its text is in
  /// the page for a new mail.
  void onLastTakenBack() {}

  late final LocalStore _store = ref.read(localStoreProvider);
  late final BegunTexts _texts = ref.read(begunTextsProvider);
  final answerText = TextEditingController();

  /// The head of the field says more while somebody writes.
  late final answerFocus = FocusNode()..addListener(_onFocus);

  void _onFocus() {
    if (mounted) setState(() {});
  }

  bool _isSending = false;

  /// An answer that is being stored. It is shown before this ends.
  Future<void>? _sending;
  late final StreamSubscription<String> _moves;

  @override
  void initState() {
    super.initState();
    _texts.enter(filesFor);
    _load();
    _moves = _texts.moved.listen((talkId) {
      if (talkId == filesFor && mounted) setState(_load);
    });
    answerText.addListener(_onText);
    // They came while this was not there.
    if (chosen case final now?) {
      onFilesChanged([for (final file in now.files) file.name]);
    }
  }

  @override
  void dispose() {
    unawaited(_moves.cancel());
    unawaited(_hearing?.cancel());
    answerText.dispose();
    answerFocus.dispose();
    _texts.leave(filesFor);
    super.dispose();
  }

  /// The words that are kept, to tell them from a move of the cursor.
  String _words = '';

  void _load() {
    final begun = _texts.of(filesFor);
    // Without a text the mail that was chosen is still there.
    if (begun != null || !answer.isPressed) answer.clear();
    if (begun != null) {
      answer
        ..note = begun.note
        ..isUnclear = begun.note == null
        ..copies = begun.copies
        ..files = begun.files
        ..home = begun.home;
    }
    _offered = null;
    _words = begun?.text ?? '';
    if (answerText.text != _words) answerText.text = _words;
  }

  void _onText() {
    final text = answerText.text;
    if (text == _words) return;
    _words = text;
    if (text.isNotEmpty) _noteNow();
    _keep();
    setState(() {});
  }

  /// Something is begun: from now on it is for the mail that the field names.
  void _noteNow() {
    if (answer.note != null || answer.isUnclear) return;
    final newest = _newest;
    newest?.answersTo == null
        // Nothing has come yet that could be answered.
        ? answer.isUnclear = true
        : answer.note = _noteFor(newest!);
  }

  BegunText get _begun => BegunText(
    _words,
    note: answer.note,
    copies: answer.copies,
    files: answer.files,
    isChoosing: _isChoosing,
    home: answer.home,
  );

  /// Everything at once, so that a phone that closes the app in between leaves
  /// nobody out.
  void _keep() {
    final begun = _begun;
    _texts.keep(filesFor, begun);
    if (!begun.isEmpty) return;
    // An empty field follows the newest mail again.
    if (!answer.isPressed) answer.clear();
    _offered = null;
  }

  /// Changes what belongs to the text.
  void _change(VoidCallback change) {
    setState(() {
      _noteNow();
      change();
    });
    _keep();
  }

  /// Files are being chosen for the mail that the field names. On a phone it can
  /// be gone until they come.
  bool _isChoosing = false;

  @override
  void onChoosing({required bool isOver}) {
    _isChoosing = !isOver;
    if (_isChoosing) _noteNow();
    _keep();
  }

  @override
  void onFilesChanged(List<String> names, {String? removed}) {
    // Those that went by themselves are still meant.
    final rest = [...answer.files]..remove(removed);
    names.forEach(rest.remove);
    final all = [...names, ...rest];
    if (listEquals(all, answer.files)) return;
    if (all.isNotEmpty) _noteNow();
    answer.files = all;
    _keep();
  }

  MailItem? get _newest => answerable.firstOrNull;

  /// The one that is answered although it is not among those on the screen.
  MailItem? _found;
  bool _isSought = false;
  OpenMailTalk? _heard;
  StreamSubscription<void>? _hearing;

  /// Looks for the answered mail where it is not at hand: it can be an old one,
  /// or have come anew.
  Future<void> _seek() async {
    final (open, note) = (openMail, answer.note);
    if (open == null || note == null || _isHere(note)) {
      _isSought = false;
      return;
    }
    MailItem? found;
    try {
      found = await open.find(note.mailId, messageId: note.messageId);
    } on MailException {
      // Without the mail the user is asked.
    }
    if (!mounted || !identical(open, openMail) || answer.note != note) return;
    setState(() {
      _found = found;
      _isSought = false;
    });
  }

  bool _isHere(AnswerNote note) =>
      openMail?.mails.any((mail) => mail.id == note.mailId) ?? false;

  AnswerNote? _soughtFor;

  /// Before each frame: whether something has to be looked for.
  void _follow() {
    final open = openMail;
    if (!identical(open, _heard)) {
      _heard = open;
      unawaited(_hearing?.cancel());
      _hearing = open?.updates.listen((_) => _onMails());
      _soughtFor = null;
    }
    final note = answer.note;
    if (note == null || open == null) return;
    if (!identical(note, _soughtFor)) {
      _soughtFor = note;
      _found = null;
      _isSought = !_isHere(note);
      if (_isSought) scheduleMicrotask(() => unawaited(_seek()));
    }
    // A mail that was only chosen, and not written to, is let go with it.
    final now = trouble;
    if (now != null && now != AnswerTrouble.isSought && _begun.isEmpty) {
      answer.clear();
    }
  }

  /// The mails have changed.
  void _onMails() {
    final note = answer.note;
    if (note == null) return;
    _isSought = !_isHere(note) && _found == null;
    unawaited(_seek());
  }

  MailItem? _answeredNow(AnswerNote note) {
    final here = openMail?.mails
        .where((mail) => mail.id == note.mailId)
        .firstOrNull;
    final mail = here ?? _found;
    if (mail == null || !mayAnswer(mail)) return null;
    // Anybody can name a mail like another one.
    return mail.id == note.mailId || note.goesAsTo(mail) ? mail : null;
  }

  /// What keeps the text here. Null if it goes where it was meant to.
  AnswerTrouble? get trouble {
    final note = answer.note;
    if (note == null) return answer.isUnclear ? AnswerTrouble.unclear : null;
    final mail = _answeredNow(note);
    return mail == null
        ? openMail == null || _isSought || note != _soughtFor
              ? AnswerTrouble.isSought
              : AnswerTrouble.gone
        : !note.goesAsTo(mail)
        ? AnswerTrouble.otherRecipient
        : note.isWorse(mail)
        ? AnswerTrouble.doubt
        : !_isOwn(note.from)
        ? AnswerTrouble.from
        : _missing.isNotEmpty
        ? AnswerTrouble.files
        : null;
  }

  bool _isOwn(String address) =>
      ownAddresses.any((one) => mailContact(one) == mailContact(address));

  /// The names of files that belong to the text and are not here any more.
  List<String> get _missing {
    final missing = [...answer.files];
    for (final file in chosen?.files ?? const <ChosenFile>[]) {
      missing.remove(file.name);
    }
    return missing;
  }

  /// The mail that is proposed where the right one is not known. It stays the
  /// same while somebody reads it, whatever arrives.
  String? _offered;

  /// The mail that the field is about: the one that is answered, or the one that
  /// is proposed. Null if there is none, or it is still being looked for.
  MailItem? get answered {
    final note = answer.note;
    if (note == null && !answer.isUnclear) return _newest;
    switch (trouble) {
      case AnswerTrouble.isSought:
        return null;
      case AnswerTrouble.unclear || AnswerTrouble.gone:
        final offered =
            answerable.where((mail) => mail.id == _offered).firstOrNull ??
            _newest;
        _offered = offered?.id;
        return offered;
      case _:
        return _answeredNow(note!);
    }
  }

  /// Whether [mail] can be answered here at all.
  bool mayAnswer(MailItem mail) => true;

  /// From now on [mail] is answered, by a press of the user.
  void answerMail(MailItem mail) {
    setState(
      () => answer
        ..note = _noteFor(mail)
        ..isUnclear = false
        ..isPressed = true
        ..home = null,
    );
    _keep();
  }

  /// Lets go of a mail that was only chosen. What was begun stays.
  void letGo() {
    if (!_begun.isEmpty) return;
    answer.clear();
    _keep();
  }

  /// The user has read to whom the text goes now, and agrees.
  void _agree(AnswerTrouble trouble, MailItem mail) {
    setState(() {
      if (trouble == AnswerTrouble.files) {
        answer.files = [
          for (final file in chosen?.files ?? const <ChosenFile>[]) file.name,
        ];
        return;
      }
      final note = answer.note;
      answer
        ..note = _noteFor(mail, isToAll: _goesToAll(note, mail), before: note)
        ..isUnclear = false
        ..home = null;
    });
    _keep();
  }

  /// An answer to [mail], from where the user can write: the address that it was
  /// written to can be gone, and the mail does not know it yet. What he has
  /// chosen [before] counts first.
  AnswerNote _noteFor(
    MailItem mail, {
    bool isToAll = false,
    AnswerNote? before,
  }) {
    final isChosen =
        before != null && before.isFromChosen && _isOwn(before.from);
    return AnswerNote.of(
      mail,
      isToAll: isToAll,
      from: isChosen ? before.from : _ownFor(mail),
      isFromChosen: isChosen,
    );
  }

  String _ownFor(MailItem mail) => _isOwn(mail.answersFrom)
      ? mail.answersFrom
      : ownAddresses.firstOrNull ?? mail.answersFrom;

  /// To all only where that was chosen for the same mail.
  static bool _goesToAll(AnswerNote? note, MailItem? mail) =>
      note != null &&
      mail != null &&
      note.isToAll &&
      note.mailId == mail.id &&
      mail.others.isNotEmpty;

  Future<void> _askForCopies() async {
    final copies = await askForCopies(context, answer.copies);
    if (copies == null || !mounted) return;
    _change(() => answer.copies = copies);
    answerFocus.requestFocus();
  }

  /// From which the user can write in this account.
  List<String> get ownAddresses =>
      ref
          .read(mailNowProvider)
          .accounts
          .where((one) => one.id == answeredTalk?.accountId)
          .firstOrNull
          ?.addresses ??
      const [];

  /// Lets the user choose from which of his [addresses] it goes out.
  void _chooseFrom(List<String> addresses, Rect place) => unawaited(
    chooseMailFrom(context, place, addresses, (i) {
      if (!mounted) return;
      _change(() => answer.note = answer.note?.withFrom(addresses[i]));
    }),
  );

  Future<void> sendAnswer() => _sending = _send();

  Future<void> _send() async {
    final open = openMail;
    final text = answerText.text.trim();
    if (open == null || _isSending || text.isEmpty || !maySendMail) return;
    final note = answer.note;
    if (note == null || trouble != null) return;
    setState(() => _isSending = true);
    final (files, copies, place) = (chosen, answer.copies, filesFor);
    try {
      final going = await preparedFiles();
      // Making them ready takes a while, and much can have come meanwhile.
      if (!mounted ||
          !maySendMail ||
          !identical(answer.note, note) ||
          trouble != null) {
        return;
      }
      await open.answer(
        _answeredNow(note)!.id,
        text,
        to: note.to,
        others: note.isToAll ? note.others : null,
        from: note.from,
        cc: copies.cc,
        bcc: copies.bcc,
        files: going,
      );
      if (!mounted) {
        // It must not wait there to be sent once more.
        if (_texts.of(place)?.text.trim() == text) _texts.keep(place, null);
        _letGoOf(files);
        return;
      }
      _letGoOf(files);
      // What was typed while it was made ready stays, for the same people.
      if (answerText.text.trim() == text) {
        answer.clear();
        _words = '';
        answerText.clear();
      }
      answer.files = const [];
      _keep();
      if (open.mails.firstOrNull case final sent? when sent.isOwn) {
        answer.sent[sent.id] = (note: note, copies: copies, files: files);
        onMailStored(sent);
      }
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    } on FileUnready {
      // Said in the bar.
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  /// [files] are on their way. Others that wait by now stay.
  void _letGoOf(ChosenFiles? files) {
    if (files != null && identical(waiting.value, files)) waiting.clear();
  }

  /// For whom [taken] was: an answer to [answered], and who gets a copy besides.
  /// The note is null if that is not clear.
  static (AnswerNote?, MailCopies) _forWhom(
    TakenBackMail taken,
    MailItem? answered,
  ) {
    final all = (cc: taken.cc, bcc: taken.bcc);
    final person = answered?.answersTo?.address;
    if (answered == null ||
        person == null ||
        !taken.isWhole ||
        taken.to.length != 1 ||
        mailContact(person) != mailContact(taken.to.single)) {
      return (null, all);
    }
    final others = {
      for (final one in answered.others) mailContact(one.address),
    };
    final isToAll =
        others.isNotEmpty &&
        taken.cc.map(mailContact).toSet().containsAll(others);
    return (
      AnswerNote.of(answered, isToAll: isToAll, from: taken.from),
      (
        cc: [
          for (final one in taken.cc)
            if (!isToAll || !others.contains(mailContact(one))) one,
        ],
        bcc: taken.bcc,
      ),
    );
  }

  /// The files of [taken] for [place]: those that were chosen, if they are still
  /// known, or those that stand in the mail.
  static ChosenFiles? _filesOf(
    TakenBackMail taken,
    ChosenFiles? known,
    String place,
    String? userId,
  ) {
    return known?.forChat(place) ??
        (taken.files.isEmpty || userId == null
            ? null
            : ChosenFiles(
                userId: userId,
                chatId: place,
                files: [
                  for (final file in taken.files)
                    ChosenFile.ofBytes(file.name, file.bytes),
                ],
              ));
  }

  /// [back] before what was begun [since]. For different people nobody can say
  /// whom both are for.
  static BegunText _together(BegunText back, BegunText? since) {
    if (since == null || since.text.trim().isEmpty) return back;
    final isSame =
        back.note != null &&
        back.note!.mailId == since.note?.mailId &&
        back.note!.isToAll == since.note!.isToAll &&
        back.note!.from == since.note!.from &&
        listEquals(back.copies.cc, since.copies.cc) &&
        listEquals(back.copies.bcc, since.copies.bcc);
    return BegunText(
      '${back.text}\n\n${since.text.trim()}',
      note: isSame ? since.note : null,
      copies: (
        cc: {...back.copies.cc, ...since.copies.cc}.toList(),
        bcc: {...back.copies.bcc, ...since.copies.bcc}.toList(),
      ),
      files: [...back.files, ...since.files],
      home: since.home,
    );
  }

  Future<void> takeBackMail(MailItem mail) async {
    // Otherwise the field would be emptied of what comes back.
    await _sending;
    final (talk, open) = (answeredTalk, openMail);
    if (!mounted || talk == null || open == null) return;
    // Its conversation goes with it, and the field here too.
    final isOnly = open.mails.length == 1 && !open.hasOlder;
    // It began something new and was no answer.
    final isNew = mail.answeredId == null && mail.to.isNotEmpty;
    final (place, userId) = (filesFor, ref.read(userIdProvider));
    final newMails = ref.read(sentNewMailsProvider);
    final sentHere = answer.sent;
    try {
      final answeredId = mail.answeredId;
      // While the conversation is still there.
      final answered = answeredId == null
          ? null
          : await open.find('', messageId: answeredId);
      final taken = await ref
          .read(mailDeskProvider)!
          .takeBackMail(talk.accountId, mail.id);
      final text = taken.text;
      final sent = sentHere.remove(mail.id);
      if (isOnly && mail.to.isNotEmpty || sent == null && isNew) {
        final before = newMails.remove((talk.accountId, mail.id));
        final input = NewMailInput(
          _store,
          before != null && NewMailInput(_store, before.slot).typed.isEmpty
              ? before.slot
              // What was begun there since is another mail.
              : freeMailSlot(_store),
        );
        final files = _filesOf(taken, before?.files, input.slot, userId);
        input.keep(
          TypedMail(
            accountId: talk.accountId,
            from: taken.from,
            to: taken.to.join(', '),
            cc: taken.cc.join(', '),
            bcc: taken.bcc.join(', '),
            subject: mail.subject,
            text: text,
            passedOn: taken.passedOn,
            files: [
              for (final file in files?.files ?? const <ChosenFile>[])
                file.name,
              ...taken.lostFiles,
            ],
          ),
        );
        if (!mounted) return;
        if (files != null && waiting.value == null) waiting.change(files);
        unawaited(writeMail(context, ref, slot: input.slot));
        if (isOnly) onLastTakenBack();
        return;
      }
      final (note, copies) = sent == null
          ? _forWhom(taken, answered)
          : (sent.note, sent.copies);
      final files = _filesOf(taken, sent?.files, place, userId);
      _texts.keep(
        place,
        _together(
          BegunText(
            text,
            note: note,
            copies: copies,
            files: [
              for (final file in files?.files ?? const <ChosenFile>[])
                file.name,
              ...taken.lostFiles,
            ],
          ),
          _texts.of(place),
        ),
      );
      // Whoever has left meanwhile finds it there.
      if (mounted) setState(_load);
      // Afterwards: the field notes its files, with the words that it has.
      if (files != null) {
        final others = waiting.of(userId, place);
        waiting.change(others?.add(PickedFiles(files.files)) ?? files);
      }
      if (!mounted) return;
      answerFocus.requestFocus();
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  /// At most [most] high. It says that it is a mail and to whom before anybody
  /// writes, and also while there is nothing yet that could be answered.
  ///
  /// [sign] stands before the text, see `AppWaySign`.
  Widget answerField(
    AppLocalizations texts, {
    required double most,
    Widget? sign,
  }) {
    _follow();
    final trouble = this.trouble;
    final answered = this.answered;
    final note = answer.note;
    final talk = answeredTalk;
    final to = answered?.answersTo;
    final others = answered?.others.length ?? 0;
    // A signature need not cover where answers go, so it is said.
    // Without a confirmed sender any other address is said, also at the same
    // house: whoever forges a mail asks for the answer at an address of their
    // own.
    final from = answered == null || answered.isOwn ? null : answered.from;
    final isElsewhere =
        to != null &&
        talk?.kind == ConversationKind.person &&
        (!isSameHouse(to.address, talk!.address) ||
            answered!.mark != SenderMark.none &&
                from != null &&
                mailContact(from.address) != mailContact(to.address));
    final isToAll = _goesToAll(note, answered);
    final address = readableAddress(
      to?.address ?? note?.to ?? talk?.address ?? '',
    );
    ref.watch(mailNowProvider.select((now) => now.accounts));
    final addresses = ownAddresses;
    final writesFrom =
        note != null && answered?.id == note.mailId && _isOwn(note.from)
        ? note.from
        : answered == null
        ? null
        : _ownFor(answered);
    final newest = _newest?.id;
    // Nobody has chosen these yet.
    final isOpen =
        trouble == null ||
        trouble == AnswerTrouble.files ||
        trouble == AnswerTrouble.from;
    final canClose =
        answered != null && newest != null && answered.id != newest && isOpen;
    final canAgree =
        trouble != null &&
        trouble != AnswerTrouble.isSought &&
        to != null &&
        !_isSending;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: AppComposer(
        sign: sign,
        controller: answerText,
        focusNode: answerFocus,
        label: texts.mailWrite,
        sendLabel: texts.mailSendNow,
        onSend: _isSending || areFilesTooLarge || to == null || trouble != null
            ? null
            : () => unawaited(sendAnswer()),
        onAttach: _isSending ? null : attach,
        attachLabel: texts.attachButton,
        head: AppMailBar(
          to: [
            isToAll ? texts.mailToMany(address, others) : texts.mailTo(address),
            if (ownAddress case final own?)
              texts.mailFromOwn(readableAddress(own)),
          ].join(' · '),
          subject: answered == null ? '' : texts.mailSubject(answered.subject),
          onOpen:
              answerFocus.hasFocus ||
                  answerText.text.isNotEmpty ||
                  note != null ||
                  answer.isUnclear ||
                  chosen != null
              ? null
              : answerFocus.requestFocus,
          warning: switch ([
            ?fileProblem(texts),
            ?texts.answerTrouble(
              trouble,
              files: _missing,
              from: note?.from ?? '',
            ),
            if (isElsewhere) texts.mailAnswerOther,
          ]) {
            [] => null,
            final all => all.join(' · '),
          },
          agreeLabel: !canAgree
              ? null
              : trouble == AnswerTrouble.files
              ? texts.mailSendWithout
              : isToAll
              ? texts.mailAgreeMany(address, others)
              : texts.mailAgree(address),
          onAgree: canAgree ? () => _agree(trouble, answered!) : null,
          files: fileRows(texts),
          from: addresses.length < 2 || writesFrom == null
              ? null
              : texts.mailFromAddress(shownAddress(writesFrom)),
          onFrom:
              addresses.length < 2 ||
                  writesFrom == null ||
                  _isSending ||
                  !isOpen
              ? null
              : (place) => _chooseFrom(addresses, place),
          copies: to == null
              ? null
              : copiesSaid(texts, answer.copies) ?? texts.mailCopiesAdd,
          onCopies: to == null || _isSending
              ? null
              : () => unawaited(_askForCopies()),
          toAllLabel: others > 0 && isOpen ? texts.mailToAll : null,
          isToAll: isToAll,
          onToAll: others > 0 && isOpen
              ? (isToAll) => _change(
                  () => answer.note = answer.note?.withAll(isToAll: isToAll),
                )
              : null,
          closeLabel: canClose ? texts.mailAnswerNewest : null,
          onClose: canClose ? () => _answerNewest() : null,
        ),
      ),
    );
  }

  /// Lets go of a mail that was chosen. What was begun goes to the newest then.
  void _answerNewest() {
    final newest = _newest;
    if (newest == null) return;
    answerMail(newest);
    // Empty it follows what comes.
    answer.isPressed = false;
    setState(_keep);
  }
}
