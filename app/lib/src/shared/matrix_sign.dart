// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../mail/mail_providers.dart';

/// What the user of this account has chosen on this device: whether chats of
/// Matrix itself have a sign as those of other services do. On until somebody
/// switches it off.
final matrixSignProvider = NotifierProvider<MatrixSign, bool>(MatrixSign.new);

final class MatrixSign extends Notifier<bool> {
  static const _name = 'matrix_sign';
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

/// Whether the sign is there now. Where every chat is one of Matrix it would
/// stand on all of them and tell nothing apart.
final showsMatrixSignProvider = Provider<bool>(
  (ref) =>
      ref.watch(matrixSignProvider) &&
      (ref.watch(mailNowProvider.select((now) => now.accounts.isNotEmpty)) ||
          ref.watch(
            chatsProvider.select(
              (chats) => chats.any((chat) => chat.bridge != null),
            ),
          )),
);

/// The line in the settings.
class MatrixSignRow extends ConsumerWidget {
  const MatrixSignRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AppSwitchRow(
        label: texts.matrixSign,
        hint: texts.matrixSignText,
        value: ref.watch(matrixSignProvider),
        onChanged: (isOn) =>
            ref.read(matrixSignProvider.notifier).set(isOn: isOn),
      ),
    );
  }
}
