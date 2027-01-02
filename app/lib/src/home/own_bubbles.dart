// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// The ground of the user's own messages, chosen on this device.
final ownBubblesProvider = NotifierProvider<OwnBubblesSetting, AppOwnBubbles>(
  OwnBubblesSetting.new,
);

final class OwnBubblesSetting extends Notifier<AppOwnBubbles> {
  static const _name = 'own_bubbles';

  @override
  AppOwnBubbles build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return AppOwnBubbles.values.asNameMap()[ref.watch(
          localStoreProvider,
        )[_name]] ??
        AppOwnBubbles.lights;
  }

  void set(AppOwnBubbles next) {
    state = next;
    ref.read(localStoreProvider)[_name] = next.name;
  }
}

extension on AppLocalizations {
  String ownBubbles(AppOwnBubbles ground) => switch (ground) {
    AppOwnBubbles.lights => ownBubblesLights,
    AppOwnBubbles.green => ownBubblesGreen,
    AppOwnBubbles.indigo => ownBubblesIndigo,
    AppOwnBubbles.plain => ownBubblesPlain,
  };
}

/// The line in the settings.
class OwnBubblesRow extends ConsumerWidget {
  const OwnBubblesRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.chat,
      title: texts.ownBubblesTitle,
      value: texts.ownBubbles(ref.watch(ownBubblesProvider)),
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const OwnBubblesDialog(),
        ),
      ),
    );
  }
}

class OwnBubblesDialog extends ConsumerWidget {
  const OwnBubblesDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.ownBubblesTitle,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
            child: _Sample(texts.ownBubblesSample),
          ),
          AppChoices<AppOwnBubbles>(
            label: texts.ownBubblesTitle,
            value: ref.watch(ownBubblesProvider),
            choices: [
              for (final ground in AppOwnBubbles.values)
                (
                  value: ground,
                  title: texts.ownBubbles(ground),
                  text: switch (ground) {
                    AppOwnBubbles.lights => texts.ownBubblesLightsText,
                    AppOwnBubbles.plain => texts.ownBubblesPlainText,
                    _ => null,
                  },
                ),
            ],
            onChanged: ref.read(ownBubblesProvider.notifier).set,
          ),
        ],
      ),
    );
  }
}

/// One message as it will look. The choices say the same in words.
class _Sample extends StatelessWidget {
  const _Sample(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return ExcludeSemantics(
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: AppOwnGround(
          corners: AlwaysStoppedAnimation(theme.radius(AppRadii.xl)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Text(
              text,
              style: theme.text(AppTextSizes.body, color: theme.ownText),
            ),
          ),
        ),
      ),
    );
  }
}
