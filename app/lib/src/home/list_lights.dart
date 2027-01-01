// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// Whether the northern lights stand behind the list of chats, on this device.
/// Off until somebody wants them: the list is read all day.
final listLightsProvider = NotifierProvider<ListLights, bool>(ListLights.new);

final class ListLights extends Notifier<bool> {
  static const _name = 'list_lights';
  static const _on = 'on';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] == _on;
  }

  void set({required bool isOn}) {
    state = isOn;
    ref.read(localStoreProvider)[_name] = isOn ? _on : null;
  }
}

/// The line in the settings.
class ListLightsRow extends ConsumerWidget {
  const ListLightsRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AppSwitchRow(
        label: texts.listLights,
        hint: texts.listLightsText,
        value: ref.watch(listLightsProvider),
        onChanged: (isOn) =>
            ref.read(listLightsProvider.notifier).set(isOn: isOn),
      ),
    );
  }
}
