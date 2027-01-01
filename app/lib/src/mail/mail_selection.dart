// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'mail_join_dialog.dart' show canJoinMail;
import 'mail_providers.dart';
import 'mail_unsubscribe.dart';

/// The conversations by mail that are checked in the list, by their IDs in the
/// order in which they were. Null while nobody selects.
final mailSelectionProvider = NotifierProvider<MailSelection, List<String>?>(
  MailSelection.new,
);

final class MailSelection extends Notifier<List<String>?> {
  @override
  List<String>? build() {
    ref.watch(mailDeskProvider);
    return null;
  }

  void start(String id) => state = [id];

  void toggle(String id) {
    final now = state ?? const [];
    state = now.contains(id)
        ? [
            for (final one in now)
              if (one != id) one,
          ]
        : [...now, id];
  }

  void end() => state = null;
}

/// Those that are still in the list.
final selectedMailProvider = Provider<List<MailTalk>>((ref) {
  final ids = ref.watch(mailSelectionProvider);
  if (ids == null || ids.isEmpty) return const [];
  final byId = {for (final talk in ref.watch(mailTalksProvider)) talk.id: talk};
  return [for (final id in ids) ?byId[id]];
});

/// What can be done with all conversations that are checked.
class MailSelectionBar extends ConsumerWidget {
  const MailSelectionBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final talks = ref.watch(selectedMailProvider);
    final selection = ref.read(mailSelectionProvider.notifier);
    final toasts = ref.read(mailToastProvider.notifier);
    VoidCallback? does(
      Future<void> Function() work, {
      bool isPossible = true,
    }) => talks.isEmpty || !isPossible
        ? null
        : () {
            // It begins before this bar goes.
            unawaited(work());
            selection.end();
          };
    final isAnyNew = talks.any((talk) => talk.unread > 0);
    final canBeOne =
        talks.length > 1 &&
        talks.every(canJoinMail) &&
        // Two accounts never share a conversation.
        {for (final talk in talks) talk.accountId}.length == 1;
    final unsubscribe = talks.length == 1
        ? unsubscribeEntry(texts, ref, talks.single, talks.single.subscription)
        : null;
    return AppSelectionBar(
      count: texts.mailSelected(talks.length),
      closeLabel: texts.mailSelectEnd,
      onClose: selection.end,
      actions: [
        if (unsubscribe != null)
          (
            icon: unsubscribe.icon,
            label: unsubscribe.label,
            onPressed: does(() async => unsubscribe.onPressed()),
          )
        else
          (
            icon: AppIcons.link,
            label: texts.joinPerson,
            onPressed: does(
              () => toasts.join(talks.first, [...talks.skip(1)]),
              isPossible: canBeOne,
            ),
          ),
        (
          icon: isAnyNew || talks.isEmpty ? AppIcons.check : AppIcons.unread,
          label: isAnyNew || talks.isEmpty
              ? texts.menuMarkRead
              : texts.menuMarkUnread,
          onPressed: does(() => toasts.markAll(talks, isRead: isAnyNew)),
        ),
        (
          icon: AppIcons.archive,
          label: texts.mailArchive,
          onPressed: does(() => toasts.putAllAway(talks, MailShelf.archive)),
        ),
        (
          icon: AppIcons.trash,
          label: texts.mailTrash,
          onPressed: does(() => toasts.putAllAway(talks, MailShelf.trash)),
        ),
      ],
    );
  }
}
