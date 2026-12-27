// SPDX-License-Identifier: AGPL-3.0-or-later
import 'ids.g.dart';

/// Under which names the app keeps its files and its keys.
abstract final class StorageNames {
  /// Set only for a program that checks a device, see `tool/check_device.sh`.
  /// It stands in the place of the real app and must neither read nor change
  /// what that one has. Fixed when it is built, so nothing can switch it.
  static const areForCheck = bool.fromEnvironment('CHECKS_DEVICE');
  static const _end = areForCheck ? '.check' : '';

  static const directory = '${PermanentIds.dataDirectory}$_end';
  static const keyStore = '${PermanentIds.keychainGroup}$_end';
}
