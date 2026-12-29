// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../start/launcher_icon.dart';

/// The line in the settings, where the system lets the app change its icon.
class LauncherIconRow extends ConsumerWidget {
  const LauncherIconRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!LauncherIcon.canChange) return const SizedBox();
    final texts = AppLocalizations.of(context);
    return ValueListenableBuilder(
      valueListenable: ref.read(launcherIconProvider),
      builder: (context, name, _) => AppRow(
        icon: AppIcons.picture,
        title: texts.appIconTitle,
        value: texts.appIconName(name),
        onPressed: () => unawaited(
          showAppDialog<void>(
            context,
            closeLabel: texts.close,
            builder: (_) => const LauncherIconDialog(),
          ),
        ),
      ),
    );
  }
}

class LauncherIconDialog extends ConsumerStatefulWidget {
  const LauncherIconDialog({super.key});

  @override
  ConsumerState<LauncherIconDialog> createState() => _LauncherIconDialogState();
}

class _LauncherIconDialogState extends ConsumerState<LauncherIconDialog> {
  bool _isBusy = false;
  bool _hasFailed = false;

  Future<void> _choose(String name) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _hasFailed = false;
    });
    final isDone = await ref.read(launcherIconProvider).choose(name);
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _hasFailed = !isDone;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    return AppDialog(
      title: texts.appIconTitle,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Text(
              switch (defaultTargetPlatform) {
                TargetPlatform.iOS => texts.appIconTextIphone,
                TargetPlatform.android => texts.appIconTextAndroid,
                TargetPlatform.macOS => texts.appIconTextMac,
                _ => texts.appIconTextWindows,
              },
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          if (_hasFailed) ...[
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.appIconFailed,
            ),
            const SizedBox(height: 14),
          ],
          ValueListenableBuilder(
            valueListenable: ref.read(launcherIconProvider),
            builder: (context, chosen, _) => AppPictureChoices<String>(
              label: texts.appIconTitle,
              value: chosen,
              choices: [
                for (final name in LauncherIcon.names)
                  (
                    value: name,
                    title: texts.appIconName(name),
                    picture: AssetImage(LauncherIcon.pictureOf(name)),
                  ),
              ],
              onChanged: (name) => unawaited(_choose(name)),
            ),
          ),
        ],
      ),
    );
  }
}
