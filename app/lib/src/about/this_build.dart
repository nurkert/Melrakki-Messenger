// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi' show Abi;
import 'dart:io';

import '../brand.g.dart';

/// What is known about the program that runs. All of it was fixed when it was
/// built: nobody is asked.
abstract final class ThisBuild {
  /// Of the source it was built from. Empty where nobody has said it, as in a
  /// build of one's own without `--dart-define=COMMIT=…`.
  static const commit = String.fromEnvironment('COMMIT');

  /// Whether a store delivers it, which also brings the newer versions. Said
  /// with `--dart-define=FROM_STORE=true`.
  static const isFromStore = bool.fromEnvironment('FROM_STORE');

  static const version = '${Brand.version}+${Brand.build}';

  /// The source of exactly this build, as far as that is known.
  static Uri source({String commit = commit}) => Uri.parse(
    commit.isEmpty ? Brand.repository : '${Brand.repository}/tree/$commit',
  );

  /// The version and the system, for a report about a fault. Nothing about the
  /// person, the account or the name of the device.
  static List<String> describe() => [
    '${Brand.name} $version',
    if (commit.isNotEmpty) 'Commit: $commit',
    'System: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'Processor: ${Abi.current()}',
  ];
}
