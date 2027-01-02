// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_tooltip.dart';
import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../lanes/lane_colors.dart';
import '../layers/app_glass.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_input.dart';
import 'app_voice_recorder.dart';
import 'send_menu.dart';

/// The field for a new message with its send button.
///
/// With a keyboard Enter sends and Shift+Enter starts a new line; on phones
/// Enter starts a new line, as everywhere there.
class AppComposer extends StatefulWidget {
  const AppComposer({
    super.key,
    required this.controller,
    required this.label,
    this.shortLabel,
    required this.sendLabel,
    required this.onSend,
    this.focusNode,
    this.onChanged,
    this.onArrowUp,
    this.onEscape,
    this.isChanging = false,
    this.color,
    this.onSendMenu,
    this.sendMenuLabel = '',
    this.onAttach,
    this.attachLabel = '',
    this.attachShortcut = const [],
    this.voice,
    this.onInserted,
    this.head,
    this.sign,
  });

  /// Above the text, on the same glass: where it goes, if that has to be said.
  final Widget? head;

  /// Before the text, for an `AppWaySign`.
  final Widget? sign;

  final TextEditingController controller;
  final String label;

  /// Stands in the empty field in place of [label] where that is too long, as
  /// in large text. A screen reader always hears the long one.
  final String? shortLabel;
  final String sendLabel;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;

  /// Never called without text. Null while nothing can be sent; writing goes on.
  final VoidCallback? onSend;

  /// Arrow up while the field is empty.
  final VoidCallback? onArrowUp;

  /// Null leaves the key to whatever is around the field.
  final VoidCallback? onEscape;

  /// A sent message is changed instead of writing a new one.
  final bool isChanging;

  /// Of the send button: the lane that the text goes to. Never the only sign of
  /// it, [label] says it in words.
  final Color? color;

  /// Other ways to send the text, beside the place of the button: a long press,
  /// the other button of the mouse and an action for screen readers, which
  /// calls it [sendMenuLabel]. Null while there are none.
  final ValueChanged<Rect>? onSendMenu;
  final String sendMenuLabel;

  /// Lets somebody choose files. It gets the place of its button on the
  /// screen. Null while none can be sent, such as during a change.
  final ValueChanged<Rect>? onAttach;
  final String attachLabel;
  final List<String> attachShortcut;

  /// The microphone, in the place of the send button while the field is empty.
  final AppVoiceInput? voice;

  /// See [AppTextInput.onInserted].
  final ValueChanged<Uint8List?>? onInserted;

  /// From its edge to its buttons.
  static const inside = 5.0;

  @override
  State<AppComposer> createState() => _AppComposerState();
}

class _AppComposerState extends State<AppComposer> {
  /// How far a finger is on its way to discard, from 0 to 1.
  final _slide = ValueNotifier<double>(0);

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  bool _canSend(TextEditingValue value) =>
      widget.onSend != null && value.text.trim().isNotEmpty;

  bool get _isComposing =>
      widget.controller.value.isComposingRangeValid &&
      !widget.controller.value.composing.isCollapsed;

  /// Fixed keys, because they mean something only here.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    final special = key == LogicalKeyboardKey.escape
        ? widget.onEscape
        : key == LogicalKeyboardKey.arrowUp && widget.controller.text.isEmpty
        ? widget.onArrowUp
        : null;
    if (special != null && !_isComposing) {
      if (event is KeyDownEvent) special();
      return event is KeyUpEvent
          ? KeyEventResult.ignored
          : KeyEventResult.handled;
    }
    final isEnter =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (!isEnter ||
        event is KeyUpEvent ||
        HardwareKeyboard.instance.isShiftPressed ||
        // Of a command that does nothing just now, never of sending.
        HardwareKeyboard.instance.isAltPressed ||
        // The key accepts a suggestion while a word is being composed.
        _isComposing) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && _canSend(widget.controller.value)) {
      widget.onSend!();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final AppComposer(
      :controller,
      :label,
      :sendLabel,
      :onSend,
      :onAttach,
      :attachLabel,
      :attachShortcut,
      :isChanging,
      :voice,
    ) = widget;
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final lane = widget.color ?? colors.accent;
    final panel = voice?.panel;
    final isHeld = voice?.isHeld ?? false;
    final field = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (onAttach != null)
          Builder(
            builder: (context) => AppTooltip(
              text: attachLabel,
              shortcut: attachShortcut,
              child: AppPressable(
                label: attachLabel,
                onPressed: () {
                  final box = context.findRenderObject()! as RenderBox;
                  onAttach(box.localToGlobal(Offset.zero) & box.size);
                },
                builder: (context, state) => AnimatedContainer(
                  duration: theme.duration(AppDurations.fast),
                  width: AppControlSizes.touch,
                  height: AppControlSizes.touch,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: state.hovered || state.pressed
                        ? colors.hover
                        : const Color(0x00000000),
                    shape: BoxShape.circle,
                  ),
                  child: AppIcon(AppIcons.clip, color: colors.text),
                ),
              ),
            ),
          ),
        if (widget.sign case final sign?)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: onAttach == null ? 6 : 0,
            ),
            child: sign,
          ),
        Expanded(
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppControlSizes.touch),
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                onAttach == null && widget.sign == null ? 14 : 4,
                11,
                8,
                11,
              ),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _onKey,
                child: AppTextInput(
                  controller: controller,
                  focusNode: widget.focusNode,
                  label: label,
                  placeholder: label,
                  shortPlaceholder: widget.shortLabel,
                  minLines: 1,
                  maxLines: 6,
                  isProse: true,
                  capitalization: TextCapitalization.sentences,
                  action: TextInputAction.newline,
                  onChanged: widget.onChanged,
                  onInserted: widget.onInserted,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    final glass = AppGlass(
      radius: AppRadii.xxl,
      padding: const EdgeInsets.all(AppComposer.inside),
      child: _below(
        widget.head,
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // It stays while a finger holds the button: a keyboard that goes
                  // would move everything away below the finger.
                  Offstage(
                    offstage: panel != null && !isHeld,
                    child: ExcludeFocus(
                      excluding: panel != null && !isHeld,
                      child: IgnorePointer(
                        ignoring: panel != null,
                        child: ExcludeSemantics(
                          excluding: panel != null,
                          child: Opacity(
                            opacity: panel == null ? 1 : 0,
                            child: field,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (panel != null && isHeld)
                    Row(
                      children: [
                        Flexible(flex: 2, child: panel),
                        Expanded(
                          flex: 3,
                          child: _DiscardHint(
                            slide: _slide,
                            text: voice!.discardHint,
                          ),
                        ),
                      ],
                    )
                  else
                    ?panel,
                ],
              ),
            ),
            if (panel == null || isHeld)
              ValueListenableBuilder(
                valueListenable: controller,
                builder: (context, value, _) => _isVoice(value)
                    // Its button lies above, because it is larger than the field
                    // while a finger holds it.
                    ? const SizedBox.square(dimension: AppControlSizes.touch)
                    : _SendButton(
                        label: sendLabel,
                        icon: isChanging ? AppIcons.check : AppIcons.send,
                        color: lane,
                        onPressed: _canSend(value) ? onSend : null,
                        menuLabel: widget.sendMenuLabel,
                        onMenu: _canSend(value) ? widget.onSendMenu : null,
                      ),
              ),
          ],
        ),
      ),
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        glass,
        if (voice != null && (panel == null || isHeld))
          PositionedDirectional(
            end: AppComposer.inside,
            bottom: AppComposer.inside,
            child: ValueListenableBuilder(
              valueListenable: controller,
              builder: (context, value, _) => _isVoice(value)
                  ? AppVoiceButton(
                      voice: voice,
                      isListening: isHeld && panel != null,
                      onSlide: (share) => _slide.value = share,
                    )
                  : const SizedBox(),
            ),
          ),
      ],
    );
  }

  /// The head first: it says what the text goes out as, and to whom. In very
  /// large letters, or above a keyboard, the text scrolls within what is left,
  /// but for the room of a line.
  Widget _below(Widget? head, Widget field) => head == null
      ? field
      : LayoutBuilder(
          builder: (context, box) {
            final line = MediaQuery.textScalerOf(context)
                .scale(AppTextSizes.body);
            final least = math.max(AppControlSizes.touch, line * 1.5 + 22);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.max(0, box.maxHeight - least),
                  ),
                  child: SingleChildScrollView(child: head),
                ),
                Flexible(child: field),
              ],
            );
          },
        );

  bool _isVoice(TextEditingValue value) =>
      widget.voice != null &&
      (widget.voice!.isHeld || value.text.trim().isEmpty);
}

class _SendButton extends StatelessWidget {
  const _SendButton({
    required this.label,
    required this.icon,
    required this.color,
    required this.onPressed,
    required this.menuLabel,
    required this.onMenu,
  });

  final String label;
  final AppIconData icon;
  final Color color;
  final VoidCallback? onPressed;
  final String menuLabel;
  final ValueChanged<Rect>? onMenu;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return SendMenu(
      label: menuLabel,
      onMenu: onMenu,
      builder: (spokenActions) => AppPressable(
        label: label,
        onPressed: onPressed,
        spokenActions: spokenActions,
        builder: (context, state) => AnimatedContainer(
          duration: theme.duration(AppDurations.fast),
          width: AppControlSizes.touch,
          height: AppControlSizes.touch,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          child: AppIcon(
            inCircle: true,
            icon,
            size: AppTextSizes.heading,
            color: theme.onLane(color),
          ),
        ),
      ),
    );
  }
}

/// Follows the finger a little, and goes as it comes near.
class _DiscardHint extends StatelessWidget {
  const _DiscardHint({required this.slide, required this.text});

  final ValueNotifier<double> slide;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final muted = theme.colors.textMuted;
    final towards = Directionality.of(context) == TextDirection.rtl ? 1 : -1;
    return ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: slide,
        builder: (context, share, child) => Transform.translate(
          offset: Offset(towards * share * 60, 0),
          child: Opacity(opacity: 1 - 0.8 * share, child: child),
        ),
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 8, end: 20),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AppIcon(AppIcons.back, size: AppTextSizes.title, color: muted),
              Flexible(
                child: Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.text(AppTextSizes.small, color: muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
