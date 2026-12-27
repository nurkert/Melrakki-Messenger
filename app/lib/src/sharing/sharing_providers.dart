// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

/// How it stands with what the user's devices share. Null where nothing is
/// shared: on a workplace device, without a session, and in a build that must
/// not do it yet. Then nothing in the app speaks of it.
final sharingProvider = NotifierProvider<_Sharing, SharingStatus?>(
  _Sharing.new,
);

final class _Sharing extends Notifier<SharingStatus?> {
  @override
  SharingStatus? build() {
    // It begins and ends with the session.
    ref
      ..watch(accountStateProvider)
      ..watch(userIdProvider);
    if (ref.watch(deviceProfileProvider) is WorkplaceProfile) return null;
    final sharing = ref.watch(accountProvider).sharing;
    if (sharing == null) return null;
    final updates = sharing.statuses.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return sharing.status;
  }
}
