// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Which square of a picture is taken.
@immutable
final class AppCut {
  const AppCut({this.centre = const Offset(0.5, 0.5), this.zoom = 1});

  /// From 0 to 1 in both directions of the picture.
  final Offset centre;

  /// With 1 the square is as wide as the shorter side of the picture.
  final double zoom;

  static const mostZoom = 6.0;

  /// What the square covers of a picture with [size], each side from 0 to 1.
  Rect sectionOf(Size size) {
    final side = size.shortestSide / zoom;
    return Rect.fromCenter(
      center: centre,
      width: side / size.width,
      height: side / size.height,
    );
  }

  /// The nearest one that lies within a picture with [size].
  AppCut within(Size size) {
    final zoom = this.zoom.clamp(1.0, mostZoom);
    final side = size.shortestSide / zoom;
    final (x, y) = (side / size.width / 2, side / size.height / 2);
    return AppCut(
      centre: Offset(
        // Rounding can put the two limits of a square picture the other way.
        x >= 0.5 ? 0.5 : centre.dx.clamp(x, 1 - x),
        y >= 0.5 ? 0.5 : centre.dy.clamp(y, 1 - y),
      ),
      zoom: zoom,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AppCut && other.centre == centre && other.zoom == zoom;

  @override
  int get hashCode => Object.hash(centre, zoom);
}

/// The words of an [AppPictureCut] for screen readers.
typedef AppCutTexts = ({
  String label,

  /// Says a zoom, such as "150 percent" for 1.5.
  String Function(double zoom) zoom,
  String left,
  String right,
  String up,
  String down,
});

/// Moves a picture below a circle, to choose the part of it that stands for
/// somebody. A finger or the mouse drags it; two fingers, the wheel, and plus
/// and minus zoom; the arrow keys move it.
class AppPictureCut extends StatefulWidget {
  const AppPictureCut({
    super.key,
    required this.picture,
    required this.cut,
    required this.texts,
    required this.onChanged,
    this.size = 260,
  });

  /// Belongs to whoever builds this.
  final ui.Image picture;
  final AppCut cut;
  final AppCutTexts texts;

  /// Null while it cannot be changed.
  final ValueChanged<AppCut>? onChanged;

  /// At most so wide and high.
  final double size;

  @override
  State<AppPictureCut> createState() => _AppPictureCutState();
}

class _AppPictureCutState extends State<AppPictureCut> {
  bool _hasFocus = false;
  double _side = 1;
  double _zoomBefore = 1;

  /// The latest one. Several fingers and wheels can move before the next frame
  /// builds what they have changed.
  late AppCut _cut = widget.cut;

  @override
  void didUpdateWidget(AppPictureCut old) {
    super.didUpdateWidget(old);
    _cut = widget.cut;
  }

  Size get _picture =>
      Size(widget.picture.width.toDouble(), widget.picture.height.toDouble());

  /// How large a pixel of the picture is shown.
  double _scale(AppCut cut) => _side * cut.zoom / _picture.shortestSide;

  void _change(AppCut cut) {
    final next = cut.within(_picture);
    if (next == _cut || widget.onChanged == null) return;
    _cut = next;
    widget.onChanged!(next);
  }

  AppCut _moved(AppCut cut, Offset by) {
    final scale = _scale(cut);
    return AppCut(
      centre:
          cut.centre -
          Offset(
            by.dx / scale / _picture.width,
            by.dy / scale / _picture.height,
          ),
      zoom: cut.zoom,
    );
  }

  /// Keeps what is at [at] in its place, seen from the middle.
  void _zoomTo(double zoom, [Offset at = Offset.zero]) {
    final before = _cut;
    final next = zoom.clamp(1.0, AppCut.mostZoom);
    final grown = next / before.zoom;
    _change(_moved(AppCut(centre: before.centre, zoom: next), at - at * grown));
  }

  static const _zoomStep = 1.2;

  void _step(Offset towards) => _change(_moved(_cut, -towards * _side / 12));

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent || widget.onChanged == null) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed || keys.isMetaPressed || keys.isAltPressed) {
      return KeyEventResult.ignored;
    }
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _step(const Offset(-1, 0));
      case LogicalKeyboardKey.arrowRight:
        _step(const Offset(1, 0));
      case LogicalKeyboardKey.arrowUp:
        _step(const Offset(0, -1));
      case LogicalKeyboardKey.arrowDown:
        _step(const Offset(0, 1));
      case _ when event.character == '+' || event.character == '=':
        _zoomTo(_cut.zoom * _zoomStep);
      case _ when event.character == '-':
        _zoomTo(_cut.zoom / _zoomStep);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || widget.onChanged == null) return;
    // Otherwise the page behind it scrolls as well.
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final at = event.localPosition - Offset(_side / 2, _side / 2);
      _zoomTo(_cut.zoom * math.exp(-event.scrollDelta.dy / 300), at);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final AppPictureCut(:texts, :cut, :onChanged) = widget;
    final canChange = onChanged != null;
    VoidCallback? step(double x, double y) =>
        canChange ? () => _step(Offset(x, y)) : null;
    return Center(
      child: LayoutBuilder(
        builder: (context, box) {
          _side = math.min(widget.size, box.biggest.shortestSide);
          return Semantics(
            container: true,
            slider: true,
            enabled: canChange,
            label: texts.label,
            value: texts.zoom(cut.zoom),
            increasedValue: canChange
                ? texts.zoom((cut.zoom * _zoomStep).clamp(1, AppCut.mostZoom))
                : null,
            decreasedValue: canChange
                ? texts.zoom((cut.zoom / _zoomStep).clamp(1, AppCut.mostZoom))
                : null,
            onIncrease: canChange ? () => _zoomTo(_cut.zoom * _zoomStep) : null,
            onDecrease: canChange ? () => _zoomTo(_cut.zoom / _zoomStep) : null,
            customSemanticsActions: {
              if (canChange) ...{
                CustomSemanticsAction(label: texts.left): step(-1, 0)!,
                CustomSemanticsAction(label: texts.right): step(1, 0)!,
                CustomSemanticsAction(label: texts.up): step(0, -1)!,
                CustomSemanticsAction(label: texts.down): step(0, 1)!,
              },
            },
            child: Focus(
              canRequestFocus: canChange,
              onKeyEvent: _onKey,
              onFocusChange: (has) => setState(() => _hasFocus = has),
              child: AppFocusRing(
                isVisible:
                    _hasFocus &&
                    FocusManager.instance.highlightMode ==
                        FocusHighlightMode.traditional,
                radius: AppRadii.m,
                child: Listener(
                  onPointerSignal: _onWheel,
                  child: MouseRegion(
                    cursor: canChange
                        ? SystemMouseCursors.move
                        : MouseCursor.defer,
                    child: RawGestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      gestures: {
                        if (canChange)
                          _Holding:
                              GestureRecognizerFactoryWithHandlers<_Holding>(
                                _Holding.new,
                                (scale) => scale
                                  ..dragStartBehavior = DragStartBehavior.down
                                  ..onStart = ((_) {
                                    _zoomBefore = _cut.zoom;
                                  })
                                  ..onUpdate = _onScale,
                              ),
                      },
                      child: ClipRRect(
                        borderRadius: theme.radius(AppRadii.m),
                        child: CustomPaint(
                          size: Size.square(_side),
                          painter: _CutPainter(
                            widget.picture,
                            cut.sectionOf(_picture),
                            ground: theme.colors.window,
                            // Dark as beside every picture, in both modes.
                            veil: theme.colors.mediaOverlay,
                            edge: theme.colors.onColor,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _onScale(ScaleUpdateDetails details) {
    final moved = _moved(_cut, details.focalPointDelta).within(_picture);
    if (details.pointerCount < 2 && details.scale == 1) return _change(moved);
    final at = details.localFocalPoint - Offset(_side / 2, _side / 2);
    final zoom = (_zoomBefore * details.scale).clamp(1.0, AppCut.mostZoom);
    _change(
      _moved(
        AppCut(centre: moved.centre, zoom: zoom),
        at - at * (zoom / moved.zoom),
      ),
    );
  }
}

/// Takes every finger that begins on it: a sheet that is pulled away, or a page
/// that scrolls, would move together with the picture.
class _Holding extends ScaleGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _CutPainter extends CustomPainter {
  _CutPainter(
    this.picture,
    this.section, {
    required this.ground,
    required this.veil,
    required this.edge,
  });

  final ui.Image picture;
  final Rect section;
  final Color ground;
  final Color veil;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas
      ..drawRect(all, Paint()..color = ground)
      ..drawImageRect(
        picture,
        Rect.fromLTRB(
          section.left * picture.width,
          section.top * picture.height,
          section.right * picture.width,
          section.bottom * picture.height,
        ),
        all,
        Paint()..filterQuality = FilterQuality.medium,
      )
      ..drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(all)
          ..addOval(all),
        Paint()..color = veil,
      )
      ..drawOval(
        all.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = edge,
      );
  }

  @override
  bool shouldRepaint(_CutPainter old) =>
      !identical(old.picture, picture) ||
      old.section != section ||
      old.ground != ground ||
      old.veil != veil ||
      old.edge != edge;
}
