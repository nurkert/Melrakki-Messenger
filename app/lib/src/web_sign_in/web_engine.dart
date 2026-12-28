// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_web/app_web.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shows the pages of services.
final webEngineProvider = Provider<WebEngine>(
  (_) => throw StateError('the vault is locked'),
);
