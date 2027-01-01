// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/address_book.dart';
import '../address_book/book_texts.dart';
import '../address_book/person_entry.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';

/// Whether somebody can be joined with the person of [chat]: in a chat with one
/// person, and on a device that keeps what the user says about people.
bool canJoin(WidgetRef ref, Chat chat) =>
    chat.isDirect &&
    chat.contactId != null &&
    !chat.isWithBot &&
    chat.goesOnIn == null &&
    ref.read(accountProvider).keptChats == null;

Future<void> openSamePerson(BuildContext context, String chatId) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => SamePersonDialog(chatId: chatId),
    );

extension WayTexts on AppLocalizations {
  /// Through what a chat reaches the person.
  String way(Chat chat) => switch (chat.bridge?.name) {
    null => wayMatrix,
    final service => foreignName(service),
  };

  /// The same for several at once. Two of one service are told apart by a
  /// number.
  List<String> wayNames(List<Chat> chats) {
    final names = chats.map(way).toList();
    final said = <String, int>{};
    return [
      for (final name in names)
        if ((said[name] = (said[name] ?? 0) + 1) case final number)
          names.where((other) => other == name).length == 1
              ? name
              : '$name $number',
    ];
  }

  /// The same with what tells the person there from all others.
  String wayInFull(Chat chat) => [
    way(chat),
    if (chat.contact case final person?) personAddress(person),
  ].join(' · ');
}

/// In which ways the person of a chat is reached, and the place to say that
/// somebody else in the list is the same one.
class SamePersonDialog extends ConsumerStatefulWidget {
  const SamePersonDialog({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<SamePersonDialog> createState() => _SamePersonDialogState();
}

class _SamePersonDialogState extends ConsumerState<SamePersonDialog> {
  final _search = TextEditingController();

  /// Who is about to be joined. Nothing happens before the page is confirmed.
  Chat? _other;

  /// The user looks for the entry of the address book.
  bool _isChoosing = false;

  /// What they think is the person.
  BookEntry? _entry;
  bool _isBusy = false;
  AccountException? _problem;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final problem = await problemIn(action);
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    return problem == null;
  }

  Future<void> _join(Chat chat, List<String> others) async {
    final toasts = ref.read(chatToastProvider.notifier);
    Future<void> Function()? undo;
    final isDone = await _run(
      () async => undo = await ref.read(accountProvider).joins.join([
        chat.contactId!,
        ...others,
      ]),
    );
    if (!isDone || !mounted) return;
    toasts.show(ChatToast(ChatNote.joined, chat: chat, onAction: undo));
    ref.read(soughtChatProvider.notifier).seek(chat.id);
    Navigator.pop(context);
  }

  Future<void> _separate(Chat way) async {
    final toasts = ref.read(chatToastProvider.notifier);
    Future<void> Function()? undo;
    final isDone = await _run(
      () async =>
          undo = await ref.read(accountProvider).joins.separate(way.contactId!),
    );
    if (isDone) {
      toasts.show(ChatToast(ChatNote.separated, chat: way, onAction: undo));
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chats = ref.watch(chatsProvider);
    final chat = chats.where((chat) => chat.id == widget.chatId).firstOrNull;
    final other = _other;
    final entry = _entry;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: _isBusy || other == null && !_isChoosing && entry == null
            ? null
            : () => setState(() {
                if (_entry != null) {
                  _entry = null;
                } else if (_isChoosing) {
                  _isChoosing = false;
                } else {
                  _other = null;
                }
                _problem = null;
              }),
        pages: [
          if (chat == null || !canJoin(ref, chat))
            AppDialogPage(
              key: const ValueKey('none'),
              title: texts.samePerson,
              child: AppNotice(
                icon: AppIcon(AppIcons.info),
                text: texts.detailsOut,
              ),
            )
          else ...[
            _ways(texts, chat, chats),
            if (other != null) _question(texts, chat, other),
            if (_isChoosing)
              AppDialogPage(
                key: const ValueKey('entries'),
                title: texts.contacts,
                isList: true,
                child: EntrySearch(
                  onChosen: (entry) => setState(() => _entry = entry),
                ),
              ),
            if (entry != null)
              AppDialogPage(
                key: const ValueKey('entry'),
                title: texts.contactsAsk,
                actions: [
                  AppButton(
                    label: texts.contactsYes,
                    kind: AppButtonKind.primary,
                    onPressed: () {
                      ref
                          .read(addressBookProvider.notifier)
                          .choose(chat, entry);
                      setState(() {
                        _entry = null;
                        _isChoosing = false;
                      });
                    },
                  ),
                ],
                child: EntryQuestion(chat: chat, entry: entry),
              ),
          ],
        ],
      ),
    );
  }

  Widget? _trouble(AppLocalizations texts) => switch (_problem) {
    null => null,
    final problem => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: texts.problem(problem),
      ),
    ),
  };

  /// Whoever is alike comes first, then the newest activity. A name only sorts:
  /// anybody can take it.
  List<({Chat chat, bool isAlike})> _found(Chat chat, List<Chat> chats) {
    final people = ref.read(joinedPeopleProvider);
    final own = people.chatsWith(chat, chats).map((way) => way.contactId);
    final words = SearchText.fold(_search.text)
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final seen = {...own};
    final found = [
      for (final other in chats)
        if (canJoin(ref, other) &&
            words.every(SearchText.fold(other.allNames.join(' ')).contains) &&
            seen.add(other.contactId))
          (chat: other, isAlike: areNamedAlike(chat, other)),
    ];
    return [
      for (final one in found)
        if (one.isAlike) one,
      for (final one in found)
        if (!one.isAlike) one,
    ];
  }

  AppDialogPage _ways(AppLocalizations texts, Chat chat, List<Chat> chats) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final ways = ref.watch(joinedPeopleProvider).chatsWith(chat, chats);
    final found = _found(chat, chats);
    return AppDialogPage(
      key: const ValueKey('ways'),
      title: texts.samePerson,
      isList: true,
      head: Padding(
        padding: const EdgeInsets.fromLTRB(26, 0, 26, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?_trouble(texts),
            AppSearchField(
              controller: _search,
              label: texts.samePersonSearch,
              clearLabel: texts.searchClear,
              touch: isTouchPlatform,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        itemCount: found.isEmpty ? 2 : found.length + 1,
        itemBuilder: (context, i) {
          if (i == 0) {
            // Whoever looks for somebody wants to see them.
            if (_search.text.trim().isNotEmpty) return const SizedBox();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (ways.length == 1)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                    child: Text(
                      texts.samePersonText(texts.chatName(chat)),
                      style: quiet,
                    ),
                  )
                else
                  for (final way in ways)
                    AppPersonRow(
                      key: ValueKey('way ${way.id}'),
                      avatar: ChatAvatar(chat: way, size: 32),
                      title: texts.chatName(way),
                      text: [
                        texts.wayInFull(way),
                        ?texts.nameThere(way),
                      ].join('\n'),
                      isWhole: true,
                      end: AppButton(
                        label: texts.separatePerson,
                        onPressed: _isBusy
                            ? null
                            : () => unawaited(_separate(way)),
                      ),
                    ),
                PersonEntry(
                  chat: chat,
                  onAsk: (entry) => setState(() => _entry = entry),
                  onChoose: () => setState(() => _isChoosing = true),
                  onJoin: _isBusy
                      ? null
                      : (others) => unawaited(_join(chat, others)),
                ),
              ],
            );
          }
          if (found.isEmpty) {
            return Padding(
              padding: const EdgeInsets.all(8),
              child: Semantics(
                liveRegion: true,
                child: Text(texts.forwardNothing, style: quiet),
              ),
            );
          }
          final (chat: other, :isAlike) = found[i - 1];
          return AppPersonRow(
            key: ValueKey(other.id),
            avatar: ChatAvatar(chat: other, size: 32),
            title: texts.chatName(other),
            text: [
              texts.wayInFull(other),
              ?texts.nameThere(other),
              if (isAlike) texts.sameNameOnly,
            ].join('\n'),
            isWhole: true,
            onPressed: () => setState(() {
              _other = other;
              _problem = null;
            }),
          );
        },
      ),
    );
  }

  AppDialogPage _question(AppLocalizations texts, Chat chat, Chat other) {
    final theme = AppTheme.of(context);
    return AppDialogPage(
      key: const ValueKey('question'),
      title: texts.joinPersonTitle,
      actions: [
        AppButton(
          label: texts.joinPerson,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_join(chat, [other.contactId!])),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_trouble(texts),
          for (final one in [chat, other])
            AppPersonRow(
              avatar: ChatAvatar(chat: one, size: 40),
              title: texts.chatName(one),
              text: texts.wayInFull(one),
              isWhole: true,
            ),
          const SizedBox(height: 12),
          Text(
            texts.joinPersonText,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
