// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// What happens to a chat of the list that is swiped all the way to its end.
enum FullSwipe { leave, mute, nothing }

final fullSwipeProvider = NotifierProvider<FullSwipeSetting, FullSwipe>(
  FullSwipeSetting.new,
);

final class FullSwipeSetting extends Notifier<FullSwipe> {
  static const _name = 'full_swipe';

  @override
  FullSwipe build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return FullSwipe.values.asNameMap()[ref.watch(localStoreProvider)[_name]] ??
        FullSwipe.leave;
  }

  void set(FullSwipe next) {
    state = next;
    ref.read(localStoreProvider)[_name] = next.name;
  }
}

extension on AppLocalizations {
  String fullSwipe(FullSwipe swipe) => switch (swipe) {
    FullSwipe.leave => fullSwipeLeave,
    FullSwipe.mute => fullSwipeMute,
    FullSwipe.nothing => fullSwipeNothing,
  };
}

/// The line in the settings. A Mac has no screen that a finger could swipe on.
class FullSwipeRow extends ConsumerWidget {
  const FullSwipeRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (defaultTargetPlatform == TargetPlatform.macOS) return const SizedBox();
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.back,
      title: texts.fullSwipeTitle,
      value: texts.fullSwipe(ref.watch(fullSwipeProvider)),
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const FullSwipeDialog(),
        ),
      ),
    );
  }
}

class FullSwipeDialog extends ConsumerWidget {
  const FullSwipeDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return AppDialog(
      title: texts.fullSwipeTitle,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              texts.fullSwipeText,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          AppChoices<FullSwipe>(
            label: texts.fullSwipeTitle,
            value: ref.watch(fullSwipeProvider),
            choices: [
              for (final swipe in FullSwipe.values)
                (
                  value: swipe,
                  title: texts.fullSwipe(swipe),
                  text: switch (swipe) {
                    FullSwipe.leave => texts.fullSwipeLeaveText,
                    FullSwipe.mute => null,
                    FullSwipe.nothing => texts.fullSwipeNothingText,
                  },
                ),
            ],
            onChanged: ref.read(fullSwipeProvider.notifier).set,
          ),
        ],
      ),
    );
  }
}
