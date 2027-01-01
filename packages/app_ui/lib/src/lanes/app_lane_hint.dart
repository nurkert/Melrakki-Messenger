// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_lane_lines.dart';
import 'lane_colors.dart';

/// Says for a moment which lane was chosen, beside the finger that did. A line
/// has only its colour there, and its symbol can be far up.
final class AppLaneHint {
  /// Of what says [name] now.
  static Key keyOf(String name) => ValueKey('lane hint $name');

  OverlayEntry? _entry;
  Timer? _timer;

  void show(
    BuildContext context, {
    required Offset at,
    required AppLaneSymbol symbol,
    required String name,
    required Color color,
  }) {
    hide();
    final overlay = Overlay.of(context);
    final box = overlay.context.findRenderObject()! as RenderBox;
    final place = overlay.context.mounted ? box.globalToLocal(at) : at;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final entry = _entry = OverlayEntry(
      builder: (context) => Positioned(
        top: (place.dy - 52).clamp(8, box.size.height - 60),
        left: isRtl ? null : place.dx + 14,
        right: isRtl ? box.size.width - place.dx + 14 : null,
        child: _Hint(
          key: keyOf(name),
          symbol: symbol,
          name: name,
          color: color,
        ),
      ),
    );
    overlay.insert(entry);
    _timer = Timer(AppDurations.glow, hide);
  }

  void hide() {
    _timer?.cancel();
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }
}

class _Hint extends StatelessWidget {
  const _Hint({
    super.key,
    required this.symbol,
    required this.name,
    required this.color,
  });

  final AppLaneSymbol symbol;
  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final ink = theme.onLane(color);
    final style = theme.text(
      AppTextSizes.small,
      weight: FontWeight.w600,
      color: ink,
    );
    return IgnorePointer(
      child: ExcludeSemantics(
        child: TweenAnimationBuilder(
          tween: Tween<double>(begin: 0, end: 1),
          duration: theme.duration(AppDurations.fast),
          curve: Curves.easeOut,
          builder: (context, come, child) => Opacity(
            opacity: come,
            child: Transform.scale(
              scale: 0.9 + 0.1 * come,
              alignment: AlignmentDirectional.bottomStart.resolve(
                Directionality.of(context),
              ),
              child: child,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: theme.radius(AppRadii.full),
              boxShadow: theme.shadow(theme.colors.liftShadow),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 7, 14, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (symbol.letter case final letter?)
                    Text(letter, style: style)
                  else
                    AppIcon(symbol.icon, size: 15, color: ink),
                  const SizedBox(width: 7),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
