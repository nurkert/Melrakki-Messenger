// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Kills a real process while it writes a file anew, as a phone does with an app
// in the background.
@Timeout(Duration(minutes: 5))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/stored.dart';
import 'package:app_vault/testing.dart';
import 'package:test/test.dart';

void main() {
  late Directory folder;
  late SecureKey key;
  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('rewritten-');
    key = await testKey();
    final result = await Process.run(Platform.resolvedExecutable, [
      'build', 'cli', '-t', 'test/support/killed_rewrite.dart', //
      '-o', '${folder.path}/build',
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() => folder.deleteSync(recursive: true));

  test('whoever is ended in the middle leaves a whole file with its mark, and '
      'the next one does it', () async {
    final random = Random(20270102);
    final first = '${folder.path}/first.db';
    var db = await EncryptedDatabase.open(first, key);
    await db.execute('CREATE TABLE texts (id INTEGER PRIMARY KEY, text TEXT)');
    await db.transaction((t) async {
      final rows = t.batch();
      for (var i = 0; i < 20000; i++) {
        rows.insert('texts', {
          'text': '$i ${random.nextDouble()}'.padRight(1500, '$i'),
        });
      }
      await rows.commit(noResult: true);
      await markUntidy(t);
    });
    await db.rawDelete('DELETE FROM texts WHERE id % 3 = 0');
    final [before] = await db.rawQuery(
      'SELECT count(*) AS n, sum(length(text)) AS all_of FROM texts',
    );
    await emptyJournal(db);
    await db.close();

    Future<({bool isDone, Duration took})> run(
      String file,
      Duration? end,
    ) async {
      final process = await Process.start(
        '${folder.path}/build/bundle/bin/killed_rewrite',
        [file, base64Encode(key.extractBytes())],
      );
      final said = <String>[];
      final watch = Stopwatch();
      await for (final line
          in process.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())) {
        said.add(line);
        if (line != 'begins') continue;
        watch.start();
        if (end != null) {
          Future<void>.delayed(end)
              .then((_) => process.kill(ProcessSignal.sigkill))
              .ignore();
        }
      }
      return (isDone: said.contains('done'), took: watch.elapsed);
    }

    String copy(String name) {
      final file = '${folder.path}/$name.db';
      File(first).copySync(file);
      return file;
    }

    final whole = await run(copy('whole'), null);
    expect(whole.isDone, isTrue);
    var interrupted = 0;
    for (var i = 1; i <= 12; i++) {
      final file = copy('ended$i');
      final (:isDone, took: _) = await run(file, whole.took * (i / 13));
      db = await EncryptedDatabase.open(file, key);
      final [check] = await db.rawQuery('PRAGMA integrity_check');
      expect(check.values.single, 'ok');
      final [after] = await db.rawQuery(
        'SELECT count(*) AS n, sum(length(text)) AS all_of FROM texts',
      );
      expect(after, before);
      if (await isUntidy(db)) {
        interrupted++;
        expect(isDone, isFalse);
      }
      await deleteForGood(db, () async {});
      expect(await isUntidy(db), isFalse);
      await db.close();
      expect(File(file).lengthSync(), lessThan(File(first).lengthSync() * 0.8));
    }
    expect(interrupted, greaterThan(3));
  });
}
