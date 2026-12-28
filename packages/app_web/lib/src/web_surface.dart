// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// How round the two lower corners are, and the colour outside of them.
typedef WebCorners = (double radius, int? around);

/// Where the page is seen. Apple systems put the view of the engine between the
/// layers of Flutter. Linux cannot do that: the view lies above all of Flutter,
/// so it is told its place, and goes as long as something else is in front.
class WebSurface extends StatefulWidget {
  const WebSurface({
    super.key,
    required this.id,
    required this.onPlace,
    this.corners = const (0, null),
  });

  final int id;

  final WebCorners corners;

  /// In logical pixels of the window. Null while it must not be seen.
  final void Function(Rect? place, WebCorners corners) onPlace;

  @override
  State<WebSurface> createState() => _WebSurfaceState();
}

class _WebSurfaceState extends State<WebSurface> {
  static const _type = 'app/web';
  Rect? _place;
  WebCorners? _corners;
  var _isInFront = true;
  final _focus = FocusNode(debugLabel: 'page of a service');

  bool get _isAbove => defaultTargetPlatform == TargetPlatform.linux;

  @override
  void initState() {
    super.initState();
    if (_isAbove) WidgetsBinding.instance.addPostFrameCallback(_follow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isInFront = ModalRoute.isCurrentOf(context) ?? true;
  }

  /// After each frame, because it can move without being built again.
  void _follow(_) {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(_follow);
    final box = context.findRenderObject();
    final place = _isInFront && box is RenderBox && box.hasSize
        ? MatrixUtils.transformRect(
            box.getTransformTo(null),
            Offset.zero & box.size,
          )
        : null;
    if (place == _place && widget.corners == _corners) return;
    _place = place;
    _corners = widget.corners;
    widget.onPlace(place, widget.corners);
  }

  @override
  void dispose() {
    if (_isAbove && _place != null) widget.onPlace(null, widget.corners);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (defaultTargetPlatform) {
    // Flutter does not give the keyboard to a view of the system there.
    TargetPlatform.macOS => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: _onFocus,
      child: AppKitView(
        viewType: _type,
        creationParams: widget.id,
        creationParamsCodec: const StandardMessageCodec(),
      ),
    ),
    TargetPlatform.iOS => UiKitView(
      viewType: _type,
      creationParams: widget.id,
      creationParamsCodec: const StandardMessageCodec(),
      // A finger on the page belongs to the page, whatever lies around it: a
      // swipe that scrolls must not close the window or turn a page of the app.
      gestureRecognizers: const {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
    ),
    // The key Tab leads into the page here too.
    _ => Focus(
      focusNode: _focus,
      onFocusChange: _onFocus,
      child: const SizedBox.expand(),
    ),
  };

  void _onFocus(bool hasFocus) {
    if (!hasFocus) return;
    unawaited(
      const MethodChannel('app/web')
          .invokeMethod<void>('focus', {'id': widget.id}),
    );
  }
}
