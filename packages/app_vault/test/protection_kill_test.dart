// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Ends a real process right before, and in the middle of, every change that it
// makes to a file while protection is added or removed.
import 'dart:convert';
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';

import 'protection_support.dart';
import 'vault_child.dart';

void main() {
  late final SodiumSumo sodium;
  late final Directory build;
  late final String killer;
  late Directory root;

  setUpAll(() async {
    sodium = await SodiumSumoInit.init();
    build = Directory.systemTemp.createTempSync('protection-child-');
    final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
    killer = '${build.path}/killer';
    for (final (program, arguments) in [
      (
        dart,
        ['build', 'cli', '-t', 'test/protection_child.dart', '-o', build.path],
      ),
      (
        'cc',
        [
          if (Platform.isMacOS) '-dynamiclib' else ...['-shared', '-fPIC'],
          ...['-O', 'test/kill_at_write.c', '-o', killer],
          if (!Platform.isMacOS) '-ldl',
        ],
      ),
    ]) {
      final result = await Process.run(program, arguments);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    }
  });
  tearDownAll(() => build.deleteSync(recursive: true));
  setUp(
    // The real path, because the killer compares it.
    () => root = Directory(
      Directory.systemTemp
          .createTempSync('protection-kill-')
          .resolveSymbolicLinksSync(),
    ),
  );
  tearDown(() => root.deleteSync(recursive: true));

  /// Runs [task] in [folder] and ends it at the change number [at]. False if
  /// it was done before.
  Future<bool> endedAt(
    Directory folder,
    Kind kind,
    String task,
    int at, {
    bool half = false,
  }) async {
    final process = await Process.start(
      '${build.path}/bundle/bin/protection_child',
      [folder.path, kind.name, task],
      environment: {
        'KILL_AT': '$at',
        'KILL_UNDER': folder.path,
        if (half) 'KILL_HALF': '1',
        Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': killer,
      },
    );
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdout.drain<void>().ignore();
    final code = await process.exitCode;
    expect(code, anyOf(0, -9), reason: await errors);
    return code != 0;
  }

  void copy(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final entry in from.listSync()) {
      final path =
          '${to.path}/${entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty)}';
      entry is Directory
          ? copy(entry, Directory(path))
          : (entry as File).copySync(path);
    }
  }

  void expectNothingLeft(
    Directory folder,
    Kind kind, {
    required bool isProtected,
  }) {
    final names = {
      for (final entry in folder.listSync(recursive: true))
        entry.path.substring(folder.path.length + 1),
    };
    for (final part in ['.next', '.ready', '.previous', '.unfinished']) {
      expect(names, isNot(contains('vault$part')));
    }
    final openKeys = names.where((name) => name.contains('/open.'));
    final secrets = names.where(
      (name) =>
          name.contains(RegExp('/(passphrase|device|protected|recovery)')),
    );
    if (isProtected) {
      expect(openKeys, isEmpty);
    } else {
      expect(secrets, isEmpty);
      // The slot, and its one key.
      expect(openKeys, hasLength(2));
    }
  }

  /// Opens the vault as the next start of the app would. True if it is
  /// protected now.
  Future<bool> check(
    Directory folder,
    Kind kind, {
    required String passphrase,
    required String recovery,
  }) async {
    final vault = vaultOf(sodium, folder, kind);
    expect(await vault.isCreated(), isTrue);
    expect(vault.hasRemains, isFalse);
    final isProtected = await vault.isProtected();
    expectNothingLeft(folder, kind, isProtected: isProtected);
    for (final open in [
      if (isProtected) ...[
        () => vault.unlockWithPassphrase(passphrase),
        () => vault.unlockWithRecoveryKey(recovery),
        if (kind == Kind.keyStore) vault.unlockWithDevice,
      ] else
        vault.openWithoutProtection,
    ]) {
      final session = await open();
      expect(session.isProtected, isProtected);
      await requireWhole(session);
      await session.close();
    }
    if (isProtected) {
      await expectLater(
        vault.openWithoutProtection(),
        throwsA(isA<SlotNotOpened>()),
      );
    } else {
      expect(await vault.waysIn(), {Slot.open});
      await expectLater(
        vault.unlockWithPassphrase(passphrase),
        throwsA(isA<SlotNotOpened>()),
      );
    }
    await vault.release();
    return isProtected;
  }

  /// Ends [task] at every change, each time on a copy of the same vault, and
  /// several at a time.
  Future<void> atEveryChange(
    Kind kind,
    String first,
    String task,
    Future<bool> Function(Directory folder, {required bool finished}) check, {
    required int atLeast,
    bool half = false,
  }) async {
    final model = Directory('${root.path}/model')..createSync();
    expect(await endedAt(model, kind, first, 0), isFalse);
    var next = 1;
    int? last;
    final after = <int, bool>{};
    Future<void> work() async {
      while (last == null) {
        final at = next++;
        final folder = Directory('${root.path}/$at');
        copy(model, folder);
        final ended = await endedAt(folder, kind, task, at, half: half);
        try {
          after[at] = await check(folder, finished: !ended);
        } catch (_) {
          fail(
            '${kind.name}, $task, change $at: ${folder.listSync(recursive: true).map((e) => e.path)}',
          );
        }
        if (!ended) last ??= at;
        folder.deleteSync(recursive: true);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) work()]);
    expect(last, greaterThan(atLeast));
    // One change decides. Before it there is the old vault, after it the new.
    final order = [for (final at in after.keys.toList()..sort()) after[at]!];
    final turn = order.indexOf(true);
    expect(turn, greaterThan(0));
    expect(order.sublist(turn), everyElement(isTrue));
    // ignore: avoid_print
    print(
      '${kind.name}, $task: ended at ${last! - 1} changes, decided by $turn',
    );
  }

  for (final kind in Kind.values) {
    for (final half in [false, true]) {
      final how = half ? 'in the middle of' : 'before';
      test(
        '${kind.name}: adding protection, ended $how every change',
        () async {
          await atEveryChange(
            kind,
            'make-open',
            'add',
            half: half,
            atLeast: 100,
            (folder, {required finished}) async {
              final isProtected = await check(
                folder,
                kind,
                passphrase: newPassphrase,
                recovery: newRecoveryKey,
              );
              if (finished) expect(isProtected, isTrue);
              return isProtected;
            },
          );
        },
        timeout: const Timeout(Duration(minutes: 10)),
      );

      test('${kind.name}: removing it, ended $how every change', () async {
        await atEveryChange(
          kind,
          'make-protected',
          'remove',
          half: half,
          atLeast: 100,
          (folder, {required finished}) async {
            final isProtected = await check(
              folder,
              kind,
              passphrase: oldPassphrase,
              recovery: oldRecoveryKey,
            );
            if (finished) expect(isProtected, isFalse);
            return !isProtected;
          },
        );
      }, timeout: const Timeout(Duration(minutes: 10)));
    }
  }
}
