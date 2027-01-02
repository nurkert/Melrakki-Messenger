// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../mail/mail_avatar.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_texts.dart';
import '../people/same_person_dialog.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'address_book.dart';
import 'book_texts.dart';
import 'contacts_dialog.dart';
import 'system_contacts.dart';

/// What the address book of this device says about the person of a chat, among
/// the ways in which they are reached. Nothing where there is none.
class PersonEntry extends ConsumerStatefulWidget {
  const PersonEntry({
    super.key,
    required this.chat,
    required this.onChoose,
    required this.onJoin,
  });

  final Chat chat;

  /// The user looks for the entry.
  final VoidCallback onChoose;

  /// Puts the chat together with others of the same entry, given by
  /// [Chat.contactId]. Null while something else is done.
  final ValueChanged<List<String>>? onJoin;

  @override
  ConsumerState<PersonEntry> createState() => _PersonEntryState();
}

class _PersonEntryState extends ConsumerState<PersonEntry> {
  final _left = <String>{};

  AddressBookKeeper get _keeper => ref.read(addressBookProvider.notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_keeper.look());
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(addressBookProvider);
    final rows = state == null
        ? const <Widget>[]
        : _rows(AppLocalizations.of(context), state);
    return rows.isEmpty
        ? const SizedBox()
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [...rows, const SizedBox(height: 8)],
          );
  }

  List<Widget> _rows(AppLocalizations texts, BookState state) {
    if (!state.isOn) {
      return [
        // Whoever has said no is not asked again here.
        if (state.access == BookAccess.unknown ||
            (state.access?.mayRead ?? false))
          AppRow(
            icon: AppIcons.person,
            title: texts.contactsUse,
            text: texts.contactsHint,
            onPressed: () => unawaited(openContacts(context)),
          ),
      ];
    }
    if (state.book.isEmpty) return const [];
    final chat = widget.chat;
    final people = ref.watch(bookedPeopleProvider);
    final choose = AppRow(
      icon: AppIcons.search,
      title: texts.contactsChoose,
      onPressed: widget.onChoose,
    );
    final entry = chat.entry;
    if (entry == null) {
      return [AppSectionLabel(texts.contacts), EntryOffer(chat: chat), choose];
    }
    final own = people.ownOf(chat);
    return [
      AppSectionLabel(texts.contacts),
      AppPersonRow(
        avatar: EntryAvatar(entry),
        title: entry.name,
        text: own == null
            ? texts.contactsByOther
            : state.chosen[chat.contactId] == entry.id
            ? texts.contactsChosen
            : texts.contactsByNumber(texts.bookNumber(chat.number!)),
        isWhole: true,
        actions: [
          AppButton(
            label: texts.contactsNot,
            onPressed: () => _keeper.choose(chat, null),
          ),
        ],
      ),
      ..._others(texts, people, entry),
      for (final talk in ref.watch(mailTalksProvider))
        if (talk.entry?.id == entry.id &&
            !_mailsOf(entry).contains(talk) &&
            ref.watch(joinedPeopleProvider).ofMail(talk) == null)
          AppPersonRow(
            key: ValueKey(talk.id),
            avatar: MailAvatar(talk, size: 32),
            title: texts.contactsMail,
            text: readableAddress(talk.address),
            isWhole: true,
          ),
    ];
  }

  /// Mails that can be one with this chat.
  List<MailTalk> _mailsOf(BookEntry entry) => [
    for (final one in ref.watch(bookProposalsProvider))
      if (one.entry.id == entry.id && one.ways.isNotEmpty) ...one.talks,
  ];

  /// What belongs to the same entry and is not joined with this chat yet.
  List<Widget> _others(
    AppLocalizations texts,
    BookedPeople people,
    BookEntry entry,
  ) {
    final chats = ref.watch(chatsProvider);
    final here = {
      for (final way in people.joined.chatsWith(widget.chat, chats))
        way.contactId,
    };
    final others = [
      for (final one in people.proposalsIn(chats))
        if (one.entry.id == entry.id)
          for (final way in one.ways)
            if (!here.contains(way.contactId)) way,
    ];
    final mails = _mailsOf(entry);
    if (others.isEmpty && mails.isEmpty) return const [];
    final chosen = [
      for (final way in others)
        if (!_left.contains(way.contactId)) way.contactId!,
      for (final talk in mails)
        if (!_left.contains(talk.id)) ...contactsOfMail(talk),
    ];
    return [
      for (final way in others)
        WayToChoose(
          key: ValueKey('entry ${way.id}'),
          chat: way,
          isChosen: !_left.contains(way.contactId),
          onPressed: () => setState(() {
            if (!_left.remove(way.contactId)) _left.add(way.contactId!);
          }),
        ),
      for (final talk in mails)
        MailToChoose(
          key: ValueKey('entry ${talk.id}'),
          talk: talk,
          isChosen: !_left.contains(talk.id),
          onPressed: () => setState(() {
            if (!_left.remove(talk.id)) _left.add(talk.id);
          }),
        ),
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
          child: AppButton(
            label: texts.joinPerson,
            kind: AppButtonKind.primary,
            onPressed: chosen.isEmpty || widget.onJoin == null
                ? null
                : () => widget.onJoin!(chosen),
          ),
        ),
      ),
    ];
  }
}

/// Looks for an entry by its name, for a page of a dialog.
class EntrySearch extends ConsumerStatefulWidget {
  const EntrySearch({super.key, required this.chat, required this.onChosen});

  /// Whoever is called alike comes first, and the rest by name.
  final Chat chat;

  final ValueChanged<BookEntry> onChosen;

  @override
  ConsumerState<EntrySearch> createState() => _EntrySearchState();
}

class _EntrySearchState extends ConsumerState<EntrySearch> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final words = SearchText.fold(_search.text)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final ways = ref
        .watch(joinedPeopleProvider)
        .chatsWith(widget.chat, ref.watch(chatsProvider));
    final entries =
        ref.watch(addressBookProvider)?.book.entries ?? const <BookEntry>[];
    final found = [
      for (final entry in entries)
        if (words.every(SearchText.fold(entry.name).contains))
          (
            score: switch (entryLikeness(ways, entry)) {
              final likeness? when likeness.isLikely => likeness.score,
              _ => 0,
            },
            name: SearchText.fold(entry.name),
            entry: entry,
          ),
    ];
    found.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.name.compareTo(b.name);
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(26, 0, 26, 4),
          child: AppSearchField(
            controller: _search,
            label: texts.contactsSearch,
            clearLabel: texts.searchClear,
            touch: isTouchPlatform,
            onChanged: (_) => setState(() {}),
          ),
        ),
        if (found.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(26, 14, 26, 26),
            child: Semantics(
              liveRegion: true,
              child: Text(
                texts.contactsNobody,
                style: theme.text(
                  AppTextSizes.small,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          )
        else
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
              itemCount: found.length,
              itemBuilder: (context, i) {
                final entry = found[i].entry;
                return AppPersonRow(
                  key: ValueKey(entry.id),
                  avatar: EntryAvatar(entry),
                  title: entry.name,
                  text: texts.entryDetails(entry),
                  isWhole: true,
                  onPressed: () => widget.onChosen(entry),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// Whether an entry is the person of a chat: what is known of both, before the
/// user says yes.
class EntryQuestion extends StatelessWidget {
  const EntryQuestion({super.key, required this.chat, required this.entry});

  final Chat chat;
  final BookEntry entry;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppPersonRow(
          avatar: ChatAvatar(chat: chat, size: 40),
          title: texts.chatName(chat),
          text: [
            texts.wayInFull(chat),
            if (chat.number case final number?) texts.bookNumber(number),
          ].join('\n'),
          isWhole: true,
        ),
        AppPersonRow(
          avatar: EntryAvatar(entry, size: 40),
          title: entry.name,
          text: [texts.contacts, texts.entryDetails(entry)].join('\n').trim(),
          isWhole: true,
        ),
        const SizedBox(height: 12),
        Text(
          texts.contactsAskText,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      ],
    );
  }
}

/// Asks whether somebody is the one entry that is called the same, until the
/// user has said yes or no. Nothing for everybody else.
class EntryOffer extends ConsumerWidget {
  const EntryOffer({super.key, required this.chat});

  final Chat chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final entry = ref.watch(alikeProvider.select((all) => all[chat.id]?.entry));
    if (entry == null) return const SizedBox();
    final keeper = ref.read(addressBookProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AppNotice(
        icon: AppIcon(AppIcons.person),
        title: texts.contactsOffer(foreignName(entry.name)),
        text: texts.contactsSameName,
        actions: [
          AppButton(
            label: texts.contactsYes,
            onPressed: () => keeper.choose(chat, entry),
          ),
          AppButton(
            label: texts.contactsNot,
            onPressed: () => keeper.choose(chat, null),
          ),
        ],
      ),
    );
  }
}
