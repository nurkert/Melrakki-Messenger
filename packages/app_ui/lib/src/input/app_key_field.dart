// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../layers/covered_below.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_secret.dart';
import 'app_text_field.dart';
import 'app_text_input.dart';

/// How many groups of a key stand in each row, if [fit] of them fit beside
/// each other. Symmetrical, and the same when a key is shown and when it is
/// typed: a place on the screen is a place on the paper.
List<int> keyRows(int count, int fit) => switch (count) {
  13 when fit >= 5 => const [4, 5, 4],
  13 when fit >= 3 => const [3, 2, 3, 2, 3],
  12 when fit >= 4 => const [4, 4, 4],
  12 when fit >= 3 => const [3, 3, 3, 3],
  12 when fit >= 2 => const [2, 2, 2, 2, 2, 2],
  13 => List.filled(count, 1),
  _ => _symmetrical(count, math.max(fit, 1)),
};

/// The same from above and from below, and never one row longer than another by
/// more than one group: four are two and two, not three and one.
List<int> _symmetrical(int count, int fit) {
  var rows = (count / fit).ceil();
  // An odd rest needs a row in the middle.
  while (rows.isEven && (count % rows).isOdd) {
    rows++;
  }
  final rest = count % rows;
  return [
    for (var i = 0; i < rows; i++)
      count ~/ rows +
          (rest.isOdd && i == rows ~/ 2 || math.min(i, rows - 1 - i) < rest ~/ 2
              ? 1
              : 0),
  ];
}

/// The letters of a key. A fixed width tells I, l and 1 apart.
TextStyle keyLetters(AppThemeData theme, {Color? color}) => theme
    .text(AppTextSizes.title, weight: FontWeight.w600, color: color)
    .copyWith(
      fontFamily: 'Menlo',
      fontFamilyFallback: const [
        'Consolas',
        'DejaVu Sans Mono',
        'Liberation Mono',
        'monospace',
      ],
      letterSpacing: 0.5,
      fontFeatures: const [
        FontFeature.tabularFigures(),
        FontFeature.slashedZero(),
      ],
    );

/// The groups of a key in their rows.
class KeyGrid extends StatelessWidget {
  const KeyGrid({
    super.key,
    required this.count,
    this.letters = 4,
    this.gap = 8,
    this.only,
    required this.builder,
  });

  final int count;
  final int letters;

  /// Between two rows.
  final double gap;

  /// Where the lines of the key do not fit any more, only these stand there,
  /// each with its number. Nobody has to look for them between the others.
  final List<int>? only;
  final Widget Function(BuildContext context, int index) builder;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.textScalerOf(context).scale(AppTextSizes.title);
    final least = size * 0.62 * letters + 0.5 * letters + 10;
    return LayoutBuilder(
      builder: (context, box) {
        final rows = keyRows(count, box.maxWidth ~/ least);
        final width = math.min(
          box.maxWidth / rows.reduce(math.max),
          math.max(least, size * 5),
        );
        if (only case final only? when rows.length > 5) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (n, place) in only.indexed)
                Padding(
                  padding: EdgeInsets.only(top: n == 0 ? 0 : gap),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      ExcludeSemantics(
                        child: SizedBox(
                          width: size * 1.6,
                          child: Text(
                            '${place + 1}',
                            maxLines: 1,
                            style: AppTheme.of(context).text(
                              AppTextSizes.title,
                              color: AppTheme.of(context).colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: math.min(
                          math.max(least, size * 5),
                          math.max(0, box.maxWidth - size * 1.6),
                        ),
                        child: builder(context, place),
                      ),
                    ],
                  ),
                ),
            ],
          );
        }
        var next = 0;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, row) in rows.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : gap),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var n = 0; n < row; n++)
                      SizedBox(width: width, child: builder(context, next++)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A key to write down, in groups that each are read letter by letter with
/// their number.
class AppKeySheet extends StatelessWidget {
  const AppKeySheet({super.key, required this.text, required this.label});

  /// Groups separated by hyphens.
  final String text;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final groups = text.split('-');
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 18),
        decoration: BoxDecoration(
          color: theme.colors.tint,
          borderRadius: theme.radius(AppRadii.l),
        ),
        // A key is written from left to right in every language.
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: KeyGrid(
            count: groups.length,
            letters: groups.first.length,
            gap: 16,
            builder: (context, i) => Semantics(
              container: true,
              // Letter by letter, as it has to be written.
              label: '${i + 1}: ${groups[i].split('').join(' ')}',
              excludeSemantics: true,
              child: Text(
                groups[i],
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                textAlign: TextAlign.center,
                style: keyLetters(theme),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What is known about a group while a key is typed.
enum AppKeyGroup { empty, unfinished, finished, right, wrong }

/// Where somebody types a key from paper, each group in its place. With
/// [isRight] a group says as soon as it is complete whether it is right, by its
/// ground, its frame and to a screen reader.
///
/// With [places] only those groups are asked for. The others stand there as
/// dots, so that each field is where the group is on the paper. The whole key
/// is taken as well, in one piece: then every group shows itself.
class AppKeyField extends StatefulWidget {
  const AppKeyField({
    super.key,
    required this.controller,
    required this.label,
    required this.describe,
    required this.focusNode,
    this.count = 13,
    this.places,
    this.keepsCase = false,
    this.isRight,
    this.hint,
    this.error,
    this.enabled = true,
    this.autofillHints,
    required this.onSubmitted,
  });

  /// Holds the groups with hyphens between them.
  final TextEditingController controller;
  final String label;
  final FocusNode focusNode;
  final int count;

  /// The groups that are asked for, in their order and beginning with 0. Null
  /// asks for all of them.
  final List<int>? places;

  /// Whether capitals are letters of their own.
  final bool keepsCase;

  /// Null where nobody knows the key yet, such as on the lock screen.
  final bool Function(int index, String group)? isRight;

  /// What a screen reader says about a group. [number] begins with 1.
  final String Function(int number, String letters, AppKeyGroup state) describe;
  final String? hint;
  final String? error;
  final bool enabled;

  /// See [AppTextInput.autofillHints].
  final List<String>? autofillHints;
  final VoidCallback onSubmitted;

  @override
  State<AppKeyField> createState() => _AppKeyFieldState();
}

class _AppKeyFieldState extends State<AppKeyField> {
  static const _letters = 4;

  final _input = GlobalKey<AppTextInputState>();
  final _grid = GlobalKey();
  final _message = GlobalKey();
  late List<AppKeyGroup> _states = _statesNow();
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTyped);
    widget.focusNode.addListener(_onFocus);
    _isFocused = widget.focusNode.hasFocus;
  }

  @override
  void didUpdateWidget(AppKeyField old) {
    super.didUpdateWidget(old);
    if (!listEquals(old.places, widget.places)) _states = _statesNow();
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onTyped);
      widget.controller.addListener(_onTyped);
      _states = _statesNow();
    }
    if (widget.error != null && widget.error != old.error) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final box = _message.currentContext?.findRenderObject();
        final scroll = Scrollable.maybeOf(context)?.position;
        if (box is! RenderBox || scroll == null) return;
        // One that is higher than the room begins at its top.
        final room = scroll.viewportDimension - CoveredBelow.of(context) - 48;
        box.showOnScreen(
          rect: _seen(
            Size(box.size.width, math.min(box.size.height, room)),
            before: 0,
          ),
        );
      });
    }
    if (old.focusNode != widget.focusNode) {
      old.focusNode.removeListener(_onFocus);
      widget.focusNode.addListener(_onFocus);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTyped);
    widget.focusNode.removeListener(_onFocus);
    super.dispose();
  }

  void _onFocus() {
    if (_isFocused == widget.focusNode.hasFocus) return;
    setState(() => _isFocused = widget.focusNode.hasFocus);
  }

  /// How many groups are typed, one after the other.
  int get _asked => widget.places?.length ?? widget.count;

  /// The groups as they are typed.
  List<String> get _typed =>
      AppKeyFormatter.groupsOf(widget.controller.text, _asked);

  /// Whether more is there than was asked for: the whole key in one piece, or
  /// what should be one.
  bool get _isWhole => widget.places != null && _typed.length > _asked;

  /// Where in the key the group stands that is typed as number [index].
  int _placeOf(int index) => _isWhole ? index : widget.places?[index] ?? index;

  /// The groups of the key in their places. Empty where nothing is typed.
  List<String> get _groups {
    final typed = _typed;
    final places = widget.places;
    if (places == null || typed.length > _asked) return typed;
    final groups = List.filled(widget.count, '');
    for (final (i, group) in typed.indexed) {
      groups[places[i]] = group;
    }
    return groups;
  }

  List<AppKeyGroup> _statesNow() {
    final groups = _groups;
    // More than a key can hold is seen at the last group.
    final isTooLong = groups.length > widget.count;
    return [
      for (var i = 0; i < widget.count; i++)
        switch (groups.elementAtOrNull(i) ?? '') {
          '' => AppKeyGroup.empty,
          _ when isTooLong && i == widget.count - 1 => AppKeyGroup.wrong,
          final group when group.length < _letters => AppKeyGroup.unfinished,
          final group => switch (widget.isRight?.call(i, group)) {
            null => AppKeyGroup.finished,
            true => AppKeyGroup.right,
            false => AppKeyGroup.wrong,
          },
        },
    ];
  }

  void _onTyped() {
    final before = _states;
    setState(() => _states = _statesNow());
    if (widget.isRight == null || !_isFocused) return;
    // Only complete groups, or every letter would be talked over. After
    // pasting, only the first one that is wrong.
    final news = [
      for (final (i, state) in _states.indexed)
        if (state != before[i] &&
            (state == AppKeyGroup.right || state == AppKeyGroup.wrong))
          i,
    ];
    if (news.isEmpty) return;
    final i = news.firstWhere(
      (i) => _states[i] == AppKeyGroup.wrong,
      orElse: () => news.last,
    );
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        widget.describe(i + 1, _spelled(_groups[i]), _states[i]),
        Directionality.of(context),
      ),
    );
  }

  static String _spelled(String group) => group.split('').join(' ');

  /// The group in which the next letter lands.
  int get _at {
    final value = widget.controller.value;
    final end = value.selection.isValid
        ? value.selection.extentOffset
        : value.text.length;
    final groups = value.text.substring(0, end).split('-');
    final i = groups.length - 1;
    return _placeOf(
      math.min(
        groups.last.length == _letters && end == value.text.length ? i + 1 : i,
        (_isWhole ? widget.count : _asked) - 1,
      ),
    );
  }

  EditableTextState? get _editor {
    EditableTextState? found;
    void visit(Element element) {
      if (element case StatefulElement(state: final EditableTextState state)) {
        found = state;
      } else {
        element.visitChildren(visit);
      }
    }

    _input.currentContext?.visitChildElements(visit);
    return found;
  }

  /// A touch on a group selects it, so that typing replaces it.
  void _touch(Offset at) {
    if (!widget.enabled) return;
    final place = _groupAt(at);
    final index = place == null || _isWhole
        ? null
        : widget.places?.indexOf(place) ?? place;
    final groups = _typed;
    final text = widget.controller.text;
    if (index != null &&
        index >= 0 &&
        index < groups.length &&
        text == groups.join('-') &&
        groups.length <= _asked) {
      final start = groups
          .take(index)
          .fold<int>(0, (sum, group) => sum + group.length + 1);
      final end = start + groups[index].length;
      widget.controller.selection = TextSelection(
        baseOffset: groups[index].length == _letters ? start : end,
        extentOffset: end,
      );
    } else {
      widget.controller.selection = TextSelection.collapsed(
        offset: text.length,
      );
    }
    _editor?.requestKeyboard();
  }

  /// With a row [before] it, and with what lies below it on the lower edge.
  Rect _seen(Size size, {double? before}) => Rect.fromLTRB(
    0,
    // Also the gap between the two.
    -(before ?? size.height + 16),
    size.width,
    size.height + CoveredBelow.of(context) + 18,
  );

  RenderBox? _cellAt(int index) {
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget case MetaData(:final metaData)) {
        if (metaData == index) found = element.renderObject as RenderBox?;
        return;
      }
      element.visitChildren(visit);
    }

    _grid.currentContext?.visitChildElements(visit);
    return found;
  }

  int? _groupAt(Offset at) {
    final box = _grid.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    int? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget case MetaData(:final int metaData)) {
        final cell = element.renderObject! as RenderBox;
        final place = cell.globalToLocal(at);
        if ((Offset.zero & cell.size).contains(place)) found = metaData;
        return;
      }
      element.visitChildren(visit);
    }

    _grid.currentContext!.visitChildElements(visit);
    return found;
  }

  void _showMenu() {
    if (!widget.enabled) return;
    widget.focusNode.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final editor = mounted ? _editor : null;
      if (editor == null) return;
      final value = editor.textEditingValue;
      editor
        ..userUpdateTextEditingValue(
          value.copyWith(
            selection: TextSelection.collapsed(offset: value.text.length),
          ),
          SelectionChangedCause.toolbar,
        )
        ..hideToolbar()
        // Also in an empty field, where nothing is selected.
        ..toggleToolbar();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final groups = _groups;
    final at = _isFocused && widget.enabled ? _at : -1;
    return Opacity(
      opacity: widget.enabled ? 1 : 0.5,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            children: [
              // Holds what is typed and the menu for pasting. Its letters are
              // drawn by the groups.
              Positioned.fill(
                child: IgnorePointer(
                  child: _ShownAtGroup(
                    group: () => _cellAt(math.max(0, _at)),
                    seen: _seen,
                    child: SizedBox(
                      child: AppTextInput(
                        key: _input,
                        autofillHints: widget.autofillHints,
                        isUnseen: true,
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        label: widget.label,
                        enabled: widget.enabled,
                        capitalization: widget.keepsCase
                            ? TextCapitalization.none
                            : TextCapitalization.characters,
                        // Without this it would offer to correct the groups.
                        keyboardType: TextInputType.visiblePassword,
                        action: TextInputAction.done,
                        formatters: [
                          AppKeyFormatter(
                            count: _asked,
                            keepsCase: widget.keepsCase,
                          ),
                        ],
                        onSubmitted: (_) => widget.onSubmitted(),
                      ),
                    ),
                  ),
                ),
              ),
              MouseRegion(
                cursor: widget.enabled
                    ? SystemMouseCursors.text
                    : MouseCursor.defer,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTapUp: (tap) => _touch(tap.globalPosition),
                  onLongPress: _showMenu,
                  onSecondaryTap: _showMenu,
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: KeyGrid(
                      key: _grid,
                      count: widget.count,
                      only: _isWhole ? null : widget.places,
                      builder: (context, i) => MetaData(
                        metaData: i,
                        child: _isAsked(i)
                            ? _group(
                                theme,
                                i,
                                groups.elementAtOrNull(i) ?? '',
                                isNext: i == at,
                              )
                            : _dots(theme),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (widget.error case final error?)
            AppFieldMessage(error, key: _message, tone: AppFieldTone.warning)
          else if (widget.hint case final hint?)
            AppFieldMessage(hint),
          // A whole key at once. The room stays, so that nothing jumps with the
          // first letter.
          ValueListenableBuilder(
            valueListenable: widget.controller,
            builder: (context, value, button) => Visibility.maintain(
              visible: value.text.isEmpty,
              child: ExcludeFocus(
                excluding: value.text.isNotEmpty,
                child: IgnorePointer(
                  ignoring: value.text.isNotEmpty,
                  child: ExcludeSemantics(
                    excluding: value.text.isNotEmpty,
                    child: button,
                  ),
                ),
              ),
            ),
            child: AppPasteButton(
              isWide: true,
              onPaste: widget.enabled
                  ? (text) => _input.currentState?.replaceWith(text)
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  bool _isAsked(int i) => _isWhole || (widget.places?.contains(i) ?? true);

  /// A group that stands on the paper and is not asked for.
  Widget _dots(AppThemeData theme) => ExcludeSemantics(
    child: Container(
      constraints: const BoxConstraints(minHeight: 40),
      alignment: Alignment.center,
      child: Text(
        '····',
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.visible,
        style: keyLetters(theme, color: theme.colors.textMuted),
      ),
    ),
  );

  Widget _group(
    AppThemeData theme,
    int i,
    String letters, {
    required bool isNext,
  }) {
    final colors = theme.colors;
    final state = _states[i];
    final (ground, ink) = switch (state) {
      AppKeyGroup.right => (
        colors.success.withValues(alpha: 0.14),
        colors.success,
      ),
      AppKeyGroup.wrong => (
        colors.warning.withValues(alpha: 0.12),
        colors.warning,
      ),
      _ => (colors.tint, colors.text),
    };
    return Semantics(
      container: true,
      label: widget.describe(i + 1, _spelled(letters), state),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: AnimatedContainer(
          duration: theme.duration(AppDurations.fast),
          constraints: const BoxConstraints(minHeight: 40),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: ground,
            borderRadius: theme.radius(AppRadii.s),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: theme.radius(AppRadii.s),
            border: Border.all(
              // A wrong one has a frame, so that it does not take colours to
              // tell it from a right one.
              color: isNext
                  ? colors.accent
                  : state == AppKeyGroup.wrong
                  ? colors.warning
                  : const Color(0x00000000),
              width: isNext ? 2.5 : 1.5,
            ),
          ),
          child: Text(
            letters,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: keyLetters(theme, color: ink),
          ),
        ),
      ),
    );
  }
}

/// When the text that nobody sees wants to be in view, this shows the [group]
/// that is typed.
class _ShownAtGroup extends SingleChildRenderObjectWidget {
  const _ShownAtGroup({
    required this.group,
    required this.seen,
    required super.child,
  });

  final ValueGetter<RenderBox?> group;

  /// What has to be in view around it.
  final Rect Function(Size size) seen;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderShownAtGroup(group, seen);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderShownAtGroup renderObject,
  ) => renderObject
    ..group = group
    ..seen = seen;
}

class _RenderShownAtGroup extends RenderProxyBox {
  _RenderShownAtGroup(this.group, this.seen);

  ValueGetter<RenderBox?> group;
  Rect Function(Size size) seen;

  @override
  void showOnScreen({
    RenderObject? descendant,
    Rect? rect,
    Duration duration = Duration.zero,
    Curve curve = Curves.ease,
  }) {
    final cell = group();
    if (cell == null || !cell.hasSize) return;
    cell.showOnScreen(rect: seen(cell.size), duration: duration, curve: curve);
  }
}

/// Keeps what is typed in groups, as on the paper. A group in the middle can be
/// typed again without moving those behind it.
class AppKeyFormatter extends TextInputFormatter {
  AppKeyFormatter({this.count = 13, this.letters = 4, this.keepsCase = false});

  final int count;
  final int letters;
  final bool keepsCase;

  static final _ignored = RegExp('[^0-9A-Za-z-]');

  /// The groups in [text]. More than [count] if it holds more than a key.
  static List<String> groupsOf(String text, int count, {int letters = 4}) {
    final groups = text.split('-');
    if (groups.length <= count &&
        groups.every((g) => g.length <= letters && !g.contains(_ignored))) {
      return groups;
    }
    return _cut(text.replaceAll(RegExp('[^0-9A-Za-z]'), ''), letters);
  }

  static List<String> _cut(String all, int letters) => [
    for (var i = 0; i < all.length; i += letters)
      all.substring(i, math.min(i + letters, all.length)),
  ];

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue old,
    TextEditingValue now,
  ) {
    if (now.composing.isValid && !now.composing.isCollapsed) return now;
    var text = now.text;
    var caret = now.selection.isValid ? now.selection.end : text.length;
    final isOneMore = text.length == old.text.length + 1;
    if (text.length == old.text.length - 1 &&
        old.selection.isCollapsed &&
        old.selection.isValid &&
        caret < old.text.length &&
        old.text[caret] == '-') {
      // A hyphen cannot be taken away. What is meant is the letter beyond it.
      if (old.selection.end == caret + 1) {
        if (caret == 0) return old;
        text = '${text.substring(0, caret - 1)}-${text.substring(caret)}';
        caret--;
      } else if (caret < text.length) {
        text = '${text.substring(0, caret)}-${text.substring(caret + 1)}';
      }
    }
    String clean(String part) {
      final hyphened = part.replaceAll(_ignored, '');
      return keepsCase ? hyphened : hyphened.toUpperCase();
    }

    final before = clean(text.substring(0, caret));
    final after = clean(text.substring(caret));
    final all = before + after;
    if (all.replaceAll('-', '').length > count * letters) {
      // One letter too many is not taken. More than a key that was pasted is
      // left as it is, so that the error is visible.
      return isOneMore ? old : now;
    }
    var groups = [''];
    var isFull = false;
    var place = (0, 0);
    for (var i = 0; i <= all.length; i++) {
      if (i == before.length) place = (groups.length - 1, groups.last.length);
      if (i == all.length) break;
      if (all[i] == '-') {
        // What did not fit into the group before goes on in the next.
        if (isFull && groups.last.length < letters) continue;
        isFull = false;
        groups.add('');
      } else {
        if (groups.last.length == letters) {
          groups.add('');
          isFull = true;
        }
        groups.last += all[i];
      }
    }
    while (groups.length > 1 && groups.last.isEmpty) {
      groups.removeLast();
    }
    if (groups.length > count) {
      groups = _cut(all.replaceAll('-', ''), letters);
      final written = before.replaceAll('-', '').length;
      final last = math.max(0, written - 1) ~/ letters;
      place = (last, written - last * letters);
    }
    var (group, letter) = place;
    if (group >= groups.length) {
      (group, letter) = (groups.length - 1, groups.last.length);
    }
    if (isOneMore && letter == letters && group < groups.length - 1) {
      // This group is done: on to the next one that is not.
      final next = groups.indexWhere((g) => g.length < letters, group + 1);
      group = next < 0 ? groups.length - 1 : next;
      letter = groups[group].length;
    }
    final inside = math.min(letter, groups[group].length);
    final offset = groups
        .take(group)
        .fold<int>(inside, (sum, g) => sum + g.length + 1);
    return TextEditingValue(
      text: groups.join('-'),
      selection: TextSelection.collapsed(offset: offset),
    );
  }
}
