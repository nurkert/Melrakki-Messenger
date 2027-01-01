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
import '../people/same_person_dialog.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'address_book.dart';
import 'book_texts.dart';
import 'system_contacts.dart';

/// Who stands for several chats that are not one yet.
final bookProposalsProvider =
    Provider<List<({BookEntry entry, List<Chat> ways})>>(
      (ref) =>
          ref.watch(bookedPeopleProvider).proposalsIn(ref.watch(chatsProvider)),
    );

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
  bool _isBusy = false;
  AccountException? _problem;

  AddressBookKeeper get _keeper => ref.read(addressBookProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_keeper.look());
  }

  List<List<String>> _chosenOf(
    List<({BookEntry entry, List<Chat> ways})> all,
  ) => [
    for (final (entry: _, :ways) in all)
      if ([
            for (final way in ways)
              if (!_left.contains(way.contactId)) way.contactId!,
          ]
          case final chosen when chosen.length > 1)
        chosen,
  ];

  Future<void> _join(List<({BookEntry entry, List<Chat> ways})> all) async {
    if (_isBusy) return;
    final toasts = ref.read(chatToastProvider.notifier);
    final joins = ref.read(accountProvider).joins;
    final chosen = _chosenOf(all);
    final first = all
        .expand((one) => one.ways)
        .firstWhere((way) => way.contactId == chosen.first.first);
    setState(() => _isBusy = true);
    final undo = <Future<void> Function()>[];
    final problem = await problemIn(() async {
      for (final contacts in chosen) {
        undo.add(await joins.join(contacts));
      }
    });
    if (undo.isNotEmpty) {
      toasts.show(
        ChatToast(
          ChatNote.joined,
          chat: first,
          onAction: () async {
            for (final back in undo.reversed) {
              await back();
            }
          },
        ),
      );
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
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
      actions: [
        if (isOn && proposals.isNotEmpty)
          AppButton(
            label: texts.joinPerson,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: _chosenOf(proposals).isEmpty
                ? null
                : () => unawaited(_join(proposals)),
          ),
      ],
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
          if (state != null) ...[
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
          if (_problem case final problem?)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: texts.problem(problem),
              ),
            ),
          if (state case BookState(
            isOn: true,
            access: BookAccess(mayRead: true),
          ))
            ..._several(texts, proposals),
          if (isOn) ...[
            const SizedBox(height: 16),
            _words(texts.contactsPrivate, isQuiet: true),
          ],
        ],
      ),
    );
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
    List<({BookEntry entry, List<Chat> ways})> proposals,
  ) => [
    AppSectionLabel(texts.contactsSeveral, inset: 4),
    _words(
      proposals.isEmpty ? texts.contactsSeveralNone : texts.contactsSeveralText,
      isQuiet: true,
    ),
    for (final (:entry, :ways) in proposals) ...[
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
    ],
  ];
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
