// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Opens vaults that real packages of the app have made, each on a computer of
// its own and with an invented account on a server that is gone. So a step that
// was changed after somebody had taken it is noticed, and so is a file that the
// tests of the steps do not know. tool/former_vault.sh makes them.
import 'dart:convert';
import 'dart:io';

import 'package:app/src/start/environment.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/testing_browser.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Nothing may go out: the name of the server could be anybody's today.
final class _Nobody extends http.BaseClient {
  var asked = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    asked++;
    throw const SocketException('there is no network here');
  }
}

void main() {
  const folder = 'test/former';
  final vaults = (jsonDecode(
    File('$folder/vaults.json').readAsStringSync(),
  ) as List).cast<Map<String, Object?>>();
  late Directory root;

  setUpAll(
    () => loadEncryptionLibraryFrom('../packages/app_matrix/build/native/'),
  );
  setUp(() => root = Directory.systemTemp.createTempSync('former-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('each vault is named, and all of them together stay small', () {
    final files = [
      for (final file in Directory(folder).listSync().whereType<File>())
        if (!file.path.endsWith('.json')) file,
    ];
    expect(
      files.map((file) => file.uri.pathSegments.last),
      unorderedEquals([for (final vault in vaults) vault['file']]),
    );
    expect(
      files.fold(0, (sum, file) => sum + file.lengthSync()),
      lessThan(2 * 1000 * 1000),
    );
  });

  for (final former in vaults) {
    Future<VaultSession> unlock() async {
      final vault = await testVault(
        Directory('${root.path}/vault'),
        known: knownSchema,
        copied: copiedBefore,
        marks: markedFiles,
      );
      addTearDown(vault.release);
      return vault.unlockWithPassphrase(former['passphrase']! as String);
    }

    Future<void> unpack() async {
      final done = await Process.run('tar', [
        'xzf', File('$folder/${former['file']}').absolute.path, //
        '-C', root.path,
      ]);
      expect(done.exitCode, 0, reason: '${done.stderr}');
    }

    /// Everything that the tables hold.
    Future<Map<String, Object?>> contents(
      Future<Object?> Function(String file, String statement) ask,
    ) async => {
      for (final file in ['matrix', 'matrix_trust', 'matrix_work'])
        file: [
          for (final row
              in (await ask(
                    file,
                    "SELECT name FROM sqlite_master WHERE type = 'table' "
                    "AND name NOT LIKE 'texts%' ORDER BY name",
                  ))!
                  as List<Map<String, Object?>>)
            '${row['name']}: '
                '${await ask(file, 'SELECT * FROM "${row['name']}"')}',
        ],
    };

    test('${former['file']} opens with everything in it', () async {
      await unpack();
      final session = await unlock();
      expect(session.needsForward, former['isBehind'] ?? false);
      const environment = AppEnvironment();
      final profile = await ProfileStore.read(
        await session.openDatabase(VaultSession.mainDatabase),
      );
      await session.bringForward(
        (behind, open) => environment.bringForward(profile, behind, open),
      );
      final nobody = _Nobody();
      final account = await MatrixAccount.open(
        profile: profile,
        openDatabase: session.openDatabase,
        openSearchIndex: session.openSearchIndex,
        httpClient: nobody,
        loadLibrary: () async {},
      );
      expect(account.identity?.userId, former['user']);
      expect(
        {for (final chat in account.chats) chat.name},
        {...former['chats']! as List},
      );
      for (final chat in account.chats) {
        expect(chat.lastMessage?.content, isNotNull, reason: chat.name);
      }
      expect(account.drafts, hasLength(former['begun']! as int));
      expect(nobody.asked, isPositive, reason: 'it did not even try');
      await account.close();
      await session.close();
      // The second time there is nothing to do.
      final again = await unlock();
      expect(again.needsForward, isFalse);
      await again.close();
    });

    if (former['isBehind'] != true) continue;
    test('${former['file']} is as it was if a step fails', () async {
      await unpack();
      Map<String, Object?>? before;
      for (var i = 0; i < 2; i++) {
        final session = await unlock();
        await expectLater(
          session.bringForward((behind, open) async {
            final found = await contents(
              (file, statement) async => (await open(file)).rawQuery(statement),
            );
            before ??= found;
            expect(found, before);
            await const AppEnvironment().bringForward(
              const PersonalProfile(),
              behind,
              open,
            );
            throw const FormatException('invented');
          }),
          throwsA(
            isA<VaultNotForward>().having(
              (e) => e.reason,
              'reason',
              NotForward.putBack,
            ),
          ),
        );
        await session.close();
      }
      expect(before, isNotEmpty);
    });
  }
}
