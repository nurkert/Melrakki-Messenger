// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/new_chat_controller.dart';
import '../chats/session_providers.dart';
import '../services/service_start.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'avatar_viewer.dart';

/// Somebody by their Matrix ID, and what the user can do with them.
class ContactDialog extends ConsumerWidget {
  const ContactDialog({super.key, required this.person});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final known = ref.watch(contactsProvider)[person.id] ?? person;
    return AppDialog(
      title: texts.personHeading(known),
      closeLabel: texts.close,
      child: ContactView(person: known, onOpened: () => Navigator.pop(context)),
    );
  }
}

/// The ID of somebody, a way to write to them, and to ignore them.
class ContactView extends ConsumerStatefulWidget {
  const ContactView({
    super.key,
    required this.person,
    required this.onOpened,
    this.chatId,
    this.canWrite = true,
    this.children = const [],
    this.onIgnore,
  });

  final Person person;

  /// Where they are shown, for their picture. Null outside of all chats.
  final String? chatId;

  /// The chat with them is open now.
  final VoidCallback onOpened;

  /// Not where that chat is open already.
  final bool canWrite;

  /// Between writing and ignoring.
  final List<Widget> children;

  /// Asks something first, instead of ignoring at once.
  final VoidCallback? onIgnore;

  @override
  ConsumerState<ContactView> createState() => _ContactViewState();
}

class _ContactViewState extends ConsumerState<ContactView> {
  AccountException? _problem;
  bool _isBusy = false;

  Future<void> _change(Future<void> Function() action) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final problem = await problemIn(action);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final id = widget.person.id;
    final account = ref.read(accountProvider);
    final isMe = id == account.identity?.userId;
    final isIgnored = ref.watch(ignoredProvider).contains(id);
    final hasChat = ref.watch(contactsProvider).containsKey(id);
    final start = ref.watch(newChatProvider);
    final place = placeOf(ref.watch(startPlacesProvider), id);
    final wish = place?.starts.wishOf(id);
    final service = widget.person.mark?.service;
    // Nobody reads such an ID, so it does not come first.
    final isHard = widget.person.mark != null;
    final face = PersonAvatar(widget.person, chatId: widget.chatId, size: 120);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: switch (widget.person.pictureId) {
            null => face,
            final id => AvatarButton(
              label: texts.pictureShow,
              pictureId: id,
              chatId: widget.chatId,
              title: texts.personHeading(widget.person),
              child: face,
            ),
          },
        ),
        const SizedBox(height: 16),
        if (service != null && isStatedNumber(widget.person.shownName)) ...[
          AppNotice(
            icon: AppIcon(AppIcons.info),
            text: texts.personStatedNumber(foreignName(service)),
          ),
          const SizedBox(height: 12),
        ],
        if (!isHard) ...[
          AppFact(label: texts.accountId, value: foreignId(id)),
          const SizedBox(height: 12),
        ],
        if (isMe)
          AppRow(icon: AppIcons.person, title: texts.contactIsMe)
        else ...[
          if (widget.canWrite && (hasChat || place == null || wish != null))
            AppRow(
              icon: AppIcons.edit,
              title: hasChat ? texts.contactOpenChat : texts.contactStartChat,
              text: hasChat ? null : texts.contactStartText,
              value: start.isBusy ? texts.finderOpening : null,
              onPressed: () async {
                if (!hasChat && place != null) {
                  // The service starts it, not an invitation from here.
                  final isOpen = await showAppDialog<bool>(
                    context,
                    closeLabel: texts.close,
                    builder: (_) =>
                        ServiceStartDialog(task: WishTask(place, wish!)),
                  );
                  if ((isOpen ?? false) && mounted) widget.onOpened();
                  return;
                }
                final isOpen = await ref
                    .read(newChatProvider.notifier)
                    .startChat(id);
                if (isOpen && mounted) widget.onOpened();
              },
            ),
          ...widget.children,
          AppRow(
            icon: isIgnored ? AppIcons.eye : AppIcons.eyeOff,
            title: isIgnored ? texts.ignoreEnd : texts.ignore,
            text: isIgnored
                ? texts.ignoreEndText
                : service == null
                ? texts.ignoreText
                : texts.ignoreTextService(foreignName(service)),
            leads: !isIgnored && widget.onIgnore != null,
            onPressed: isIgnored || widget.onIgnore == null
                ? () => unawaited(
                    _change(
                      () => isIgnored
                          ? account.stopIgnoring(id)
                          : account.ignore(id),
                    ),
                  )
                : widget.onIgnore,
          ),
        ],
        if (isHard) ...[
          AppSectionLabel(texts.technical),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: AppFact(label: texts.accountId, value: foreignId(id)),
          ),
        ],
        if (_problem ?? start.problem case final problem?) ...[
          const SizedBox(height: 10),
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: texts.problem(problem),
          ),
        ],
      ],
    );
  }
}

/// Everybody who is ignored, and the way to end it.
class IgnoredDialog extends ConsumerStatefulWidget {
  const IgnoredDialog({super.key});

  @override
  ConsumerState<IgnoredDialog> createState() => _IgnoredDialogState();
}

class _IgnoredDialogState extends ConsumerState<IgnoredDialog> {
  AccountException? _problem;

  Future<void> _stop(String id) async {
    final account = ref.read(accountProvider);
    final problem = await problemIn(() => account.stopIgnoring(id));
    if (mounted) setState(() => _problem = problem);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final contacts = ref.watch(contactsProvider);
    final ids = [...ref.watch(ignoredProvider)]..sort();
    return AppDialog(
      title: texts.actionOpenIgnored,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Text(
              ids.isEmpty ? texts.ignoredNone : texts.ignoreText,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          for (final id in ids)
            AppPersonRow(
              key: ValueKey(id),
              avatar: PersonAvatar(
                contacts[id] ?? Person(id, nameFrom(null, id)),
                chatId: null,
                size: 32,
              ),
              title: contacts[id] == null
                  ? texts.personName(Person(id, ''))
                  : texts.personHeading(contacts[id]!),
              text: contacts[id] == null
                  ? null
                  : texts.personAddress(contacts[id]!),
              actions: [
                AppTextLink(
                  label: texts.ignoreEnd,
                  onPressed: () => unawaited(_stop(id)),
                ),
              ],
            ),
          if (_problem case final problem?)
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.problem(problem),
            ),
        ],
      ),
    );
  }
}
