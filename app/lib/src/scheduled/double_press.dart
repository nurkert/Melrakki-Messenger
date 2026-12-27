// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/widgets.dart';

/// Keeps the second half of a double press from reaching what the first one has
/// moved below the finger.
mixin DoublePressGuard<T extends StatefulWidget> on State<T> {
  Timer? _pause;

  /// For a moment nothing counts that cannot be undone.
  void expectSlip() {
    _pause?.cancel();
    _pause = Timer(kDoubleTapTimeout, () {});
  }

  bool get isSlip => _pause?.isActive ?? false;

  @override
  void dispose() {
    _pause?.cancel();
    super.dispose();
  }
}
