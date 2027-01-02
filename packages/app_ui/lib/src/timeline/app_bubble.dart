// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../lanes/app_lane_gutter.dart';
import '../lanes/lane_colors.dart';
import '../layers/app_overlap.dart';
import '../people/app_readers.dart';
import '../reactions/app_reactions.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import '../touch/app_swipe_to_reply.dart';
import 'app_bubble_corner.dart';
import 'app_bubble_shape.dart';
import 'app_formatted_text.dart';
import 'app_lit.dart';
import 'app_own_ground.dart';
import 'app_way_light.dart';

/// A part of a text that can be pressed.
@immutable
final class AppBubbleLink {
  const AppBubbleLink(this.start, this.end, this.onPressed);

  /// The first character, and the one after the last.
  final int start, end;
  final VoidCallback onPressed;
}

/// Pictures, a file or a place in a bubble, above the text.
@immutable
final class AppBubbleMedia {
  const AppBubbleMedia({
    required this.width,
    required this.builder,
    this.isFlush = false,
    this.speaks = false,
    this.fades = false,
    this.isBare = false,
    this.placesCorner = false,
  });

  /// How wide it is where at most [widest] is free. The bubble is as wide.
  final double Function(double widest) width;

  /// May be built twice at the same time: in the conversation and above it in
  /// the menu of the message. So it holds no global keys.
  final Widget Function(BuildContext context, double width) builder;

  /// Whether it goes up to the edge, as pictures do.
  final bool isFlush;

  /// Whether a screen reader finds parts in it, such as those of an album.
  /// Otherwise the label of the message says everything.
  final bool speaks;

  /// Whether the bubble is paler until the server has the message, as with a
  /// text. Pictures and files show by themselves how far they are.
  final bool fades;

  /// Whether it stands without a bubble, as a sticker does. It is as large as
  /// it wants to be then, and has no text.
  final bool isBare;

  /// Whether it has an [AppCornerSpot], because it knows where its last line has
  /// room for the time. Otherwise that gets a line of its own.
  final bool placesCorner;
}

/// Who wrote a message, in the first line of its bubble.
@immutable
final class AppBubbleSender {
  const AppBubbleSender(
    this.name, {
    required this.color,
    this.id,
    this.onPressed,
  });

  /// Empty if there is none, and only the [id] says it.
  final String name;

  /// The one that somebody has everywhere, see `personText`. Never the only
  /// sign: the name says it.
  final Color color;

  /// Only where the name does not tell two people apart. It is never cut: its
  /// end says whose it is, and whoever takes a name also takes a similar ID.
  final String? id;

  /// Leads to them, from the name. A screen reader has it among
  /// the [AppBubble.spokenActions].
  final VoidCallback? onPressed;
}

/// Says above a message that it stands in another lane than the main one.
@immutable
final class AppBubbleLane {
  const AppBubbleLane({
    required this.text,
    required this.color,
    required this.onPressed,
  });

  final String text;

  /// Never the only sign: a symbol and [text] say the same.
  final Color color;

  /// Leads to where the lane began. A screen reader has it among the
  /// [AppBubble.spokenActions].
  final VoidCallback onPressed;
}

/// One message.
class AppBubble extends StatefulWidget {
  const AppBubble({
    super.key,
    required this.text,
    required this.isMine,
    this.sender,
    this.lane,
    this.tint,
    this.way,
    this.isFirst = true,
    this.joinsAbove = false,
    this.joinsBelow = false,
    this.isQuiet = false,
    this.isPending = false,
    this.quote,
    this.media,
    this.card,
    this.corner = const AppBubbleCorner(),
    this.isInGroup = false,
    this.reactions,
    this.gapAbove = 0,
    this.footer,
    this.links = const [],
    this.formatted,
    this.found = const [],
    this.isFocused = false,
    this.isCurrentHit = false,
    this.tools = const [],
    this.onMenu,
    this.menuHint,
    this.onDoublePress,
    this.onReply,
    this.spokenActions = const {},
    required this.semanticLabel,
  });

  /// Can be empty beside [media].
  final String text;
  final bool isMine;

  /// In the first message of somebody in a group.
  final AppBubbleSender? sender;

  /// Above the bubble, where the lines beside it do not say enough. Part of
  /// [semanticLabel].
  final AppBubbleLane? lane;

  /// The colour of the lane beside it, of which its ground has a trace.
  final Color? tint;

  /// The colour of the service it came through, where that is said by a light at
  /// its outer edge, see [AppWayLight]. Part of [semanticLabel].
  final Color? way;

  AppWayLight? _lightOf(BuildContext context) {
    final way = this.way;
    if (way == null) return null;
    final theme = AppTheme.of(context);
    return AppWayLight.on(
      theme,
      way,
      grounds: isQuiet || (media?.isBare ?? false)
          ? [theme.colors.window]
          : isMine
          ? theme.ownGroundsOf(tint)
          : [theme.colors.bubbleTheirs],
      isAtRight: isMine == (Directionality.of(context) == TextDirection.ltr),
    );
  }

  /// Whether the message before it belongs to another block. The first one points
  /// to its writer, at its upper corner.
  final bool isFirst;

  /// Whether the bubble above or below it belongs to the same block. The block is
  /// one shape then, see [AppBubbleShape].
  final bool joinsAbove, joinsBelow;

  /// Not words of the person but about the message, such as "deleted".
  final bool isQuiet;

  /// Not at the server yet.
  final bool isPending;

  /// The message that this one answers, see [AppQuote].
  final AppQuote? quote;
  final AppBubbleMedia? media;

  /// Below a text without [media], see `AppLinkCard`. It may be built twice, as
  /// [media].
  final Widget? card;

  /// Time and state, at the end of the last line.
  final AppBubbleCorner corner;

  /// Whether more than one person writes to the user here. Their messages may be
  /// a little wider then.
  final bool isInGroup;

  /// Lies on the lower edge.
  final Widget? reactions;
  final Widget? footer;

  /// Who, when, what and in which state, read as one sentence.
  final String semanticLabel;

  /// In the order of the text, without overlaps.
  final List<AppBubbleLink> links;

  /// Shown in place of [text], which says the same without a format. It marks
  /// by itself what a search found, and has its own links.
  final AppFormatted? formatted;

  /// What a search found in the text, in its order, without overlaps.
  final List<TextRange> found;

  /// Whether the keyboard is at this message.
  final bool isFocused;

  /// The one of the found messages that somebody is at. It has the same ring:
  /// the keyboard is in the field of the search meanwhile.
  final bool isCurrentHit;

  /// Beside the message while a mouse is at it. The menu has the same.
  final List<Widget> tools;

  /// What can be done with the message, with the place of the bubble on the
  /// screen: by the other mouse button, a long press or a screen reader.
  final ValueChanged<Rect>? onMenu;

  /// What a screen reader says about [onMenu].
  final String? menuHint;

  /// Two quick presses of a mouse.
  final VoidCallback? onDoublePress;

  /// A finger pulls the message towards the middle.
  final VoidCallback? onReply;

  /// Named actions of a screen reader, for what else is a gesture or a small
  /// place in the bubble.
  final Map<String, VoidCallback> spokenActions;

  /// What is free above it. A finger reaches it there too, because one line alone
  /// is a little too low for that.
  final double gapAbove;

  /// Further down it reaches into the gap of the next one.
  static double get _reach => isTouchPlatform ? 5 : 0;

  /// How much higher a bubble is for the reactions on its lower edge.
  static double reactionRoomOf(BuildContext context) =>
      AppReactions.heightOf(context) - AppReactions.hang - 7;

  static _AppBubbleState? _find(BuildContext context) {
    _AppBubbleState? found;
    void visit(Element element) {
      if (found != null) return;
      if (element case StatefulElement(:final _AppBubbleState state)) {
        found = state;
      } else {
        element.visitChildElements(visit);
      }
    }

    context.visitChildElements(visit);
    return found;
  }

  /// The bubble below [context], or null.
  static AppBubble? below(BuildContext context) => _find(context)?.widget;

  /// Its corners now. They depend on its neighbours.
  static BorderRadius? cornersBelow(BuildContext context) =>
      _find(context)?._shape.value;

  /// What is drawn of it, for a view that has to hold its place.
  static RenderBox? boxBelow(BuildContext context) =>
      _find(context)?._look.currentContext?.findRenderObject() as RenderBox?;

  /// Where it is on the screen.
  static Rect? placeBelow(BuildContext context) => _find(context)?.place;

  @override
  State<AppBubble> createState() => _AppBubbleState();
}

class _LaneLine extends StatelessWidget {
  const _LaneLine(this.lane);

  /// How much higher it is for a finger than for the eye.
  static double slackOf(BuildContext context) => math.max(
    0,
    AppControlSizes.touch -
        3 -
        math.max(
          AppTextSizes.title,
          MediaQuery.textScalerOf(context).scale(AppTextSizes.small) * 1.4,
        ),
  );

  final AppBubbleLane lane;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    // The keyboard gets there through the menu of the message.
    return ExcludeFocus(
      child: AppPressable(
        onPressed: lane.onPressed,
        shrinks: false,
        builder: (context, state) => Container(
          constraints: BoxConstraints(
            minHeight: isTouchPlatform ? AppControlSizes.touch : 0,
            minWidth: isTouchPlatform ? AppControlSizes.touch : 0,
          ),
          padding: const EdgeInsets.only(bottom: 3),
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            widthFactor: 1,
            heightFactor: 1,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  AppIcons.thread,
                  size: AppTextSizes.title,
                  color: lane.color,
                ),
                const SizedBox(width: 3),
                Flexible(
                  child: Text(
                    lane.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme
                        .text(
                          AppTextSizes.small,
                          weight: FontWeight.w600,
                          color: lane.color,
                        )
                        .copyWith(
                          decoration: state.hovered
                              ? TextDecoration.underline
                              : null,
                          decorationColor: lane.color,
                        ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AppBubbleState extends State<AppBubble> {
  final _look = GlobalKey();
  final _sender = GlobalKey();
  final _shape = AppBubbleShape();
  bool _hasMouse = false;

  /// When and where the mouse was pressed last.
  (Duration, Offset)? _press;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shape.standIn(AppBubblePlace.maybeOf(context));
  }

  @override
  void deactivate() {
    _shape.leave();
    super.deactivate();
  }

  @override
  void dispose() {
    _shape.dispose();
    super.dispose();
  }

  Rect get place {
    final box = _look.currentContext!.findRenderObject()! as RenderBox;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Not recognised as a gesture, because that would hold back every single
  /// press on a link.
  void _onDown(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryButton) {
      return;
    }
    final last = _press;
    final isSecond =
        last != null &&
        event.timeStamp - last.$1 < kDoubleTapTimeout &&
        (event.position - last.$2).distance < kDoubleTapTouchSlop;
    _press = isSecond ? null : (event.timeStamp, event.position);
    if (isSecond) widget.onDoublePress?.call();
  }

  /// Whether a press [at] this point of the screen means the writer. A finger
  /// gets more height than their line has, from the gap above and from the words
  /// below; a link or a quote there still comes first.
  bool _isAtSender(Offset at) {
    final box = _sender.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final name = box.localToGlobal(Offset.zero) & box.size;
    final bubble = place;
    // From the edge of the bubble on, not only on the letters. A short name has
    // as much width for a finger as it has height.
    final least = isTouchPlatform ? AppControlSizes.touch : 0.0;
    final (left, right) = _isLtr(context)
        ? (bubble.left, math.max(name.right, bubble.left + least))
        : (math.min(name.left, bubble.right - least), bubble.right);
    if (!isTouchPlatform) {
      return Rect.fromLTRB(left, name.top, right, name.bottom).contains(at);
    }
    final most = bubble.top - (widget.lane == null ? widget.gapAbove : 0);
    return Rect.fromLTWH(
      left,
      math.max(most, name.center.dy - AppControlSizes.touch / 2),
      right - left,
      math.max(name.height, AppControlSizes.touch),
    ).contains(at);
  }

  /// Whether a finger [at] this point of the screen means who has read it. Their
  /// pictures are small, so the corner around them counts too.
  bool _isAtReaders(Offset at) {
    RenderBox? found;
    void visit(Element element) {
      if (element.widget is AppReaders) {
        found = element.findRenderObject() as RenderBox?;
      }
      if (found == null) element.visitChildElements(visit);
    }

    _look.currentContext?.visitChildElements(visit);
    final box = found;
    if (box == null || !box.hasSize) return false;
    final pictures = box.localToGlobal(Offset.zero) & box.size;
    return Rect.fromCenter(
      center: pictures.center,
      width: math.max(pictures.width, AppControlSizes.touch),
      height: AppControlSizes.touch,
    ).contains(at);
  }

  void _setMouse(bool value) {
    if (_hasMouse != value) setState(() => _hasMouse = value);
  }

  @override
  Widget build(BuildContext context) {
    final AppBubble(
      :isMine,
      :isPending,
      :lane,
      :reactions,
      :footer,
      :onMenu,
      :onDoublePress,
      :onReply,
    ) = widget;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final gutter = LaneRowScope.maybeOf(context);
    gutter?.places.bubble = _look;
    final light = AppLit.lightOf(context);
    final settings = MediaQuery.maybeGestureSettingsOf(context);
    final look = AppShaped(
      shape: _shape,
      isMine: isMine,
      joinsAbove: widget.joinsAbove,
      joinsBelow: widget.joinsBelow,
      isFirst: widget.isFirst,
      light: widget._lightOf(context),
      child: AppBubbleLook(widget, corners: _shape, senderKey: _sender),
    );
    Widget bubble = Padding(
      padding: EdgeInsets.only(
        top: widget.lane == null ? widget.gapAbove : 0,
        bottom: AppBubble._reach,
      ),
      child: ListenableBuilder(
        listenable: light ?? kAlwaysDismissedAnimation,
        builder: (context, child) => AppFocusRing(
          // Where somebody went to has one of light until that is out.
          isVisible:
              (widget.isFocused || widget.isCurrentHit) && !AppLit.isLit(light),
          radius: AppRadii.xl,
          corners: _shape,
          child: child!,
        ),
        child: AnimatedOpacity(
          key: _look,
          opacity: isPending && (widget.media?.fades ?? true) ? 0.62 : 1,
          duration: theme.duration(AppDurations.base),
          // Of a sticker only that itself lights up, not its time below.
          child: widget.media?.isBare ?? false
              ? look
              : AppLit(corners: _shape, child: look),
        ),
      ),
    );
    bubble = GestureDetector(
      excludeFromSemantics: true,
      onSecondaryTapUp: onMenu == null ? null : (_) => onMenu(place),
      // One for both: there is one around every message.
      child: RawGestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        gestures: {
          if (onMenu != null)
            LongPressGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer
                >(
                  // A mouse has its other button.
                  () => LongPressGestureRecognizer(
                    supportedDevices: const {
                      PointerDeviceKind.touch,
                      PointerDeviceKind.stylus,
                    },
                  ),
                  (press) => press
                    ..gestureSettings = settings
                    ..onLongPressStart = (_) {
                      AppHaptics.of(context).mark();
                      onMenu(place);
                    },
                ),
          if (widget.sender?.onPressed case final onSender?)
            _SenderTap: GestureRecognizerFactoryWithHandlers<_SenderTap>(
              () => _SenderTap(_isAtSender),
              (tap) => tap
                ..gestureSettings = settings
                ..onTap = onSender,
            ),
          // The pictures themselves take a mouse, see [AppReaders].
          if (isTouchPlatform)
            if (widget.corner.readers?.onPressed case final onReaders?)
              _ReadersTap: GestureRecognizerFactoryWithHandlers<_ReadersTap>(
                () => _ReadersTap(_isAtReaders),
                (tap) => tap
                  ..gestureSettings = settings
                  ..onTap = onReaders,
              ),
        },
        child: bubble,
      ),
    );
    if (onDoublePress != null) {
      bubble = Listener(onPointerDown: _onDown, child: bubble);
    }
    Widget? shownTools() {
      if (!_hasMouse || widget.tools.isEmpty) return null;
      Widget tools = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: widget.tools),
      );
      // The line from the lane to the message ends beside them.
      if (gutter != null) {
        tools = ColoredBox(color: colors.window, child: tools);
      }
      return ExcludeSemantics(child: ExcludeFocus(child: tools));
    }

    final spoken = Semantics(
      container: true,
      label: widget.semanticLabel,
      excludeSemantics: !(widget.media?.speaks ?? false),
      explicitChildNodes: widget.media?.speaks ?? false,
      focusable: true,
      focused: widget.isFocused,
      selected: widget.isCurrentHit ? true : null,
      onTap: onMenu == null ? null : () => onMenu(place),
      onTapHint: widget.menuHint,
      customSemanticsActions: {
        for (final MapEntry(:key, :value) in widget.spokenActions.entries)
          CustomSemanticsAction(label: key): value,
      },
      child: bubble,
    );
    Widget content = Column(
      crossAxisAlignment: isMine
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lane != null)
          // Part of the label of the message.
          ExcludeSemantics(
            child: Padding(
              padding: EdgeInsets.fromLTRB(13, widget.gapAbove, 13, 0),
              child: AppOverlap(
                // The finger needs more height than the words have.
                above: isTouchPlatform ? _LaneLine.slackOf(context) : 0,
                child: _LaneLine(lane),
              ),
            ),
          ),
        LayoutBuilder(
          builder: (context, box) {
            // Room for the tools, so that the text never moves for them. A finger
            // has none, but it still has to be seen whose side it is.
            final room = isTouchPlatform || widget.tools.isEmpty
                ? box.maxWidth - 24
                : box.maxWidth - 2 * AppControlSizes.compact - 12;
            // As wide as without lanes, as far as there is room: then most texts
            // keep their lines when the first lane opens.
            final share =
                (box.maxWidth + (gutter?.inset ?? 0)) *
                (widget.isInGroup && !isMine ? 0.87 : 0.78);
            final widest = math.max(0, math.min(math.min(share, room), 460));
            final isRight = isMine == _isLtr(context);
            final within = ConstrainedBox(
              constraints: BoxConstraints(maxWidth: widest.toDouble()),
              child: isTouchPlatform
                  ? AppOverlap(below: AppBubble._reach, child: spoken)
                  : spoken,
            );
            // A finger never brings the tools.
            if (isTouchPlatform || widget.tools.isEmpty) return within;
            return Row(
              mainAxisSize: MainAxisSize.min,
              textDirection: isRight ? TextDirection.rtl : TextDirection.ltr,
              children: [
                Flexible(child: within),
                ?shownTools(),
              ],
            );
          },
        ),
        ?reactions,
        ?footer,
      ],
    );
    if (onReply != null) {
      content = AppSwipeToReply(
        towardsEnd: !isMine,
        onReply: onReply,
        child: content,
      );
    }
    if (widget.tools.isEmpty) return content;
    return MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: (_) => _setMouse(true),
      onHover: (_) => _setMouse(true),
      onExit: (_) => _setMouse(false),
      child: content,
    );
  }

  static bool _isLtr(BuildContext context) =>
      Directionality.of(context) == TextDirection.ltr;
}

/// Knows nothing of a press anywhere else, so that it takes none away from what
/// lies around the bubble.
class _SenderTap extends TapGestureRecognizer {
  _SenderTap(this._isAt);

  final bool Function(Offset at) _isAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      _isAt(event.position) && super.isPointerAllowed(event);
}

class _ReadersTap extends _SenderTap {
  _ReadersTap(super.isAt);
}

/// What an [AppBubble] looks like, without anything that can be done with it.
class AppBubbleLook extends StatefulWidget {
  const AppBubbleLook(
    this.bubble, {
    super.key,
    required this.corners,
    this.senderKey,
  });

  final AppBubble bubble;

  /// Known when it is painted.
  final ValueListenable<BorderRadius> corners;

  /// Finds the name of the writer.
  final GlobalKey? senderKey;

  @override
  State<AppBubbleLook> createState() => _AppBubbleLookState();
}

class _AppBubbleLookState extends State<AppBubbleLook> {
  /// One for each link, in the same order.
  final _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(AppBubbleLook old) {
    super.didUpdateWidget(old);
    _listen();
  }

  void _listen() {
    final presses = [for (final link in widget.bubble.links) link.onPressed];
    while (_taps.length > presses.length) {
      _taps.removeLast().dispose();
    }
    while (_taps.length < presses.length) {
      _taps.add(TapGestureRecognizer());
    }
    for (final (i, press) in presses.indexed) {
      _taps[i].onTap = press;
    }
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  TextSpan _text(TextStyle foundStyle) {
    final AppBubble(:text, :links, :found) = widget.bubble;
    var end = 0;
    // What was found can begin inside a link and end behind it.
    List<InlineSpan> piece(int from, int to, [TapGestureRecognizer? tap]) => [
      for (final (start, stop, isFound) in splitAt(found, from, to))
        TextSpan(
          text: text.substring(start, stop),
          style: isFound ? foundStyle : null,
          mouseCursor: tap == null ? null : SystemMouseCursors.click,
          recognizer: tap,
        ),
    ];
    return TextSpan(
      children: [
        for (final (i, link) in links.indexed) ...[
          ...piece(end, link.start),
          TextSpan(
            style: const TextStyle(decoration: TextDecoration.underline),
            children: piece(link.start, end = link.end, _taps[i]),
          ),
        ],
        ...piece(end, text.length),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final corners = widget.corners;
    final AppBubble(:isMine, :isQuiet, :quote, :media, :card) = widget.bubble;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final round = theme.radius(AppRadii.xl).topLeft;
    final color = isQuiet
        ? colors.textMuted
        : isMine
        ? theme.ownText
        : colors.text;
    final hasOwnGround = isMine && !isQuiet;
    final tint = widget.bubble.tint;
    // An own one has it from [AppOwnGround].
    final ground = isQuiet || hasOwnGround
        ? null
        : tint == null
        ? colors.bubbleTheirs
        : theme.laneTrace(tint, on: colors.bubbleTheirs);
    final light = widget.bubble._lightOf(context);
    // A picture would cover the one on the ground.
    final isCovered = media?.isFlush ?? false;
    Widget onGround(Widget child) => hasOwnGround
        ? AppOwnGround(
            corners: corners,
            lane: tint,
            light: light,
            showsLight: !isCovered,
            child: child,
          )
        : child;
    final quiet = hasOwnGround
        ? theme.ownMuted
        // The trace of a lane takes a little of its contrast.
        : widget.bubble.tint != null && !isQuiet
        ? color.withValues(alpha: 0.66)
        : colors.textMuted;
    final corner = widget.bubble.corner.isEmpty
        ? null
        : AppCornerText(widget.bubble.corner, color: quiet);
    final words = Text.rich(
      _text(foundTextStyle(theme)),
      style: theme.text(AppTextSizes.body, color: color),
    );
    final isPlain = media == null && quote == null && card == null;
    final name = switch (widget.bubble.sender) {
      final sender? => _Sender(sender, nameKey: widget.senderKey),
      null => null,
    };
    final formatted = widget.bubble.formatted;
    final text = formatted != null
        ? AppFormattedText(
            formatted,
            color: color,
            quiet: quiet,
            name: isPlain ? name : null,
            corner: corner,
          )
        : corner == null && (name == null || !isPlain)
        ? words
        : AppTextWithCorner(
            name: isPlain ? name : null,
            text: words,
            corner: corner,
          );
    final head = theme.space(7);
    // The reactions lie on the lower edge, clear of the last line.
    final foot =
        theme.space(9) +
        (widget.bubble.reactions == null
            ? 0
            : AppBubble.reactionRoomOf(context));
    if (media != null && media.isBare) {
      return LayoutBuilder(
        builder: (context, box) => Column(
          crossAxisAlignment: isMine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (name != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: ExcludeSemantics(child: name),
              ),
            if (quote != null)
              ExcludeSemantics(
                child: Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.bubbleTheirs,
                    borderRadius: BorderRadius.all(round),
                  ),
                  child: quote,
                ),
              ),
            AppLit(
              // It has the shape that is drawn.
              corners: null,
              child: CustomPaint(
                // Behind what is drawn, which mostly leaves its edge empty.
                painter: AppFreeLightPainter(corners, light),
                child: media.builder(context, media.width(box.maxWidth)),
              ),
            ),
            // It has no ground of its own.
            if (corner != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: ExcludeSemantics(
                  child: AppCornerText(
                    widget.bubble.corner,
                    isAlone: true,
                    color: colors.textMuted,
                  ),
                ),
              ),
          ],
        ),
      );
    }
    if (media != null) {
      final hasText = widget.bubble.text.isNotEmpty;
      final isAlone = media.isFlush && !hasText && quote == null;
      return onGround(
        CustomPaint(
          painter: ground == null
              ? null
              : AppShapePainter(
                  corners,
                  color: ground,
                  light: light,
                  lightWidth: isCovered ? 0 : AppWayLight.width,
                ),
          // A white picture ends somewhere too.
          foregroundPainter: isCovered
              ? AppShapePainter(
                  corners,
                  border: isAlone && name == null
                      ? Border.all(color: colors.separator)
                      : null,
                  light: light,
                  lightWidth: AppWayLight.narrow,
                )
              : null,
          child: ClipRRect(
            clipper: AppShapeClipper(corners),
            child: LayoutBuilder(
              builder: (context, box) {
                final side = media.isFlush ? 0.0 : 10.0;
                final width = media.width(box.maxWidth - 2 * side);
                Widget view = media.builder(context, width);
                // Of a small picture it would hide too much, and what is said on it
                // stands at the other end.
                final isOnPicture =
                    media.isFlush &&
                    width >= 180 * MediaQuery.textScalerOf(context).scale(1);
                final isBelow = !hasText && corner != null;
                if (isBelow) {
                  view = media.isFlush
                      ? isOnPicture
                            ? Stack(
                                children: [
                                  view,
                                  PositionedDirectional(
                                    end: 8,
                                    bottom:
                                        8 +
                                        (widget.bubble.reactions == null
                                            ? 0
                                            : AppBubble.reactionRoomOf(
                                                context,
                                              )),
                                    child: _OnPicture(widget.bubble.corner),
                                  ),
                                ],
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  view,
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      8,
                                      4,
                                      8,
                                      foot - 3,
                                    ),
                                    child: Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: ExcludeSemantics(child: corner),
                                    ),
                                  ),
                                ],
                              )
                      : media.placesCorner
                      ? AppCornerScope(
                          corner: ExcludeSemantics(child: corner),
                          child: view,
                        )
                      : AppCornerScope(
                          corner: ExcludeSemantics(child: corner),
                          child: AppCornerSpot(child: view),
                        );
                }
                return SizedBox(
                  width: width + 2 * side,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (name != null)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            13,
                            head,
                            13,
                            media.isFlush || quote != null ? 5 : 0,
                          ),
                          child: ExcludeSemantics(child: name),
                        ),
                      if (quote != null)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            6,
                            name == null ? 6 : 0,
                            6,
                            media.isFlush ? 6 : 0,
                          ),
                          child: ExcludeSemantics(child: quote),
                        ),
                      Padding(
                        padding: media.isFlush
                            ? EdgeInsets.zero
                            : EdgeInsets.fromLTRB(
                                side,
                                name == null ? 10 : 5,
                                side,
                                hasText
                                    ? 0
                                    : isBelow
                                    ? foot - 2
                                    : foot,
                              ),
                        child: view,
                      ),
                      if (hasText)
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            13,
                            theme.space(7),
                            13,
                            foot,
                          ),
                          child: ExcludeSemantics(child: text),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
    }
    final content = isPlain
        // So that it is as wide as its widest part, and all others too.
        ? formatted == null
              ? text
              : IntrinsicWidth(child: text)
        : IntrinsicWidth(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (name != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      7,
                      head,
                      7,
                      quote == null ? 0 : 5,
                    ),
                    child: name,
                  ),
                ?quote,
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    7,
                    quote != null
                        ? theme.space(6)
                        : name != null
                        ? 0
                        : theme.space(8),
                    7,
                    card == null ? 0 : theme.space(8),
                  ),
                  child: text,
                ),
                ?card,
              ],
            ),
          );
    // An edge of its own takes a line of the room.
    final edge = isQuiet ? 1.0 : 0.0;
    return onGround(
      CustomPaint(
        painter: hasOwnGround
            ? null
            : AppShapePainter(
                corners,
                color: ground,
                border: isQuiet ? Border.all(color: colors.separator) : null,
                light: light,
              ),
        child: Padding(
          padding: isPlain
              ? EdgeInsets.fromLTRB(
                  13 + edge,
                  (name == null ? theme.space(8) : head) + edge,
                  13 + edge,
                  foot + edge,
                )
              : EdgeInsets.fromLTRB(
                  6 + edge,
                  (quote != null && name == null ? 6 : 0) + edge,
                  6 + edge,
                  (card == null ? foot : 6 + foot - theme.space(9)) + edge,
                ),
          child: content,
        ),
      ),
    );
  }
}

/// The corner of a bubble where that is a picture.
class _OnPicture extends StatelessWidget {
  const _OnPicture(this.corner);

  final AppBubbleCorner corner;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: theme.colors.mediaOverlay,
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: AppCornerText(
            corner,
            color: theme.colors.onColor,
            isAlone: true,
          ),
        ),
      ),
    );
  }
}

/// [_Name], with a cursor that says it can be pressed.
class _Sender extends StatelessWidget {
  const _Sender(this.sender, {this.nameKey});

  final AppBubbleSender sender;
  final GlobalKey? nameKey;

  @override
  Widget build(BuildContext context) {
    final name = _Name(sender, key: nameKey);
    // There is one at most messages of a group, and a finger has no cursor.
    if (isTouchPlatform || sender.onPressed == null) return name;
    return Align(
      alignment: AlignmentDirectional.topStart,
      widthFactor: 1,
      heightFactor: 1,
      child: MouseRegion(cursor: SystemMouseCursors.click, child: name),
    );
  }
}

/// The name is one line. An ID stands behind it, or below it if it does not fit
/// there as a whole.
class _Name extends StatelessWidget {
  const _Name(this.sender, {super.key});

  final AppBubbleSender sender;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final style = theme
        .text(AppTextSizes.small, weight: FontWeight.w600, color: sender.color)
        .copyWith(height: 1.3);
    final name = Text(
      sender.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final id = sender.id;
    if (id == null) return name;
    if (sender.name.isEmpty) return Text(id, style: style);
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Padding(padding: const EdgeInsetsDirectional.only(end: 6), child: name),
        Text(
          id,
          style: theme
              .text(AppTextSizes.caption, color: theme.colors.textMuted)
              .copyWith(height: 1.2),
        ),
      ],
    );
  }
}

/// How a text looks where a search found something: bold on a ground of its
/// own, so that the colour is not the only sign.
TextStyle foundTextStyle(AppThemeData theme) => TextStyle(
  fontWeight: FontWeight.w700,
  color: theme.colors.markText,
  backgroundColor: theme.colors.mark,
);

/// Cuts the part of a text between [from] and [to] where one of the [ranges]
/// begins or ends, and says which pieces lie in one.
List<(int start, int end, bool isInside)> splitAt(
  List<TextRange> ranges,
  int from,
  int to,
) {
  final pieces = <(int, int, bool)>[];
  var at = from;
  for (final range in ranges) {
    final start = range.start.clamp(at, to);
    final end = range.end.clamp(at, to);
    if (end <= start) continue;
    if (start > at) pieces.add((at, start, false));
    pieces.add((start, end, true));
    at = end;
  }
  if (at < to) pieces.add((at, to, false));
  return pieces;
}

/// The message that another one answers, small above its text.
class AppQuote extends StatelessWidget {
  const AppQuote({
    super.key,
    required this.text,
    this.sender,
    this.isQuiet = false,
    this.onAccent = false,
    this.onPressed,
  });

  final String? sender;
  final String text;

  /// Said about the message instead of its words.
  final bool isQuiet;

  /// Whether it lies on an own bubble.
  final bool onAccent;

  /// Leads to the message.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final color = onAccent ? theme.ownText : colors.text;
    final muted = onAccent ? theme.ownMuted : colors.textMuted;
    return MouseRegion(
      cursor: onPressed == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onPressed,
        child: Container(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          decoration: BoxDecoration(
            color: onAccent ? theme.ownQuote : colors.quoteTheirs,
            borderRadius: theme.radius(AppRadii.l),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (sender != null)
                Text(
                  sender!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
                    color: color,
                  ),
                ),
              Text(
                text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme
                    .text(AppTextSizes.small, color: muted)
                    .copyWith(fontStyle: isQuiet ? FontStyle.italic : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What has to be explained about a message, below it.
class AppMessageNote extends StatelessWidget {
  const AppMessageNote({
    super.key,
    required this.text,
    this.icon,
    this.warns = false,
    this.atEnd = false,
    this.actions = const [],
  });

  final String text;
  final AppIconData? icon;
  final bool warns;

  /// Below an own message, so that a second line stays at its side.
  final bool atEnd;

  /// They stay together when they do not fit beside the text.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = warns ? theme.colors.warning : theme.colors.textMuted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
      child: Wrap(
        alignment: atEnd ? WrapAlignment.end : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          // Part of the label of the message.
          ExcludeSemantics(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  AppIcon(icon!, size: AppTextSizes.body, color: color),
                  const SizedBox(width: 4),
                ],
                Flexible(
                  child: Text(
                    text,
                    style: theme.text(
                      AppTextSizes.caption,
                      weight: warns ? FontWeight.w600 : null,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty)
            Wrap(
              alignment: atEnd ? WrapAlignment.end : WrapAlignment.start,
              spacing: 4,
              children: actions,
            ),
        ],
      ),
    );
  }
}

/// The day of the messages below it.
class AppDayLabel extends StatelessWidget {
  const AppDayLabel(this.text, {super.key, this.isSilence = false});

  final String text;

  /// It says that nobody wrote for hours. The lanes beside it are dashed.
  final bool isSilence;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    if (LaneRowScope.maybeOf(context)?.places case final places?) {
      if (isSilence) {
        places.silence = context;
      } else if (places.silence == context) {
        places.silence = null;
      }
    }
    return Padding(
      padding: EdgeInsets.only(top: theme.space(16)),
      child: Center(
        child: Semantics(
          header: true,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: theme.text(
              AppTextSizes.caption,
              weight: FontWeight.w600,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the messages begin that nobody has seen yet.
class AppNewLabel extends StatelessWidget {
  const AppNewLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final line = Expanded(child: Container(height: 1, color: colors.separator));
    return Padding(
      padding: EdgeInsets.only(top: theme.space(12)),
      child: Semantics(
        header: true,
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              line,
              ConstrainedBox(
                // Something of the line always shows.
                constraints: BoxConstraints(
                  maxWidth: math.max(0, box.maxWidth - 48),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: colors.news,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          text,
                          style: theme.text(
                            AppTextSizes.caption,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              line,
            ],
          ),
        ),
      ),
    );
  }
}

/// The day of what is at the top of the view, while its own label is further up.
/// Decoration for screen readers, which find the labels among the messages.
class AppDaySign extends StatelessWidget {
  const AppDaySign(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.window,
          border: Border.all(color: colors.separator, width: 0.5),
          borderRadius: theme.radius(AppRadii.full),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 3),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.text(
              AppTextSizes.caption,
              weight: FontWeight.w600,
              color: colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
