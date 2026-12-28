// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// Runs `dart` with [arguments], see [runProgram].
///
/// Under `flutter test` the running program is not `dart`. It would take the
/// arguments, never end and stay behind, so the test fails at once.
Future<ProcessResult> runDart(
  List<String> arguments, {
  Map<String, String>? environment,
}) async {
  final dart = Platform.resolvedExecutable;
  if (!isDart(dart)) {
    fail('This test starts "dart" itself. Run app_core with "dart test".');
  }
  return runProgram(dart, arguments, environment: environment);
}

/// Runs [program] beside the test and ends it with the test, also when that has
/// run into its time limit.
Future<ProcessResult> runProgram(
  String program,
  List<String> arguments, {
  Map<String, String>? environment,
}) async {
  final process = await Process.start(
    program,
    arguments,
    environment: environment,
  );
  addTearDown(() => process.kill(ProcessSignal.sigkill));
  final (output, errors, exitCode) = await (
    process.stdout.transform(utf8.decoder).join(),
    process.stderr.transform(utf8.decoder).join(),
    process.exitCode,
  ).wait;
  return ProcessResult(process.pid, exitCode, output, errors);
}

/// Whether the program at [path] is `dart`.
bool isDart(String path) => const {
  'dart',
  'dart.exe',
}.contains(path.split(RegExp(r'[/\\]')).last.toLowerCase());
