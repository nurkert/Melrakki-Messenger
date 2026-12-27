// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';

/// Another time for the pictures of the app, which look the same on every day.
@visibleForTesting
DateTime Function()? otherClock;

/// The time that screens show and compare with. They never ask the system
/// itself, see tool/check_rules.py.
DateTime clockTime() => (otherClock ?? DateTime.now)();
