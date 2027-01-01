// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import 'services_providers.dart';

/// The connections of the account, which outlive every screen.
final connectionsProvider = Provider<BridgeConnections?>(
  (ref) => switch (ref.watch(accountProvider)) {
    HasConnections(:final connections) => connections,
    _ => null,
  },
);

/// The connection to a service with the ID [ShownService.id], if one can sign in
/// there and nothing has changed about it.
ShownService? serviceToSignIn(ServicesNow now, String id) => now.shown
    .where((one) => one.id == id && one.canSignIn && one.stop == null)
    .firstOrNull;

/// The service from which a chat comes, if there is a page about the accounts
/// of the user there.
final chatServiceProvider = Provider.family<ShownService?, String>((
  ref,
  chatId,
) {
  final id = ref.watch(
    chatsProvider.select(
      (all) => all.where((chat) => chat.id == chatId).firstOrNull?.bridge?.id,
    ),
  );
  return ref
      .watch(servicesProvider)
      .shown
      .where(
        (one) =>
            one.id == id &&
            one.stop == null &&
            (one.canSignIn || one.hasAccounts),
      )
      .firstOrNull;
});

/// The service of a chat whose account is signed out there. Null as long as
/// nobody knows that.
final outServiceProvider = Provider.family<ShownService?, String>((
  ref,
  chatId,
) {
  final bridge = ref.watch(
    chatsProvider.select(
      (all) => all.where((chat) => chat.id == chatId).firstOrNull?.bridge,
    ),
  );
  if (bridge == null) return null;
  final now = ref.watch(servicesProvider);
  if (!now.isOut(bridge)) return null;
  return now.shown
      .where((one) => one.id == bridge.id && one.stop == null)
      .firstOrNull;
});
