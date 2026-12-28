// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';

/// Whether a voice message goes on at the ear when the phone is held there. On
/// until somebody switches it off.
final listensAtEarProvider = NotifierProvider<ListensAtEar, bool>(
  ListensAtEar.new,
);

final class ListensAtEar extends Notifier<bool> {
  static const _name = 'listens_at_ear';
  static const _off = 'off';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] != _off;
  }

  void set({required bool isOn}) {
    state = isOn;
    ref.read(localStoreProvider)[_name] = isOn ? null : _off;
  }
}

final _canListenAtEarProvider = FutureProvider<bool>(
  (ref) => ref.watch(playerProvider).canListenAtEar,
);

/// The line in the settings, only on a phone that can do it.
class ListensAtEarRow extends ConsumerWidget {
  const ListensAtEarRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!(ref.watch(_canListenAtEarProvider).value ?? false)) {
      return const SizedBox();
    }
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AppSwitchRow(
        label: texts.listensAtEar,
        hint: texts.listensAtEarText,
        value: ref.watch(listensAtEarProvider),
        onChanged: (isOn) =>
            ref.read(listensAtEarProvider.notifier).set(isOn: isOn),
      ),
    );
  }
}
