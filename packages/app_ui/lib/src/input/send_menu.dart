// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../touch/app_haptics.dart';

/// Lets a button to send open a menu with other ways as well: with a long
/// press, the other button of a pointer, or an action of a screen reader.
class SendMenu extends StatelessWidget {
  const SendMenu({
    super.key,
    required this.label,
    required this.onMenu,
    required this.builder,
  });

  /// What a screen reader calls the action.
  final String label;

  /// Gets the place of the button on the screen. Null where there is no other
  /// way.
  final ValueChanged<Rect>? onMenu;

  /// Gets the actions for a screen reader.
  final Widget Function(Map<String, VoidCallback> spokenActions) builder;

  @override
  Widget build(BuildContext context) {
    final onMenu = this.onMenu;
    if (onMenu == null) return builder(const {});
    void open() {
      final box = context.findRenderObject()! as RenderBox;
      onMenu(box.localToGlobal(Offset.zero) & box.size);
    }

    return GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: (_) => open(),
      // With any pointer: a press that lasts never sends.
      onLongPress: () {
        AppHaptics.of(context).mark();
        open();
      },
      child: builder({label: open}),
    );
  }
}
