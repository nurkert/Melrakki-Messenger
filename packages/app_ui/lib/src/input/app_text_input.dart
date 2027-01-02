// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_text_menu.dart';

/// The person changed the text of a field below, by any keyboard, by pasting or
/// by dictating. Not sent for what the app writes there.
final class AppTextTyped extends Notification {
  const AppTextTyped();
}

/// Editable text without a frame: the base of every field. Selecting, copying
/// and the menu behave as people know them from their system.
class AppTextInput extends StatefulWidget {
  const AppTextInput({
    super.key,
    required this.controller,
    required this.label,
    this.focusNode,
    this.placeholder,
    this.style,
    this.obscure = false,
    this.enabled = true,
    this.isUnseen = false,
    this.autofocus = false,
    this.shortPlaceholder,
    this.minLines,
    this.maxLines = 1,
    this.isProse = false,
    this.capitalization = TextCapitalization.none,
    this.keyboardType,
    this.action,
    this.autofillHints,
    this.formatters,
    this.onChanged,
    this.onSubmitted,
    this.onInserted,
  });

  final TextEditingController controller;

  /// Read aloud, because a placeholder disappears.
  final String label;
  final FocusNode? focusNode;
  final String? placeholder;

  /// What matters most of [placeholder], where that does not fit on one line. It
  /// gets smaller rather than lose its end.
  final String? shortPlaceholder;
  final TextStyle? style;
  final bool obscure;
  final bool enabled;

  /// Draws neither letters nor a cursor, where something else shows them. The
  /// menu still knows its place, which it would not in something transparent.
  final bool isUnseen;
  final bool autofocus;
  final int? minLines;
  final int? maxLines;

  /// Ordinary writing, where the system may correct. Off for names, addresses
  /// and secrets. The keyboard never learns from anything typed here.
  final bool isProse;
  final TextCapitalization capitalization;
  final TextInputType? keyboardType;
  final TextInputAction? action;

  /// For password managers. Null keeps the system from storing or offering
  /// anything here; an empty list would not.
  final List<String>? autofillHints;
  final List<TextInputFormatter>? formatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Gets the bytes of a picture that the keyboard of the system gives in place
  /// of text, or null if it gave none. Where it comes from and what the
  /// keyboard calls it stays here: neither can be trusted, and an address must
  /// never be followed. Without this, keyboards offer no pictures.
  ///
  /// It is called whether or not a picture fits just now: a keyboard is not
  /// told when that changes. Flutter has this only on Android. Elsewhere a
  /// keyboard copies its pictures, so the menu then offers to paste also where
  /// there is no text to paste.
  final ValueChanged<Uint8List?>? onInserted;

  /// What a keyboard may offer. What it gives is looked at again.
  static const insertedTypes = [
    'image/gif',
    'image/webp',
    'image/png',
    'image/jpeg',
  ];

  @override
  State<AppTextInput> createState() => AppTextInputState();
}

class AppTextInputState extends State<AppTextInput>
    implements TextSelectionGestureDetectorBuilderDelegate {
  @override
  final editableTextKey = GlobalKey<EditableTextState>();
  FocusNode? _ownFocus;
  bool _showsHandles = false;
  bool? _wasDark;
  late final _gestures = TextSelectionGestureDetectorBuilder(delegate: this);

  @override
  bool get forcePressEnabled => false;

  @override
  bool get selectionEnabled => widget.enabled;

  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = AppTheme.of(context).isDark;
    final isOther = _wasDark != null && _wasDark != isDark;
    _wasDark = isDark;
    if (isOther && defaultTargetPlatform == TargetPlatform.iOS) {
      // The field knows its new look only after this frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _askKeyboardAgain());
    }
  }

  /// iOS takes another look of its keyboard only from a field that asks for it
  /// anew. The first call takes the place of the old connection, so the keyboard
  /// is never told to go, and the second makes the one that the field uses.
  void _askKeyboardAgain() {
    final field = editableTextKey.currentState;
    if (!mounted || field == null || !_focus.hasFocus || !widget.enabled) {
      return;
    }
    TextInput.attach(field, field.textInputConfiguration);
    field.requestKeyboard();
  }

  @override
  void dispose() {
    _ownFocus?.dispose();
    super.dispose();
  }

  void _onSelection(TextSelection selection, SelectionChangedCause? cause) {
    final byTouch =
        cause == SelectionChangedCause.longPress ||
        cause == SelectionChangedCause.doubleTap ||
        cause == SelectionChangedCause.drag;
    final shows =
        isTouchPlatform &&
        (byTouch || _showsHandles && cause != SelectionChangedCause.keyboard) &&
        widget.controller.text.isNotEmpty;
    if (shows != _showsHandles) setState(() => _showsHandles = shows);
  }

  /// As if the person had pasted [text] in place of what is there.
  void replaceWith(String text) {
    _focus.requestFocus();
    editableTextKey.currentState?.userUpdateTextEditingValue(
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      ),
      SelectionChangedCause.toolbar,
    );
  }

  /// With pictures, all pasting goes the way that keys go, which looks for them.
  List<ContextMenuButtonItem> _menuItems(EditableTextState field) {
    final items = field.contextMenuButtonItems;
    if (widget.onInserted == null || !widget.enabled) return items;
    final inside = editableTextKey.currentContext;
    final paste = ContextMenuButtonItem(
      type: ContextMenuButtonType.paste,
      onPressed: () {
        field.hideToolbar();
        if (inside == null || !inside.mounted) return;
        Actions.maybeInvoke(
          _focus.context ?? inside,
          const PasteTextIntent(SelectionChangedCause.toolbar),
        );
      },
    );
    final at = items.indexWhere((i) => i.type == ContextMenuButtonType.paste);
    if (at >= 0) return [...items]..[at] = paste;
    final all = items.indexWhere(
      (i) => i.type == ContextMenuButtonType.selectAll,
    );
    return [...items]..insert(all < 0 ? items.length : all, paste);
  }

  void _onChanged(String text) {
    const AppTextTyped().dispatch(context);
    widget.onChanged?.call(text);
  }

  Widget _placeholder(String text, TextStyle style) {
    final whole = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final short = widget.shortPlaceholder;
    if (short == null) return whole;
    return LayoutBuilder(
      builder: (context, box) {
        final painter = TextPainter(
          text: TextSpan(
            text: text,
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final fits = painter.width <= box.maxWidth;
        painter.dispose();
        return fits
            ? whole
            : FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Text(short, maxLines: 1, style: style),
              );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    const nothing = Color(0x00000000);
    final given = widget.style ?? theme.text(AppTextSizes.body);
    final style = widget.isUnseen ? given.copyWith(color: nothing) : given;
    final field = EditableText(
      key: editableTextKey,
      controller: widget.controller,
      focusNode: _focus,
      readOnly: !widget.enabled,
      showCursor: widget.enabled,
      autofocus: widget.autofocus,
      obscureText: widget.obscure,
      obscuringCharacter: '•',
      autocorrect: widget.isProse,
      enableSuggestions: widget.isProse,
      enableIMEPersonalizedLearning: false,
      // The keyboard of iOS follows the app, not the system.
      keyboardAppearance: theme.isDark ? Brightness.dark : Brightness.light,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      textCapitalization: widget.capitalization,
      keyboardType:
          widget.keyboardType ??
          (widget.maxLines == 1 ? TextInputType.text : TextInputType.multiline),
      textInputAction: widget.action,
      autofillHints: widget.autofillHints,
      inputFormatters: widget.formatters,
      minLines: widget.minLines,
      maxLines: widget.maxLines,
      style: style,
      strutStyle: StrutStyle.fromTextStyle(style),
      cursorColor: widget.isUnseen ? nothing : theme.colors.accent,
      cursorWidth: 2,
      cursorRadius: const Radius.circular(1),
      backgroundCursorColor: theme.colors.textMuted,
      selectionColor: widget.isUnseen ? nothing : theme.colors.fill,
      selectionControls: AppSelectionHandles.instance,
      showSelectionHandles: _showsHandles && !widget.isUnseen,
      rendererIgnoresPointer: true,
      onSelectionChanged: _onSelection,
      onChanged: _onChanged,
      onSubmitted: widget.onSubmitted,
      contentInsertionConfiguration: widget.onInserted == null
          ? null
          : ContentInsertionConfiguration(
              allowedMimeTypes: AppTextInput.insertedTypes,
              onContentInserted: (content) => widget.onInserted?.call(
                content.hasData ? content.data : null,
              ),
            ),
      // Keeps the focus: whether a field is done is up to the screen.
      onEditingComplete: () {},
      contextMenuBuilder: (context, state) => AppFillMenu.fits(state)
          ? AppFillMenu(field: state)
          : AppTextMenu(
              anchors: state.contextMenuAnchors,
              items: _menuItems(state),
            ),
    );
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    // Flutter 3.50.2 for macOS crashes if a field is switched off and changes
    // its text at once while VoiceOver or another tool reads the window
    // (AccessibilityBridgeMac::MacOSEventsFromAXEvent). Switched off, it is
    // therefore plain text there.
    final isPlain = isMac && !widget.enabled;
    final input = MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.text : MouseCursor.defer,
      child: MergeSemantics(
        child: Semantics(
          label: widget.label,
          enabled: widget.enabled,
          value: isPlain && !widget.obscure ? widget.controller.text : null,
          child: _gestures.buildGestureDetector(
            behavior: HitTestBehavior.translucent,
            child: RepaintBoundary(
              child: Stack(
                alignment: widget.maxLines == 1
                    ? AlignmentDirectional.centerStart
                    : AlignmentDirectional.topStart,
                children: [
                  if (widget.placeholder case final text?)
                    ExcludeSemantics(
                      child: ValueListenableBuilder(
                        valueListenable: widget.controller,
                        builder: (context, value, _) => value.text.isEmpty
                            ? _placeholder(
                                text,
                                style.copyWith(color: theme.colors.textMuted),
                              )
                            : const SizedBox(),
                      ),
                    ),
                  ExcludeSemantics(excluding: isPlain, child: field),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    // Flutter gives a native text field on macOS its text, but no name. The
    // group around it has one.
    return isMac
        ? Semantics(
            container: true,
            explicitChildNodes: true,
            label: widget.label,
            child: input,
          )
        : input;
  }
}

/// Gives the keyboard to the field with [node], also if it is there already.
/// With real keys, what is typed next takes the place of what is in it.
void takeTextField(FocusNode node) {
  node.requestFocus();
  final context = node.context;
  // It still names a field that is gone.
  if (context == null || !context.mounted || isTouchPlatform) return;
  final field = context.findAncestorStateOfType<EditableTextState>();
  if (field == null) return;
  final controller = field.widget.controller;
  controller.selection = TextSelection(
    baseOffset: 0,
    extentOffset: controller.text.length,
  );
}

/// Whether fingers are the usual way to point here.
bool get isTouchPlatform => switch (defaultTargetPlatform) {
  TargetPlatform.iOS || TargetPlatform.android => true,
  _ => false,
};
