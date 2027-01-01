// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../input/app_key_field.dart';
import '../input/app_text_field.dart';
import '../input/app_text_input.dart';
import '../scene/moving.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe.dart';
import '../window/app_window_frame.dart';
import 'app_glass.dart';
import 'app_place.dart';
import 'covered_below.dart';

/// The one way on of a page. It stays where it is when the page changes, and
/// only its word does.
@immutable
final class AppSheetButton {
  const AppSheetButton({
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.busy = false,
    this.focusNode,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final bool busy;
  final FocusNode? focusNode;
}

/// One question on the sheet of the place.
@immutable
final class AppSheetPage {
  const AppSheetPage({
    required this.key,
    required this.title,
    this.text,
    this.children = const [],
    this.button,
    this.below = const [],
    this.scene = const AppPlaceScene(),
    this.step,
    this.focus,
    this.isReadFirst = false,
  });

  /// Says which question it is. With the same key the page only changes.
  final LocalKey key;
  final String title;
  final String? text;

  /// Between the [text] and the [button].
  final List<Widget> children;
  final AppSheetButton? button;

  /// Other ways, below the button.
  final List<Widget> below;
  final AppPlaceScene scene;

  /// Such as "Step 2 of 4". Said once by a screen reader.
  final String? step;

  /// What gets the keyboard. Null is the title, so that Enter does nothing
  /// that nobody has read.
  final FocusNode? focus;

  /// The button stands at the end of the text, also where that has to be
  /// scrolled for it. So nobody goes past what they have not seen. Otherwise it
  /// stays in reach.
  final bool isReadFirst;
}

/// Writes one of several questions on the sheet of the [AppPlace] around it.
///
/// Another page never moves in: the words of the old one fade, the sheet gets
/// the height of the new one, and the landscape follows the room that it
/// leaves. Each of these starts from what can be seen, so a change can be
/// turned round at any moment. A finger from the leading edge drives the same
/// change backwards.
///
/// No words are ever drawn into a picture. Those that fade are widgets of the
/// page they belong to, and are gone at once when the app is hidden or another
/// part of it takes over.
class AppSheet extends StatefulWidget {
  const AppSheet({
    super.key,
    required this.pages,
    required this.onBack,
    this.onLeave,
    this.backCorner,
  }) : assert(pages.length > 0);

  /// The first one first, each with a key of its own. The last one is shown.
  final List<AppSheetPage> pages;

  /// Takes the last page away. Null while that is not possible.
  final VoidCallback? onBack;

  /// What a step back means on the first page, if anything. No finger drives
  /// it, because it leads out of here.
  final VoidCallback? onLeave;

  /// Shown in the upper corner while there is a page to go back to. Gets null
  /// while that is not possible.
  final Widget Function(VoidCallback? onBack)? backCorner;

  @override
  State<AppSheet> createState() => _AppSheetState();
}

/// A page with its words, and what can be seen of them.
class _Layer {
  _Layer(this.page, this.motion);

  AppSheetPage page;
  final MovingGroup motion;

  /// All words together. A page that goes takes them all at once.
  late final shown = motion.add(SteadyMoving(0, AppDurations.fast));

  /// The time since the page came, for words that come one after the other.
  late final clock = motion.add(SteadyMoving(0, _coming));

  final measured = GlobalKey();
  final gap = GlobalKey();
  final scroll = ScrollController();
  final heading = FocusNode(skipTraversal: true);

  /// Null before it has been laid out.
  double? height;

  /// It is on its way out, and nothing in it can be used.
  bool isGoing = false;

  /// The time until the last word is there.
  static const _coming = Duration(milliseconds: 660);
  static const _each = 0.036;
  static const _long = 0.42;

  /// How clear the word [index] is.
  double word(int index) {
    final from = math.min(index * _each, 1 - _long);
    return shown.value *
        Curves.easeOutCubic.transform(
          ((clock.value - from) / _long).clamp(0.0, 1.0),
        );
  }

  /// From the top of the sheet to the button, or null without one.
  double? get buttonTop {
    final room = gap.currentContext?.findRenderObject() as RenderBox?;
    final all = measured.currentContext?.findRenderObject() as RenderBox?;
    if (room == null || all == null || !room.attached || !room.hasSize) {
      return null;
    }
    return room.localToGlobal(Offset.zero, ancestor: all).dy;
  }

  void dispose() {
    motion
      ..remove(shown)
      ..remove(clock);
    scroll.dispose();
    heading.dispose();
  }
}

class _AppSheetState extends State<AppSheet> with WidgetsBindingObserver {
  AppPlaceState? _place;
  final _swipe = AppSwipeRecognizer();
  final _layers = <_Layer>[];
  final _button = GlobalKey();
  late _Layer _now;

  /// From the lower edge of the sheet to that of the button.
  SpringMoving? _foot;
  SteadyMoving? _buttonShown;

  /// All words, which are gone while the sign of the app is alone.
  SteadyMoving? _told;
  double _buttonHeight = 0;

  /// What a finger leads back to.
  _Layer? _next;
  SpringMoving? _way;
  bool _isHeld = false;
  bool _isTouch = false;
  bool _isMarked = false;

  /// Everything goes to its place without a way there.
  bool _isAtOnce = false;

  /// The button had another meaning a moment ago.
  bool _isFresh = false;
  Timer? _freshness;

  MovingGroup get _motion => _place!.motion;
  bool get _canGoBack => widget.onBack != null && widget.pages.length > 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_seeField);
    _swipe
      ..onStart = _onStart
      ..onUpdate = _onUpdate
      ..onEnd = _onEnd
      ..onCancel = _onCancel;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final place = AppPlace.maybeOf(context);
    if (place == null || place == _place) return;
    assert(_place == null, 'a sheet does not move to another place');
    _place = place;
    _foot = _motion.add(
      SpringMoving(0, response: AppSprings.soft.response, near: 0.1),
    );
    _buttonShown = _motion.add(SteadyMoving(0, AppDurations.fast));
    _way = _motion.add(
      SpringMoving(0, response: AppSprings.soft.response, near: 0.002),
    );
    final isAlone = widget.pages.last.scene.isAlone;
    _told = _motion.add(SteadyMoving(isAlone ? 0 : 1, AppDurations.fast));
    _motion.onStep.add(_onStep);
    _now = _Layer(widget.pages.last, _motion);
    _layers.add(_now);
    // What was on the sheet belonged to another part of the app and is gone.
    _now.shown.jump(1);
    _arrive(_now, wait: place.guest == PlaceGuest.nobody ? 0.16 : 0);
    if (_now.page.button != null) {
      _buttonShown!.jump(place.guest == PlaceGuest.sheet ? 1 : 0);
      _motion.send(_buttonShown!, 1);
    }
    // What was pressed there a moment ago had another meaning.
    if (place.guest == PlaceGuest.sheet) _refresh();
    place
      ..beginChange()
      ..guest = PlaceGuest.sheet;
    _moveOn();
  }

  @override
  void didUpdateWidget(AppSheet old) {
    super.didUpdateWidget(old);
    if (_place != null) _update();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_seeField);
    _freshness?.cancel();
    _swipe.dispose();
    if (_place != null) {
      _motion.held = const {};
      _motion.onStep.remove(_onStep);
      for (final moving in [_foot!, _buttonShown!, _told!, _way!]) {
        _motion.remove(moving);
      }
    }
    for (final layer in _layers) {
      layer.dispose();
    }
    super.dispose();
  }

  /// A phone takes a picture of an app that is left. No key and no passphrase
  /// that somebody made visible is in it.
  bool _isLeft = false;

  /// Words that fade are not kept for anybody who looks at the app from
  /// outside, where no more frames are drawn.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_place == null) return;
    final isLeft = switch (state) {
      AppLifecycleState.hidden || AppLifecycleState.paused => isTouchPlatform,
      _ => false,
    };
    final fades =
        state != AppLifecycleState.resumed &&
        _layers.any((layer) => layer != _now);
    if (!fades && isLeft == _isLeft) return;
    if (fades && _next != null) {
      _letGo();
      _comeBack();
    }
    setState(() {
      _isLeft = isLeft;
      if (fades) _drop((layer) => layer != _now);
    });
    // A window that is hidden draws no frames by itself. Once everybody has
    // heard of it: the fields that go now listen as well.
    scheduleMicrotask(() {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.idle) {
        scheduler.scheduleWarmUpFrame();
      }
    });
  }

  // Pages come and go.

  void _update() {
    final page = widget.pages.last;
    _tell(page);
    if (page.key == _now.page.key) {
      _now.page = page;
      final next = _next;
      if (next != null) {
        final below = widget.pages.length < 2
            ? null
            : widget.pages[widget.pages.length - 2];
        if (below?.key == next.page.key) next.page = below!;
      }
      _motion.send(_buttonShown!, page.button == null ? 0 : 1);
      _aim(_now);
      // It may say now what is wrong.
      _seeField();
      return;
    }
    final before = _now;
    // A finger has led here already.
    final hasArrived = _next?.page.key == page.key && _way!.value > 0.5;
    if (_next != null) _letGo();
    final known = _layers.where((l) => l.page.key == page.key).firstOrNull;
    final layer = known ?? _Layer(page, _motion);
    if (known == null) _layers.add(layer);
    layer
      ..page = page
      ..isGoing = false;
    before.isGoing = true;
    _now = layer;
    final place = _place!;
    if (!hasArrived) place.beginChange();
    if (place.isReduced) {
      _motion.send(before.shown, 0);
      layer.clock.jump(1);
      _motion.send(layer.shown, 1);
    } else {
      final wait = before.shown.value * before.shown.seconds;
      _motion.send(before.shown, 0);
      if (known == null) {
        // The old words are gone first, so that two never lie on each other.
        layer.shown.jump(1);
        _arrive(layer, wait: wait);
      } else {
        layer.shown.delay = wait;
        _motion.send(layer.shown, 1);
        _motion.send(layer.clock, 1);
      }
      if (!hasArrived) place.blink();
    }
    _motion.send(_buttonShown!, page.button == null ? 0 : 1);
    _aim(layer);
    _moveOn();
    _refresh();
  }

  /// The words go together and come one after the other, as on a new page.
  void _tell(AppSheetPage page) {
    final told = page.scene.isAlone ? 0.0 : 1.0;
    if (_told!.target == told) return;
    if (told == 1 && _told!.value == 0 && !_place!.isReduced) {
      _told!.jump(1);
      _buttonShown!.jump(0);
      _arrive(_now, wait: 0);
    } else {
      _motion.send(_told!, told);
    }
  }

  void _arrive(_Layer layer, {required double wait}) {
    if (_place!.isReduced) return layer.clock.jump(1);
    layer.clock
      ..jump(0)
      ..delay = wait;
    _motion.send(layer.clock, 1);
  }

  /// A second press of a hasty finger was meant for the page before.
  void _refresh() {
    _freshness?.cancel();
    _isFresh = true;
    _freshness = Timer(AppDurations.base, () {
      if (mounted) setState(() => _isFresh = false);
    });
  }

  /// The keyboard goes to the field of the new page, or to its title, and a
  /// screen reader says once where it is.
  void _moveOn() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final page = _now.page;
      if (ModalRoute.isCurrentOf(context) ?? true) {
        (page.focus ?? _now.heading).requestFocus();
      }
      final words = [
        ?page.step,
        // The title is read by itself where it gets the focus.
        if (page.focus != null) page.title,
      ].join('. ');
      if (words.isNotEmpty) {
        unawaited(
          SemanticsService.sendAnnouncement(
            View.of(context),
            words,
            Directionality.of(context),
          ),
        );
      }
      // Only now, or the keyboard of a phone would close in between.
      if (_layers.length > 1) {
        setState(
          () => _drop((l) => l.isGoing && l.shown.isStill && l != _next),
        );
      }
    });
  }

  void _drop(bool Function(_Layer layer) isGone) {
    _layers.removeWhere((layer) {
      if (!isGone(layer)) return false;
      WidgetsBinding.instance.addPostFrameCallback((_) => layer.dispose());
      return true;
    });
  }

  void _onStep() {
    if (_next != null && !_isHeld) {
      _drive();
      if (_way!.isStill) return _onReleased();
    }
    bool isGone(_Layer layer) =>
        layer.isGoing && layer != _next && layer.shown.value == 0;
    if (_layers.any(isGone)) setState(() => _drop(isGone));
  }

  // Where everything goes.

  double get _corner => AppTheme.of(context).radius(AppRadii.xxl).topLeft.x;
  bool get _isPlain => _now.page.scene.isPlain;
  double get _side => _place!.room.isWide ? 32 : 24;

  /// Sends the sheet, the landscape and the button to where [layer] wants
  /// them. May be called while the page is laid out.
  void _aim(_Layer layer) {
    final height = layer.height;
    if (height == null || layer != _now) return;
    final place = _place!;
    final isSeen =
        _told!.value > 0 && (layer.clock.value > 0 || _layers.length > 1);
    // Words that go because the sign stays alone fade where they are.
    final stays = layer.page.scene.isAlone && isSeen && !_isAtOnce;
    place.show(
      height,
      layer.page.scene,
      _corner,
      atOnce: _isAtOnce,
      keepsSheet: stays,
      isUnseen: !isSeen,
    );
    if (stays) return;
    if (_footOf(layer) case final foot?) {
      // A button that comes back is where it belongs.
      final comes = _buttonShown!.value == 0;
      _motion.send(
        _foot!,
        foot,
        atOnce:
            _isAtOnce || comes || !isSeen && place.isPlain || place.isReduced,
      );
    }
  }

  /// See [_foot]. The button stays on the sheet while longer text scrolls.
  double? _footOf(_Layer layer) {
    final top = layer.buttonTop;
    final height = layer.height;
    if (top == null || height == null) return null;
    final foot = height - top - _buttonHeight;
    return layer.page.isReadFirst ? foot : math.max(foot, _least);
  }

  /// The least below the button.
  double get _least => _place!.room.keyboard > 0
      ? 14
      : _place!.room.isFlush
      ? math.max(20, _place!.room.bottom + 8)
      : 24;

  /// The button keeps its distance to the lower edge of the sheet while that
  /// moves. What stands below the button goes with it.
  double _shiftBelow(_Layer layer) {
    final height = layer.height;
    final foot = layer == _now ? _footOf(layer) : null;
    if (height == null || foot == null) return 0;
    return _place!.rect.height - height - (_foot!.value - foot);
  }

  void _onHeight(_Layer layer, double height) {
    layer.height = height;
    if (layer == _now && height != _seenAt) {
      _seenAt = height;
      _seeField();
    }
    if (layer == _next) {
      _hold();
    } else {
      _aim(layer);
    }
  }

  /// The height for which the field was last brought into view.
  double _seenAt = 0;

  /// The button lies on longer text. So a field that has the keyboard moves
  /// above it, with what stands below the field.
  void _seeField() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _place == null) return;
      final focus = FocusManager.instance.primaryFocus?.context;
      final view = _now.measured.currentContext?.findRenderObject();
      final top = _now.buttonTop;
      final height = _now.height;
      if (focus == null ||
          focus.findAncestorStateOfType<_AppSheetState>() != this ||
          view is! RenderBox ||
          top == null ||
          height == null ||
          !_now.scroll.hasClients) {
        return;
      }
      final position = _now.scroll.position;
      if (_now.page.isReadFirst &&
          _button.currentContext != null &&
          focus.findAncestorWidgetOfExactType<_MeasuredBox>()?.key == _button) {
        return position.jumpTo(position.maxScrollExtent);
      }
      RenderBox? field;
      var isKey = false;
      focus.visitAncestorElements((element) {
        if (element.widget is AppTextField || element.widget is AppKeyField) {
          field = element.findRenderObject() as RenderBox?;
          isKey = element.widget is AppKeyField;
        }
        return field == null;
      });
      if (field == null) return;
      final place =
          field!.localToGlobal(Offset.zero, ancestor: view) & field!.size;
      final end = _now.page.isReadFirst
          ? height
          : math.min(top, height - _least - _buttonHeight) - 8;
      // A key that is higher than the room shows the group that is typed.
      // Any other field begins at the top then, and its hint goes on below.
      if (isKey && place.height > end - 28) return;
      final hidden = math.min(place.bottom - end, place.top - 28);
      if (hidden <= 0) return;
      final to = (position.pixels + hidden).clamp(
        0.0,
        position.maxScrollExtent,
      );
      final duration = AppTheme.of(context).duration(AppDurations.fast);
      if (duration == Duration.zero) {
        position.jumpTo(to);
      } else {
        unawaited(
          position.animateTo(to, duration: duration, curve: Curves.easeOut),
        );
      }
    });
  }

  void _onScroll(_Layer layer) {
    if (layer != _now) return;
    if (_footOf(layer) case final foot?) {
      _motion.shift(_foot!, foot);
    }
  }

  // The way back.

  void _back() {
    if (_next != null) {
      // A finger has let the page go already: that step counts too.
      final isOut = !_isHeld && _way!.target == 1;
      _letGo();
      if (isOut && widget.pages.length > 2) widget.onBack?.call();
    }
    if (_canGoBack) return widget.onBack!();
    if (widget.pages.length == 1) widget.onLeave?.call();
  }

  /// How far a finger has to go for the whole way.
  double get _extent => math.min(_place!.room.size.width, 480);

  double get _edgeWidth {
    final safe = MediaQuery.paddingOf(context);
    return swipeEdge +
        (Directionality.of(context) == TextDirection.ltr
            ? safe.left
            : safe.right);
  }

  void _onDown(PointerDownEvent event) {
    final isFinger = switch (event.kind) {
      PointerDeviceKind.touch ||
      PointerDeviceKind.stylus ||
      PointerDeviceKind.invertedStylus => true,
      _ => false,
    };
    if (!isFinger || !_canGoBack || _isHeld) return;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    // What a finger has set in motion can be caught anywhere.
    final catches = _next != null;
    if (!catches) {
      final box = context.findRenderObject()! as RenderBox;
      final x = box.globalToLocal(event.position).dx;
      final system = MediaQuery.systemGestureInsetsOf(context);
      if ((isLtr ? system.left : system.right) > 0) return;
      if ((isLtr ? x : box.size.width - x) > _edgeWidth) return;
    }
    _isTouch = true;
    _swipe
      ..towards = isLtr ? AxisDirection.right : AxisDirection.left
      ..catches = catches
      ..addPointer(event);
  }

  void _onTrackpad(PointerPanZoomStartEvent event) {
    if (!_canGoBack || _isHeld) return;
    _isTouch = false;
    _swipe
      ..towards = Directionality.of(context) == TextDirection.ltr
          ? AxisDirection.right
          : AxisDirection.left
      ..catches = false
      ..addPointerPanZoom(event);
  }

  void _onStart() {
    if (!_canGoBack) return;
    if (_next != null) {
      _way!.jump(_way!.value.clamp(0, 1));
      return setState(() => _isHeld = true);
    }
    final page = widget.pages[widget.pages.length - 2];
    final known = _layers.where((l) => l.page.key == page.key).firstOrNull;
    final next = known ?? _Layer(page, _motion);
    setState(() {
      _drop((layer) => layer != _now && layer != next);
      if (known == null) _layers.insert(0, next);
      next
        ..page = page
        ..isGoing = true
        ..shown.jump(0)
        ..clock.jump(1);
      _next = next;
      _isHeld = true;
      _isMarked = false;
      _way!.jump(0);
    });
    if (next.height != null) _hold();
  }

  /// Once the page to go back to has its height, every number has two ends.
  void _hold() {
    final next = _next;
    if (next == null || _motion.held.isNotEmpty) return;
    final place = _place!;
    final ends = place.ends(next.height!, next.page.scene, _corner);
    _motion.held = {
      for (final MapEntry(key: moving, value: to) in ends.entries)
        moving: (moving.value, to),
      if (_footOf(next) case final foot?) _foot!: (_foot!.value, foot),
      _buttonShown!: (_buttonShown!.value, next.page.button == null ? 0 : 1),
    };
    _drive();
  }

  void _drive() {
    final way = _way!.value.clamp(0.0, 1.0);
    // The words change over in the first and the last third of the way.
    _now.shown.jump((1 - way * 2.4).clamp(0, 1));
    _next!.shown.jump(((way - 0.45) / 0.45).clamp(0, 1));
    _motion.drive(way);
  }

  void _onUpdate(double pixels) =>
      _moveTo((_way?.value ?? 0) + pixels / _extent);

  void _moveTo(double way) {
    if (!_isHeld) return;
    _way!.jump(way.clamp(0, 1));
    _drive();
    if (_isTouch && !_isMarked && _way!.value > swipeThreshold) {
      _isMarked = true;
      AppHaptics.of(context).mark();
    }
  }

  void _onEnd(double velocity) => _release(
    isBack: _isHeld && swipeCounts(_way!.value, velocity / _extent),
    velocity: velocity / _extent,
  );

  void _onCancel() => _release(isBack: false);

  void _release({required bool isBack, double velocity = 0}) {
    if (!_isHeld) return;
    _isHeld = false;
    final way = _way!;
    final to = isBack && _canGoBack ? 1.0 : 0.0;
    if (_place!.isReduced) {
      way.jump(to);
    } else {
      way
        ..target = to
        ..velocity = velocity;
    }
    if (way.isStill) return _onReleased();
    _motion.wake();
  }

  /// The numbers are where the finger has sent them.
  void _onReleased() {
    final isBack = _way!.value == 1;
    if (isBack && _canGoBack) {
      _drive();
      // If the page has to stay after all, it comes back.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) {
          if (!mounted || _next == null) return;
          _letGo();
          _comeBack();
        })
        ..scheduleFrame();
      return widget.onBack!();
    }
    _letGo();
    _comeBack();
    setState(() => _drop((l) => l.isGoing && l.shown.value == 0));
  }

  void _comeBack() {
    _motion.send(_now.shown, 1);
    _motion.send(_buttonShown!, _now.page.button == null ? 0 : 1);
    _aim(_now);
  }

  /// Nothing is held any more. What was led here goes on by itself.
  void _letGo() {
    _motion.held = const {};
    _way!.jump(0);
    _isHeld = false;
    _next = null;
  }

  // The preview of Android.

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent ||
        !(ModalRoute.isCurrentOf(context) ?? true) ||
        !_canGoBack) {
      return false;
    }
    _isTouch = false;
    _onStart();
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      _moveTo(backEvent.progress);

  @override
  void handleCommitBackGesture() => _release(isBack: true);

  @override
  void handleCancelBackGesture() => _onCancel();

  // What is seen.

  @override
  Widget build(BuildContext context) {
    // Alone, as in a test of one screen, it brings its place along.
    if (_place == null) {
      return AppPlace(
        child: AppSheet(
          pages: widget.pages,
          onBack: widget.onBack,
          onLeave: widget.onLeave,
          backCorner: widget.backCorner,
        ),
      );
    }
    final place = _place!;
    _isAtOnce =
        place.fit(AppPlaceState.roomAround(context)) &&
        place.guest == PlaceGuest.sheet &&
        _now.height != null;
    if (_isAtOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _isAtOnce = false);
    }
    _aim(_now);
    final hasWayBack =
        _canGoBack || widget.pages.length == 1 && widget.onLeave != null;
    return PopScope(
      canPop: !hasWayBack && widget.pages.length == 1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Actions(
        actions: {if (hasWayBack) DismissIntent: _BackAction(_back)},
        child: Listener(
          // Two fingers count beside the sheet too.
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onDown,
          onPointerPanZoomStart: _onTrackpad,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                clipper: _SheetShape(place),
                // In the order in which it is read: the button stands
                // between the text and the other ways.
                child: Visibility.maintain(
                  visible: !_isLeft,
                  child: FocusTraversalGroup(
                    child: Flow(
                      delegate: _SheetFlow(this, _motion),
                      children: [
                        for (final layer in _layers) _buildLayer(layer),
                        _buildEdge(atTop: true),
                        _buildEdge(atTop: false),
                        _buildButton(),
                      ],
                    ),
                  ),
                ),
              ),
              if (MediaQuery.highContrastOf(context) && !_isPlain)
                IgnorePointer(
                  child: CustomPaint(
                    painter: _SheetEdge(
                      place,
                      AppTheme.of(context).colors.text,
                    ),
                  ),
                ),
              _buildCorner(),
              if (_canGoBack)
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  width: _edgeWidth,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: _onDown,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCorner() {
    final theme = AppTheme.of(context);
    final padding = MediaQuery.paddingOf(context);
    final shows = widget.pages.length > 1 && widget.backCorner != null;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: IgnorePointer(
        ignoring: !shows,
        child: ExcludeSemantics(
          excluding: !shows,
          child: ExcludeFocus(
            excluding: !shows,
            child: AnimatedOpacity(
              opacity: shows ? 1 : 0,
              duration: AppDurations.fast,
              child: Padding(
                padding: EdgeInsets.only(
                  left: padding.left,
                  right: padding.right,
                ),
                child: AppWindowRow(
                  padding: const EdgeInsetsDirectional.only(start: 14)
                      .resolve(Directionality.of(context)),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colors.dialog,
                      shape: BoxShape.circle,
                      boxShadow: theme.shadow(theme.colors.floatingShadow),
                    ),
                    child: widget.backCorner?.call(_canGoBack ? _back : null),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLayer(_Layer layer) {
    final theme = AppTheme.of(context);
    final page = layer.page;
    final isNow = layer == _now;
    final room = _place!.room;
    final isPlain = page.scene.isPlain;
    final isTight = room.keyboard > 0 && room.isFlush;
    final align = isPlain ? TextAlign.center : null;
    var index = 0;
    Widget word(Widget child) =>
        FadeTransition(opacity: _WordFade(layer, index++), child: child);
    final button = page.button;
    final top = isTight ? 22.0 : _side;
    final content = Padding(
      padding: EdgeInsets.fromLTRB(_side, top, _side, _least),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          word(
            Focus(
              focusNode: layer.heading,
              child: Semantics(
                header: true,
                child: Text(
                  page.title,
                  textAlign: align,
                  style: theme.text(
                    isPlain
                        ? AppTextSizes.heading
                        : isTight
                        ? AppTextSizes.large
                        : AppTextSizes.display,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          if (page.text case final text?) ...[
            const SizedBox(height: 8),
            word(
              Text(
                text,
                textAlign: align,
                style: theme.text(
                  isTight || isPlain ? AppTextSizes.body : AppTextSizes.title,
                  color: theme.colors.textMuted,
                ),
              ),
            ),
          ],
          if (page.children.isNotEmpty) SizedBox(height: isTight ? 14 : 20),
          for (final child in page.children) word(child),
          if (button != null) ...[
            SizedBox(height: isTight ? 14 : 22),
            KeyedSubtree(
              key: layer.gap,
              // Where the button is read: before the ways below it.
              child: Semantics(
                container: isNow,
                traversalParentIdentifier: isNow ? _button : null,
                child: AppButton.wideRoom(
                  context,
                  button.label,
                  hasLeading: button.busy,
                ),
              ),
            ),
          ],
          if (page.below.isNotEmpty)
            _WithButton(
              motion: _motion,
              shift: () => _shiftBelow(layer),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 6),
                  for (final child in page.below) word(child),
                ],
              ),
            ),
        ],
      ),
    );
    return RepaintBoundary(
      key: ValueKey(layer),
      child: IgnorePointer(
        ignoring: !isNow || _isFresh || _next != null || page.scene.isAlone,
        child: ExcludeSemantics(
          excluding: !isNow,
          child: ExcludeFocus(
            // The one that goes keeps the keyboard until the next one has it.
            excluding: !isNow && _now.heading.context != null,
            child: _MeasuredBox(
              key: layer.measured,
              onHeight: (height) => _onHeight(layer, height),
              child: NotificationListener<ScrollUpdateNotification>(
                onNotification: (_) {
                  _onScroll(layer);
                  return false;
                },
                child: CoveredBelow(
                  height: () => page.isReadFirst ? 0 : _buttonHeight + _least,
                  child: SingleChildScrollView(
                    controller: layer.scroll,
                    child: content,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Longer text goes away below the title and below the button.
  Widget _buildEdge({required bool atTop}) {
    final colors = AppTheme.of(context).colors;
    return AppScrollEdge(
      atTop: atTop,
      covered: atTop ? 8 : _buttonHeight + _least + 6,
      fade: _SheetFlow.fade,
      ground: _isPlain ? colors.window : colors.dialog,
    );
  }

  Widget _buildButton() {
    final button =
        _now.page.button ??
        _layers.map((l) => l.page.button).nonNulls.lastOrNull;
    if (button == null) return const SizedBox();
    final isThere = _now.page.button != null;
    return ExcludeSemantics(
      excluding: !isThere,
      child: ExcludeFocus(
        excluding: !isThere,
        child: IgnorePointer(
          ignoring:
              !isThere || _isFresh || _next != null || _now.page.scene.isAlone,
          child: _MeasuredBox(
            key: _button,
            onHeight: (height) {
              if (_buttonHeight == height) return;
              _buttonHeight = height;
              _aim(_now);
            },
            child: Semantics(
              container: true,
              traversalChildIdentifier: _button,
              child: AppButton(
                label: button.label,
                kind: button.kind,
                busy: button.busy,
                focusNode: button.focusNode,
                isWide: true,
                onPressed: button.onPressed,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Cuts everything on the sheet off at its edge.
class _SheetShape extends CustomClipper<RRect> {
  _SheetShape(this.place) : super(reclip: place.motion);

  final AppPlaceState place;

  @override
  RRect getClip(Size size) => place.shape;

  @override
  bool shouldReclip(_SheetShape old) => place != old.place;
}

/// Puts the pages, the edges and the button on the sheet, wherever it is, by
/// drawing them elsewhere. Nothing is laid out while it moves.
class _SheetFlow extends FlowDelegate {
  _SheetFlow(this.state, MovingGroup motion) : super(repaint: motion);

  final _AppSheetState state;

  /// Of an edge at which text goes on.
  static const fade = 18.0;

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) {
    final room = state._place!.room;
    final isButton = i == state._layers.length + 2;
    return BoxConstraints.tightFor(
      width: room.sheetWidth - (isButton ? 2 * state._side : 0),
    ).copyWith(
      maxHeight: isButton
          ? double.infinity
          : state._isPlain
          ? room.maxPlainHeight
          : room.maxHeight,
    );
  }

  @override
  void paintChildren(FlowPaintingContext context) {
    final layers = state._layers;
    final sheet = state._place!.rect;
    final settled = state._place!.settled * state._told!.value;
    void paint(int i, double y, {double x = 0, double opacity = 1}) =>
        context.paintChild(
          i,
          transform: Matrix4.translationValues(
            sheet.left + x,
            sheet.top + y,
            0,
          ),
          opacity: opacity.clamp(0, 1) * settled,
        );
    for (var i = 0; i < layers.length; i++) {
      paint(i, 0);
    }
    final now = state._now;
    if (now.scroll.hasClients && now.scroll.position.hasPixels) {
      paint(layers.length, 0, opacity: now.scroll.offset / 16);
    }
    final foot = state._foot!.value;
    final shown = state._buttonShown!.value;
    final button = context.getChildSize(layers.length + 2)!.height;
    if (now.page.isReadFirst) {
      if (now.scroll.hasClients && now.scroll.position.hasContentDimensions) {
        paint(
          layers.length + 1,
          // Only the part that fades.
          sheet.height - fade,
          opacity: now.scroll.position.extentAfter / 16,
        );
      }
    }
    // How much text lies below the button.
    else if (now.height case final height?) {
      if (now.buttonTop case final top?) {
        final hidden = top + button - (height - state._least);
        if (hidden > 0) {
          paint(
            layers.length + 1,
            sheet.height - context.getChildSize(layers.length + 1)!.height,
            opacity: hidden / 16 * shown,
          );
        }
      }
    }
    if (shown > 0) {
      paint(
        layers.length + 2,
        sheet.height - foot - button,
        x: state._side,
        opacity: shown,
      );
    }
  }

  @override
  bool shouldRelayout(_SheetFlow old) => true;

  @override
  bool shouldRepaint(_SheetFlow old) => true;
}

/// The edge of the sheet, for high contrast.
class _SheetEdge extends CustomPainter {
  _SheetEdge(this.place, this.color) : super(repaint: place.motion);

  final AppPlaceState place;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRRect(
    place.shape.deflate(1),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color,
  );

  @override
  bool shouldRepaint(_SheetEdge old) => color != old.color;
}

/// Draws [child] further down or up without another layout.
class _WithButton extends SingleChildRenderObjectWidget {
  const _WithButton({
    required this.motion,
    required this.shift,
    required super.child,
  });

  final MovingGroup motion;
  final ValueGetter<double> shift;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWithButton(motion, shift);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderWithButton renderObject,
  ) => renderObject.shift = shift;
}

class _RenderWithButton extends RenderProxyBox {
  _RenderWithButton(this.motion, this.shift);

  final MovingGroup motion;
  ValueGetter<double> shift;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    motion.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    motion.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      super.paint(context, offset.translate(0, shift()));

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintOffset(
        offset: Offset(0, shift()),
        position: position,
        hitTest: (result, place) =>
            super.hitTestChildren(result, position: place),
      );

  @override
  void applyPaintTransform(RenderObject child, Matrix4 transform) =>
      transform.translateByDouble(0, shift(), 0, 1);
}

/// How clear one word of a page is.
class _WordFade extends Animation<double> {
  _WordFade(this.layer, this.index);

  final _Layer layer;
  final int index;

  @override
  double get value => layer.word(index);

  @override
  AnimationStatus get status =>
      value == 1 ? AnimationStatus.completed : AnimationStatus.forward;

  @override
  void addListener(VoidCallback listener) => layer.motion.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      layer.motion.removeListener(listener);

  // Whoever draws a word asks for its value in every frame.
  @override
  void addStatusListener(AnimationStatusListener listener) {}

  @override
  void removeStatusListener(AnimationStatusListener listener) {}
}

/// Tells its height while it is laid out, before anything is drawn.
class _MeasuredBox extends SingleChildRenderObjectWidget {
  const _MeasuredBox({super.key, required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasured(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasured renderObject) =>
      renderObject.onHeight = onHeight;
}

class _RenderMeasured extends RenderProxyBox {
  _RenderMeasured(this.onHeight);

  ValueChanged<double> onHeight;

  @override
  void performLayout() {
    super.performLayout();
    onHeight(size.height);
  }
}

/// Esc, unless it ends the writing of a character.
class _BackAction extends DismissAction {
  _BackAction(this.back);

  final VoidCallback back;

  @override
  bool isEnabled(DismissIntent intent) {
    final field = primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final composing = field?.textEditingValue.composing;
    return composing == null || !composing.isValid || composing.isCollapsed;
  }

  @override
  void invoke(DismissIntent intent) => back();
}

/// The sign of the app alone, as `AppCover` has it, while there is nothing to
/// ask or nothing may be seen. At once, whatever was there.
class AppPlaceAlone extends StatefulWidget {
  const AppPlaceAlone({super.key});

  @override
  State<AppPlaceAlone> createState() => _AppPlaceAloneState();
}

class _AppPlaceAloneState extends State<AppPlaceAlone> {
  bool _isNew = true;

  @override
  Widget build(BuildContext context) {
    final place = AppPlace.maybeOf(context);
    if (place == null) return const SizedBox.expand();
    if (place.fit(AppPlaceState.roomAround(context)) || _isNew) {
      _isNew = false;
      place
        ..guest = PlaceGuest.nobody
        ..clear();
    }
    return const SizedBox.expand();
  }
}

/// The chats, for which the sheet has become the ground. When they follow a
/// page, the sheet grows until it is where they begin, and only then they come
/// into view. After the lock they come at once while the sign goes. After that
/// the place is still or, below them, not drawn at all.
class AppSheetOpened extends StatefulWidget {
  const AppSheetOpened({
    super.key,
    required this.scene,
    required this.isSplit,
    required this.hidesScene,
    this.isMoment = false,
    required this.child,
  });

  final AppPlaceScene scene;

  /// The chats have a list at the side. Otherwise they fill the window.
  final bool isSplit;

  /// Something opaque lies over the whole place.
  final bool hidesScene;

  /// The first time: for a moment the landscape stands alone.
  final bool isMoment;
  final Widget child;

  @override
  State<AppSheetOpened> createState() => _AppSheetOpenedState();
}

class _AppSheetOpenedState extends State<AppSheetOpened> {
  AppPlaceState? _place;
  SteadyMoving? _content;
  SteadyMoving? _moment;
  bool _isUsable = false;

  /// They follow the lock.
  bool _isUnlocked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final place = AppPlace.maybeOf(context);
    if (place == null || place == _place) return;
    _place = place;
    final motion = place.motion;
    final follows = place.guest == PlaceGuest.sheet;
    _isUnlocked = follows && place.isPlain;
    place
      ..beginChange()
      ..guest = PlaceGuest.chats;
    _isUsable = !follows || place.isReduced;
    _content = motion.add(SteadyMoving(follows ? 0 : 1, AppDurations.base));
    if (_isUsable) motion.send(_content!, 1);
    // Beside a list the landscape is seen anyway.
    final waits =
        follows &&
        widget.isMoment &&
        !widget.isSplit &&
        !_isUnlocked &&
        !place.isReduced;
    _moment = motion.add(SteadyMoving(waits ? 1 : 0, AppDurations.moment));
    if (waits) motion.send(_moment!, 0);
    motion.onStep.add(_onStep);
  }

  @override
  void dispose() {
    if (_place case final place?) {
      place.motion
        ..onStep.remove(_onStep)
        ..remove(_content!)
        ..remove(_moment!);
    }
    super.dispose();
  }

  void _onStep() {
    final place = _place!;
    if (_moment!.isStill && _isUsable == false && _content!.target == 0) {
      _open();
      if (place.hasOpened) {
        setState(() => _isUsable = true);
        // The sign goes first, so that it hardly lies among the chats.
        if (_isUnlocked) _content!.delay = AppPlaceState.signGoes;
        place.motion.send(_content!, 1);
      }
    }
    _cover();
  }

  void _open({bool atOnce = false}) {
    final theme = AppTheme.of(context);
    _place!.open(
      widget.scene,
      isSplit: widget.isSplit,
      corner: theme.radius(AppRadii.xl).topLeft.x,
      ground: widget.isSplit ? theme.colors.pane : theme.colors.window,
      hidesScene: widget.hidesScene,
      atOnce: atOnce,
    );
  }

  void _cover() => _place!.cover(
    isCovered: widget.hidesScene && _isUsable && _content!.value == 1,
  );

  /// Nobody has to wait for a picture.
  void _skip() {
    if (_moment!.isStill) return;
    _moment!.jump(0);
    _place!.motion.wake();
  }

  @override
  Widget build(BuildContext context) {
    final place = _place;
    if (place == null) return widget.child;
    // Not by a [LayoutBuilder]: the chats below measure themselves and have to
    // be built before anything is laid out.
    final isNew = place.fit(AppPlaceState.roomAround(context));
    if (_moment!.isStill) {
      _open(atOnce: isNew || _isUsable && _content!.value == 1);
    } else {
      place.standBack(widget.scene);
    }
    _cover();
    return Listener(
      behavior: _isUsable
          ? HitTestBehavior.deferToChild
          : HitTestBehavior.opaque,
      onPointerDown: (_) => _skip(),
      child: IgnorePointer(
        ignoring: !_isUsable,
        child: FadeTransition(
          opacity: _ContentFade(place.motion, _content!),
          alwaysIncludeSemantics: true,
          child: widget.child,
        ),
      ),
    );
  }
}

class _ContentFade extends Animation<double> {
  _ContentFade(this.motion, this.moving);

  final MovingGroup motion;
  final Moving moving;

  @override
  double get value => Curves.easeOut.transform(moving.value);

  @override
  AnimationStatus get status =>
      value == 1 ? AnimationStatus.completed : AnimationStatus.forward;

  @override
  void addListener(VoidCallback listener) => motion.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => motion.removeListener(listener);

  @override
  void addStatusListener(AnimationStatusListener listener) {}

  @override
  void removeStatusListener(AnimationStatusListener listener) {}
}
