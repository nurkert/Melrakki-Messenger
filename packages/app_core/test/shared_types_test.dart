// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

final _here = Uri.parse('http://127.0.0.1:8008');
final _there = Uri.parse('https://matrix.example.org');

void main() {
  test('provisional names go only to a server on this computer, and only from '
      'a development build', () {
    for (final (server, isFinal, isDevelopment, isAllowed) in [
      (_here, false, true, true),
      (Uri.parse('http://localhost:8008'), false, true, true),
      (Uri.parse('http://[::1]:8008'), false, true, true),
      (_there, false, true, false),
      (Uri.parse('https://127.0.0.1.example.org'), false, true, false),
      (Uri.parse('https://localhost.example.org'), false, true, false),
      (_here, false, false, false),
      (_there, false, false, false),
      (_here, true, false, true),
      (_there, true, false, true),
      (_there, true, true, true),
    ]) {
      expect(
        SharedTypes.forServer(
          server,
          isFinal: isFinal,
          isDevelopment: isDevelopment,
        ),
        isAllowed ? SharedTypes.standard : null,
        reason: '$server, final: $isFinal, development: $isDevelopment',
      );
    }
  });

  test('all names begin with the one from ids.yaml', () {
    const types = SharedTypes('org.example.app');
    expect(types.key, 'org.example.app.shared_key');
    expect(
      [for (final kind in SharedKind.values) types.of(kind)],
      [
        'org.example.app.shared.drafts',
        'org.example.app.shared.pins',
        'org.example.app.shared.shortcuts',
      ],
    );
    expect(types.isOurs(types.key), isTrue);
    expect(types.isOurs('org.example.application'), isFalse);
    expect(SharedTypes.standard.prefix, PermanentIds.matrixTypePrefix);
  });

  // The rule above asks the compiler what kind of build it is. So a real one
  // has to answer, compiled as a release of the app is.
  test('a compiled release gives no names, not even here', () async {
    final folder = Directory.systemTemp.createTempSync('release-');
    addTearDown(() => folder.deleteSync(recursive: true));
    Future<String> run(String command, List<String> arguments) async {
      final result = await Process.run(command, arguments);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
      return '${result.stdout}'.trim();
    }

    const program = 'test/support/shared_names.dart';
    // The program that runs this test can be another one than `dart`.
    final dart = Platform.resolvedExecutable;
    if (!dart.endsWith('dart') && !dart.endsWith('dart.exe')) {
      fail('Run the tests of this package with "dart test"');
    }
    final release = '${folder.path}/release';
    await run(dart, ['compile', 'exe', '-o', release, program]);
    final names = PermanentIds.isFinal ? SharedTypes.standard.key : 'nothing';
    expect(await run(release, const []), names);
    // Control: the same program in development.
    expect(await run(dart, [program]), SharedTypes.standard.key);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
