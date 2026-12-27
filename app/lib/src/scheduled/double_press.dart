// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Keeps the second half of a double press from reaching what the first one has
/// moved below the finger. Keys and screen readers go to one thing after the
/// other, so what they do is never a slip of this kind, however fast it is.
mixin DoublePressGuard<T extends StatefulWidget> on State<T> {
  Timer? _pause;
  bool _hasPointer = false;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent) _hasPointer = true;
  }

  /// For a moment no press of a pointer counts that cannot be undone.
  void expectSlip() {
    _hasPointer = false;
    _pause?.cancel();
    _pause = Timer(kDoubleTapTimeout, () {});
  }

  bool get isSlip => _hasPointer && (_pause?.isActive ?? false);

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _pause?.cancel();
    super.dispose();
  }
}
