// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../lanes/app_lane_gutter.dart';
import '../lanes/lane_colors.dart';
import '../theme/app_theme.dart';
import '../timeline/app_bubble_corner.dart';
import '../timeline/app_bubble_shape.dart';
import '../timeline/app_own_ground.dart';
import '../timeline/app_way_light.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'app_found_words.dart';
import 'app_mail_pictures.dart';
import 'app_mail_piece.dart';
import 'app_mail_texts.dart';

/// A mail in a conversation, as a bubble: what the sender wrote, in the letters
/// of the app. Whatever the app says about it stands outside, in [below], so
/// that no mail can say such a thing itself.
class AppMailCard extends StatelessWidget {
  const AppMailCard({
    super.key,
    required this.isMine,
    this.subject,
    this.sender,
    this.way,
    this.quote,
    required this.pieces,
    this.preview,
    this.isBeginning = false,
    required this.texts,
    required this.pictures,
    required this.onLink,
    this.more,
    this.files = const [],
    required this.corner,
    this.below = const [],
    this.isPending = false,
    this.isFocused = false,
    this.isCurrentHit = false,
    required this.label,
    required this.onMenu,
    this.menuHint,
    this.spokenActions = const {},
    this.onOpen,
  });

  /// Shows the whole mail elsewhere, from a press anywhere on the card. Then
  /// [preview] is the beginning of it, in the letters of a message.
  final VoidCallback? onOpen;

  final bool isMine;

  /// Where another one begins. Above the words, as the sender wrote it.
  final String? subject;

  /// Where others than one person write, with the address.
  final String? sender;

  /// See `AppBubble.way`.
  final Color? way;

  /// What the mail answers, see `AppQuote`.
  final Widget? quote;
  final List<ShownPiece> pieces;

  /// The first words, while [pieces] are not read yet, or what stands in their
  /// place. Quiet, because it is not all.
  final String? preview;

  /// The rest of [preview] is here in a moment. It has its letters already, so
  /// that the words do not change when it comes.
  final bool isBeginning;
  final AppMailTexts texts;
  final AppMailPictures pictures;
  final ValueChanged<ShownLink> onLink;

  /// Shows the rest, and how that is called.
  final (String, VoidCallback)? more;

  /// See `AppFileRow`.
  final List<Widget> files;
  final AppBubbleCorner corner;
  final List<Widget> below;

  /// Not at the server yet.
  final bool isPending;
  final bool isFocused;

  /// The one of what was found that somebody is at. It has the same ring, because
  /// all others have the same marks.
  final bool isCurrentHit;

  /// Who and when, for a screen reader. The words are read by themselves.
  final String label;

  /// With the place of the bubble on the screen.
  final ValueChanged<Rect> onMenu;
  final String? menuHint;
  final Map<String, VoidCallback> spokenActions;

  /// Longer lines are hard to read.
  static const widest = 560.0;

  /// It has to be seen whose side it is, but a mail needs room. Beside lanes it
  /// is as wide as without them as far as 24 stay free.
  static double _widest(double room, double lanes) {
    final all = room + lanes;
    final width = math.min(math.max(all * 0.84, all - 72), widest);
    return lanes == 0 ? width : math.min(width, math.max(0, room - 24));
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final round = theme.radius(AppRadii.xl).topLeft;
    final small = theme.radius(AppRadii.xs).topLeft;
    final corners = BorderRadiusDirectional.only(
      topStart: round,
      topEnd: round,
      bottomStart: isMine ? round : small,
      bottomEnd: isMine ? small : round,
    );
    final shape = AlwaysStoppedAnimation(
      corners.resolve(Directionality.of(context)),
    );
    final light = way == null
        ? null
        : AppWayLight.on(
            theme,
            way!,
            grounds: isMine
                ? theme.ownGroundsOf(null)
                : [theme.colors.bubbleTheirs],
            isAtRight:
                isMine == (Directionality.of(context) == TextDirection.ltr),
          );
    Widget inside = Builder(builder: _inside);
    if (isMine) inside = AppOnAccent(child: inside);
    final bubble = Builder(
      builder: (context) {
        void open() {
          final box = context.findRenderObject()! as RenderBox;
          onMenu(box.localToGlobal(Offset.zero) & box.size);
        }

        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: label,
          button: onOpen != null,
          onTap: onOpen,
          focused: isFocused,
          selected: isCurrentHit ? true : null,
          onLongPress: open,
          onLongPressHint: menuHint,
          customSemanticsActions: {
            for (final MapEntry(:key, :value) in spokenActions.entries)
              CustomSemanticsAction(label: key): value,
          },
          child: GestureDetector(
            excludeFromSemantics: true,
            onTap: onOpen,
            onSecondaryTapUp: (_) => open(),
            onLongPressStart: isTouchPlatform
                ? (_) {
                    AppHaptics.of(context).mark();
                    open();
                  }
                : null,
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            },
            child: AppFocusRing(
              isVisible: isFocused || isCurrentHit,
              radius: AppRadii.xl,
              corners: shape,
              child: AnimatedOpacity(
                opacity: isPending ? 0.62 : 1,
                duration: theme.duration(AppDurations.base),
                child: isMine
                    ? AppOwnGround(corners: shape, light: light, child: inside)
                    : CustomPaint(
                        painter: AppShapePainter(
                          shape,
                          color: theme.colors.bubbleTheirs,
                          light: light,
                        ),
                        child: inside,
                      ),
              ),
            ),
          ),
        );
      },
    );
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: isMine
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: _widest(
              box.maxWidth,
              LaneRowScope.maybeOf(context)?.inset ?? 0,
            ),
          ),
          child: Column(
            crossAxisAlignment: isMine
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              LaneGoal(child: bubble),
              ...below,
            ],
          ),
        ),
      ),
    );
  }

  Widget _inside(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.small, color: colors.textMuted);
    // Short words make a small bubble. Tables and pictures need its width.
    final isShort = pieces.every(
      (piece) =>
          piece.block is ShownText && piece.indent == 0 && piece.quotes == 0,
    );
    final content = Column(
      crossAxisAlignment: isShort
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (sender case final sender?)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(
              AppFoundWords.spanOf(context, sender),
              style: quiet.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        if (subject case final subject?)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(
              AppFoundWords.spanOf(context, subject),
              style: theme.text(AppTextSizes.body, weight: FontWeight.w700),
            ),
          ),
        if (quote case final quote?)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: quote,
          ),
        if (preview case final preview?)
          Padding(
            padding: EdgeInsets.symmetric(
              vertical: theme.space(isBeginning ? 2 : 3),
            ),
            child: onOpen == null
                ? Text.rich(
                    AppFoundWords.spanOf(context, preview),
                    style: isBeginning ? theme.text(AppTextSizes.body) : quiet,
                  )
                : Text.rich(
                    AppFoundWords.spanOf(context, preview),
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.text(AppTextSizes.body),
                  ),
          ),
        for (final (index, piece) in pieces.indexed)
          AppMailPiece(
            key: ValueKey(index),
            piece: piece,
            texts: texts,
            pictures: pictures,
            onLink: onLink,
            isTight: isShort,
          ),
        for (final file in files)
          Padding(padding: const EdgeInsets.only(top: 8), child: file),
        if (more case (final label, final onPressed))
          Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: 1,
            heightFactor: 1,
            child: AppPressable(
              onPressed: onPressed,
              radius: AppRadii.s,
              shrinks: false,
              minSize: isTouchPlatform ? AppControlSizes.touch : 0,
              builder: (context, state) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Text(
                  label,
                  style: theme
                      .text(AppTextSizes.small, weight: FontWeight.w600)
                      .copyWith(
                        decoration: state.hovered
                            ? TextDecoration.underline
                            : null,
                      ),
                ),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(14, theme.space(9), 14, theme.space(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          content,
          const SizedBox(height: 2),
          ExcludeSemantics(
            child: AppCornerText(corner, color: colors.textMuted),
          ),
        ],
      ),
    );
  }
}
