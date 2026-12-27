// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../scene/moving.dart';
import '../scene/place_room.dart';
import '../scene/scene_painter.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../window/app_window_frame.dart';
import 'app_scene_card.dart';

/// Where the fox looks while a page is shown.
enum AppFoxLook {
  /// At whoever sits there.
  ahead,

  /// At the sheet.
  sheet,

  /// At the sheet, with its head on one side: something has to be compared.
  curious,
}

/// What the landscape shows with a page.
@immutable
final class AppPlaceScene {
  const AppPlaceScene({
    this.lanes = const [false, false, false, false],
    this.look = AppFoxLook.sheet,
    this.isAsleep = false,
    this.isShy = false,
  });

  /// Which of the four lanes of the tail have their colour. Each stands for one thing that
  /// is done, so any of them can be missing.
  final List<bool> lanes;
  final AppFoxLook look;

  /// Everything is locked.
  final bool isAsleep;

  /// Keeps its eyes shut, because somebody types what nobody may see.
  final bool isShy;

  int get _done => lanes.where((isDone) => isDone).length;
}

/// The place in which everything between the first start and the chats happens,
/// and the lock too: one landscape and one sheet that stay while the pages in
/// them change. It lies below the app and draws both; what is written on the
/// sheet belongs to `AppSheet`, so it goes with the part of the app it is from.
///
/// Nothing moves here, and no frame is drawn, unless something changes.
class AppPlace extends StatefulWidget {
  const AppPlace({super.key, required this.child});

  final Widget child;

  static AppPlaceState? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PlaceScope>()?.place;

  @override
  State<AppPlace> createState() => AppPlaceState();
}

/// What was in the place last. The next one takes over from whatever can be
/// seen at that moment.
enum PlaceGuest { nobody, sheet, chats }

/// Only for `AppSheet` and `AppSheetOpened`.
class AppPlaceState extends State<AppPlace>
    with SingleTickerProviderStateMixin {
  late final MovingGroup motion = MovingGroup(this);

  static final double _soft = AppSprings.soft.response;
  static final double _drift = AppSprings.drift.response;

  SpringMoving _spring(double value, {double? response, double near = 0.1}) =>
      motion.add(SpringMoving(value, response: response ?? _soft, near: near));
  SteadyMoving _steady(double value, Duration duration) =>
      motion.add(SteadyMoving(value, duration));

  // The sheet. Its corners are in pixels; [tone] is 1 once it is the ground of
  // the chats.
  late final left = _spring(0);
  late final top = _spring(0);
  late final width = _spring(0);
  late final height = _spring(0);
  late final upper = _spring(0);
  late final lower = _spring(0);
  late final tone = _steady(0, AppDurations.base);
  late final presence = _steady(0, AppDurations.fast);

  // The two cameras.
  late final _awake = [
    for (final near in [0.05, 0.05, 0.0001])
      _spring(1, response: _drift, near: near),
  ];
  late final _asleep = [
    for (final near in [0.05, 0.05, 0.0001])
      _spring(1, response: _drift, near: near),
  ];

  // The fox, the sky and the lanes.
  late final sleep = _steady(1, AppDurations.wake);
  late final _lids = _steady(0, AppDurations.press);
  late final _turn = _spring(0, response: _drift, near: 0.01);
  late final _nod = _spring(0, response: _drift, near: 0.01);
  late final _lookX = _spring(0, near: 0.05);
  late final _lookY = _spring(0, near: 0.05);
  late final _glow = _steady(0, AppDurations.glow);
  late final _morning = _steady(0, AppDurations.glow);
  late final _lanes = [
    for (var i = 0; i < 4; i++) _steady(0, AppDurations.draw),
  ];

  /// Run down from 1 to 0, once each time.
  late final _blink = _steady(0, AppDurations.fast);
  late final _twitch = _steady(0, AppDurations.slow);

  /// What takes over with reduced motion: from [_before] to what is now.
  late final _cut = _steady(1, AppDurations.fast);
  _Look? _before;

  PlaceRoom room = const PlaceRoom(size: Size(1, 1));
  PlaceGuest guest = PlaceGuest.nobody;
  bool _isPlaced = false;

  /// The chats hide everything here.
  bool _isCovered = false;
  bool _isReduced = false;
  bool _isShy = false;

  /// Of the chats, which the sheet becomes.
  Color? _chats;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isReduced = AppTheme.of(context).reduceMotion;
  }

  @override
  void initState() {
    super.initState();
    // Every number exists from the start, so that one clock moves all.
    [left, top, width, height, upper, lower, tone, presence];
    [_awake, _asleep, sleep, _lids, _turn, _nod, _lookX, _lookY];
    [_glow, _morning, _lanes, _blink, _twitch, _cut];
    motion.onStep.add(_onStep);
  }

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  bool get isReduced => _isReduced;
  bool get isCovered => _isCovered;

  /// While it moves, the sheet is here.
  Rect get rect =>
      Rect.fromLTWH(left.value, top.value, width.value, height.value);

  bool _comesFromChats = false;

  /// How much of the words is seen on a sheet that comes out of the chats, from
  /// 0 to 1. It is narrower than they are at first, and much higher: they wait
  /// until it has nearly its own shape, or they would be cut.
  double get settled {
    if (!_comesFromChats) return 1;
    final way = math.max(
      (width.value - width.target).abs() / 16,
      (height.value - height.target).abs() / 48,
    );
    if (way < 0.05) _comesFromChats = false;
    return (1 - way).clamp(0, 1);
  }

  RRect get shape => RRect.fromRectAndCorners(
    rect,
    topLeft: Radius.circular(math.max(0, upper.value)),
    topRight: Radius.circular(math.max(0, upper.value)),
    bottomLeft: Radius.circular(math.max(0, lower.value)),
    bottomRight: Radius.circular(math.max(0, lower.value)),
  );

  /// Called while widgets are built. True if everything has to be there at
  /// once, because the window has another size.
  bool fit(PlaceRoom next) {
    final before = room;
    if (next == before) return false;
    room = next;
    if (next.size != before.size || next.isLtr != before.isLtr) return true;
    // The sheet stands on the keyboard and moves together with it.
    final up = before.keyboard - next.keyboard;
    if (!next.isWide && !motion.held.containsKey(top)) {
      top
        ..value += up
        ..target += up;
    }
    return false;
  }

  void _go(Moving moving, double to, {bool atOnce = false}) =>
      motion.send(moving, to, atOnce: atOnce || _isReduced || !_isPlaced);

  /// With reduced motion, everything that changes now fades over from what is
  /// seen.
  void beginChange() {
    if (!_isReduced || !_isPlaced || _isCovered) return;
    _before = _now();
    _cut.jump(0);
    motion.send(_cut, 1);
  }

  /// Where the numbers for the sheet at [to] and for [scene] have to be, for
  /// a finger that goes there.
  Map<Moving, double> ends(Rect to, AppPlaceScene scene, double corner) => {
    left: to.left,
    top: to.top,
    width: to.width,
    height: to.height,
    upper: corner,
    lower: room.isFlush ? 0 : corner,
    ..._sceneEnds(scene, room.awake(to, step: scene._done), room.asleep(to)),
    for (final (i, lane) in _lanes.indexed) lane: scene.lanes[i] ? 1 : 0,
  };

  Map<Moving, double> _sceneEnds(
    AppPlaceScene scene,
    SceneCamera awake,
    SceneCamera asleep, {
    double? glow,
  }) {
    // On a phone the sheet lies below the fox, else beside it.
    final aside = room.isWide ? (room.isLtr ? 1.0 : -1.0) : 0.0;
    final (turn, nod, look) = switch (scene.look) {
      AppFoxLook.ahead => (0.0, 0.0, Offset.zero),
      AppFoxLook.sheet => (
        3 * aside,
        room.keyboard > 0 ? 6.0 : 4.0,
        Offset(14 * aside, room.isWide ? 6 : 12),
      ),
      AppFoxLook.curious => (-5.0, 0.0, Offset(12 * aside, 4)),
    };
    return {
      _awake[0]: awake.x,
      _awake[1]: awake.y,
      _awake[2]: awake.scale,
      _asleep[0]: asleep.x,
      _asleep[1]: asleep.y,
      _asleep[2]: asleep.scale,
      _turn: turn,
      _nod: nod,
      _lookX: look.dx,
      _lookY: look.dy,
      _glow: glow ?? const [0.1, 0.2, 0.34, 0.5, 0.7][scene._done],
    };
  }

  /// Sends the sheet to [to] and the landscape to [scene].
  void show(
    Rect to,
    AppPlaceScene scene,
    double corner, {
    bool atOnce = false,
  }) {
    final wasCovered = _isCovered;
    _comesFromChats = !atOnce && (_comesFromChats || tone.target == 1);
    if (_isCovered) {
      // The sheet comes out of the chats, whatever happened below them.
      _isCovered = false;
      _stand();
    }
    final isFirst = !_isPlaced;
    if (isFirst) {
      _isPlaced = true;
      final from = room.away;
      left.jump(from.left);
      top.jump(from.top);
      width.jump(from.width);
      height.jump(from.height);
      upper.jump(corner);
      lower.jump(room.isFlush ? 0 : corner);
      presence.jump(0);
    }
    final isSceneAtOnce = atOnce || isFirst || wasCovered;
    if (isSceneAtOnce) sleep.jump(scene.isAsleep ? 1 : 0);
    final sheet = {left, top, width, height, upper, lower};
    for (final MapEntry(key: moving, value: end) in ends(
      to,
      scene,
      corner,
    ).entries) {
      if (_lanes.contains(moving) || _keepsStill(moving, scene.isAsleep)) {
        continue;
      }
      _go(
        moving,
        end,
        atOnce: sheet.contains(moving)
            ? atOnce
            : isSceneAtOnce || _isUnseen(moving, scene.isAsleep),
      );
    }
    _go(tone, 0, atOnce: atOnce);
    _go(presence, 1, atOnce: atOnce);
    _go(_morning, 0, atOnce: isSceneAtOnce);
    _go(sleep, scene.isAsleep ? 1 : 0, atOnce: isSceneAtOnce);
    _colour(scene, atOnce: isSceneAtOnce);
    _shut(isShy: scene.isShy, atOnce: isSceneAtOnce);
  }

  /// One fox fades into the other. The one that goes stays where it is, and
  /// the one that comes is where it belongs.
  bool _keepsStill(Moving camera, bool isAsleep) =>
      (isAsleep ? _awake : _asleep).contains(camera) &&
      sleep.value != (isAsleep ? 1 : 0);

  /// Whether [camera] shows the fox that comes, before anybody sees it.
  bool _isUnseen(Moving camera, bool isAsleep) =>
      (isAsleep ? _asleep : _awake).contains(camera) &&
      sleep.value == (isAsleep ? 0 : 1);

  /// Takes the sheet away and lets the fox sleep: nothing is open.
  void clear() {
    final from = room.away;
    show(from, const AppPlaceScene(isAsleep: true), 0, atOnce: true);
    presence.jump(0);
    motion.wake();
  }

  void _colour(AppPlaceScene scene, {required bool atOnce}) {
    var isNew = false;
    for (final (i, lane) in _lanes.indexed) {
      final to = scene.lanes[i] ? 1.0 : 0.0;
      if (to > lane.target && !atOnce && !_isReduced) {
        // Once the sheet is out of the way.
        if (lane.value == 0) lane.delay = 0.18;
        isNew = true;
      }
      _go(lane, to, atOnce: atOnce);
    }
    if (isNew && !scene.isAsleep) {
      _twitch
        ..jump(1)
        ..delay = 0.26;
      motion.send(_twitch, 0);
    }
  }

  void _shut({required bool isShy, required bool atOnce}) {
    _isShy = isShy;
    // A blink opens them again by itself.
    if (!isShy && !atOnce && !_blink.isStill) return;
    _go(_lids, isShy ? 1 : 0, atOnce: atOnce);
  }

  /// Another page: the fox notices it.
  void blink() {
    if (_isReduced || sleep.value > 0) return;
    _blink.jump(1);
    motion.send(_blink, 0);
    motion.send(_lids, 1);
  }

  void _onStep() {
    if (_blink.value <= 0.3 && _lids.target == 1 && !_isShy) {
      _lids.target = 0;
    }
  }

  // The chats.

  /// The part of the window that the chats begin in: all of it, or their list.
  Rect listRect({required bool isSplit}) {
    if (!isSplit) return Offset.zero & room.size;
    return Rect.fromLTWH(
      room.isLtr ? 10 : room.size.width - 318,
      10,
      308,
      room.size.height - 20,
    );
  }

  /// The sheet goes away downwards, and the whole landscape is seen once.
  void standBack(AppPlaceScene scene) {
    final away = room.away;
    _go(top, room.isWide ? away.top : room.size.height + 40);
    if (room.isWide) _go(presence, 0);
    _finish(scene, room.isWide ? null : room.open);
  }

  /// The sheet becomes the ground of the chats, or of their list.
  void open(
    AppPlaceScene scene, {
    required bool isSplit,
    required double corner,
    required Color ground,
    bool atOnce = false,
  }) {
    _chats = ground;
    final to = listRect(isSplit: isSplit);
    if (!_isPlaced) atOnce = true;
    _isPlaced = true;
    for (final (moving, end) in [
      (left, to.left),
      (top, to.top),
      (width, to.width),
      (height, to.height),
      (upper, isSplit ? corner : 0.0),
      (lower, isSplit ? corner : 0.0),
      (tone, 1.0),
      (presence, 1.0),
    ]) {
      _go(moving, end, atOnce: atOnce);
    }
    _finish(
      scene,
      isSplit ? room.beside(to, foot: AppSceneCard.room) : room.open,
      atOnce: atOnce,
    );
  }

  void _finish(AppPlaceScene scene, SceneCamera? awake, {bool atOnce = false}) {
    final sheet = rect;
    for (final MapEntry(key: moving, value: end) in _sceneEnds(
      scene,
      awake ?? room.awake(room.sheet(height.value)),
      room.asleep(sheet),
      glow: 1,
    ).entries) {
      if (_keepsStill(moving, false)) continue;
      _go(moving, end, atOnce: atOnce || _isUnseen(moving, false));
    }
    _go(_morning, 1, atOnce: atOnce);
    _go(sleep, 0, atOnce: atOnce);
    _colour(scene, atOnce: atOnce);
    _shut(isShy: false, atOnce: atOnce);
  }

  /// Whether the sheet is where the chats begin, as far as anybody sees.
  bool get hasOpened =>
      (top.value - top.target).abs() < 8 &&
      (left.value - left.target).abs() < 8 &&
      (width.value - width.target).abs() < 8;

  /// Whether the chats lie over everything here. Then nothing is drawn.
  void cover({required bool isCovered}) {
    if (_isCovered == isCovered) return;
    _isCovered = isCovered;
    if (isCovered) _stand();
    motion.wake();
  }

  /// Everything arrives where it is going.
  void _stand() {
    for (final moving in [
      left, top, width, height, upper, lower, tone, presence, //
      ..._awake, ..._asleep, ..._lanes, _glow, _morning, sleep, //
      _turn, _nod, _lookX, _lookY, _lids, _blink, _twitch, _cut,
    ]) {
      moving.jump(moving.target);
    }
  }

  SceneCamera _camera(List<Moving> at) =>
      (x: at[0].value, y: at[1].value, scale: math.max(0.01, at[2].value));

  /// Up, down past its place, and back.
  double get _ear {
    final t = 1 - _twitch.value;
    if (_twitch.isStill || _twitch.delay > 0) return 0;
    double part(double from, double to, double a, double b) =>
        a + (b - a) * Curves.easeInOut.transform((t - from) / (to - from));
    return t < 1 / 3
        ? part(0, 1 / 3, 0, -9)
        : t < 2 / 3
        ? part(1 / 3, 2 / 3, -9, 3)
        : part(2 / 3, 1, 3, 0);
  }

  _Look _now() => _Look(
    pose: ScenePose(
      awake: _camera(_awake),
      asleep: _camera(_asleep),
      lanes: [for (final lane in _lanes) lane.value],
      glow: _glow.value,
      morning: _morning.value,
      sleep: Curves.easeInOut.transform(sleep.value),
      lids: _lids.value,
      turn: _turn.value,
      nod: _nod.value,
      look: Offset(_lookX.value, _lookY.value),
      ear: _ear,
    ),
    sheet: shape,
    tone: tone.value,
    presence: presence.value,
  );

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return _PlaceScope(
      place: this,
      child: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: ExcludeSemantics(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _PlacePainter(
                    this,
                    isDark: theme.isDark,
                    sheet: theme.colors.dialog,
                    shadow: theme.shadow(theme.colors.sheetShadow),
                  ),
                ),
              ),
            ),
          ),
          widget.child,
        ],
      ),
    );
  }

  /// See [fit]. The place always fills the window.
  static PlaceRoom roomAround(BuildContext context) {
    final media = MediaQuery.of(context);
    return PlaceRoom(
      // A window that is still being made has no size.
      size: Size(
        math.max(240, media.size.width),
        math.max(240, media.size.height),
      ),
      top: math.max(media.padding.top, AppWindowSpace.of(context).top),
      bottom: media.viewPadding.bottom,
      keyboard: media.viewInsets.bottom,
      isLtr: Directionality.of(context) == TextDirection.ltr,
    );
  }
}

/// Everything that the place draws, at one moment.
final class _Look {
  const _Look({
    required this.pose,
    required this.sheet,
    required this.tone,
    required this.presence,
  });

  final ScenePose pose;
  final RRect sheet;
  final double tone;
  final double presence;
}

class _PlacePainter extends CustomPainter {
  _PlacePainter(
    this.place, {
    required this.isDark,
    required this.sheet,
    required this.shadow,
  }) : super(repaint: place.motion);

  final AppPlaceState place;
  final bool isDark;
  final Color sheet;
  final List<BoxShadow> shadow;

  void _paint(Canvas canvas, Size size, _Look look) {
    ScenePainter.of(isDark: isDark).paint(canvas, size, look.pose);
    if (look.presence == 0 || look.sheet.isEmpty) return;
    // A sheet at the lower edge goes on below the keyboard.
    final shape = look.sheet.blRadiusX == 0 && look.sheet.bottom < size.height
        ? RRect.fromRectAndCorners(
            Rect.fromLTRB(
              look.sheet.left,
              look.sheet.top,
              look.sheet.right,
              size.height,
            ),
            topLeft: look.sheet.tlRadius,
            topRight: look.sheet.trRadius,
          )
        : look.sheet;
    if (look.tone < 1) {
      for (final layer in shadow) {
        final paint = layer.toPaint();
        canvas.drawRRect(
          shape.shift(layer.offset).inflate(layer.spreadRadius),
          paint
            ..color = paint.color.withValues(
              alpha: paint.color.a * look.presence * (1 - look.tone),
            ),
        );
      }
    }
    final ground = Color.lerp(
      sheet,
      // Asked for now: it is known only when they are about to come.
      place._chats ?? sheet,
      look.tone,
    )!;
    canvas.drawRRect(
      shape,
      Paint()..color = ground.withValues(alpha: look.presence),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (place.isCovered) return;
    final cut = place._cut.value;
    final before = place._before;
    if (cut < 1 && before != null) {
      _paint(canvas, size, before);
      canvas.saveLayer(
        null,
        Paint()..color = const Color(0xFF000000).withValues(alpha: cut),
      );
      _paint(canvas, size, place._now());
      canvas.restore();
    } else {
      place._before = null;
      _paint(canvas, size, place._now());
    }
  }

  @override
  bool shouldRepaint(_PlacePainter old) =>
      isDark != old.isDark || sheet != old.sheet;
}

class _PlaceScope extends InheritedWidget {
  const _PlaceScope({required this.place, required super.child});

  final AppPlaceState place;

  @override
  bool updateShouldNotify(_PlaceScope old) => place != old.place;
}
