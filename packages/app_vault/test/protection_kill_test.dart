// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Ends a real process right before, and in the middle of, every change that it
// makes to a file while protection is added or removed.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
    String? passphrase,
  }) async {
    final process = await Process.start(
      '${build.path}/bundle/bin/protection_child',
      [folder.path, kind.name, task, ?passphrase],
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

  Future<Directory> model(Kind kind, String task) async {
    final model = Directory('${root.path}/model')..createSync();
    expect(await endedAt(model, kind, task, 0), isFalse);
    return model;
  }

  /// Ends [task] at every change, each time on a copy of [model], and several
  /// at a time. [half] says whether that is in the middle of the change.
  /// [check] says whether the new state has come. Those with [skip] are left out.
  Future<void> atEveryChange(
    Directory model,
    Kind kind,
    String task,
    Future<bool> Function(Directory folder) check, {
    required int atLeast,
    bool Function(int at) half = _never,
    bool Function(int at) skip = _never,
  }) async {
    var next = 1;
    int? last;
    final after = <int, bool>{};
    Future<void> work() async {
      while (last == null) {
        final at = next++;
        if (skip(at)) continue;
        final folder = Directory('${root.path}/$at');
        copy(model, folder);
        final ended = await endedAt(folder, kind, task, at, half: half(at));
        try {
          after[at] = await check(folder);
        } catch (error, trace) {
          fail('${kind.name}, $task, change $at: $error\n$trace');
        }
        if (!ended) last = min(last ?? at, at);
        folder.deleteSync(recursive: true);
      }
    }

    await Future.wait([for (var i = 0; i < 4; i++) work()]);
    expect(last, greaterThan(atLeast));
    // One change decides. Before it there is the old vault, after it the new.
    final order = [for (final at in after.keys.toList()..sort()) after[at]!];
    final turn = order.indexOf(true);
    expect(turn, isNot(-1));
    expect(order.sublist(turn), everyElement(isTrue));
  }

  Future<bool> checkAdding(Directory folder, Kind kind) =>
      check(folder, kind, passphrase: newPassphrase, recovery: newRecoveryKey);
  Future<bool> checkRemoving(Directory folder, Kind kind) async => !await check(
    folder,
    kind,
    passphrase: oldPassphrase,
    recovery: oldRecoveryKey,
  );

  for (final (kind, how, half) in [
    (Kind.keyStore, 'before', _never),
    (Kind.keyStore, 'in the middle of', (int _) => true),
    // The files are the same, only the keys lie elsewhere.
    (Kind.files, 'before or in the middle of', (int at) => at.isOdd),
    (Kind.keyring, 'before or in the middle of', (int at) => at.isEven),
  ]) {
    test(
      '${kind.name}: protection is added, ended $how every change',
      () async {
        await atEveryChange(
          await model(kind, 'make-open'),
          kind,
          'add',
          (folder) => checkAdding(folder, kind),
          half: half,
          atLeast: 100,
        );
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test('${kind.name}: it is removed, ended $how every change', () async {
      await atEveryChange(
        await model(kind, 'make-protected'),
        kind,
        'remove',
        (folder) => checkRemoving(folder, kind),
        half: half,
        // While databases are copied, all kinds do the same.
        skip: kind == Kind.keyStore
            ? _never
            : (at) => at > 40 && at < 160 && at % 7 != 0,
        atLeast: 160,
      );
    }, timeout: const Timeout(Duration(minutes: 10)));
  }

  for (final (task, make, check) in [
    ('add', 'make-open', checkAdding),
    ('remove', 'make-protected', checkRemoving),
  ]) {
    test('the start after an interrupted "$task" can end as well', () async {
      const kind = Kind.keyStore;
      final whole = await model(kind, make);
      // Where it is decided, found with the fewest tries.
      var before = 1, after = 1000;
      Future<Directory> interrupted(int at) async {
        final folder = Directory('${root.path}/interrupted');
        if (folder.existsSync()) folder.deleteSync(recursive: true);
        copy(whole, folder);
        await endedAt(folder, kind, task, at);
        return folder;
      }

      while (after - before > 1) {
        final at = (before + after) ~/ 2;
        final folder = await interrupted(at);
        await check(folder, kind) ? after = at : before = at;
      }
      for (final (at, isNew) in [(before, false), (after, true)]) {
        final folder = await interrupted(at);
        await atEveryChange(folder, kind, 'settle', (folder) async {
          expect(await check(folder, kind), isNew);
          return true;
        }, atLeast: 5);
      }
    }, timeout: const Timeout(Duration(minutes: 10)));
  }

  for (final kind in Kind.values) {
    test('${kind.name}: created without protection, or not at all', () async {
      final empty = Directory('${root.path}/empty')..createSync();
      await atEveryChange(empty, kind, 'create', (folder) async {
        final vault = vaultOf(sodium, folder, kind);
        final isCreated = await vault.isCreated();
        if (isCreated) {
          final session = await vault.openWithoutProtection();
          final main = await session.openDatabase(VaultSession.mainDatabase);
          expect((await main.query('filled')).single['kind'], 'invented');
        } else {
          expectNoVault(folder);
        }
        await vault.release();
        return isCreated;
      }, atLeast: 10);
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('${kind.name}: erased without protection, nothing remains', () async {
      final made = await model(kind, 'make-open');
      await atEveryChange(made, kind, 'erase', (folder) async {
        final vault = vaultOf(sodium, folder, kind);
        final isCreated = await vault.isCreated();
        isCreated ? await vault.openWithoutProtection() : expectNoVault(folder);
        await vault.release();
        return !isCreated;
      }, atLeast: 5);
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  test('any order of changes, locks and ends of the process', () async {
    for (final kind in Kind.values) {
      for (var seed = 0; seed < 4; seed++) {
        final random = Random(seed);
        final done = <String>[];
        final folder = Directory('${root.path}/${kind.name}-$seed')
          ..createSync();
        var vault = vaultOf(sodium, folder, kind);
        var session = await createOpen(vault, kind);
        // The passphrase, or null without protection.
        String? passphrase;
        Future<void> openAgain() async => session = passphrase == null
            ? await vault.openWithoutProtection()
            : await vault.unlockWithPassphrase(passphrase);
        try {
          for (var i = 0; i < 14; i++) {
            final isOpen = passphrase == null;
            switch (random.nextInt(5)) {
              case 0:
                done.add('close');
                await (isOpen ? session.close() : session.lock());
                await openAgain();
              case 1 when isOpen:
                done.add('add');
                passphrase = 'invented $i';
                session = await protect(vault, kind, passphrase: passphrase);
              case 1:
                done.add('remove');
                session = await vault.removeProtection(
                  shown: kind.place,
                  passphrase: passphrase,
                );
                passphrase = null;
              case 2 when !isOpen:
                done.add('passphrase');
                await session.changePassphrase(passphrase = 'invented $i');
              case 3:
                final task = isOpen ? 'add' : 'remove';
                final at = random.nextInt(260) + 1;
                done.add('$task, ended at $at');
                await vault.release();
                final next = 'invented $i';
                await endedAt(
                  folder,
                  kind,
                  task,
                  at,
                  half: random.nextBool(),
                  passphrase: isOpen ? next : passphrase,
                );
                vault = vaultOf(sodium, folder, kind);
                expect(await vault.isCreated(), isTrue);
                passphrase = await vault.isProtected()
                    ? (isOpen ? next : passphrase)
                    : null;
                await openAgain();
              case _:
                done.add('stop');
                final stop = Future<void>.delayed(
                  Duration(milliseconds: random.nextInt(60)),
                );
                try {
                  if (isOpen) {
                    session = await protect(
                      vault,
                      kind,
                      passphrase: 'invented $i',
                      stop: stop,
                    );
                    passphrase = 'invented $i';
                  } else {
                    session = await vault.removeProtection(
                      shown: kind.place,
                      passphrase: passphrase,
                      stop: stop,
                    );
                    passphrase = null;
                  }
                } on ProtectionNotChanged catch (e) {
                  expect(e.failure, ProtectionFailure.stopped);
                  if (isOpen) {
                    session = e.session!;
                  } else {
                    expect(e.session, isNull);
                    await openAgain();
                  }
                }
            }
            expect(session.isProtected, passphrase != null);
            expect(await vault.isProtected(), passphrase != null);
            await requireWhole(session);
            expectNothingLeft(folder, kind, isProtected: passphrase != null);
          }
        } catch (error, trace) {
          fail('${kind.name}, seed $seed, after $done: $error\n$trace');
        }
        await vault.release();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('a sleep in the middle does no harm, a second start waits', () async {
    const kind = Kind.files;
    final folder = await model(kind, 'make-open');
    final process = await Process.start(
      '${build.path}/bundle/bin/protection_child',
      [folder.path, kind.name, 'add'],
    );
    process.stderr.drain<void>().ignore();
    process.stdout.drain<void>().ignore();
    while (!Directory('${folder.path}/vault.next').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    process.kill(ProcessSignal.sigstop);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final second = vaultOf(sodium, folder, kind);
    await expectLater(second.isCreated(), throwsA(isA<VaultInUse>()));
    await expectLater(
      second.openWithoutProtection(),
      throwsA(isA<VaultInUse>()),
    );
    process.kill(ProcessSignal.sigcont);
    expect(await process.exitCode, 0);
    expect(await checkAdding(folder, kind), isTrue);
  });
}

bool _never(int _) => false;

/// `keychain.partial` is an entry that a real key store would not have written,
/// and `probe` holds nothing.
void expectNoVault(Directory folder) {
  expect(
    {
      for (final entry in folder.listSync(recursive: true))
        if (entry is File) entry.uri.pathSegments.last,
    }.difference({
      'vault.lock',
      'count-from-here',
      'keychain.partial',
      'probe',
    }),
    isEmpty,
  );
}
