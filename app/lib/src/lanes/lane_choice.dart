// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the lanes of the ways to a person, and those of the addresses of a
/// sender, run into tabs at the bottom. The maintainer tries it without them
/// (2027-01-01): the symbols at the upper edge say what each line is, and the
/// lines themselves are pressed. Lanes of threads keep their tabs: those have
/// names that no symbol says.
final laneTabsProvider = NotifierProvider<LaneTabsChoice, bool>(
  LaneTabsChoice.new,
);

final class LaneTabsChoice extends Notifier<bool> {
  @override
  bool build() => false;

  // ignore: use_setters_to_change_properties
  void set({required bool isOn}) => state = isOn;
}
