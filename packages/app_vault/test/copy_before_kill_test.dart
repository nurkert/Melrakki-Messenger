// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Kills a real process at every step while a vault is brought to a new version.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'forward_child.dart';
import 'vault_child.dart' show oldPassphrase;

void main() {
  late final SodiumSumo sodium;
  late final Directory build;
  late final Directory kept;
  late final Directory former;

  /// Another vault with the same passphrase, in which every file says "anew".
  late final Directory anew;
  late Directory root;

  void copy(Directory from, Directory to) {
    if (to.existsSync()) to.deleteSync(recursive: true);
    to.createSync(recursive: true);
    for (final entry in from.listSync(recursive: true)) {
      final path = p.join(to.path, p.relative(entry.path, from: from.path));
      if (entry is Directory) Directory(path).createSync(recursive: true);
      if (entry is File) {
        File(path).parent.createSync(recursive: true);
        entry.copySync(path);
      }
    }
  }

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
    build = Directory.systemTemp.createTempSync('forward-child-');
    kept = Directory.systemTemp.createTempSync('forward-kept-');
    former = Directory('${kept.path}/former')..createSync();
    await makeFormer(sodium, former);
    anew = Directory('${kept.path}/anew')..createSync();
    await makeFormer(sodium, anew, word: 'anew');
    final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
    final result = await Process.run(dart, [
      'build', 'cli', '-t', 'test/forward_child.dart', '-o', build.path, //
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() {
    build.deleteSync(recursive: true);
    kept.deleteSync(recursive: true);
  });
  setUp(() {
    root = Directory.systemTemp.createTempSync('forward-kill-');
    copy(former, root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<Process> start(int step) => Process.start(
    '${build.path}/bundle/bin/forward_child',
    [root.path, '$step'],
  );

  Future<bool> isKilled(Process process) async {
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdout.drain<void>().ignore();
    final code = await process.exitCode;
    expect(code, anyOf(0, -9), reason: await errors);
    return code != 0;
  }

  Future<Set<String>> words(VaultSession session, {Set<String>? of}) async => {
    for (final name in of ?? {...families.expand((names) => names)})
      (await (await session.openDatabase(name)).query('said')).single['word']!
          as String,
  };

  /// What the two versions find in the vault as it is now. Each gets a copy.
  ///
  /// Without [isReadable] there is or was a copy that cannot be read. Then what
  /// is done stays done, also for the former version.
  Future<void> expectWhole(String reason, {bool isReadable = true}) async {
    final there = Directory('${root.path}.seen');
    addTearDown(() {
      if (there.existsSync()) there.deleteSync(recursive: true);
    });
    final hadCopy = Directory('${root.path}/vault.before').existsSync();

    copy(root, there);
    final old = appOf(sodium, there, version: 1);
    try {
      final session = await old.unlockWithPassphrase(oldPassphrase);
      // What is left of a copy that counts no more.
      await session.bringForward((_, _) async => fail('has no steps'));
      // A step may have written into a file that keeps its number, which is
      // for both versions then.
      expect(await words(session, of: isReadable ? null : behind), {
        'before',
      }, reason: reason);
      await session.close();
    } on VaultIsNewer {
      // All steps were done, and the copy did not count any more.
      expect(hadCopy && isReadable, isFalse, reason: reason);
    }
    await old.release();

    copy(root, there);
    final young = appOf(sodium, there);
    final session = await young.unlockWithPassphrase(oldPassphrase);
    await session.bringForward(takeSteps, isAsked: true);
    expect(await words(session), {'after'}, reason: reason);
    await session.close();
    await young.release();
    expect(
      there.listSync().map((entry) => p.basename(entry.path)),
      unorderedEquals(['vault', 'vault.lock']),
      reason: reason,
    );
  }

  /// Steps that leave every word as it is.
  Future<void> setNumbers(
    Set<String> behind,
    Future<Database> Function(String name) open,
  ) async {
    for (final name in behind) {
      await setNumber(await open(name), 2);
    }
  }

  /// Versions without copies, as they are used after an end at any moment. They
  /// work with the files themselves and know nothing of what lies beside.
  /// Returns which files they have used.
  ///
  /// Those since 2 January 2027 look at all numbers first. The ones before open
  /// the chats, and then the mail, and each refuses at its first file.
  Future<Set<String>> useFormer(Directory there, {required bool looks}) async {
    final folder = Directory('${there.path}/vault');
    final key = await KeySlots(
      sodium,
      FileSlotStore(folder),
    ).openPassphraseSlot(oldPassphrase);
    final open = <String, Database>{};
    final used = <String>{};
    try {
      for (final name in families.expand((names) => names)) {
        open[name] = await EncryptedDatabase.open('${folder.path}/$name', key);
      }
      Future<bool> isNewer(String name) async =>
          ((await open[name]!.rawQuery('PRAGMA user_version'))
                  .single
                  .values
                  .single!
              as int) >
          1;
      Future<void> use(String name) async {
        await open[name]!.insert('said', {'word': 'later'});
        used.add(name);
      }

      if (looks) {
        for (final name in open.keys) {
          if (await isNewer(name)) return {};
        }
      }
      // It did not look at the number of "chats" before it had one.
      if (await isNewer('trust') || await isNewer('work')) return {};
      for (final name in families.first) {
        await use(name);
      }
      if (await isNewer('mail')) return used;
      await use('mail');
      if (!await isNewer('mail_1')) await use('mail_1');
      return used;
    } finally {
      for (final db in open.values) {
        await EncryptedDatabase.close(db);
      }
      key.dispose();
    }
  }

  /// Nothing that a former version has written in between is lost, and a vault
  /// that it has begun anew opens.
  Future<int> expectNothingLost(String reason) async {
    final there = Directory('${root.path}.former');
    addTearDown(() {
      if (there.existsSync()) there.deleteSync(recursive: true);
    });
    var uses = 0;
    for (final looks in [true, false]) {
      copy(root, there);
      final used = await useFormer(there, looks: looks);
      if (used.isEmpty) continue;
      uses++;
      final young = appOf(sodium, there);
      final session = await young.unlockWithPassphrase(oldPassphrase);
      await session.bringForward(setNumbers, isAsked: true);
      for (final name in used) {
        final rows = await (await session.openDatabase(name)).query('said');
        expect(
          [for (final row in rows) row['word']],
          contains('later'),
          reason: '$reason, $name, looks: $looks',
        );
      }
      await session.close();
      await young.release();
    }

    copy(root, there);
    Directory('${there.path}/vault').deleteSync(recursive: true);
    copy(Directory('${anew.path}/vault'), Directory('${there.path}/vault'));
    final young = appOf(sodium, there);
    final session = await young.unlockWithPassphrase(oldPassphrase);
    await session.bringForward(setNumbers, isAsked: true);
    expect(await words(session), {'anew'}, reason: reason);
    await session.close();
    await young.release();
    return uses;
  }

  test(
    'a version without copies loses nothing, whenever it was killed',
    () async {
      var step = 0;
      var uses = 0;
      while (await isKilled(await start(step))) {
        uses += await expectNothingLost('$step');
        copy(former, root);
        step++;
      }
      // At least before the mark.
      expect(uses, greaterThan(3));
      // And from there on, while the copy is put back.
      final ended = Directory('${kept.path}/for-former');
      for (var step = 0; await isKilled(await start(step)); step++) {
        if (Directory('${root.path}/vault.before').existsSync()) {
          copy(root, ended);
        }
        copy(former, root);
      }
      step = 0;
      while (true) {
        copy(ended, root);
        if (!await isKilled(await start(step))) break;
        await expectNothingLost('put back, $step');
        step++;
      }
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );

  test('killed at any step everything is as before, or done', () async {
    var step = 0;
    while (await isKilled(await start(step))) {
      await expectWhole('$step');
      copy(former, root);
      step++;
    }
    await expectWhole('the end');
    // Begin, rename, three in each of five files, rename, delete, the count.
    expect(step, greaterThan(20));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('so it is when it is killed while it puts the copy back', () async {
    // Where every file has taken its step and the copy still counts.
    final interrupted = Directory('${kept.path}/interrupted');
    for (var step = 0; await isKilled(await start(step)); step++) {
      if (Directory('${root.path}/vault.before').existsSync()) {
        copy(root, interrupted);
      }
      copy(former, root);
    }
    copy(interrupted, root);
    // Until it is back. What follows is a copy of its own.
    var isSame = true;
    var step = 0;
    while (await isKilled(await start(step))) {
      final before = Directory('${root.path}/vault.before');
      isSame &= before.existsSync();
      for (final file
          in isSame ? before.listSync() : const <FileSystemEntity>[]) {
        final name = p.basename(file.path);
        if (!File('${interrupted.path}/vault/$name-wal').existsSync()) continue;
        // Not back yet, so the vault still needs all of its own.
        expect(
          File('${root.path}/vault/$name-wal').existsSync() ||
              File('${file.path}-kept').existsSync(),
          isTrue,
          reason: '$step, $name',
        );
      }
      await expectWhole('$step');
      copy(interrupted, root);
      step++;
    }
    expect(step, greaterThan(30));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('so it is when the copy cannot be read', () async {
    // Every state in which an end leaves a copy that counts.
    final ended = <Directory>[];
    for (var step = 0; await isKilled(await start(step)); step++) {
      final before = Directory('${root.path}/vault.before');
      if (before.existsSync()) {
        for (final file in before.listSync().whereType<File>()) {
          final bytes = file.readAsBytesSync();
          bytes.fillRange(100, 400, 7);
          file.writeAsBytesSync(bytes);
        }
        ended.add(Directory('${kept.path}/ended-$step'));
        copy(root, ended.last);
      }
      copy(former, root);
    }
    expect(ended, hasLength(greaterThan(10)));
    for (final (i, from) in ended.indexed) {
      copy(from, root);
      await expectWhole('$i', isReadable: false);
    }
    // And killed while it goes on without it, from a state in the middle.
    var step = 0;
    final middle = ended[ended.length ~/ 2];
    while (true) {
      copy(middle, root);
      if (!await isKilled(await start(step))) break;
      await expectWhole('killed at $step', isReadable: false);
      step++;
    }
    expect(step, greaterThan(10));
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('and at any moment, one after the other in the same vault', () async {
    final seed = Random().nextInt(1 << 31);
    final random = Random(seed);
    final usual = Stopwatch()..start();
    await isKilled(await start(1000));
    final length = usual.elapsedMilliseconds;
    copy(former, root);
    for (var i = 0; i < 40; i++) {
      final process = await start(1000);
      await Future<void>.delayed(
        Duration(milliseconds: random.nextInt(length + 20)),
      );
      process.kill(ProcessSignal.sigkill);
      await isKilled(process);
      await expectWhole('seed $seed, $i');
      // Otherwise the rest would find nothing to do.
      if (i.isOdd) copy(former, root);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
