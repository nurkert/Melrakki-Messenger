// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_person_row.dart';

/// People in a dialog of whom the same is true: what they have in common, one
/// sentence on it, and a row for each. A screen reader takes it as one group.
class AppPersonGroup extends StatefulWidget {
  const AppPersonGroup({
    super.key,
    required this.title,
    required this.text,
    required this.rows,
    required this.moreLabel,
    this.action,
  });

  final String title;
  final String text;

  /// Such as [AppPersonRow]s.
  final List<Widget> rows;

  /// For the button that shows the next ones, of which there are so many.
  final String Function(int count) moreLabel;

  /// What can be done for all of them, below the [text].
  final Widget? action;

  /// Nobody reads hundreds at once.
  static const step = 20;

  @override
  State<AppPersonGroup> createState() => _AppPersonGroupState();
}

class _AppPersonGroupState extends State<AppPersonGroup> {
  int _shown = AppPersonGroup.step;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final more = widget.rows.length - _shown;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSectionLabel(widget.title),
          Padding(
            // The action has space of its own around it.
            padding: EdgeInsets.fromLTRB(
              8,
              0,
              8,
              widget.action == null ? 6 : 0,
            ),
            child: Text(
              widget.text,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          if (widget.action case final action?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: action,
              ),
            ),
          ...widget.rows.take(_shown),
          if (more > 0)
            Center(
              child: AppButton(
                label: widget.moreLabel(more),
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _shown += AppPersonGroup.step),
              ),
            ),
        ],
      ),
    );
  }
}
