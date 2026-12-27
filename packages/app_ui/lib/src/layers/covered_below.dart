// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

/// Something lies on the lower edge of what scrolls here, such as the button of
/// a sheet. Whatever wants to be seen has to come out above it.
class CoveredBelow extends InheritedWidget {
  const CoveredBelow({super.key, required this.height, required super.child});

  final ValueGetter<double> height;

  /// How much is covered now.
  static double of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<CoveredBelow>()?.height() ?? 0;

  @override
  bool updateShouldNotify(CoveredBelow old) => false;
}
