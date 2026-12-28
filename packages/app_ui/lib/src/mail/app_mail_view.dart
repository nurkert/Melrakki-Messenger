// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_segmented.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../input/app_text_menu.dart';
import '../layers/app_page.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_mail_pictures.dart';
import 'app_mail_piece.dart';
import 'app_mail_texts.dart';

/// Reads a mail. What the sender wrote stands within a frame. Everything that the
/// app says about it, such as the note or [above], stands outside of it, so that
/// no mail can say such a thing itself.
///
/// It scrolls by itself and builds only what is on the screen.
class AppMailView extends StatefulWidget {
  const AppMailView({
    super.key,
    required this.pieces,
    this.plain,
    this.mayHideText = false,
    this.isCut = false,
    required this.texts,
    required this.pictures,
    required this.onLink,
    required this.onSource,
    this.above = const [],
    this.below = const [],
    this.padding = EdgeInsets.zero,
    this.controller,
  });

  final List<ShownPiece> pieces;

  /// The plain text beside HTML that says something else, to choose from.
  final List<ShownPiece>? plain;

  /// Shows the quiet note.
  final bool mayHideText;

  /// The mail is longer than what is shown.
  final bool isCut;
  final AppMailTexts texts;
  final AppMailPictures pictures;

  /// Has to show where the link leads before it opens anything.
  final ValueChanged<ShownLink> onLink;

  /// Shows the mail as it came, see [AppMailSource]. There on every mail.
  final VoidCallback onSource;

  /// What the app says about the mail, and its files.
  final List<Widget> above;
  final List<Widget> below;
  final EdgeInsets padding;
  final ScrollController? controller;

  /// Lines of a mail are not wider than this.
  static const widest = 720.0;

  @override
  State<AppMailView> createState() => _AppMailViewState();
}

class _AppMailViewState extends State<AppMailView> {
  final _focus = FocusNode(debugLabel: 'mail');
  bool _isPlain = false;
  bool _isOpen = false;

  /// Where the quote begins that ends the mail. Null if there is none, or if the
  /// mail has nothing else.
  int? _fold;
  var _remote = const <ShownPicture>[];

  List<ShownPiece> get _pieces =>
      _isPlain ? widget.plain ?? widget.pieces : widget.pieces;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(AppMailView old) {
    super.didUpdateWidget(old);
    if (old.pieces != widget.pieces || old.plain != widget.plain) {
      _isPlain = _isOpen = false;
      _look();
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _look() {
    final pieces = _pieces;
    var start = pieces.length;
    while (start > 0 && pieces[start - 1].quotes > 0) {
      start--;
    }
    _fold = start == 0 || start == pieces.length ? null : start;
    _remote = [
      for (final piece in pieces)
        if (piece.block case final ShownPicture picture)
          if (picture.remote != null) picture,
      for (final piece in pieces)
        if (piece.block case ShownTable(:final rows))
          for (final cell in rows.expand((row) => row))
            for (final block in cell.children)
              if (block is ShownPicture && block.remote != null) block,
    ];
  }

  void _choose(bool isPlain) => setState(() {
    _isPlain = isPlain;
    _isOpen = false;
    _look();
  });

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final AppMailView(:texts, :padding) = widget;
    final pieces = _pieces;
    final fold = _fold;
    final count = fold == null || _isOpen ? pieces.length : fold;
    return LayoutBuilder(
      builder: (context, box) {
        final free = box.maxWidth - padding.horizontal;
        final side = free > AppMailView.widest
            ? (free - AppMailView.widest) / 2
            : 0.0;
        final sides = EdgeInsets.only(
          left: padding.left + side,
          right: padding.right + side,
        );
        final edge = free < 480 ? 12.0 : 20.0;
        Widget ours(List<Widget> children) => SliverPadding(
          padding: sides,
          sliver: SliverToBoxAdapter(
            child: SelectionContainer.disabled(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
        );
        return SelectableRegion(
          focusNode: _focus,
          selectionControls: AppSelectionHandles.instance,
          contextMenuBuilder: (context, state) => AppTextMenu(
            anchors: state.contextMenuAnchors,
            items: state.contextMenuButtonItems,
          ),
          child: CustomScrollView(
            controller: widget.controller,
            slivers: [
              SliverPadding(
                padding: EdgeInsets.only(top: padding.top),
                sliver: ours([
                  for (final one in widget.above) ...[
                    one,
                    const SizedBox(height: 8),
                  ],
                  if (widget.mayHideText) ...[
                    // In the round line, many lines of large words would
                    // reach over its corners.
                    if (MediaQuery.textScalerOf(context).scale(1) > 1.4)
                      AppNotice(
                        icon: AppIcon(AppIcons.eyeOff),
                        text: texts.mayHide,
                        actions: [
                          AppButton(
                            label: texts.source,
                            onPressed: widget.onSource,
                          ),
                        ],
                      )
                    else
                      AppNoticeLine(
                        icon: AppIcon(AppIcons.eyeOff),
                        text: texts.mayHide,
                        onPressed: widget.onSource,
                      ),
                    const SizedBox(height: 8),
                  ],
                  if (widget.plain != null) ...[
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: AppSegmented<bool>(
                        touch: isTouchPlatform,
                        options: {false: texts.formatted, true: texts.plain},
                        value: _isPlain,
                        onChanged: _choose,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                      child: Text(
                        texts.versions,
                        style: theme.text(
                          AppTextSizes.small,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ],
                  if (_remote.isNotEmpty)
                    ListenableBuilder(
                      listenable: widget.pictures,
                      builder: (context, _) {
                        final waiting = {
                          for (final picture in _remote)
                            if (!widget.pictures.mayOpen(picture))
                              picture.remote,
                        }.length;
                        if (waiting == 0) return const SizedBox();
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: AppNotice(
                            icon: AppIcon(AppIcons.picture),
                            text: texts.pictures,
                            actions: [
                              AppButton(
                                label: texts.loadPictures(waiting),
                                onPressed: () => widget.pictures.ask(_remote),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ]),
              ),
              SliverPadding(
                padding: sides,
                sliver: DecoratedSliver(
                  decoration: BoxDecoration(
                    border: Border.all(color: colors.separator),
                    borderRadius: theme.radius(AppRadii.l),
                  ),
                  sliver: SliverPadding(
                    padding: EdgeInsets.symmetric(
                      horizontal: edge,
                      vertical: 10,
                    ),
                    sliver: SliverSemantics(
                      container: true,
                      explicitChildNodes: true,
                      label: texts.content,
                      sliver: SliverList.builder(
                        itemCount: count,
                        itemBuilder: (context, index) => AppMailPiece(
                          key: ValueKey((_isPlain, index)),
                          piece: pieces[index],
                          texts: texts,
                          pictures: widget.pictures,
                          onLink: widget.onLink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.only(top: 8, bottom: padding.bottom),
                sliver: ours([
                  if (fold != null)
                    _start(
                      AppButton(
                        kind: AppButtonKind.quiet,
                        label: _isOpen ? texts.hideQuote : texts.showQuote,
                        onPressed: () => setState(() => _isOpen = !_isOpen),
                      ),
                    ),
                  if (widget.isCut) ...[
                    AppNotice(icon: AppIcon(AppIcons.info), text: texts.isCut),
                    const SizedBox(height: 8),
                  ],
                  for (final one in widget.below) ...[
                    one,
                    const SizedBox(height: 8),
                  ],
                  _start(
                    AppButton(
                      kind: AppButtonKind.quiet,
                      label: texts.source,
                      onPressed: widget.onSource,
                    ),
                  ),
                ]),
              ),
            ],
          ),
        );
      },
    );
  }

  static Widget _start(Widget child) =>
      Align(alignment: AlignmentDirectional.centerStart, child: child);
}

/// A mail as it came, page by page: every letter of it, also those that nobody
/// sees elsewhere.
class AppMailSource extends StatefulWidget {
  const AppMailSource({
    super.key,
    required this.pageCount,
    required this.textOf,
    required this.label,
    this.above = const [],
    this.padding = EdgeInsets.zero,
  });

  final int pageCount;

  /// Of one page, with everything written out that hides something.
  final String Function(int page) textOf;

  /// For a screen reader.
  final String label;
  final List<Widget> above;
  final EdgeInsets padding;

  @override
  State<AppMailSource> createState() => _AppMailSourceState();
}

class _AppMailSourceState extends State<AppMailSource> {
  static const _letters = 1200;
  static const _lines = 30;
  final _focus = FocusNode(debugLabel: 'mail source');

  /// Pages are read as far as somebody scrolls.
  final _parts = <String>[];
  var _page = 0;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _read(int index) {
    while (index >= _parts.length && _page < widget.pageCount) {
      _parts.addAll(_cut(widget.textOf(_page++)));
    }
  }

  static Iterable<String> _cut(String text) sync* {
    var start = 0;
    while (start < text.length) {
      var end = start;
      for (var line = 0; line < _lines && end < text.length; line++) {
        final next = text.indexOf('\n', end);
        if (next < 0 || next - start > _letters) {
          if (line == 0 || next < 0) end = start + _letters;
          break;
        }
        end = next + 1;
      }
      if (end >= text.length) {
        end = text.length;
      } else if ((text.codeUnitAt(end) & 0xFC00) == 0xDC00) {
        end--;
      }
      final hasEnd = text.codeUnitAt(end - 1) == 0x0A;
      yield text.substring(start, hasEnd ? end - 1 : end);
      start = end;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final style = inFixedWidth(theme.text(AppTextSizes.small));
    return SelectableRegion(
      focusNode: _focus,
      selectionControls: AppSelectionHandles.instance,
      contextMenuBuilder: (context, state) => AppTextMenu(
        anchors: state.contextMenuAnchors,
        items: state.contextMenuButtonItems,
      ),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        label: widget.label,
        child: ListView.builder(
          padding: widget.padding,
          itemBuilder: (context, index) {
            if (index < widget.above.length) {
              return SelectionContainer.disabled(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: widget.above[index],
                ),
              );
            }
            final at = index - widget.above.length;
            _read(at);
            if (at >= _parts.length) return null;
            return Text(
              _parts[at],
              // Whatever stands in it, it is read as it was sent.
              textDirection: TextDirection.ltr,
              style: style,
              selectionColor: theme.colors.fill,
            );
          },
        ),
      ),
    );
  }
}
