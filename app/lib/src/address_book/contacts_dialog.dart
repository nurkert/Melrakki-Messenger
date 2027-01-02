// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../mail/mail_avatar.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_texts.dart';
import '../media/system_files.dart';
import '../people/person_mail.dart';
import '../people/same_person_dialog.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'address_book.dart';
import 'book_texts.dart';
import 'system_contacts.dart';

/// An entry that stands for several chats and conversations by mail that are not
/// one yet.
typedef BookProposal = ({
  BookEntry entry,
  List<Chat> ways,
  List<MailTalk> talks,
});

final bookProposalsProvider = Provider<List<BookProposal>>((ref) {
  final people = ref.watch(bookedPeopleProvider);
  final joined = ref.watch(joinedPeopleProvider);
  final chats = ref.watch(chatsProvider);
  final byMail = <(String, String), List<MailTalk>>{};
  // Mails that can be one with a chat of the same entry.
  final besides = <String, List<MailTalk>>{};
  for (final talk in ref.watch(mailTalksProvider)) {
    if (talk.entry case final entry?) {
      canJoinWithChat(talk) && joined.ofMail(talk) == null
          ? (besides[entry.id] ??= []).add(talk)
          : (byMail[(entry.id, talk.accountId)] ??= []).add(talk);
    }
  }
  final several = {
    for (final one in people.proposalsIn(chats)) one.entry.id: one,
  };
  final result = <BookProposal>[];
  for (final MapEntry(key: id, value: talks) in besides.entries) {
    final ways =
        several.remove(id)?.ways ??
        [
          for (final chat in chats)
            if (chat.isDirect &&
                chat.contactId != null &&
                chat.goesOnIn == null &&
                people.ownOf(chat)?.id == id &&
                talks.any((talk) => people.mayBeWith(chat, talk)))
              chat,
        ].take(1).toList();
    bool fits(MailTalk talk) =>
        ways.isNotEmpty && ways.every((way) => people.mayBeWith(way, talk));
    final fitting = talks.where(fits).toList();
    if (fitting.isNotEmpty || ways.length > 1) {
      result.add((entry: talks.first.entry!, ways: ways, talks: fitting));
    }
    for (final talk in talks) {
      if (!fits(talk)) (byMail[(id, talk.accountId)] ??= []).add(talk);
    }
  }
  return [
    for (final (:entry, :ways) in several.values)
      (entry: entry, ways: ways, talks: const []),
    ...result,
    for (final talks in byMail.values)
      if (talks.length > 1)
        (entry: talks.first.entry!, ways: const [], talks: talks),
  ];
});

Future<void> openContacts(BuildContext context) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => const ContactsDialog(),
);

/// The line in the settings. Nothing where the app cannot read contacts.
class ContactsRow extends ConsumerWidget {
  const ContactsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(addressBookProvider);
    if (state == null) return const SizedBox();
    return AppRow(
      icon: AppIcons.person,
      title: texts.contacts,
      text: texts.contactsHint,
      value: state.isOn ? texts.contactsOn : texts.noticesOff,
      onPressed: () => unawaited(openContacts(context)),
    );
  }
}

/// Whether the contacts of the device are used, what that means, and who of them
/// writes in several ways.
class ContactsDialog extends ConsumerStatefulWidget {
  const ContactsDialog({super.key});

  @override
  ConsumerState<ContactsDialog> createState() => _ContactsDialogState();
}

class _ContactsDialogState extends ConsumerState<ContactsDialog> {
  /// The contacts of chats that the user has taken out of a proposal.
  final _left = <String>{};

  /// Those of the same name whom the user has chosen.
  final _taken = <String>{};
  bool _isBusy = false;

  /// The file that was chosen has no contacts.
  bool _isNoFile = false;
  AccountException? _problem;
  MailFailure? _mailProblem;

  AddressBookKeeper get _keeper => ref.read(addressBookProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_keeper.look());
  }

  /// What is left of each proposal, without those of which only one is left.
  List<BookProposal> _chosenOf(List<BookProposal> all) => [
    for (final (:entry, :ways, :talks) in all)
      if ((
            entry: entry,
            ways: [
              for (final way in ways)
                if (!_left.contains(way.contactId)) way,
            ],
            talks: [
              for (final talk in talks)
                if (!_left.contains(talk.id)) talk,
            ],
          )
          case final one when one.ways.length + one.talks.length > 1)
        one,
  ];

  Future<void> _join(List<BookProposal> all) async {
    if (_isBusy) return;
    final toasts = ref.read(chatToastProvider.notifier);
    final mail = ref.read(mailToastProvider.notifier);
    final joins = ref.read(accountProvider).joins;
    final chosen = _chosenOf(all);
    setState(() => _isBusy = true);
    final undo = <Future<void> Function()>[];
    MailFailure? mailProblem;
    final problem = await problemIn(() async {
      try {
        for (final (entry: _, :ways, :talks) in chosen) {
          undo.add(
            ways.isEmpty
                ? await mail.joinAll(talks.first, talks)
                : await joins.join([
                    for (final way in ways) way.contactId!,
                    for (final talk in talks) ...contactsToJoin(talk),
                  ]),
          );
        }
      } on MailException catch (e) {
        mailProblem = e.failure;
      }
    });
    final first = chosen.expand((one) => one.ways).firstOrNull;
    Future<void> back() async {
      for (final one in undo.reversed) {
        await one();
      }
    }

    if (undo.isNotEmpty) {
      first != null
          ? toasts.show(ChatToast(ChatNote.joined, chat: first, onAction: back))
          : mail.joined(chosen.first.talks.first, back);
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
      _mailProblem = mailProblem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(addressBookProvider);
    final proposals = ref.watch(bookProposalsProvider);
    final isOn = state?.isOn ?? false;
    return AppDialog(
      title: texts.contacts,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Before anybody can press. Afterwards what was found is first.
          if (!isOn) ...[
            _words(texts.contactsWhy),
            const SizedBox(height: 10),
            _words(texts.contactsPrivate, isQuiet: true),
            const SizedBox(height: 14),
          ],
          if (state != null && SystemContacts.takesFile)
            ..._file(texts, state)
          else if (state != null) ...[
            AppSwitchRow(
              label: texts.contactsUse,
              value: isOn,
              onChanged: state.isReading && !isOn
                  ? null
                  : (next) =>
                        unawaited(next ? _keeper.turnOn() : _keeper.turnOff()),
            ),
            ?_access(texts, state),
          ],
          if (switch ((_problem, _mailProblem)) {
                (final problem?, _) => texts.problem(problem),
                (_, final problem?) => texts.mailFailure(problem),
                _ => null,
              }
              case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: problem,
              ),
            ),
          if (state case BookState(
            isOn: true,
            access: BookAccess(mayRead: true),
          )) ...[
            ..._several(texts, proposals),
            ..._alike(texts, [...ref.watch(alikeProvider).values]),
          ],
          if (isOn) ...[
            const SizedBox(height: 16),
            _words(texts.contactsPrivate, isQuiet: true),
          ],
        ],
      ),
    );
  }

  /// Where the system has no contacts for apps: a file with them, and the switch
  /// only to delete the copy.
  List<Widget> _file(AppLocalizations texts, BookState state) => [
    if (state.isOn)
      AppSwitchRow(
        label: texts.contactsUse,
        value: true,
        onChanged: (_) => unawaited(_keeper.turnOff()),
      ),
    ?_access(texts, state),
    if (_isNoFile)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Semantics(
          liveRegion: true,
          child: AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.contactsNoFile,
          ),
        ),
      ),
    Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: AppButton(
          label: state.isOn ? texts.contactsOtherFile : texts.contactsFile,
          kind: state.isOn ? AppButtonKind.secondary : AppButtonKind.primary,
          busy: state.isReading,
          onPressed: () => unawaited(_chooseFile()),
        ),
      ),
    ),
  ];

  /// So large is no file with contacts, even with their pictures.
  static const _mostBytes = 100 * 1000 * 1000;

  Future<void> _chooseFile() async {
    var isTaken = false;
    try {
      final picked = await ref.read(systemFilesProvider).pick(FileSource.files);
      if (picked.isNothing) return;
      final file = picked.files.firstOrNull;
      isTaken =
          file != null &&
          file.size <= _mostBytes &&
          await _keeper.takeFile(await file.readAll());
    } on Exception {
      isTaken = false; // it is gone, or nobody may read it
    }
    if (mounted) setState(() => _isNoFile = !isTaken);
  }

  Widget _words(String text, {bool isQuiet = false}) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: isQuiet
            ? theme.text(AppTextSizes.small, color: theme.colors.textMuted)
            : theme.text(AppTextSizes.body),
      ),
    );
  }

  /// What the system allows, and the way to change that.
  Widget? _access(AppLocalizations texts, BookState state) {
    Widget below(Widget child) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Semantics(liveRegion: true, child: child),
    );
    final settings = AppButton(
      label: texts.noticesOpenSettings,
      onPressed: () => unawaited(_keeper.openSettings()),
    );
    return switch (state) {
      BookState(access: BookAccess.denied) => below(
        AppNotice(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          title: texts.contactsDeniedTitle,
          text: texts.contactsDenied(Brand.shortName),
          actions: [settings],
        ),
      ),
      BookState(access: BookAccess.restricted) => below(
        AppNotice(icon: AppIcon(AppIcons.info), text: texts.contactsRestricted),
      ),
      BookState(isReading: true) => below(_words(texts.contactsReading)),
      BookState(isOn: true, access: BookAccess.limited) => below(
        AppNotice(
          icon: AppIcon(AppIcons.info),
          title: texts.contactsCount(state.book.entries.length),
          text: texts.contactsLimited,
          actions: [settings],
        ),
      ),
      BookState(isOn: true) => below(
        _words(texts.contactsCount(state.book.entries.length)),
      ),
      _ => null,
    };
  }

  List<Widget> _several(
    AppLocalizations texts,
    List<BookProposal> proposals,
  ) => [
    AppSectionLabel(texts.contactsSeveral, inset: 4),
    _words(
      proposals.isEmpty ? texts.contactsSeveralNone : texts.contactsSeveralText,
      isQuiet: true,
    ),
    for (final (:entry, :ways, :talks) in proposals) ...[
      const SizedBox(height: 8),
      AppPersonRow(
        avatar: EntryAvatar(entry),
        title: entry.name,
        text: texts.entryDetails(entry),
        isWhole: true,
      ),
      for (final way in ways)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 20),
          child: WayToChoose(
            key: ValueKey(way.id),
            chat: way,
            isChosen: !_left.contains(way.contactId),
            onPressed: _isBusy
                ? null
                : () => setState(() {
                    if (!_left.remove(way.contactId)) {
                      _left.add(way.contactId!);
                    }
                  }),
          ),
        ),
      for (final talk in talks)
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 20),
          child: MailToChoose(
            key: ValueKey(talk.id),
            talk: talk,
            isChosen: !_left.contains(talk.id),
            onPressed: _isBusy
                ? null
                : () => setState(() {
                    if (!_left.remove(talk.id)) _left.add(talk.id);
                  }),
          ),
        ),
    ],
    if (proposals.isNotEmpty)
      _end(
        AppButton(
          label: texts.joinPerson,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: _chosenOf(proposals).isEmpty
              ? null
              : () => unawaited(_join(proposals)),
        ),
      ),
  ];

  static Widget _end(Widget button) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Align(alignment: AlignmentDirectional.centerEnd, child: button),
  );

  /// Nobody is chosen before the user has looked: the name proves nothing.
  List<Widget> _alike(
    AppLocalizations texts,
    List<({BookEntry entry, Chat chat})> alike,
  ) {
    if (alike.isEmpty) return const [];
    final chosen = [
      for (final one in alike)
        if (_taken.contains(one.chat.contactId)) one,
    ];
    final isAll = chosen.length == alike.length;
    return [
      AppSectionLabel(texts.contactsAlike, inset: 4),
      _words(texts.contactsAlikeText, isQuiet: true),
      const SizedBox(height: 8),
      for (final (:entry, :chat) in alike)
        AppPersonRow(
          key: ValueKey('alike ${chat.id}'),
          avatar: ChatAvatar(chat: chat, size: 32),
          title: entry.name,
          text: texts.wayInFull(chat),
          isWhole: true,
          isChosen: _taken.contains(chat.contactId),
          onPressed: () => setState(() {
            if (!_taken.remove(chat.contactId)) _taken.add(chat.contactId!);
          }),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 8,
          children: [
            AppButton(
              label: isAll ? texts.contactsNone : texts.contactsAll,
              onPressed: () => setState(() {
                _taken.clear();
                if (!isAll) {
                  _taken.addAll([for (final one in alike) one.chat.contactId!]);
                }
              }),
            ),
            AppButton(
              label: texts.contactsAssign,
              kind: AppButtonKind.primary,
              onPressed: chosen.isEmpty
                  ? null
                  : () {
                      _keeper.chooseAll(chosen);
                      setState(_taken.clear);
                    },
            ),
          ],
        ),
      ),
    ];
  }
}

/// The same as [WayToChoose] for a conversation by mail.
class MailToChoose extends StatelessWidget {
  const MailToChoose({
    super.key,
    required this.talk,
    required this.isChosen,
    required this.onPressed,
  });

  final MailTalk talk;
  final bool isChosen;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AppPersonRow(
    avatar: MailAvatar(talk, size: 32),
    title: AppLocalizations.of(context).mailClaimedName(talk),
    text: readableAddress(talk.address),
    isWhole: true,
    isChosen: isChosen,
    onPressed: onPressed,
  );
}

/// A chat that can be put together with others, with what tells its person from
/// everybody else.
class WayToChoose extends StatelessWidget {
  const WayToChoose({
    super.key,
    required this.chat,
    required this.isChosen,
    required this.onPressed,
  });

  final Chat chat;
  final bool isChosen;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final said = chat.shownPeople.firstOrNull ?? chat.serviceName;
    return AppPersonRow(
      avatar: ChatAvatar(chat: chat, size: 32),
      title: said.isEmpty ? texts.chatName(chat) : said,
      text: [
        texts.wayInFull(chat),
        if (chat.number case final number?) texts.bookNumber(number),
      ].join('\n'),
      isWhole: true,
      isChosen: isChosen,
      onPressed: onPressed,
    );
  }
}
