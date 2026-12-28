// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Closes the gap of a row that is over, so that the others do not jump. Its
/// owner takes it out of the list with [onGone].
class AppCollapse extends StatefulWidget {
  const AppCollapse({
    super.key,
    required this.isGone,
    required this.onGone,
    required this.child,
  });

  /// It can come back while it goes.
  final bool isGone;
  final VoidCallback onGone;
  final Widget child;

  @override
  State<AppCollapse> createState() => _AppCollapseState();
}

class _AppCollapseState extends State<AppCollapse>
    with SingleTickerProviderStateMixin {
  late final _open = AnimationController(
    vsync: this,
    duration: AppDurations.base,
    // Nobody has seen it: then there is nothing to close.
    value: widget.isGone ? 0 : 1,
  );
  late final _size = CurvedAnimation(
    parent: _open,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInOutCubic,
  );

  @override
  void initState() {
    super.initState();
    _open.addStatusListener((status) {
      if (status.isDismissed && widget.isGone) widget.onGone();
    });
    if (widget.isGone) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isGone) widget.onGone();
      });
    }
  }

  @override
  void didUpdateWidget(AppCollapse old) {
    super.didUpdateWidget(old);
    if (old.isGone == widget.isGone) return;
    if (!widget.isGone) {
      AppTheme.of(context).reduceMotion
          ? _open.value = 1
          : unawaited(_open.forward());
    } else {
      unawaited(_open.reverse());
    }
  }

  @override
  void dispose() {
    _size.dispose();
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: widget.isGone,
    child: ExcludeFocus(
      excluding: widget.isGone,
      child: ExcludeSemantics(
        excluding: widget.isGone,
        child: AnimatedBuilder(
          animation: _size,
          builder: (context, child) => ClipRect(
            // The ring of the keyboard reaches beyond a row that is whole.
            clipBehavior: _open.value == 1 ? Clip.none : Clip.hardEdge,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _size.value,
              child: child,
            ),
          ),
          child: FadeTransition(opacity: _size, child: widget.child),
        ),
      ),
    ),
  );
}
