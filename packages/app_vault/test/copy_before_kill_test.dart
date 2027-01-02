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

import 'forward_child.dart';
import 'vault_child.dart' show oldPassphrase;

void main() {
  late final SodiumSumo sodium;
  late final Directory build;
  late final Directory kept;
  late final Directory former;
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
    List<String> namesIn(Directory from, String folder) => [
      for (final file in Directory(
        '${from.path}/$folder',
      ).listSync().whereType<File>())
        if (!file.path.endsWith('-shm')) p.basename(file.path),
    ]..sort();
    var step = 0;
    var isSame = true;
    while (await isKilled(await start(step))) {
      // Until it is back. What follows is a copy of its own.
      isSame &= Directory('${root.path}/vault.before').existsSync();
      if (isSame) {
        final copied = namesIn(root, 'vault.before');
        if (namesIn(root, 'vault').length <
                namesIn(interrupted, 'vault').length ||
            copied.length < namesIn(interrupted, 'vault.before').length) {
          expect(copied, isNot(contains('copied.list')), reason: '$step');
        }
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
          if (file.path.endsWith('copied.list')) continue;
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
