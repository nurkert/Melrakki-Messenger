// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';

AppIconData keptIcon(KeptPlace place) => switch (place) {
  KeptPlace.top => AppIcons.top,
  KeptPlace.end => AppIcons.bottom,
};

extension KeptTexts on AppLocalizations {
  /// What brings a conversation to [place], or takes it from there.
  String keepAt(KeptPlace place, {required bool isThere}) => switch (place) {
    KeptPlace.top => isThere ? menuUnpinChat : menuPinChat,
    KeptPlace.end => isThere ? menuUnendChat : menuEndChat,
  };
}

/// The entries of a menu that keep the conversation [id] at a place of the list
/// and move it there. The same for chats and for mail.
List<AppContextMenuEntry> keptEntries(
  AppLocalizations texts,
  WidgetRef ref,
  String id, {
  required KeptPlace? now,
}) {
  final actions = ref.read(chatToastProvider.notifier);
  return [
    for (final place in KeptPlace.values)
      AppContextMenuEntry(
        texts.keepAt(place, isThere: now == place),
        keptIcon(place),
        // What the words say, whatever another device has done meanwhile.
        () => unawaited(actions.setKept(id, now == place ? null : place)),
      ),
    for (final (label, icon, by) in [
      (texts.menuPinForward, AppIcons.above, -1),
      (texts.menuPinBack, AppIcons.below, 1),
    ])
      if (actions.canMovePin(id, by))
        AppContextMenuEntry(
          label,
          icon,
          () => unawaited(actions.movePin(id, by)),
        ),
  ];
}

/// The swipe that brings a conversation to the top, or takes it from there.
AppSwipeAction topSwipe(
  AppLocalizations texts,
  WidgetRef ref,
  String id, {
  required KeptPlace? now,
}) => AppSwipeAction(
  now == KeptPlace.top ? texts.swipeUnpinChat : texts.swipePinChat,
  AppIcons.top,
  () => unawaited(
    ref.read(chatToastProvider.notifier).toggleKept(id, KeptPlace.top),
  ),
);
