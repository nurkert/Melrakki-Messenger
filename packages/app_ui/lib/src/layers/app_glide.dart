// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../scene/moving.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_measured.dart';

/// Holds one thing above pages that take turns, such as the bar of what plays.
/// Each page keeps room for it with an [AppGlideSlot]. When the page changes,
/// it glides to its new place instead of being gone here and there again.
class AppGlideLayer extends StatefulWidget {
  const AppGlideLayer({
    super.key,
    required this.at,
    required this.floating,
    required this.child,
  });

  /// The [AppGlideSlot.id] where it belongs now.
  final Object at;

  /// Null while there is nothing to show.
  final Widget? floating;
  final Widget child;

  @override
  State<AppGlideLayer> createState() => _AppGlideLayerState();
}

class _AppGlideLayerState extends State<AppGlideLayer>
    with SingleTickerProviderStateMixin {
  late final _motion = MovingGroup(this);
  late final _left = _spring();
  late final _top = _spring();
  late final _width = _spring();

  /// So high is the room that the slots keep.
  final _height = ValueNotifier<double>(0);
  final _slots = <Object, Rect>{};

  /// The slot it rests in or goes to. Null while it has no place yet.
  Object? _at;

  SpringMoving _spring() => _motion.add(
    SpringMoving(0, response: AppSprings.soft.response, near: 0.1),
  );

  /// [place] is where the slot lies on its page, null once it is gone.
  void _report(Object id, Rect? place) {
    if (!mounted) return;
    place == null ? _slots.remove(id) : _slots[id] = place;
    _settle();
  }

  void _settle() {
    final place = _slots[widget.at];
    if (widget.floating == null || place == null) return;
    final isNew = _at == null;
    final isSame = _at == widget.at;
    _at = widget.at;
    for (final (moving, to) in [
      (_left, place.left),
      (_top, place.top),
      (_width, place.width),
    ]) {
      if (moving.target == to && !isNew) continue;
      isSame
          // The place itself moves, for example with the keyboard.
          ? _motion.shift(moving, to)
          : _motion.send(
              moving,
              to,
              atOnce: isNew || AppTheme.of(context).reduceMotion,
            );
    }
    if (isNew) setState(() {});
  }

  @override
  void didUpdateWidget(AppGlideLayer old) {
    super.didUpdateWidget(old);
    if (widget.floating == null) {
      _at = null;
      return;
    }
    if (old.at == widget.at && old.floating != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _settle();
    });
  }

  @override
  void dispose() {
    _motion.dispose();
    _height.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Glide(
    state: this,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (widget.floating case final floating?)
          ListenableBuilder(
            listenable: _motion,
            builder: (context, child) => Positioned(
              left: _left.value,
              top: _top.value,
              width: _at == null ? 320 : _width.value,
              // Measured first, seen once it has its place.
              child: Visibility.maintain(visible: _at != null, child: child!),
            ),
            child: AppMeasured(
              onHeight: (height) => _height.value = height,
              child: FocusTraversalGroup(child: floating),
            ),
          ),
      ],
    ),
  );
}

class _Glide extends InheritedWidget {
  const _Glide({required this.state, required super.child});

  final _AppGlideLayerState state;

  static _AppGlideLayerState? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_Glide>()?.state;

  @override
  bool updateShouldNotify(_Glide old) => false;
}

/// A page below an [AppGlideLayer]. It fills the layer when it is at rest, so
/// a place on it is known while it still comes in.
class AppGlidePage extends StatefulWidget {
  const AppGlidePage({super.key, required this.child});

  final Widget child;

  @override
  State<AppGlidePage> createState() => _AppGlidePageState();
}

class _AppGlidePageState extends State<AppGlidePage> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// The room that a page keeps for what floats above it.
class AppGlideSlot extends StatefulWidget {
  const AppGlideSlot({super.key, required this.id});

  final Object id;

  @override
  State<AppGlideSlot> createState() => _AppGlideSlotState();
}

class _AppGlideSlotState extends State<AppGlideSlot> {
  late final _layer = _Glide.of(context);
  bool _willLook = false;

  /// Its place is known after the frame in which it was drawn there.
  void _look() {
    if (_willLook) return;
    _willLook = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _willLook = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      final page = context
          .findAncestorStateOfType<_AppGlidePageState>()
          ?.context
          .findRenderObject();
      if (box is! RenderBox || !box.hasSize || page == null) return;
      _layer?._report(
        widget.id,
        box.localToGlobal(Offset.zero, ancestor: page) & box.size,
      );
    });
  }

  @override
  void dispose() {
    final layer = _layer;
    final id = widget.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      layer?._report(id, null);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Drawn(
    onDrawn: _look,
    child: switch (_layer) {
      final layer? => ValueListenableBuilder(
        valueListenable: layer._height,
        builder: (context, height, _) =>
            SizedBox(width: double.infinity, height: height),
      ),
      null => const SizedBox(width: double.infinity),
    },
  );
}

/// Tells when it is drawn, which also happens when it was moved.
class _Drawn extends SingleChildRenderObjectWidget {
  const _Drawn({required this.onDrawn, required super.child});

  final VoidCallback onDrawn;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderDrawn(onDrawn);

  @override
  void updateRenderObject(BuildContext context, _RenderDrawn renderObject) =>
      renderObject.onDrawn = onDrawn;
}

class _RenderDrawn extends RenderProxyBox {
  _RenderDrawn(this.onDrawn);

  VoidCallback onDrawn;

  @override
  void paint(PaintingContext context, Offset offset) {
    onDrawn();
    super.paint(context, offset);
  }
}
