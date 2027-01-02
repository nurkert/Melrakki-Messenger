// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import 'parts.dart';

/// The words of one or several licences, with a line between two. They are in
/// English, in every language of the app. Only what is on the screen is laid
/// out: some of them are long.
class TermsList extends StatefulWidget {
  const TermsList(this.texts, {super.key});

  final List<List<LicenseParagraph>> texts;

  @override
  State<TermsList> createState() => _TermsListState();
}

class _TermsListState extends State<TermsList> {
  final _scroll = ScrollController();

  /// A line for null.
  late final List<LicenseParagraph?> _rows = [
    for (final (i, text) in widget.texts.indexed) ...[if (i > 0) null, ...text],
  ];

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final style = theme.text(AppTextSizes.small);
    Widget within(Widget list) => Directionality(
      textDirection: TextDirection.ltr,
      // Nothing in it can be pressed. So the keyboard is at the whole of it, and
      // the keys for a page up and down move it.
      child: PrimaryScrollController(
        controller: _scroll,
        child: Focus(autofocus: true, includeSemantics: false, child: list),
      ),
    );
    return within(
      ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(26, 10, 26, 26),
        itemCount: _rows.length,
        itemBuilder: (context, i) => switch (_rows[i]) {
          null => Container(
            height: 1,
            margin: const EdgeInsets.fromLTRB(0, 10, 0, 20),
            color: theme.colors.separator,
          ),
          final row when row.indent == LicenseParagraph.centeredIndent =>
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(row.text, style: style, textAlign: TextAlign.center),
            ),
          final row => Padding(
            padding: EdgeInsets.only(
              left: 12.0 * row.indent.clamp(0, 3),
              bottom: 10,
            ),
            child: Text(row.text, style: style),
          ),
        },
      ),
    );
  }
}

/// The names of [parts] that fit what is typed. Below them those that only
/// have it in the text of their licence.
class PartsList extends StatelessWidget {
  const PartsList({
    super.key,
    required this.parts,
    required this.typed,
    required this.onPressed,
  });

  /// Null while they are collected.
  final List<AppPart>? parts;
  final String typed;
  final ValueChanged<AppPart> onPressed;

  /// Shorter words are in nearly every text.
  static const _enoughForTerms = 3;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final parts = this.parts;
    if (parts == null) {
      return const Padding(
        padding: EdgeInsets.all(26),
        child: Center(child: AppSpinner()),
      );
    }
    final words = typed
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    final called = parts.where((part) => part.fits(words)).toList();
    final others = words.join(' ').length < _enoughForTerms
        ? const <AppPart>[]
        : parts
              .where(
                (part) =>
                    !called.contains(part) && part.fits(words, inTerms: true),
              )
              .toList();
    final rows = <Object>[
      ...called,
      if (others.isNotEmpty) texts.aboutPartsTerms,
      ...others,
    ];
    if (rows.isEmpty) {
      final theme = AppTheme.of(context);
      return Padding(
        padding: const EdgeInsets.fromLTRB(26, 14, 26, 26),
        child: Semantics(
          liveRegion: true,
          child: Text(
            texts.aboutPartsNothing,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
      itemCount: rows.length,
      itemBuilder: (context, i) => switch (rows[i]) {
        final AppPart part => AppRow(
          key: ValueKey(part.name),
          icon: AppIcons.box,
          title: part.name,
          onPressed: () => onPressed(part),
        ),
        final label => AppSectionLabel('$label'),
      },
    );
  }
}
