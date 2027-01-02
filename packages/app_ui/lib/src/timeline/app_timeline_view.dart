// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../lanes/app_lane_field.dart';
import '../lanes/app_lane_gutter.dart';
import '../lanes/app_lane_lines.dart';
import '../lanes/app_lane_look.dart';
import '../layers/app_glass.dart';
import '../layers/app_measured.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_keyboard_space.dart';
import 'app_bubble.dart' show AppDaySign;
import 'app_bubble_shape.dart';
import 'app_lit.dart';
import 'app_reach.dart';
import 'app_writing_bubble.dart';
import 'row_motion.dart';

/// Scrolls messages with the newest at the bottom.
///
/// Somebody who reads older messages keeps their place when new ones arrive
/// below or older ones load above. At the bottom the view follows.
class AppTimelineView extends StatefulWidget {
  const AppTimelineView({
    super.key,
    required this.ids,
    required this.itemBuilder,
    required this.toNewestLabel,
    this.toNewestEnd = 20,
    this.controller,
    this.startAt,
    this.notice,
    this.header,
    this.topEdge,
    this.dayAt,
    this.lanes,
    this.onNearTop,
    this.onAtNewest,
    this.onFocus,
    this.onActivate,
    this.onLeave,
    this.onSideways,
    this.onUpDown,
    this.topPadding = 0,
    this.bottomPadding = 0,
    this.writing,
    this.writingInset = 0,
    this.onSeen,
  });

  /// One stable ID per item, newest first.
  final List<String> ids;
  final Widget Function(BuildContext context, int index) itemBuilder;

  /// Names the button at the bottom. It gets the number of items that arrived
  /// below since the newest was in view.
  final String Function(int arrived) toNewestLabel;

  /// What the button that leads there leaves free at its end, so that it stands
  /// above the round button of the field.
  final double toNewestEnd;
  final AppTimelineController? controller;

  /// The item to begin with, near the top, such as the first unread one. It
  /// begins at the newest without one, or if everything below fits.
  final String? startAt;

  /// Floats above what is at the bottom, such as an [AppToast].
  final Widget? notice;

  /// Above the oldest item, such as a sign that more is loading.
  final Widget? header;

  /// Behind which the items go away at the top, such as an `AppTopEdge`.
  /// Whatever the lanes say there lies above it.
  final Widget? topEdge;

  /// The day of an item, and whether its label stands above it. The day of what
  /// is at the top stays there as a small sign, see [AppDaySign].
  final ({String text, bool isLabelled}) Function(int index)? dayAt;

  /// Drawn beside the items. Null in a conversation without lanes: then there is
  /// nothing of them, not even an empty place. Call
  /// [AppTimelineController.hold] before they come, go or get more room.
  final AppLaneLines? lanes;

  /// Called while the top is close, possibly many times.
  final VoidCallback? onNearTop;

  /// Whether the newest item is in view, whenever that changes.
  final ValueChanged<bool>? onAtNewest;

  /// The item that the keyboard is at, or null.
  final ValueChanged<String?>? onFocus;

  /// Enter on an item. The context is the one of the item.
  final void Function(String id, BuildContext item)? onActivate;

  /// Esc on an item, or a step beyond the newest one.
  final VoidCallback? onLeave;

  /// The arrow to the left (-1) or right (1) on an item with parts beside each
  /// other, such as an album. False if it has none.
  final bool Function(String id, int by)? onSideways;

  /// The same for the arrows up (-1) and down (1) on an item with parts below
  /// each other, such as a poll. Alt with an arrow is left alone.
  final bool Function(String id, int by)? onUpDown;

  /// What floating controls cover at the edges.
  final double topPadding;
  final double bottomPadding;

  /// Who is writing now. It stands below the newest item and scrolls with it, so
  /// whoever reads further up sees nothing move.
  final AppWriting? writing;
  final double writingInset;

  /// The newest item that somebody has come to, each time it is a newer one. The
  /// number of those that arrived goes down with it.
  final ValueChanged<String>? onSeen;

  /// Whether the keyboard is at the item around [context].
  static bool isFocused(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_ItemFocus>()?.hasFocus ??
      false;

  /// Moves only as far as [part] of an item needs to be seen, clear of what
  /// floats at the edges.
  static void reveal(BuildContext part) =>
      part.findAncestorStateOfType<_AppTimelineViewState>()?._reveal(part);

  @override
  State<AppTimelineView> createState() => _AppTimelineViewState();
}

/// Moves an [AppTimelineView] from outside.
class AppTimelineController {
  _AppTimelineViewState? _view;

  void toNewest() => _view?._toNewest();

  void toOldest() => _view?._toOldest();

  /// Almost one screen, so that a line stays to go on from.
  void pageUp() => _view?._page(1);
  void pageDown() => _view?._page(-1);

  /// Takes the keyboard to the item above or below the current one. Without
  /// one it begins at the lowest item in view.
  void focusOlder() => _view?._moveFocus(1);
  void focusNewer() => _view?._moveFocus(-1);

  /// Brings an item into view and lights it up for a moment, see `AppLit`. It can be any
  /// distance away. With [takesFocus] the keyboard goes there too.
  void show(String id, {bool takesFocus = false}) =>
      _view?._show(id, takesFocus: takesFocus);

  /// Call it right before the view is built anew with other items, such as when
  /// lanes are hidden, or with the same items in other heights. The item closest
  /// to the middle that stays keeps its place, also while the view scrolls.
  /// [part] names what must not move inside an item whose own height can change,
  /// such as the bubble above a time.
  ///
  /// With [first] that item is held, if it is there, such as one that somebody
  /// has just pressed.
  ///
  /// With [backTo] the items go exactly to where they were then. If the ones that
  /// come were only hidden, [hasHidden] says so: they have not arrived now. With [showsAll]
  /// the held one gives way as far as needed if all items together fit into the
  /// view.
  ///
  /// With [moves] the items that go fade and the others glide to their new
  /// places, see [RowMotion]. Everything is there at once all the same: only the
  /// painting takes its time.
  void hold({
    RenderBox? Function(BuildContext item)? part,
    String? first,
    AppTimelinePlace? backTo,
    bool showsAll = false,
    bool hasHidden = false,
    bool moves = false,
  }) => _view?._hold(
    part,
    moves: moves,
    first: first,
    backTo: backTo,
    showsAll: showsAll,
    hasHidden: hasHidden,
  );

  /// The same, but the view shows the newest of the other items.
  void holdNewest({
    RenderBox? Function(BuildContext item)? part,
    bool moves = false,
  }) => _view?._holdNewest(part, moves: moves);

  /// Call it right before the same items get another width or height, while the
  /// view [isAtNewest]. They glide to their new places, and the view goes on to
  /// follow the newest one by itself: no item is built from the beginning.
  void glide({RenderBox? Function(BuildContext item)? part}) =>
      _view?._justGlide(part);

  /// Where the items stand now, to go [hold] back to it. Null before there are
  /// any.
  AppTimelinePlace? placeNow({RenderBox? Function(BuildContext item)? part}) =>
      _view?._placeNow(part);

  /// Whether nobody has scrolled since [place] was asked for, or gone to
  /// another item.
  bool isStillAt(AppTimelinePlace place) => _view?._moves == place._moves;

  /// Asks for more items again if the top is still close: those that came last
  /// may all be hidden.
  void lookAgain() => _view?._checkLater();

  /// Whether the view rests at the newest item. Then it follows by itself, and
  /// nothing has to be held.
  bool get isAtNewest {
    final scroll = _view?._scroll;
    if (scroll == null || !scroll.hasClients) return true;
    return scroll.position.pixels - scroll.position.minScrollExtent < 1;
  }

  /// The item, as long as it is on the screen or close to it.
  BuildContext? contextOf(String id) => _view?._items[id]?.context;
}

/// Where the items of an [AppTimelineView] stand.
@immutable
final class AppTimelinePlace {
  const AppTimelinePlace._(
    this._items,
    this._bottom,
    this._moves, {
    required this.isAtNewest,
    required this.isAtEnd,
  });

  /// Closest to the middle first: the item, the offset of the view that has its
  /// lower edge at the lower edge of what is free, and how far its part begins
  /// above that.
  final List<(String, double, double)> _items;
  final double _bottom;
  final int _moves;

  /// Whether the newest item was in view, and whether the view rested there and
  /// followed.
  final bool isAtNewest, isAtEnd;
}

class _AppTimelineViewState extends State<AppTimelineView>
    with SingleTickerProviderStateMixin {
  static const _near = 600.0;

  /// Room above the beginning of an item that somebody went to.
  static const _clear = 20.0;

  /// Closer to the bottom than this, the newest item counts as seen.
  static const _seenDistance = 48.0;

  late final _scroll = _Controller(
    comesBack: _comeBack,
    toOldest: _roomToOldest,
    inFull: _allInView,
  );

  /// How far up the oldest item reaches the upper edge, during a layout. Flutter
  /// always lets somebody scroll as far as the fixed point, which can lie below
  /// that: then nothing but empty space would follow above the oldest one.
  double? _roomToOldest() {
    if (_newer == 0) return null;
    final center = _center.currentContext?.findRenderObject();
    final viewport = center?.parent;
    if (center is! RenderSliver || viewport is! RenderViewport) return null;
    var above = 0.0;
    for (
      RenderSliver? sliver = center;
      sliver != null;
      sliver = viewport.childAfter(sliver)
    ) {
      above += sliver.geometry?.scrollExtent ?? 0;
    }
    return above - viewport.size.height * (1 - viewport.anchor);
  }

  /// Tells the lanes where the items are.
  late final _rows = LaneRows(_motion);

  /// Lets the items glide while others go or come.
  late final _motion = RowMotion(this, () => _rowsNow(hasPictures: false));

  /// What is on the screen before that. Only until the next frame.
  List<RowSight>? _before;
  double _heightBefore = 0;

  void _lookBefore({required bool moves}) {
    _forget();
    if (AppTheme.of(context).reduceMotion) return _motion.stop();
    // What moves already goes on.
    if (!moves) return;
    _before = _rowsNow(hasPictures: true);
    _heightBefore = context.size!.height;
  }

  void _forget() {
    for (final row in _before ?? const <RowSight>[]) {
      row.dispose();
    }
    _before = null;
  }

  /// The built items as they are painted now, or with their place in the layout
  /// alone.
  List<RowSight> _rowsNow({required bool hasPictures}) {
    final view = context.findRenderObject()! as RenderBox;
    return [
      for (final MapEntry(key: id, value: item) in _items.entries)
        if (!_spotOf(id).keptAlive && _isPainted(id))
          () {
            final row = _rowOf(id)!;
            final part = _heldPart?.call(item.context);
            final shift = hasPictures ? _motion.shiftOf(id) : Offset.zero;
            return RowSight(
              id,
              _placeOf(id)!.shift(shift),
              part: part == null
                  ? null
                  : (part.localToGlobal(Offset.zero, ancestor: view) &
                            part.size)
                        .shift(shift),
              opacity: hasPictures ? _motion.opacityOf(id) : 1,
              layer: hasPictures ? row.picture : null,
            );
          }(),
    ];
  }

  /// Whether the list of the item is in view at all.
  bool _isPainted(String id) {
    RenderObject? up = _rowOf(id);
    while (up != null && up is! RenderSliver) {
      up = up.parent;
    }
    return up is RenderSliver && (up.geometry?.visible ?? false);
  }

  /// The list that begins at the fixed point.
  var _center = GlobalKey();

  /// Items that lie above the fixed point. Everything newer grows downwards
  /// from there, so nothing that is on the screen moves.
  late Set<String> _above;
  int _newer = 0;
  bool _isAway = false;
  bool? _isAtNewest;

  /// What was there when the newest item was last in view.
  Set<String> _seen = const {};

  /// The oldest one, if it is new as well, so that nothing was seen before.
  String? _firstOfAll;

  /// How many of the newest nobody has come to.
  int get _unseen {
    final known = widget.ids.indexWhere(_seen.contains);
    if (known >= 0) return known;
    final first = _firstOfAll;
    return _seen.isNotEmpty || first == null
        ? 0
        : widget.ids.indexOf(first) + 1;
  }

  List<String>? _seenIds;
  int _arrived = 0;

  /// How far the messages step up for the notice, so that it does not lie on
  /// the newest one. Only who looks at that sees them move.
  double _noticeHeight = 0;
  bool _makesRoom = false;

  /// The items that are built now.
  final _items = <String, _ItemState>{};
  String? _focused;

  /// The running animation of the view.
  _Glide? _glide;

  /// The bubbles of the messages that are built.
  final _shapes = AppBubbleShapes();

  /// The item that was gone to, until its light is out, and how often there was
  /// one.
  String? _lit;
  int _shows = 0;

  /// The day that the sign at the top says. Null while its label can be seen.
  final _day = ValueNotifier<String?>(null);

  /// From the end of [AppTimelineView.topPadding] up to the sign, which stands
  /// a little below the edge where the messages go away.
  static const _signRise = AppEdge.rest - 6;

  void _findDay() {
    final dayAt = widget.dayAt;
    final center = _center.currentContext?.findRenderObject();
    final viewport = center?.parent;
    if (dayAt == null ||
        center is! RenderSliver ||
        viewport is! RenderViewport ||
        !viewport.hasSize ||
        !_scroll.hasClients) {
      return;
    }
    // Where the fixed point is in the view. The rest is known from the layout.
    final fixed =
        viewport.size.height * (1 - viewport.anchor) + _scroll.position.pixels;
    final sign = widget.topPadding - _signRise;
    final height = MediaQuery.textScalerOf(context).scale(17) + 6;
    _ItemState? first;
    var (top, end) = (0.0, double.infinity);
    for (final item in _items.values) {
      final row = item.context.findRenderObject();
      final spot = _spotOf(item.widget.id);
      final offset = spot.layoutOffset;
      if (row is! _RenderRow || spot.keptAlive || offset == null) continue;
      final bottom =
          fixed +
          (_above.contains(item.widget.id) ? -offset : offset + row.height);
      if (bottom <= sign + height || bottom >= end) continue;
      first = item;
      end = bottom;
      top = bottom - row.height;
    }
    if (first == null || first.widget.index >= widget.ids.length) {
      _day.value = null;
      return;
    }
    final day = dayAt(first.widget.index);
    // The label comes from below and is replaced where it would go away.
    _day.value = day.isLabelled && top + 16 > sign ? null : day.text;
  }

  /// Whether the lit one stands on the newer side of [_center].
  bool get _isLitNewer => switch (_lit) {
    final id? => widget.ids.indexOf(id) < _newer,
    null => false,
  };

  /// Whoever scrolls away and comes back sees no second light.
  void _onLit(String id, int? shows) {
    if (_lit == id && _shows == shows) _lit = null;
  }

  /// Who wants to know whether it can be seen.
  final _sights = <_AppSightState>{};
  bool _willLook = false;

  void _lookLater() {
    if (_willLook || _sights.isEmpty && widget.dayAt == null && _arrived == 0) {
      return;
    }
    _willLook = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _willLook = false;
      if (!mounted) return;
      _findDay();
      _seeNewer();
      for (final sight in [..._sights]) {
        sight._look();
      }
    });
  }

  /// What has come up from below was seen, also if it went by quickly.
  void _seeNewer() {
    final ids = widget.ids;
    final known = _unseen;
    if (known == 0 || _isPlacing || !_isPlaced) return;
    final bottom = context.size!.height - widget.bottomPadding;
    final room = bottom - widget.topPadding;
    for (var i = 0; i < known; i++) {
      final place = _placeOf(ids[i]);
      // Of a long one it is enough to have begun.
      if (place == null ||
          place.top + math.min(place.height, room / 2) > bottom + 1) {
        continue;
      }
      _seen = {..._seen, ids[i]};
      if (_arrived != i) setState(() => _arrived = i);
      widget.onSeen?.call(ids[i]);
      return;
    }
  }

  /// Whether at least half of [box] is neither outside nor below what floats at
  /// the edges.
  bool _sees(RenderBox box) {
    final view = context.findRenderObject();
    if (view is! RenderBox || !box.hasSize) return false;
    final top = box.localToGlobal(Offset.zero, ancestor: view).dy;
    final seen =
        math.min(
          top + box.size.height,
          view.size.height - widget.bottomPadding,
        ) -
        math.max(top, widget.topPadding);
    return seen >= box.size.height / 2;
  }

  /// False for the one frame that is needed to measure the first place.
  bool _isPlaced = true;
  bool _isPlacing = false;

  /// What can be held, best first, with how far its part begins above the
  /// lower edge of the item. Only until the next frame.
  List<(String, double)>? _holdable;
  RenderBox? Function(BuildContext item)? _heldPart;
  AppTimelinePlace? _backTo;
  bool _showsAll = false, _hasHidden = false;

  /// The next items are shown from the newest one on.
  bool _goesToNewest = false;

  /// How often somebody has scrolled or gone to an item.
  int _moves = 0;

  /// What is held during this layout.
  (String, double)? _held;
  bool _isHolding = false;

  /// Too few items were left to fill the view around the held one. It stays
  /// where it is until somebody scrolls.
  bool _isApart = false;

  /// The keyboard goes back to an item that was built anew.
  bool _regainsFocus = false;

  @override
  void initState() {
    super.initState();
    final start = widget.startAt == null
        ? -1
        : widget.ids.indexOf(widget.startAt!);
    if (start > 0) {
      _newer = start;
      _seen = widget.ids.skip(start + 1).toSet();
      if (_seen.isEmpty) _firstOfAll = widget.startAt;
      _isPlaced = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() => _isPlaced = true);
        _placeFixed(0);
      });
    }
    _above = widget.ids.skip(_newer).toSet();
    widget.controller?._view = this;
    _checkLater();
  }

  /// Moves the item at the fixed point up from the lower edge. [share] is the
  /// part of the free room that stays above it. Of one that is higher than the
  /// room the end is seen, or [showsTop].
  void _placeFixed(double share, {bool showsTop = false}) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final free =
        position.viewportDimension - widget.topPadding - widget.bottomPadding;
    final height = _placeOf(widget.ids[_newer])?.height ?? 0;
    final to = showsTop && height + _clear > free
        ? height + _clear - free
        : -math.max(0.0, (free - height) * (1 - share));
    position.jumpTo(
      to.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }

  void _show(String id, {required bool takesFocus}) {
    final index = widget.ids.indexOf(id);
    if (index < 0 || !_scroll.hasClients) return;
    setState(() {
      _lit = id;
      _shows++;
    });
    final place = _placeOf(id);
    if (place != null) {
      if (takesFocus) _items[id]!._node.requestFocus();
      final height = context.size!.height;
      final (top, bottom) = (widget.topPadding, height - widget.bottomPadding);
      if (place.top >= top && place.bottom <= bottom) return;
      final middle = (top + bottom) / 2;
      // Of a tall one its beginning, with the light around it.
      final at = math.min(
        place.center.dy,
        place.top - _clear + (bottom - top) / 2,
      );
      return _scrollBy(middle - at);
    }
    // The heights in between are only estimates, so it becomes the fixed
    // point.
    setState(() {
      _newer = index;
      _above = widget.ids.skip(index).toSet();
      _center = GlobalKey();
    });
    _isPlacing = true;
    _scroll.position.jumpTo(0);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _isPlacing = false;
        if (!mounted || _newer >= widget.ids.length) return;
        _placeFixed(0.5, showsTop: true);
        if (takesFocus) _items[id]?._node.requestFocus();
      })
      ..scheduleFrame();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppTheme.of(context).reduceMotion) _motion.stop();
  }

  @override
  void didUpdateWidget(AppTimelineView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      if (old.controller?._view == this) old.controller?._view = null;
      widget.controller?._view = this;
      // Somebody else asks now, and has heard nothing yet.
      _isAtNewest = null;
      _checkLater();
    }
    if (old.notice == null && widget.notice != null) {
      _makesRoom = _isAtNewest ?? true;
    } else if (widget.notice == null) {
      _noticeHeight = 0;
    }
    // What floats below grows and shrinks from the lower edge. Whoever looks at
    // the newest item sees it make room, for everybody else nothing moves.
    final grown = widget.bottomPadding - old.bottomPadding;
    if (grown != 0 && !(_isAtNewest ?? true) && _scroll.hasClients) {
      _scroll.position.correctBy(grown);
      _glide?.move(grown);
    }
    _motion.follow(widget.ids);
    final isPlaced = _goesToNewest || (_holdable?.isNotEmpty ?? false);
    if (isPlaced || _glides) {
      if (_before case final before?) {
        _before = null;
        _rows.fade();
        _motion.begin(
          before,
          last: old.ids,
          next: widget.ids,
          height: _heightBefore,
          isRtl: Directionality.of(context) == TextDirection.rtl,
        );
      }
    }
    if (isPlaced) {
      return _goesToNewest ? _startAtNewest() : _keepPlace(old.ids);
    }
    if (identical(old.ids, widget.ids)) return;
    final ids = widget.ids;
    final known = ids.indexWhere(_above.contains);
    _newer = known < 0 ? 0 : known;
    _above = ids.skip(_newer).toSet();
    _checkLater();
  }

  void _hold(
    RenderBox? Function(BuildContext item)? part, {
    required String? first,
    required AppTimelinePlace? backTo,
    required bool showsAll,
    required bool hasHidden,
    required bool moves,
  }) {
    if (!_scroll.hasClients) return;
    _heldPart = part;
    _lookBefore(moves: moves);
    _backTo = backTo;
    _showsAll = showsAll;
    _hasHidden = hasHidden;
    _goesToNewest = false;
    final ids = _byMiddle();
    _holdable = [
      if (ids.contains(first)) (first!, _partOf(first)),
      for (final id in ids)
        if (id != first) (id, _partOf(id)),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _holdable = null;
      _backTo = null;
      _forget();
    });
  }

  bool _glides = false;

  void _justGlide(RenderBox? Function(BuildContext item)? part) {
    if (!_scroll.hasClients) return;
    _heldPart = part;
    _lookBefore(moves: true);
    _glides = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _glides = false;
      _forget();
    });
  }

  void _holdNewest(
    RenderBox? Function(BuildContext item)? part, {
    required bool moves,
  }) {
    if (!_scroll.hasClients) return;
    _heldPart = part;
    _lookBefore(moves: moves);
    _goesToNewest = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _goesToNewest = false;
      _forget();
    });
  }

  AppTimelinePlace? _placeNow(RenderBox? Function(BuildContext item)? part) {
    if (!_scroll.hasClients) return null;
    _heldPart = part;
    final ScrollPosition(:pixels, :minScrollExtent) = _scroll.position;
    return AppTimelinePlace._(
      [
        for (final id in _byMiddle())
          (id, pixels + _fromFixed(id), _partOf(id)),
      ],
      widget.bottomPadding,
      _moves,
      isAtNewest: pixels - minScrollExtent < _seenDistance,
      isAtEnd: pixels - minScrollExtent < 1,
    );
  }

  /// The items that are built, those closest to the middle first.
  List<String> _byMiddle() {
    final height = context.size!.height;
    final middle = (widget.topPadding + height - widget.bottomPadding) / 2;
    final near = <(String, double, double)>[];
    for (final id in _items.keys) {
      final place = _placeOf(id);
      if (place == null || _spotOf(id).keptAlive) continue;
      final away = math.max(place.top - middle, middle - place.bottom);
      near.add((id, math.max(0, away), place.top));
    }
    // Where two meet exactly in the middle, it is the upper one: the gap between
    // them is a part of the lower one.
    near.sort((a, b) {
      final byDistance = a.$2.compareTo(b.$2);
      return byDistance != 0 ? byDistance : a.$3.compareTo(b.$3);
    });
    return [for (final (id, _, _) in near) id];
  }

  /// What was hidden did not arrive when it is shown again.
  void _seeAll() {
    _seen = {..._seen, ...widget.ids};
    // Whoever wants to know hears it again, also if it is the same.
    _isAtNewest = null;
  }

  void _startAtNewest() {
    _goesToNewest = false;
    _seeAll();
    _newer = 0;
    _above = widget.ids.toSet();
    _center = GlobalKey();
    _isApart = false;
    final moved = -_scroll.position.pixels;
    _scroll.position.correctBy(moved);
    _glide?.move(moved);
    final focused = _focused;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && focused != null) {
        _regainFocus(_items[focused] ?? _items[widget.ids.firstOrNull]);
      }
    });
    _checkLater();
  }

  /// Makes the held item the fixed point, without moving it.
  void _keepPlace(List<String> before) {
    final ids = widget.ids;
    final left = ids.toSet();
    final (middle, _) = _holdable!.first;
    final pixels = _scroll.position.pixels;
    final back = _backTo?._items
        .where((item) => left.contains(item.$1))
        .firstOrNull;
    final double moved;
    if (back case (final id, final offset, final part)) {
      _held = (id, part);
      // What floats below has pushed the items since then.
      moved = offset + widget.bottomPadding - _backTo!._bottom - pixels;
    } else {
      _held = _holdable!.where((item) => left.contains(item.$1)).firstOrNull;
      moved = _fromFixed(_held?.$1 ?? middle);
    }
    _backTo = null;
    if (_hasHidden) _seeAll();
    final id = _held?.$1 ?? _nearest(before, middle, left);
    _scroll.position.correctBy(moved);
    _glide?.move(moved);
    _newer = id == null ? 0 : ids.indexOf(id);
    _above = ids.skip(_newer).toSet();
    // New lists, because the old ones remember other places.
    _center = GlobalKey();
    _isHolding = true;
    final focused = _focused;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _isHolding = false;
      _held = null;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      _isApart = position.outOfRange && !position.isScrollingNotifier.value;
      if (focused != null) {
        _regainFocus(_items[focused] ?? _items[id ?? ids.firstOrNull]);
      }
    });
    _checkLater();
  }

  /// All items were built anew, and the keyboard was at one of them.
  void _regainFocus(_ItemState? item) {
    if (item == null) return;
    _regainsFocus = true;
    item._node.requestFocus();
    // The items that went report their loss before this.
    scheduleMicrotask(() => _regainsFocus = false);
  }

  /// The closest item in the order that is left, if none on the screen is.
  static String? _nearest(List<String> ids, String id, Set<String> left) {
    final at = ids.indexOf(id);
    for (var by = 1; by < ids.length; by++) {
      for (final i in [at - by, at + by]) {
        if (i >= 0 && i < ids.length && left.contains(ids[i])) return ids[i];
      }
    }
    return null;
  }

  SliverMultiBoxAdaptorParentData _spotOf(String id) {
    RenderObject? box = _items[id]!.context.findRenderObject();
    while (box!.parentData is! SliverMultiBoxAdaptorParentData) {
      box = box.parent;
    }
    return box.parentData! as SliverMultiBoxAdaptorParentData;
  }

  /// How far the lower edge of a built item lies below the fixed point.
  /// Independent of the scrolling since the last layout.
  double _fromFixed(String id) {
    final offset = _spotOf(id).layoutOffset!;
    return _above.contains(id) ? -offset : offset + _rowOf(id)!.height;
  }

  _RenderRow? _rowOf(String id) =>
      _items[id]?.context.findRenderObject() as _RenderRow?;

  double _partOf(String id) {
    final row = _rowOf(id)!;
    final part = _heldPart?.call(_items[id]!.context);
    if (part == null) return 0;
    return row.height - part.localToGlobal(Offset.zero, ancestor: row).dy;
  }

  /// Where the view has to be while an item is held, during a layout. All items
  /// can be seen if there is room for them.
  double _heldAt(double pixels) {
    final to = pixels + _grownBelowPart();
    final kept = _allInView(to);
    if (kept == null) return to;
    _glide?.move(kept - to);
    return kept;
  }

  /// The place closest to [pixels] at which all items can be seen. Null if that
  /// is not wanted now, or there is no room for them.
  double? _allInView(double pixels) {
    final center = _center.currentContext?.findRenderObject();
    final viewport = center?.parent;
    if (!_isHolding ||
        !_showsAll ||
        center is! RenderSliver ||
        viewport is! RenderViewport) {
      return null;
    }
    final above = center.geometry?.scrollExtent ?? 0;
    final below = viewport.childBefore(center)?.geometry?.scrollExtent ?? 0;
    final room =
        viewport.size.height * (1 - viewport.anchor) - widget.topPadding;
    return above + below > room
        ? null
        : pixels.clamp(above - room, -below).toDouble();
  }

  /// Called in the layout: how much the held item grew below its part.
  double _grownBelowPart() {
    final held = _held;
    if (held == null || _rowOf(held.$1) == null) return 0;
    final now = _partOf(held.$1);
    _held = (held.$1, now);
    _glide?.move(now - held.$2);
    return now - held.$2;
  }

  /// A change of the items is followed by a new layout only if it is visible.
  void _checkLater() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && _scroll.hasClients) _onMetrics(_scroll.position);
  });

  @override
  void dispose() {
    if (widget.controller?._view == this) widget.controller?._view = null;
    _scroll.dispose();
    _forget();
    _rows.dispose();
    _motion.dispose();
    _day.dispose();
    super.dispose();
  }

  void _toNewest() {
    // Messages that were added just now are laid out first.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !_scroll.hasClients) return;
        final position = _scroll.position;
        final distance = position.pixels - position.minScrollExtent;
        if (distance < 1) return;
        final duration = AppTheme.of(context).duration(AppDurations.base);
        if (_newer == 0 &&
            duration > Duration.zero &&
            distance < position.viewportDimension * 2) {
          _glideTo(0, duration, _Goal.newest);
          return;
        }
        // The heights in between are only estimates. With the fixed point at
        // the newest message, zero is exactly the bottom.
        setState(() {
          _newer = 0;
          _above = widget.ids.toSet();
          // A new list, because the old one remembers other places.
          _center = GlobalKey();
        });
        position.jumpTo(0);
        // One that comes in the same frame is the newest then.
        _toNewest();
      })
      ..scheduleFrame();
  }

  /// As far as messages are loaded. More of them load there.
  void _toOldest() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final duration = AppTheme.of(context).duration(AppDurations.slow);
    // The heights on the way are only estimates, so the end is set at last.
    void end() => position.jumpTo(position.maxScrollExtent);
    if (duration == Duration.zero) return end();
    _glideTo(position.maxScrollExtent, duration, _Goal.oldest, onArrived: end);
  }

  /// Up is positive, as in the reversed list.
  void _page(int direction) {
    if (!_scroll.hasClients) return;
    final room = _scroll.position.viewportDimension;
    final page = room - widget.topPadding - widget.bottomPadding;
    _scrollBy(direction * math.max(page * 0.9, room * 0.3));
  }

  void _scrollBy(double distance) {
    final position = _scroll.position;
    // Fast presses add up.
    final from = switch (_glide) {
      _Glide(goal: _Goal.place, :final to) => to,
      _ => position.pixels,
    };
    final to = (from + distance).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) return position.jumpTo(to);
    _glideTo(to, duration, _Goal.place);
  }

  /// Like [ScrollPosition.animateTo], but a hold can move the whole way.
  void _glideTo(
    double to,
    Duration duration,
    _Goal goal, {
    VoidCallback? onArrived,
  }) {
    final position = _scroll.position as _Position;
    if ((to - position.pixels).abs() < 0.01) {
      position.jumpTo(to);
      onArrived?.call();
      return;
    }
    late final _Glide glide;
    glide = _Glide(
      position,
      vsync: position.context.vsync,
      from: position.pixels,
      to: to,
      duration: duration,
      goal: goal,
      onEnd: ({required isArrived}) {
        if (_glide == glide) _glide = null;
        if (isArrived && mounted && !position.isScrollingNotifier.value) {
          onArrived?.call();
          // After a hold the way there was only an estimate, and a message can
          // have come at last, or come in this very frame.
          if (goal == _Goal.newest) _toNewest();
        }
      },
    );
    position.beginActivity(glide);
    _glide = glide;
  }

  /// The wheel turns while too few items are left around the held one: they go
  /// to the lower edge. False if there is nothing to do.
  bool _comeBack() {
    final position = _scroll.position;
    if (!position.outOfRange) return false;
    if (_glide?.goal == _Goal.edge) return true;
    if (!_isApart) return false;
    _isApart = false;
    final to = position.pixels.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) {
      position.jumpTo(to);
    } else {
      _glideTo(to, duration, _Goal.edge);
    }
    return true;
  }

  /// The place of an item in the view, or null while it is not built.
  Rect? _placeOf(String id) {
    final item = _items[id]?.context.findRenderObject();
    final view = context.findRenderObject();
    if (item is! RenderBox || !item.hasSize || view is! RenderBox) return null;
    return item.localToGlobal(Offset.zero, ancestor: view) & item.size;
  }

  void _moveFocus(int by) {
    final ids = widget.ids;
    final now = _focused == null ? -1 : ids.indexOf(_focused!);
    if (now < 0) {
      final height = context.size!.height;
      final lowest = ids.indexWhere((id) {
        final place = _placeOf(id);
        return place != null &&
            place.top < height - widget.bottomPadding &&
            place.bottom > widget.topPadding;
      });
      if (lowest >= 0) _focus(ids[lowest]);
    } else if (now + by < 0) {
      widget.onLeave?.call();
    } else if (now + by < ids.length) {
      _focus(ids[now + by]);
    }
  }

  void _focus(String id) {
    final place = _placeOf(id);
    // The neighbour of an item in view is always built.
    if (place == null) return;
    _items[id]!._node.requestFocus();
    final bottom = context.size!.height - widget.bottomPadding;
    final top = widget.topPadding;
    if (place.top < top) {
      _scrollBy(top - place.top + 12);
    } else if (place.bottom > bottom) {
      // The top of a tall one is where reading begins.
      _scrollBy(-math.min(place.bottom - bottom + 6, place.top - top));
    }
  }

  void _reveal(BuildContext part) {
    final box = part.findRenderObject();
    final view = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || view is! RenderBox) return;
    final place = box.localToGlobal(Offset.zero, ancestor: view) & box.size;
    final top = widget.topPadding + 12;
    final bottom = view.size.height - widget.bottomPadding - 12;
    if (place.top < top) {
      _scrollBy(top - place.top);
    } else if (place.bottom > bottom) {
      _scrollBy(-math.min(place.bottom - bottom, place.top - top));
    }
  }

  void _onItemFocus(String id, bool hasFocus) {
    if (hasFocus ? _focused == id : _focused != id) return;
    _focused = hasFocus ? id : null;
    widget.onFocus?.call(_focused);
  }

  bool _onMetrics(ScrollMetrics metrics) {
    _lookLater();
    if (metrics.maxScrollExtent - metrics.pixels < _near) {
      widget.onNearTop?.call();
    }
    final distance = metrics.pixels - metrics.minScrollExtent;
    final isAtNewest = distance < _seenDistance;
    final ids = widget.ids;
    if (isAtNewest && !identical(_seenIds, ids)) {
      _seenIds = ids;
      _seen = ids.toSet();
    }
    final arrived = isAtNewest ? 0 : _unseen;
    final isAway = distance > 240 || arrived > 0;
    if (isAway != _isAway || arrived != _arrived) {
      setState(() {
        _isAway = isAway;
        _arrived = arrived;
      });
    }
    if (isAtNewest != _isAtNewest) {
      _isAtNewest = isAtNewest;
      widget.onAtNewest?.call(isAtNewest);
    }
    _glide?.stayWithin(metrics);
    return false;
  }

  Widget _item(BuildContext context, int index) {
    final id = widget.ids[index];
    return _Item(
      key: ValueKey(id),
      id: id,
      index: index,
      view: this,
      shows: id == _lit ? _shows : null,
      child: AppBubblePlace(
        shapes: _shapes,
        id: id,
        above: widget.ids.elementAtOrNull(index + 1),
        below: index == 0 ? null : widget.ids[index - 1],
        child: Builder(
          builder: (context) {
            final item = widget.itemBuilder(context, index);
            return switch (widget.lanes) {
              final lanes? => AppLaneGutter(
                id: id,
                row: lanes.rowAt(index),
                rows: _rows,
                inset: lanes.room,
                child: switch (lanes.look) {
                  final look? => AppLaneFade(
                    look: look,
                    graph: lanes.rowAt(index).graph,
                    isShared: lanes.isShared,
                    child: item,
                  ),
                  null => item,
                },
              ),
              null => item,
            };
          },
        ),
      ),
    );
  }

  List<Widget> _lanes({required bool isAbove}) => [
    if (widget.lanes case final lanes? when _isPlaced)
      Positioned.fill(
        key: ValueKey(isAbove),
        child: AppLaneField(
          lanes: lanes,
          rows: _rows,
          scroll: _scroll,
          topPadding: widget.topPadding,
          bottomPadding: widget.bottomPadding,
          isAbove: isAbove,
        ),
      ),
    // For a screen reader, at the symbols of the lanes. Nothing of it is seen or
    // takes a press.
    if (isAbove)
      if (widget.lanes case final lanes? when _isPlaced && !lanes.isAway)
        for (final (i, spoken) in lanes.spoken.indexed)
          PositionedDirectional(
            start: lanes.start + lanes.gap * (i - 0.5),
            top: math.max(widget.topPadding, lanes.top),
            width: lanes.gap,
            height: 44,
            child: Semantics(
              container: true,
              button: true,
              selected: spoken.isSelected,
              label: spoken.label,
              onTap: spoken.onPressed,
              child: const SizedBox.expand(),
            ),
          ),
  ];

  @override
  Widget build(BuildContext context) {
    final duration = AppTheme.of(context).duration(AppDurations.base);
    return LayoutBuilder(
      builder: (context, box) => TweenAnimationBuilder(
        tween: Tween<double>(end: _makesRoom ? _noticeHeight : 0),
        duration: duration,
        curve: Curves.easeOutCubic,
        builder: (context, room, _) =>
            _build(context, math.max(1, box.maxHeight), room),
      ),
    );
  }

  Widget _build(BuildContext context, double height, double room) {
    _lookLater();
    final theme = AppTheme.of(context);
    final bottom = widget.bottomPadding + room;
    return Stack(
      fit: StackFit.expand,
      children: [
        ..._lanes(isAbove: false),
        NotificationListener<ScrollMetricsNotification>(
          // Keeps its place when lanes come beside it.
          key: const ValueKey(null),
          onNotification: (n) => _onMetrics(n.metrics),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n is ScrollStartNotification) {
                _moves++;
                if (n.dragDetails != null) _isApart = false;
              }
              return n is ScrollUpdateNotification && _onMetrics(n.metrics);
            },
            child: Semantics(
              explicitChildNodes: true,
              child: Opacity(
                opacity: _isPlaced ? 1 : 0,
                child: AppKeyboardHandle(
                  child: CustomScrollView(
                    controller: _scroll,
                    reverse: true,
                    center: _center,
                    // The fixed point lies above the floating field.
                    anchor: (bottom / height).clamp(0, 1),
                    // The older part lies above the newer one, as reactions lie
                    // on the next message, unless one in the newer part is lit.
                    paintOrder: _isLitNewer
                        ? SliverPaintOrder.firstIsTop
                        : SliverPaintOrder.lastIsTop,
                    physics: _FollowNewest(
                      isPlacing: () => _isPlacing,
                      isHolding: () => _isHolding,
                      isApart: () => _isApart,
                      heldAt: _heldAt,
                    ),
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: bottom)),
                      SliverToBoxAdapter(
                        child: AppWritingBubble(
                          writing: widget.writing,
                          inset:
                              widget.writingInset + (widget.lanes?.room ?? 0),
                        ),
                      ),
                      // Laid out away from the fixed point, so the order is
                      // the other way round.
                      _Messages(
                        key: ValueKey(_center),
                        motion: _motion,
                        idAt: (i) => widget.ids.elementAtOrNull(_newer - 1 - i),
                        itemCount: _newer,
                        itemBuilder: (context, i) =>
                            _item(context, _newer - 1 - i),
                      ),
                      _Messages(
                        key: _center,
                        motion: _motion,
                        idAt: (i) => widget.ids.elementAtOrNull(_newer + i),
                        itemCount: widget.ids.length - _newer,
                        itemBuilder: (context, i) => _item(context, _newer + i),
                      ),
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.only(top: widget.topPadding),
                          child: widget.header,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // Below what the lanes have to say at the edge.
        if (widget.topEdge case final edge?)
          Positioned(top: 0, left: 0, right: 0, child: edge),
        ..._lanes(isAbove: true),
        if (widget.dayAt != null)
          // It goes along when the lanes come or go.
          AnimatedPositionedDirectional(
            duration: theme.duration(AppDurations.base),
            curve: Curves.easeOutCubic,
            top: widget.topPadding - _signRise,
            start: 20 + (widget.lanes?.room ?? 0),
            end: 20,
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: _day,
                builder: (_, day, _) => day == null
                    ? const SizedBox()
                    : _WhileScrolling(
                        _scroll,
                        child: Center(heightFactor: 1, child: AppDaySign(day)),
                      ),
              ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: widget.bottomPadding - 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsetsDirectional.only(
                  start: 20,
                  end: widget.toNewestEnd,
                ),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  heightFactor: 1,
                  child: AnimatedSwitcher(
                    duration: theme.duration(AppDurations.base),
                    child: _isAway
                        ? _ToNewest(
                            label: widget.toNewestLabel(_arrived),
                            showsLabel: _arrived > 0,
                            onPressed: _toNewest,
                          )
                        : const SizedBox(),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: theme.duration(AppDurations.base),
                child: widget.notice == null
                    ? const SizedBox()
                    : Padding(
                        padding: EdgeInsets.fromLTRB(
                          20,
                          _isAway ? 8 : 0,
                          20,
                          0,
                        ),
                        child: AppMeasured(
                          // The one before may still be fading out.
                          key: ValueKey(widget.notice!.key),
                          onHeight: (height) {
                            if (widget.notice == null) return;
                            setState(() => _noticeHeight = height + 8);
                          },
                          child: widget.notice!,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Says whether [child] can be seen in the [AppTimelineView] around it. The view
/// keeps items somewhat beyond its edges, so being built says nothing. Outside of
/// one, such as in a menu, it always counts as seen.
class AppSight extends StatefulWidget {
  const AppSight({super.key, required this.onChanged, required this.child});

  /// Called after a frame, at first only if it is seen.
  final ValueChanged<bool> onChanged;
  final Widget child;

  @override
  State<AppSight> createState() => _AppSightState();
}

class _AppSightState extends State<AppSight> {
  late final _view = context.findAncestorStateOfType<_AppTimelineViewState>();
  bool _isSeen = false;

  @override
  void initState() {
    super.initState();
    _view?._sights.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _look());
  }

  void _look() {
    if (!mounted) return;
    final isSeen =
        _view?._sees(context.findRenderObject()! as RenderBox) ?? true;
    if (isSeen == _isSeen) return;
    _isSeen = isSeen;
    widget.onChanged(isSeen);
  }

  @override
  void dispose() {
    _view?._sights.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Says what arrived below, and leads there.
class _ToNewest extends StatelessWidget {
  const _ToNewest({
    required this.label,
    required this.showsLabel,
    required this.onPressed,
  });

  final String label;
  final bool showsLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      liveRegion: showsLabel,
      child: AppGlass(
        isSolid: true,
        child: AppPressable(
          label: label,
          onPressed: onPressed,
          minSize: AppControlSizes.touch,
          builder: (context, state) => Padding(
            padding: showsLabel
                ? const EdgeInsetsDirectional.fromSTEB(12, 8, 18, 8)
                : EdgeInsets.zero,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  AppIcons.chevronDown,
                  size: AppTextSizes.heading,
                  color: theme.colors.text,
                ),
                if (showsLabel) ...[
                  const SizedBox(width: 4),
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: theme.colors.news,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.text(
                        AppTextSizes.small,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Messages extends SliverList {
  _Messages({
    super.key,
    required this.motion,
    required this.idAt,
    required super.itemBuilder,
    required super.itemCount,
    // Each row is one by itself.
  }) : super.builder(addRepaintBoundaries: false);

  final RowMotion motion;

  /// The item at an index of this list.
  final String? Function(int index) idAt;

  @override
  RenderSliverList createRenderObject(BuildContext context) => _RenderMessages(
    motion,
    idAt,
    childManager: context as SliverMultiBoxAdaptorElement,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderMessages renderObject) =>
      renderObject.idAt = idAt;
}

/// Somebody jumps far away from this list, and items at its beginning have
/// another height than before. Then it asks the view to correct its place, but
/// that changes nothing for a list out of sight, which is asked again with the
/// same answer until the view gives up. Nobody sees it, so it puts its items
/// right by itself.
class _RenderMessages extends RenderSliverList implements LitPlane, ReachPlane {
  _RenderMessages(this._motion, this.idAt, {required super.childManager});

  /// The same as long as the view is there.
  final RowMotion _motion;
  String? Function(int index) idAt;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _motion.removeListener(markNeedsPaint);
    super.detach();
  }

  bool get _isDown =>
      applyGrowthDirectionToAxisDirection(
        constraints.axisDirection,
        constraints.growthDirection,
      ) ==
      AxisDirection.down;

  /// How far beside its place a message is painted, and how much of it is there.
  (Offset, double) _motionOf(RenderObject child) =>
      switch (idAt(indexOf(child as RenderBox))) {
        final id? => (_motion.shiftOf(id), _motion.opacityOf(id)),
        null => (Offset.zero, 0),
      };

  final _lit = <RenderObject>{};

  @override
  void setLit(RenderObject thing, {required bool isLit}) {
    if (isLit ? _lit.add(thing) : _lit.remove(thing)) markNeedsPaint();
  }

  final _reaching = <AppRenderReach>{};

  @override
  void setReaching(AppRenderReach thing, {required bool isThere}) {
    isThere ? _reaching.add(thing) : _reaching.remove(thing);
    if (attached) markNeedsPaint();
  }

  /// The messages in which [things] are.
  Set<RenderObject> _holding(Iterable<RenderObject> things) => {
    for (final thing in things)
      if (_childWith(thing) case final child?) child,
  };

  RenderObject? _childWith(RenderObject thing) {
    RenderObject? node = thing;
    while (node != null && node.parent != this) {
      node = node.parent;
    }
    return node;
  }

  /// What lies on another message than its own is asked first. That can be one
  /// of the other part of the list. A press meets what is seen there, also while
  /// rows are on their way.
  @override
  bool hitTestChildren(
    SliverHitTestResult result, {
    required double mainAxisPosition,
    required double crossAxisPosition,
  }) {
    final isDown = _isDown;
    final at = Offset(
      crossAxisPosition,
      isDown ? mainAxisPosition : geometry!.paintExtent - mainAxisPosition,
    );
    final isMoving = _motion.isRunning;
    final parts = <_RenderMessages>[];
    parent!.visitChildren((part) {
      if (part is _RenderMessages) parts.add(part);
    });
    final box = BoxHitTestResult.wrap(result);
    for (final part in parts) {
      for (final thing in part._reaching) {
        if (!thing.hasSize) continue;
        var shift = Offset.zero;
        if (isMoving) {
          final child = part._childWith(thing);
          if (child == null) continue;
          final (beside, opacity) = part._motionOf(child);
          if (opacity < 0.5) continue;
          shift = beside;
        }
        if (box.addWithPaintTransform(
          transform: thing.getTransformTo(this),
          position: at - shift,
          hitTest: thing.hitDrawn,
        )) {
          return true;
        }
      }
    }
    if (!isMoving) {
      return super.hitTestChildren(
        result,
        mainAxisPosition: mainAxisPosition,
        crossAxisPosition: crossAxisPosition,
      );
    }
    // On its way a row can be where the other part is at rest.
    for (final part in parts.reversed) {
      var child = part.lastChild;
      for (; child != null; child = part.childBefore(child)) {
        final (shift, opacity) = part._motionOf(child);
        if (opacity < 0.5) continue;
        final row = child;
        if (box.addWithPaintTransform(
          transform: row.getTransformTo(this),
          position: at - shift,
          hitTest: (result, position) =>
              row.hitTest(result, position: position),
        )) {
          return true;
        }
      }
    }
    return false;
  }

  /// As the base does it, but what reaches beyond its message comes after its
  /// neighbours, and what is lit comes last. Rows on their way are painted
  /// beside their place in the layout. Only the order and the place change, and
  /// every message keeps the picture that it has.
  @override
  void paint(PaintingContext context, Offset offset) {
    _motion.settle();
    final isMoving = _motion.isRunning;
    _lit.removeWhere((thing) => !thing.attached);
    if (!isMoving && _lit.isEmpty && _reaching.isEmpty) {
      return super.paint(context, offset);
    }
    final (lit, reaching) = (_holding(_lit), _holding(_reaching));
    final (above, highest) = (<RenderBox>[], <RenderBox>[]);
    void draw(RenderBox child) {
      final from = childMainAxisPosition(child);
      // One that is out of sight can be on its way out of it.
      if (!isMoving &&
          (from >= constraints.remainingPaintExtent ||
              from + paintExtentOf(child) <= 0)) {
        return;
      }
      final top = _isDown
          ? from
          : geometry!.paintExtent - from - child.size.height;
      final (shift, opacity) = isMoving ? _motionOf(child) : (Offset.zero, 1.0);
      final at = offset + Offset(0, top) + shift;
      final alpha = (opacity * 255).round();
      if (alpha == 255) {
        context.paintChild(child, at);
      } else if (alpha > 0) {
        context.pushOpacity(at, alpha, (context, at) {
          context.paintChild(child, at);
        });
      }
    }

    for (var child = firstChild; child != null; child = childAfter(child)) {
      lit.contains(child)
          ? highest.add(child)
          : reaching.contains(child)
          ? above.add(child)
          : draw(child);
    }
    // Each of them lies on the one below it.
    (_isDown ? above.reversed : above).forEach(draw);
    highest.forEach(draw);
  }

  @override
  void performLayout() {
    super.performLayout();
    // Once is enough. More than a few times would be a fault, and must not stop
    // the app for ever.
    for (
      var i = 0;
      i < 5 &&
          geometry!.scrollOffsetCorrection != null &&
          constraints.scrollOffset == 0 &&
          constraints.remainingPaintExtent == 0;
      i++
    ) {
      super.performLayout();
    }
    // Rows on their way can be where nothing is at rest.
    final extent = geometry!;
    if (extent.visible && extent.scrollOffsetCorrection == null) {
      geometry = extent.copyWith(
        hitTestExtent: constraints.remainingPaintExtent,
      );
    }
  }
}

/// Lets the keyboard reach one item. Tab passes by, or it would take a press
/// for every message.
class _Item extends StatefulWidget {
  const _Item({
    super.key,
    required this.id,
    required this.index,
    required this.view,
    required this.shows,
    required this.child,
  });

  final String id;

  /// Its place in the list now.
  final int index;
  final _AppTimelineViewState view;

  /// Another number lights it up again.
  final int? shows;
  final Widget child;

  @override
  State<_Item> createState() => _ItemState();
}

class _ItemState extends State<_Item> {
  final _node = FocusNode(skipTraversal: true);
  bool _hasFocus = false;

  @override
  void initState() {
    super.initState();
    widget.view._items[widget.id] = this;
  }

  @override
  void activate() {
    super.activate();
    widget.view._items[widget.id] = this;
  }

  @override
  void deactivate() {
    final items = widget.view._items;
    if (items[widget.id] == this) items.remove(widget.id);
    super.deactivate();
  }

  @override
  void dispose() {
    if (_hasFocus && widget.view.mounted) {
      // The view may not change while its items go.
      scheduleMicrotask(() {
        final view = widget.view;
        if (view.mounted && !view._regainsFocus) {
          view._onItemFocus(widget.id, false);
        }
      });
    }
    _node.dispose();
    super.dispose();
  }

  void _onFocus(bool _) {
    final hasFocus = _node.hasPrimaryFocus;
    if (hasFocus == _hasFocus) return;
    setState(() => _hasFocus = hasFocus);
    widget.view._onItemFocus(widget.id, hasFocus);
  }

  /// Fixed keys, because they mean something only here.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!_node.hasPrimaryFocus || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final view = widget.view;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      view.widget.onLeave?.call();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.contextMenu) {
      view.widget.onActivate?.call(widget.id, context);
      return KeyEventResult.handled;
    }
    final down = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (down != 0 &&
        !HardwareKeyboard.instance.isAltPressed &&
        (view.widget.onUpDown?.call(widget.id, down) ?? false)) {
      return KeyEventResult.handled;
    }
    final by = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (by != 0 && !HardwareKeyboard.instance.isAltPressed) {
      final moves = view.widget.onSideways?.call(
        widget.id,
        Directionality.of(context) == TextDirection.ltr ? by : -by,
      );
      if (moves ?? false) return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) => _Row(
    child: Focus(
      focusNode: _node,
      // The bubble says it itself, together with its text.
      includeSemantics: false,
      onFocusChange: _onFocus,
      onKeyEvent: _onKey,
      child: _ItemFocus(
        hasFocus: _hasFocus,
        child: AppLightUp(
          shows: widget.shows,
          onDone: () {
            // Built anew at another place, it goes on there.
            if (widget.view._items[widget.id] case final item?
                when item != this) {
              return;
            }
            widget.view._onLit(widget.id, widget.shows);
          },
          child: widget.child,
        ),
      ),
    ),
  );
}

class _Row extends SingleChildRenderObjectWidget {
  const _Row({required super.child});

  @override
  _RenderRow createRenderObject(BuildContext context) => _RenderRow();
}

/// Remembers its height, because the size of a render object may not be read
/// from outside during the layout.
class _RenderRow extends RenderProxyBox {
  double height = 0;

  @override
  bool get isRepaintBoundary => true;

  /// What was drawn of it last.
  Layer? get picture => layer;

  @override
  void performLayout() {
    super.performLayout();
    height = size.height;
  }
}

class _ItemFocus extends InheritedWidget {
  const _ItemFocus({required this.hasFocus, required super.child});

  final bool hasFocus;

  @override
  bool updateShouldNotify(_ItemFocus old) => hasFocus != old.hasFocus;
}

/// Where an animation goes: to one of both ends, to a place in between, or back
/// to where the items end.
enum _Goal { newest, oldest, place, edge }

/// An animation of the view whose way can be moved while it runs. The one of
/// Flutter goes on to its old place after a hold.
class _Glide extends ScrollActivity {
  _Glide(
    super.delegate, {
    required TickerProvider vsync,
    required this._from,
    required this._to,
    required Duration duration,
    required this.goal,
    required this._onEnd,
  }) {
    _time = AnimationController(
      vsync: vsync,
      duration: duration,
      animationBehavior: AnimationBehavior.preserve,
    )..addListener(_tick);
    unawaited(_time.forward().whenComplete(_arrive));
  }

  static const _curve = Curves.easeOutCubic;

  final _Goal goal;
  final void Function({required bool isArrived}) _onEnd;
  late final AnimationController _time;
  double _from, _to;
  var isMoved = false;
  var _isOver = false;

  double get to => _to;

  double get _now => _from + (_to - _from) * _curve.transform(_time.value);

  /// The fixed point changed, and with it all places.
  void move(double by) {
    _from += by;
    _to += by;
    isMoved = true;
  }

  /// After a hold there may be less to scroll through, or more until the end. A
  /// message that comes on the way to the newest one is the newest then.
  void stayWithin(ScrollMetrics metrics) {
    if (!isMoved && goal != _Goal.newest) return;
    final to = switch (goal) {
      _Goal.newest => metrics.minScrollExtent,
      _Goal.oldest => metrics.maxScrollExtent,
      _ => _to.clamp(metrics.minScrollExtent, metrics.maxScrollExtent),
    };
    final left = 1 - _curve.transform(_time.value);
    if (to == _to || left < 0.001) return;
    // From where it is now, without a jump.
    _from = to - (to - _now) / left;
    _to = to;
  }

  void _tick() {
    if (delegate.setPixels(_now).abs() >= precisionErrorTolerance) {
      delegate.goIdle();
    }
  }

  void _arrive() {
    if (_isOver) return;
    delegate.goBallistic(0);
    _onEnd(isArrived: true);
  }

  @override
  void dispatchOverscrollNotification(
    ScrollMetrics metrics,
    BuildContext context,
    double overscroll,
  ) => OverscrollNotification(
    metrics: metrics,
    context: context,
    overscroll: overscroll,
    velocity: velocity,
  ).dispatch(context);

  @override
  bool get shouldIgnorePointer => true;

  @override
  bool get isScrolling => true;

  @override
  double get velocity {
    const step = 0.001;
    final at = _time.value.clamp(step, 1 - step);
    final slope =
        (_curve.transform(at + step) - _curve.transform(at - step)) /
        (2 * step);
    return (_to - _from) * slope * _time.velocity;
  }

  @override
  void dispose() {
    _isOver = true;
    _time.dispose();
    super.dispose();
    _onEnd(isArrived: false);
  }
}

class _Controller extends ScrollController {
  _Controller({
    required this.comesBack,
    required this.toOldest,
    required this.inFull,
  });

  final ValueGetter<bool> comesBack;
  final ValueGetter<double?> toOldest;
  final double? Function(double pixels) inFull;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _Position(
    physics: physics,
    context: context,
    oldPosition: oldPosition,
    comesBack: comesBack,
    toOldest: toOldest,
    inFull: inFull,
  );
}

class _Position extends ScrollPositionWithSingleContext {
  _Position({
    required super.physics,
    required super.context,
    required super.oldPosition,
    required this.comesBack,
    required this.toOldest,
    required this.inFull,
  });

  final ValueGetter<bool> comesBack;
  final ValueGetter<double?> toOldest;
  final double? Function(double pixels) inFull;

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final isDone = super.applyContentDimensions(
      minScrollExtent,
      switch (toOldest()) {
        final end? when end < maxScrollExtent => math.max(minScrollExtent, end),
        _ => maxScrollExtent,
      },
    );
    // At first the list only guesses how high its items are, and where few are
    // left, its ends are the same once it knows.
    final to = inFull(pixels);
    if (to == null || (to - pixels).abs() < 0.5) return isDone;
    correctPixels(to);
    return false;
  }

  ScrollMetrics? _corrected;

  /// A layout can ask several times until the list knows how long it is. The
  /// change of the view is to be followed only once.
  @override
  bool correctForNewDimensions(
    ScrollMetrics oldPosition,
    ScrollMetrics newPosition,
  ) {
    final isAgain = identical(oldPosition, _corrected);
    _corrected = oldPosition;
    return super.correctForNewDimensions(
      isAgain
          ? oldPosition.copyWith(
              viewportDimension: newPosition.viewportDimension,
            )
          : oldPosition,
      newPosition,
    );
  }

  /// The wheel.
  @override
  void pointerScroll(double delta) {
    if (delta != 0 && comesBack()) return;
    super.pointerScroll(delta);
  }
}

/// Stays at the newest message if it was there before the content changed, and
/// below the finger while the space changes.
class _FollowNewest extends ScrollPhysics {
  const _FollowNewest({
    required this.isPlacing,
    required this.isHolding,
    required this.isApart,
    required this.heldAt,
    super.parent,
  });

  /// While the view goes to another message on purpose.
  final ValueGetter<bool> isPlacing;

  /// While items go or come around a message that stays, and afterwards if they
  /// do not fill the view.
  final ValueGetter<bool> isHolding, isApart;
  final double Function(double pixels) heldAt;

  @override
  _FollowNewest applyTo(ScrollPhysics? ancestor) => _FollowNewest(
    isPlacing: isPlacing,
    isHolding: isHolding,
    isApart: isApart,
    heldAt: heldAt,
    parent: buildParent(ancestor),
  );

  /// Flutter begins a fling anew whenever the length of the list changes, here
  /// almost in every frame. The way it slows down on macOS begins anew too, so
  /// the fling would go another way after each change. The one of iOS does not.
  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    // The held message would be pulled to where the items end.
    if ((isHolding() || isApart()) && position.outOfRange) return null;
    final parent = this.parent;
    return parent is BouncingScrollPhysics
        ? BouncingScrollPhysics(parent: parent.parent)
              .createBallisticSimulation(position, velocity)
        : super.createBallisticSimulation(position, velocity);
  }

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (isPlacing()) return newPosition.pixels;
    if (isHolding()) return heldAt(newPosition.pixels);
    if (!isScrolling &&
        newPosition.minScrollExtent < oldPosition.minScrollExtent &&
        oldPosition.pixels - oldPosition.minScrollExtent < 1) {
      return newPosition.minScrollExtent;
    }
    // The keyboard leaves with the finger that scrolls. The messages stay
    // below the finger instead of moving twice.
    final growth =
        newPosition.viewportDimension - oldPosition.viewportDimension;
    if (isScrolling && growth != 0) {
      return math.max(newPosition.minScrollExtent, newPosition.pixels - growth);
    }
    return super.adjustPositionForNewDimensions(
      oldPosition: oldPosition,
      newPosition: newPosition,
      isScrolling: isScrolling,
      velocity: velocity,
    );
  }
}

/// Shows [child] while the list moves and a moment longer: whoever reads has
/// nothing lying on the words.
class _WhileScrolling extends StatefulWidget {
  const _WhileScrolling(this.scroll, {required this.child});

  final ScrollController scroll;
  final Widget child;

  @override
  State<_WhileScrolling> createState() => _WhileScrollingState();
}

class _WhileScrollingState extends State<_WhileScrolling> {
  /// Runs as long as it is shown.
  Timer? _end;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(_WhileScrolling old) {
    super.didUpdateWidget(old);
    if (old.scroll == widget.scroll) return;
    old.scroll.removeListener(_onScroll);
    widget.scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_onScroll);
    _end?.cancel();
    super.dispose();
  }

  void _onScroll() {
    // The list can also move while it is laid out, when nothing may change.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      return;
    }
    final isNew = _end == null;
    _end?.cancel();
    _end = Timer(AppDurations.moment, () => setState(() => _end = null));
    if (isNew) setState(() {});
  }

  @override
  Widget build(BuildContext context) => AnimatedOpacity(
    opacity: _end == null ? 0 : 1,
    duration: AppTheme.of(context).duration(AppDurations.base),
    child: widget.child,
  );
}
