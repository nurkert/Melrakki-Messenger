// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/book_texts.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'same_person_dialog.dart';

/// Whether the user can give [chat] a name of their own: on a device that keeps
/// what they say about people.
bool canRename(WidgetRef ref, Chat chat) =>
    !chat.isWithBot &&
    chat.goesOnIn == null &&
    ref.read(accountProvider).keptChats == null;

Future<void> openChatRename(BuildContext context, String chatId) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => ChatRenameDialog(chatId: chatId),
    );

/// What the user calls a person or a group, for themself alone. What the
/// services and the contacts call a person stands below, to be taken with one
/// press, so that no name hides who that really is.
class ChatRenameDialog extends ConsumerStatefulWidget {
  const ChatRenameDialog({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ChatRenameDialog> createState() => _ChatRenameDialogState();
}

class _ChatRenameDialogState extends ConsumerState<ChatRenameDialog> {
  late final _name = TextEditingController(text: _chat?.givenName ?? '');
  bool _isBusy = false;
  AccountException? _problem;

  Chat? get _chat => ref
      .read(chatsProvider)
      .where((chat) => chat.id == widget.chatId)
      .firstOrNull;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save(Chat chat, String typed) async {
    if (_isBusy) return;
    final name = cleanName(typed);
    final given = name.isEmpty ? null : name;
    if (given == chat.givenName) return Navigator.pop(context);
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final toasts = ref.read(chatToastProvider.notifier);
    Future<void> Function()? undo;
    final problem = await problemIn(
      () async => undo = await ref
          .read(accountProvider)
          .joins
          .rename(ref.read(joinedPeopleProvider).namedBy(chat), given),
    );
    if (problem == null) {
      toasts.show(
        ChatToast(
          given == null ? ChatNote.unnamed : ChatNote.named,
          chat: chat.called(given),
          onAction: undo,
        ),
      );
    }
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chats = ref.watch(chatsProvider);
    final chat = chats.where((chat) => chat.id == widget.chatId).firstOrNull;
    if (chat == null) {
      return AppDialog(
        title: texts.mailRename,
        closeLabel: texts.close,
        child: AppNotice(icon: AppIcon(AppIcons.info), text: texts.detailsOut),
      );
    }
    final ways = ref.watch(joinedPeopleProvider).chatsWith(chat, chats);
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog(
        title: texts.mailRename,
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.save,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_save(chat, _name.text)),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: texts.problem(problem),
                ),
              ),
            AppTextField(
              label: texts.groupName,
              controller: _name,
              placeholder: texts.chatName(chat.called(null)),
              hint: chat.looksDirect ? texts.renameHint : texts.renameGroupHint,
              autofocus: true,
              capitalization: TextCapitalization.words,
              action: TextInputAction.done,
              onSubmitted: (_) => unawaited(_save(chat, _name.text)),
            ),
            if (chat.looksDirect) ..._names(texts, chat, ways),
          ],
        ),
      ),
    );
  }

  /// Each with where it comes from. Who has no name there is not among them.
  List<Widget> _names(AppLocalizations texts, Chat chat, List<Chat> ways) {
    final entry = chat.entry;
    final rows = [
      if (entry != null)
        AppPersonRow(
          key: const ValueKey('entry'),
          avatar: EntryAvatar(entry),
          title: entry.name,
          text: texts.contacts,
          onPressed: _isBusy ? null : () => unawaited(_save(chat, entry.name)),
        ),
      for (final way in ways)
        if (way.saidName case final name? when !isStatedNumber(name))
          AppPersonRow(
            key: ValueKey(way.id),
            avatar: ChatAvatar(chat: way, size: 32),
            title: name,
            text: texts.way(way),
            onPressed: _isBusy ? null : () => unawaited(_save(chat, name)),
          ),
    ];
    return rows.isEmpty
        ? const []
        : [AppSectionLabel(texts.renameTake), ...rows];
  }
}
