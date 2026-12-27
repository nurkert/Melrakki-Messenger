// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Looks at what is left if a real process ends right before, or in the middle
// of, every change that it makes to a file while protection is added or
// removed. The process waits at each change while the folder is copied: that
// copy is what an end would leave. Some ends are real, to show that they are
// the same. Then every change fails instead, and the disk is full from each
// one on.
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

  Map<String, String> watching(Directory folder) => {
    'CHANGES_UNDER': folder.path,
    Platform.isMacOS ? 'DYLD_INSERT_LIBRARIES' : 'LD_PRELOAD': killer,
  };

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
        ...watching(folder),
        'KILL_AT': '$at',
        if (half) 'KILL_HALF': '1',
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

  /// Runs [task] once in [folder] and calls [look] with a copy of it before
  /// each change, in the middle of each write, and at the end.
  Future<void> whileChanging(
    Directory folder,
    Kind kind,
    String task,
    Future<void> Function(Directory copy) look,
  ) async {
    final process = await Process.start(
      '${build.path}/bundle/bin/protection_child',
      [folder.path, kind.name, task],
      environment: {...watching(folder), 'ASK': '1'},
    );
    final errors = process.stderr.transform(utf8.decoder).join();
    var looks = 0;
    Future<void> lookNow() async {
      final now = Directory('${folder.path}-${looks++}');
      copy(folder, now);
      await look(now);
      now.deleteSync(recursive: true);
    }

    try {
      // It writes nothing more until it is answered.
      await for (final said in process.stdout.transform(ascii.decoder)) {
        expect(said, anyOf('b\n', 'm\n'));
        await lookNow();
        process.stdin.writeln();
        await process.stdin.flush();
      }
      expect(await process.exitCode, 0, reason: await errors);
      await lookNow();
    } finally {
      process.kill(ProcessSignal.sigkill);
    }
  }

  /// All files of a vault that was opened or settled, for comparing.
  String treeOf(Directory folder) {
    final files = [
      for (final entry in folder.listSync(recursive: true))
        if (entry is File &&
            !entry.path.endsWith('/vault.lock') &&
            !entry.path.endsWith('/count-from-here') &&
            !entry.path.endsWith('/keychain.partial'))
          entry,
    ]..sort((a, b) => a.path.compareTo(b.path));
    return [
      for (final file in files)
        '${file.path.substring(folder.path.length)}\n'
            '${latin1.decode(file.readAsBytesSync())}',
    ].join('\n');
  }

  /// Like [check], but opens a vault only if none with exactly the same files
  /// was opened before. [known] has what those were.
  Future<bool> checkOnce(
    Directory folder,
    Kind kind,
    Map<String, bool> known,
    Future<bool> Function(Directory folder) check,
  ) async {
    final vault = vaultOf(sodium, folder, kind);
    expect(await vault.isCreated(), isTrue);
    expect(vault.hasRemains, isFalse);
    await vault.release();
    final tree = treeOf(folder);
    return known[tree] ??= await check(folder);
  }

  Future<bool> checkAdding(Directory folder, Kind kind) =>
      check(folder, kind, passphrase: newPassphrase, recovery: newRecoveryKey);
  Future<bool> checkRemoving(Directory folder, Kind kind) async => !await check(
    folder,
    kind,
    passphrase: oldPassphrase,
    recovery: oldRecoveryKey,
  );

  final changes = [
    ('add', 'make-open', checkAdding),
    ('remove', 'make-protected', checkRemoving),
  ];

  for (final kind in Kind.values) {
    for (final (task, make, check) in changes) {
      test(
        '${kind.name}: "$task" can end before and in the middle of every change',
        () async {
          final known = <String, bool>{};
          final isNew = <bool>[];
          await whileChanging(await model(kind, make), kind, task, (
            folder,
          ) async {
            isNew.add(
              await checkOnce(
                folder,
                kind,
                known,
                (folder) => check(folder, kind),
              ),
            );
          });
          expect(isNew.length, greaterThan(60));
          // One change decides. Before it there is the old vault, after it the
          // new one.
          final turn = isNew.indexOf(true);
          expect(turn, greaterThan(50));
          expect(isNew.sublist(turn), everyElement(isTrue));
          // Both were really opened.
          expect(known.values, containsAll([true, false]));
        },
        timeout: const Timeout(Duration(minutes: 5)),
      );
    }
  }

  for (final (task, make, check) in changes) {
    test('what is left is the same if "$task" really ends', () async {
      const kind = Kind.keyStore;
      await atEveryChange(
        await model(kind, make),
        kind,
        task,
        (folder) => check(folder, kind),
        half: (at) => at % 2 == 0,
        skip: (at) => at % 4 != 0,
        atLeast: 60,
      );
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('the start after an interrupted "$task" can end as well', () async {
      const kind = Kind.keyStore;
      final known = <String, bool>{};
      Future<bool> checkIt(Directory folder) =>
          checkOnce(folder, kind, known, (folder) => check(folder, kind));
      var at = 0;
      var again = 0;
      await whileChanging(await model(kind, make), kind, task, (folder) async {
        final once = Directory('${folder.path}-once');
        copy(folder, once);
        final isNew = await checkIt(once);
        once.deleteSync(recursive: true);
        // While databases are copied the start always does the same.
        if (!isNew && at++ % 10 != 0) return;
        await whileChanging(folder, kind, 'settle', (folder) async {
          again++;
          expect(await checkIt(folder), isNew);
        });
      });
      expect(again, greaterThan(100));
    }, timeout: const Timeout(Duration(minutes: 5)));

    for (final (what, kind, how) in [
      (
        'each change can fail',
        Kind.files,
        (int at) => {'FAIL_AT': '$at', 'FAIL_WITH': '5'}, // EIO
      ),
      (
        'the disk can be full from each change on',
        Kind.keyStore,
        (int at) => {
          'FAIL_AT': '$at',
          'FAIL_WITH': '28',
          'FAIL_ON': '1',
        }, // ENOSPC
      ),
      (
        'the disk can lose each write of the copies',
        Kind.files,
        (int at) => {'LOSE_AT': '$at'},
      ),
    ]) {
      test('while "$task" runs, $what', () async {
        final whole = await model(kind, make);
        final codes = <int, int>{};
        var next = 1;
        var isOver = false;
        Future<void> work() async {
          while (!isOver) {
            final at = next++;
            final folder = Directory('${root.path}/$at');
            copy(whole, folder);
            final log = File('${folder.path}.log')..createSync();
            final result = await Process.run(
              '${build.path}/bundle/bin/protection_child',
              [folder.path, kind.name, task],
              environment: {
                ...watching(folder),
                'CHANGES_LOG': log.path,
                ...how(at),
              },
            );
            final reason = '$task, change $at: ${result.stderr}';
            expect(result.exitCode, anyOf(0, 3), reason: reason);
            codes[at] = result.exitCode;
            if (!log.readAsStringSync().contains('F\t')) isOver = true;
            final bool isNew;
            try {
              isNew = await check(folder, kind);
            } catch (error, trace) {
              fail('$reason: $error\n$trace');
            }
            // It says that it was done only if it was.
            if (result.exitCode == 0) expect(isNew, isTrue, reason: reason);
            folder.deleteSync(recursive: true);
          }
        }

        await Future.wait([for (var i = 0; i < 4; i++) work()]);
        expect(codes.values.toSet(), {0, 3});
      }, timeout: const Timeout(Duration(minutes: 10)));
    }

    test('without power nothing is missing that "$task" relies on', () async {
      const kind = Kind.files;
      final folder = await model(kind, make);
      final log = File('${root.path}/log');
      final result = await Process.run(
        '${build.path}/bundle/bin/protection_child',
        [folder.path, kind.name, task],
        environment: {...watching(folder), 'CHANGES_LOG': log.path},
      );
      expect(result.exitCode, 0, reason: '${result.stderr}');
      // Files and folders with something that may not be on the disk yet.
      final written = <String>{};
      final renamed = <String>{};
      var isDecided = false;
      var isInPlace = false;
      String part(String path) => path.replaceFirst('${folder.path}/', '');
      final deleted = <String>[];
      for (final line in log.readAsLinesSync()) {
        final [what, from, to] = line.split('\t');
        final parent = part(File(from).parent.path);
        switch (what) {
          case 'w':
            written.add(part(from));
          case 'c':
            renamed.add(parent);
          case 's' || 'S':
            written.remove(part(from));
            renamed.remove(part(from));
          case 'd':
            written.remove(part(from));
            if (part(from).startsWith(RegExp('vault.previous/|vault.keys/'))) {
              deleted.add(part(from));
              // The old vault goes only when the new one is surely there.
              expect(isInPlace, isTrue);
              expect(
                renamed.where((name) => name == folder.path),
                isEmpty,
                reason: line,
              );
            }
          case 'r':
            final name = part(to);
            if (name == 'vault.ready') {
              isDecided = true;
              // The new vault and its key, before it counts.
              bool isNew(String name) =>
                  name.startsWith('vault.next') || name.startsWith('vault.key');
              expect(written.where(isNew), isEmpty);
              expect(renamed.where(isNew), isEmpty);
            } else if (name == 'vault' && isDecided) {
              isInPlace = true;
            }
            if (written.remove(part(from))) written.add(name);
            renamed
              ..add(parent)
              ..add(part(File(to).parent.path));
        }
      }
      expect(deleted, isNotEmpty);
    });
  }

  for (final kind in Kind.values) {
    test('${kind.name}: created without protection, or not at all', () async {
      final empty = Directory('${root.path}/empty')..createSync();
      final isThere = <bool>[];
      await whileChanging(empty, kind, 'create', (folder) async {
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
        isThere.add(isCreated);
      });
      expect(isThere.length, greaterThan(20));
      expect(isThere.last, isTrue);
      expect(isThere.sublist(isThere.indexOf(true)), everyElement(isTrue));
    }, timeout: const Timeout(Duration(minutes: 5)));

    test('${kind.name}: erased without protection, nothing remains', () async {
      final made = await model(kind, 'make-open');
      final isGone = <bool>[];
      await whileChanging(made, kind, 'erase', (folder) async {
        final vault = vaultOf(sodium, folder, kind);
        final isCreated = await vault.isCreated();
        isCreated ? await vault.openWithoutProtection() : expectNoVault(folder);
        await vault.release();
        isGone.add(!isCreated);
      });
      expect(isGone.length, greaterThan(8));
      expect(isGone.last, isTrue);
      expect(isGone.sublist(isGone.indexOf(true)), everyElement(isTrue));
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
                final at = random.nextInt(90) + 1;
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
