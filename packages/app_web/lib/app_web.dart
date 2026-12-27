// SPDX-License-Identifier: AGPL-3.0-or-later

/// One page of the web in the engine of the system. Knows no rules: it asks
/// its [WebWatcher] before anything opens.
library;

export 'src/system_engine.dart' show SystemWebEngine;
export 'src/web_abilities.dart';
export 'src/web_engine.dart';
