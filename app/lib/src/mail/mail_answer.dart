// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show isSameHouse;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/chosen_files.dart';
import '../start/local_store.dart';
import 'mail_copies.dart';
import 'mail_draft.dart';
import 'mail_files.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_write_dialog.dart';

/// What belongs to an answer besides its text and its files.
final class MailAnswer {
  /// The mail that is answered. Set by a press or with the first letter: what
  /// arrives afterwards must not change where a text goes.
  String? target;
  bool isToAll = false;

  /// From which address of the user it goes out, if he has chosen another one
  /// than [MailItem.answersFrom].
  String? from;

  /// Who gets a copy besides those of the mail that is answered.
  MailCopies copies = noCopies;

  /// What was sent from here: which mail it answered, whether to all, and its
  /// files. For whoever takes it back.
  final sent =
      <
        String,
        ({
          String to,
          bool toAll,
          String? from,
          MailCopies copies,
          ChosenFiles? files,
        })
      >{};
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
  late final answerText = TextEditingController(
    text: _store[mailDraftName(filesFor)],
  );

  /// The head of the field says more while somebody writes.
  late final answerFocus = FocusNode()..addListener(_onFocus);

  void _onFocus() {
    if (mounted) setState(() {});
  }

  bool _isSending = false;

  /// An answer that is being stored. It is shown before this ends.
  Future<void>? _sending;

  @override
  void initState() {
    super.initState();
    answerText.addListener(_onText);
    _readBesides();
  }

  @override
  void dispose() {
    answerText.dispose();
    answerFocus.dispose();
    super.dispose();
  }

  void _onText() {
    final text = answerText.text;
    _store[mailDraftName(filesFor)] = text;
    if (answer.target == null && text.trim().isNotEmpty) {
      setState(() => answer.target = _newest?.id);
    }
  }

  MailItem? get _newest => answerable.firstOrNull;

  /// Null if the chosen mail has gone, such as into the trash or because its
  /// sender was found to be false: then the user has to choose again, and the
  /// text goes nowhere by itself.
  MailItem? get answered {
    final target = answer.target;
    if (target == null) return _newest;
    return openMail?.mails
        .where((mail) => mail.id == target && mayAnswer(mail))
        .firstOrNull;
  }

  /// Whether [mail] can be answered here at all.
  bool mayAnswer(MailItem mail) => true;

  bool get _hasLostTarget => answer.target != null && answered == null;

  /// From now on [mail] is answered.
  void answerMail(MailItem mail) => setState(() {
    answer
      ..target = mail.id
      ..from = null
      ..isToAll = false;
  });

  String get _besides => 'mail_answer:$filesFor';

  /// A phone closes everything when somebody looks something up elsewhere. Then
  /// nobody may be left out without a word.
  void _keepBesides() =>
      _store[_besides] = answer.from == null && answer.copies == noCopies
      ? null
      : jsonEncode({
          'from': answer.from,
          'cc': answer.copies.cc,
          'bcc': answer.copies.bcc,
        });

  void _readBesides() {
    final kept = _store[_besides];
    if (kept == null || answer.from != null || answer.copies != noCopies) {
      return;
    }
    if (jsonDecode(kept) case final Map<String, Object?> all) {
      List<String> of(String name) => switch (all[name]) {
        final List<Object?> some => [...some.whereType<String>()],
        _ => const [],
      };
      answer
        ..from = all['from'] as String?
        ..copies = (cc: of('cc'), bcc: of('bcc'));
    }
  }

  Future<void> _askForCopies() async {
    final copies = await askForCopies(context, answer.copies);
    if (copies == null || !mounted) return;
    setState(() => answer.copies = copies);
    _keepBesides();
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
      setState(() => answer.from = addresses[i]);
      _keepBesides();
    }),
  );

  Future<void> sendAnswer() => _sending = _send();

  Future<void> _send() async {
    final open = openMail;
    final answered = this.answered;
    final text = answerText.text.trim();
    if (open == null ||
        answered?.answersTo == null ||
        _isSending ||
        text.isEmpty ||
        !maySendMail) {
      return;
    }
    setState(() => _isSending = true);
    final files = chosen;
    try {
      final going = await preparedFiles();
      // Making them ready takes a while.
      if (!mounted || !maySendMail) return;
      final toAll = answer.isToAll && answered!.others.isNotEmpty;
      final copies = answer.copies;
      // It can have been removed since it was chosen.
      final from = ownAddresses.contains(answer.from) ? answer.from : null;
      await open.answer(
        answered!.id,
        text,
        toAll: toAll,
        from: from,
        cc: copies.cc,
        bcc: copies.bcc,
        files: going,
      );
      if (!mounted) return;
      if (files != null) waiting.clear();
      // What was typed while it was made ready stays.
      if (answerText.text.trim() == text) answerText.clear();
      setState(() {
        answer
          ..target = null
          ..from = null
          ..copies = noCopies
          ..isToAll = false;
      });
      _keepBesides();
      if (open.mails.firstOrNull case final sent? when sent.isOwn) {
        answer.sent[sent.id] = (
          to: answered.id,
          toAll: toAll,
          from: from,
          copies: copies,
          files: files,
        );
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

  Future<void> takeBackMail(MailItem mail) async {
    // Otherwise the field would be emptied of what comes back.
    await _sending;
    final (talk, open) = (answeredTalk, openMail);
    if (!mounted || talk == null || open == null) return;
    // Its conversation goes with it, and the field here too.
    final isOnly = open.mails.length == 1 && !open.hasOlder;
    // It began something new and was no answer.
    final isNew = mail.answeredId == null && mail.to.isNotEmpty;
    try {
      final text = await ref
          .read(mailDeskProvider)!
          .takeBackMail(talk.accountId, mail.id);
      final sent = answer.sent.remove(mail.id);
      if (isOnly && mail.to.isNotEmpty || sent == null && isNew) {
        final before = ref.read(sentNewMailsProvider).remove((
          talk.accountId,
          mail.id,
        ));
        final input = NewMailInput(_store, before?.slot ?? newMailSlot);
        final typed = input.typed.text;
        input.keep(
          TypedMail(
            accountId: talk.accountId,
            from: mail.from?.address ?? '',
            to: addressesText(mail.to),
            cc: addressesText(mail.cc),
            bcc: addressesText(mail.bcc),
            subject: mail.subject,
            text: typed.trim().isEmpty ? text : '$text\n\n$typed',
          ),
        );
        if (!mounted) return;
        if (before?.files case final files?
            when waiting.value == null || waiting.value!.chatId == input.slot) {
          waiting.change(files);
        }
        unawaited(writeMail(context, ref, slot: input.slot));
        if (isOnly) onLastTakenBack();
        return;
      }
      if (!mounted) return;
      final now = answerText.text.trim();
      // It goes to the same people as before, not to whoever wrote last.
      if (sent != null && now.isEmpty) {
        setState(() {
          answer
            ..target = sent.to
            ..from = sent.from
            ..copies = sent.copies
            ..isToAll = sent.toAll;
        });
        _keepBesides();
      }
      answerText.text = now.isEmpty ? text : '$text\n\n$now';
      // Its files too, unless others have been chosen since.
      if (sent?.files case final files? when chosen == null) {
        waiting.change(files);
      }
      answerFocus.requestFocus();
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  /// At most [most] high. It says that it is a mail and to whom before anybody
  /// writes, and also while there is nothing yet that could be answered.
  Widget answerField(AppLocalizations texts, {required double most}) {
    final answered = this.answered;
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
    final isToAll = answer.isToAll && others > 0;
    final address = readableAddress(to?.address ?? talk?.address ?? '');
    ref.watch(mailNowProvider.select((now) => now.accounts));
    final addresses = ownAddresses;
    final writesFrom = addresses.contains(answer.from)
        ? answer.from
        : answered?.answersFrom;
    final newest = _newest?.id;
    final isNewest = answered?.id == newest;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: AppComposer(
        controller: answerText,
        focusNode: answerFocus,
        label: texts.mailWrite,
        sendLabel: texts.mailSendNow,
        onSend: _isSending || areFilesTooLarge || to == null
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
                  isToAll ||
                  answer.copies != noCopies ||
                  !isNewest ||
                  chosen != null
              ? null
              : answerFocus.requestFocus,
          warning:
              fileProblem(texts) ??
              (_hasLostTarget
                  ? texts.mailAnswerGone
                  : isElsewhere
                  ? texts.mailAnswerOther
                  : null),
          files: fileRows(texts),
          from: addresses.length < 2 || writesFrom == null
              ? null
              : texts.mailFromAddress(shownAddress(writesFrom)),
          onFrom: addresses.length < 2 || writesFrom == null || _isSending
              ? null
              : (place) => _chooseFrom(addresses, place),
          copies: to == null
              ? null
              : copiesSaid(texts, answer.copies) ?? texts.mailCopiesAdd,
          onCopies: to == null || _isSending
              ? null
              : () => unawaited(_askForCopies()),
          toAllLabel: others > 0 ? texts.mailToAll : null,
          isToAll: isToAll,
          onToAll: others > 0
              ? (isToAll) => setState(() => answer.isToAll = isToAll)
              : null,
          closeLabel: isNewest ? null : texts.mailAnswerNewest,
          onClose: isNewest
              ? null
              : () => setState(() {
                  answer
                    ..target = newest
                    ..from = null;
                }),
        ),
      ),
    );
  }
}
