// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import 'session_providers.dart';

/// Whether chats from other services look like chats with the people there. What
/// the user of this account has chosen on this device, for all bridges.
final hidesBotsProvider = NotifierProvider<HidesBots, bool>(HidesBots.new);

final class HidesBots extends Notifier<bool> {
  static const _name = 'bridge_bots';
  static const _shown = 'shown';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] != _shown;
  }

  void set({required bool hides}) {
    state = hides;
    // Only what differs from the start is kept.
    ref.read(localStoreProvider)[_name] = hides ? null : _shown;
  }
}

/// The line in the settings, for whoever has such a chat.
class BridgeBotsRow extends ConsumerWidget {
  const BridgeBotsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasBridge =
        ref.watch(
          chatsProvider.select((all) => all.any((c) => c.bridge != null)),
        ) ||
        ref.watch(chatsWithBotsProvider.select((all) => all.isNotEmpty));
    // Whoever has switched it off must find the way back.
    if (!hasBridge && ref.watch(hidesBotsProvider)) return const SizedBox();
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.group,
      title: texts.bridgeChatsTitle,
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const BridgeBotsDialog(),
        ),
      ),
    );
  }
}

class BridgeBotsDialog extends ConsumerWidget {
  const BridgeBotsDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.bridgeChatsTitle,
      closeLabel: texts.close,
      child: AppSwitchRow(
        label: texts.bridgeChatsNative,
        hint: texts.bridgeChatsNativeText,
        value: ref.watch(hidesBotsProvider),
        onChanged: (hides) =>
            ref.read(hidesBotsProvider.notifier).set(hides: hides),
      ),
    );
  }
}
