// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The lane that somebody looks at for a moment: everything of the others fades,
/// and nothing moves. A pointer that rests begins it, or a finger that stays.
final class AppLaneLook extends ChangeNotifier {
  /// So much of the others is left.
  static const faded = 0.2;

  LaneId? _lane;
  LaneId? _next;
  Timer? _timer;

  /// Null while nobody looks.
  LaneId? get lane => _lane;

  /// The pointer is on [lane], or on none. It has to rest there.
  void rest(LaneId? lane) {
    if (lane == _next) return;
    _timer?.cancel();
    _next = lane;
    if (lane == null) return _set(null);
    // From one lane to the next nobody waits again.
    if (_lane != null) return _set(lane);
    _timer = Timer(AppDurations.look, () => _set(lane));
  }

  /// A finger was held on [lane].
  void hold(LaneId lane) {
    _timer?.cancel();
    _next = lane;
    _set(lane);
  }

  /// Until the pointer comes back, or the finger.
  void end() {
    _timer?.cancel();
    _set(null);
  }

  void _set(LaneId? lane) {
    if (lane == _lane) return;
    _lane = lane;
    // Whoever types wants to read.
    lane == null
        ? HardwareKeyboard.instance.removeHandler(_onKey)
        : HardwareKeyboard.instance.addHandler(_onKey);
    notifyListeners();
  }

  bool _onKey(KeyEvent event) {
    if (event is KeyDownEvent) end();
    return false;
  }

  @override
  void dispose() {
    _timer?.cancel();
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }
}

/// Fades a row while somebody looks at a lane that it is not in.
class AppLaneFade extends StatelessWidget {
  const AppLaneFade({
    super.key,
    required this.look,
    required this.graph,
    required this.isShared,
    required this.child,
  });

  final AppLaneLook look;
  final RowGraph? graph;

  /// Whether a lane has no place of its own.
  final bool Function(LaneId lane) isShared;
  final Widget child;

  bool _isIn(LaneId lane) {
    final graph = this.graph;
    if (graph == null || graph.own == lane) return true;
    // The message that a thread answers belongs to both.
    return graph.lanes.any(
      (other) =>
          other.forkFrom != null &&
          (other.lane == lane || other.lane == null && isShared(lane)),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: look,
    builder: (context, child) => AnimatedOpacity(
      opacity: switch (look.lane) {
        final lane? when !_isIn(lane) => AppLaneLook.faded,
        _ => 1,
      },
      duration: AppTheme.of(context).duration(AppDurations.fast),
      child: child,
    ),
    child: child,
  );
}
