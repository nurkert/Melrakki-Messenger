// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_vault/app_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../setup/setup_controller.dart';
import '../start/start_parts.dart';

/// How adding or taking away the protection has ended.
enum ProtectionOutcome {
  added,
  removed,

  /// Somebody locked the computer meanwhile. Only a removal stops then.
  stopped,
  diskFull,
  damaged,
  keyRefused,
  busy,
  failed,
}

/// What a page says after a change of the protection, once it was read never
/// again.
@immutable
final class ProtectionNews {
  const ProtectionNews(
    this.outcome, {
    required this.wasAdding,
    this.hasRemains = false,
    this.room = 0,
    this.canRetry = false,
    this.goesWithoutDevice = false,
  });

  final ProtectionOutcome outcome;
  final bool wasAdding;

  /// The old key or the old copy could not be deleted yet.
  final bool hasRemains;

  /// How many bytes have to be free.
  final int room;

  /// The passphrase and the key that were just chosen are still known.
  final bool canRetry;

  /// The next try does not ask the device for a key of its own.
  final bool goesWithoutDevice;

  static ProtectionOutcome outcomeOf(ProtectionFailure failure) =>
      switch (failure) {
        ProtectionFailure.stopped => ProtectionOutcome.stopped,
        ProtectionFailure.diskFull => ProtectionOutcome.diskFull,
        ProtectionFailure.damaged => ProtectionOutcome.damaged,
        ProtectionFailure.keyRefused => ProtectionOutcome.keyRefused,
        ProtectionFailure.busy => ProtectionOutcome.busy,
        // The next start decides which vault it is, see `AppController`.
        ProtectionFailure.unfinished ||
        ProtectionFailure.failed => ProtectionOutcome.failed,
      };
}

/// What everything behind the lock may know and do about the protection.
@immutable
final class ProtectionDoor {
  const ProtectionDoor({
    required this.isProtected,
    required this.begin,
    required this.newKeyPlace,
    required this.remove,
  });

  /// If not, the app cannot be locked, and nothing may speak of a lock.
  final bool isProtected;

  /// Opens the pages that add the protection.
  final VoidCallback begin;

  /// Where the key would lie without protection.
  final Future<KeyPlace> Function() newKeyPlace;

  /// See `AppController.removeProtection`.
  final Future<void> Function({
    required KeyPlace shown,
    String? passphrase,
    String? recoveryKey,
  })
  remove;
}

final protectionProvider = Provider<ProtectionDoor>(
  (_) => throw StateError('the vault is closed'),
);

/// What was done before somebody signs in, for the tail of the fox.
Set<StartPart> doneBeforeAccount(WidgetRef ref) =>
    ref.watch(protectionProvider).isProtected
    ? const {StartPart.passphrase, StartPart.key}
    : const {};

/// Which step [part] is. Whoever protects the app later has two fewer.
String sayPart(StartPart part, AppLocalizations texts, WidgetRef ref) =>
    ref.watch(protectionProvider).isProtected
    ? part.say(texts)
    : texts.stepOf(part.index - 1, StartPart.values.length - 2);

/// Whether the pages that add the protection stand before the chats. Belongs to
/// the app and not to the open vault: on a phone somebody leaves for their
/// password manager, and comes back to the same page.
final protectingProvider = NotifierProvider<Protecting, bool>(Protecting.new);

final class Protecting extends Notifier<bool> {
  ProviderSubscription<SetupState>? _kept;

  @override
  bool build() {
    ref.onDispose(() => _kept?.close());
    return false;
  }

  void begin() {
    if (state) return;
    // What was chosen lives as long as these pages, not as long as a widget.
    _kept = ref.container.listen(setupProvider, (_, _) {});
    ref.read(setupProvider.notifier).beginLater();
    state = true;
  }

  void end() {
    if (!state) return;
    state = false;
    _kept?.close();
    _kept = null;
    ref.invalidate(setupProvider);
  }
}
