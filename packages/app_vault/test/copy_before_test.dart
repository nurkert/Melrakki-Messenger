// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart' show NoRoomForStep, markOfCopy;
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/src/vault/copy_before.dart' show CopyBefore;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';

import 'forward_child.dart';
import 'vault_child.dart'
    show confirmed, newRecoveryKey, oldPassphrase, oldRecoveryKey;

final _names = families.expand((names) => names).toList();

Matcher _throws(NotForward reason) =>
    throwsA(isA<VaultNotForward>().having((e) => e.reason, 'reason', reason));

void main() {
  late final SodiumSumo sodium;
  late Directory root;
  late Directory vaultFolder;
  late Directory before;
  late File tries;
  Vault? open;

  setUpAll(() async => sodium = await SodiumSumoInit.init());
  setUp(() async {
    root = Directory.systemTemp.createTempSync('copy-before-');
    vaultFolder = Directory('${root.path}/vault');
    before = Directory('${root.path}/vault.before');
    tries = File('${root.path}/vault.tries');
    await makeFormer(sodium, root);
  });
  tearDown(() async {
    await open?.release();
    open = null;
    root.deleteSync(recursive: true);
  });

  Future<VaultSession> unlock({int version = 2}) async {
    await open?.release();
    open = appOf(sodium, root, version: version);
    return open!.unlockWithPassphrase(oldPassphrase);
  }

  Future<Map<String, Object?>> words(VaultSession session) async => {
    for (final name in _names)
      name: (await (await session.openDatabase(name)).query('said'))
          .single['word'],
  };
  Map<String, String> all(String word) => {for (final n in _names) n: word};

  List<String> beside() =>
      [for (final entry in root.listSync()) p.basename(entry.path)]..sort();
  const nothingBeside = ['vault', 'vault.lock'];

  /// The former version opens it, and every file is as it was.
  Future<void> expectFormer() async {
    final session = await unlock(version: 1);
    expect(session.needsForward, isFalse);
    expect(await words(session), all('before'));
  }

  test('a vault of this version has nothing to do', () async {
    final session = await unlock(version: 1);
    expect(session.needsForward, isFalse);
    await session.bringForward((_, _) async => fail('nothing is behind'));
    expect(beside(), nothingBeside);
  });

  test('a file without a table is only about to be made', () async {
    await File('${vaultFolder.path}/mail_1').writeAsBytes([]);
    final session = await unlock();
    await session.bringForward((behind, open) async {
      expect(behind, {'trust', 'work', 'mail'});
      for (final name in behind) {
        await setNumber(await open(name), 2);
      }
    });
  });

  test('nothing but the main database opens while there is a copy', () async {
    final session = await unlock();
    expect(session.needsForward, isTrue);
    Future<void> expectClosed() async {
      for (final name in [..._names, 'another']) {
        await expectLater(session.openDatabase(name), throwsStateError);
      }
      await expectLater(
        session.openSearchIndex('search'),
        throwsA(isA<SearchIndexException>()),
      );
      expect(() => session.replaceDatabase('chats'), throwsStateError);
      expect(() => session.deleteDatabase('chats'), throwsStateError);
      await session.openDatabase(VaultSession.mainDatabase);
    }

    await expectClosed();
    await session.bringForward((behind, open) async {
      expect(before.existsSync(), isTrue);
      await expectClosed();
      await expectLater(open('another'), throwsArgumentError);
      await takeSteps(behind, open);
      await expectClosed();
    });
    expect(beside(), nothingBeside);
    expect(session.needsForward, isFalse);
    expect(await words(session), all('after'));
  });

  test('the copy is whole, with the same key, and not readable', () async {
    final session = await unlock();
    final seen = Directory('${root.path}/seen');
    await session.bringForward((behind, open) async {
      expect([
        for (final f in before.listSync()) p.basename(f.path),
      ], unorderedEquals(_names));
      seen.createSync();
      for (final file in before.listSync().whereType<File>()) {
        final bytes = file.readAsBytesSync();
        expect(String.fromCharCodes(bytes), isNot(contains('SQLite format')));
        expect(String.fromCharCodes(bytes), isNot(contains('before')));
        file.copySync('${seen.path}/${p.basename(file.path)}');
      }
      await takeSteps(behind, open);
    });
    await session.close();
    for (final file in seen.listSync().whereType<File>()) {
      final path = '${vaultFolder.path}/${p.basename(file.path)}';
      for (final end in ['-wal', '-shm']) {
        if (File('$path$end').existsSync()) File('$path$end').deleteSync();
      }
      file.renameSync(path);
    }
    await expectFormer();
  });

  group('a step that fails', () {
    for (final name in _names) {
      for (final isDone in [false, true]) {
        test(
          '${isDone ? 'after' : 'in'} $name puts both families back',
          () async {
            final session = await unlock();
            var calls = 0;
            await expectLater(
              session.bringForward(
                (behind, open) => takeSteps(
                  behind,
                  open,
                  before: (now) {
                    if (now == name && ++calls == (isDone ? 3 : 2)) {
                      throw const FormatException('invented');
                    }
                  },
                ),
              ),
              _throws(NotForward.putBack),
            );
            expect(before.existsSync(), isFalse);
            expect(session.needsForward, isTrue);
            await expectLater(session.openDatabase(name), throwsStateError);
            // Once more in the same session.
            await session.bringForward(takeSteps, isAsked: true);
            expect(await words(session), all('after'));
            expect(beside(), nothingBeside);
          },
        );
      }
    }

    test('leaves the vault to the former version', () async {
      final session = await unlock();
      await expectLater(
        session.bringForward((behind, open) async {
          await takeSteps(behind, open);
          throw const FormatException('invented');
        }),
        _throws(NotForward.putBack),
      );
      await session.close();
      await expectFormer();
    });

    test('so is one that forgets a file', () async {
      final session = await unlock();
      await expectLater(
        session.bringForward(
          (behind, open) => takeSteps(behind.difference({'mail_1'}), open),
        ),
        _throws(NotForward.putBack),
      );
      await session.close();
      await expectFormer();
    });
  });

  /// As if the program ended in the middle of the steps, or after those of the
  /// databases of [done].
  Future<void> endInTheMiddle({Set<String>? done}) async {
    final there = Directory('${root.path}.ended');
    final session = await unlock();
    try {
      await session.bringForward((behind, open) async {
        await takeSteps(done ?? behind, open);
        // The databases are not closed, and what they say is in the journals.
        await Process.run('cp', ['-R', root.path, there.path]);
        throw const FormatException('invented');
      });
    } finally {
      await session.close();
      await open!.release();
      open = null;
      if (there.existsSync()) {
        root.deleteSync(recursive: true);
        there.renameSync(root.path);
      }
    }
  }

  test('after an end in the middle it is put back and tried once more, and '
      'then only if somebody asks', () async {
    for (var i = 0; i < 2; i++) {
      await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
      expect(before.existsSync(), isTrue);
    }
    for (var i = 0; i < 2; i++) {
      final session = await unlock();
      expect(before.existsSync(), isFalse, reason: 'put back');
      await expectLater(
        session.bringForward((_, _) async => fail('not asked for')),
        _throws(NotForward.givenUp),
      );
      await session.close();
    }
    final session = await unlock();
    await session.bringForward(takeSteps, isAsked: true);
    expect(await words(session), all('after'));
    expect(beside(), nothingBeside);
  });

  test('the former version puts it back as well', () async {
    await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
    expect(before.existsSync(), isTrue);
    await expectFormer();
    expect(before.existsSync(), isFalse);
  });

  group('a copy that cannot be read', () {
    /// Where a [part] of the file is, other bytes are afterwards.
    void damage(String path, {double part = 0.9}) {
      final file = File(path);
      final bytes = file.readAsBytesSync();
      for (var i = 0; i < 40; i++) {
        bytes[(bytes.length * part).floor() - i] ^= 0x5a;
      }
      file.writeAsBytesSync(bytes);
    }

    /// Everything but what SQLite makes anew for whoever reads, and what an
    /// unlocking counts.
    Map<String, List<int>> contents() => {
      for (final file in root.listSync(recursive: true).whereType<File>())
        if (!file.path.endsWith('-shm') && !file.path.contains('attempts'))
          p.relative(file.path, from: root.path): file.readAsBytesSync(),
    };

    Future<void> end({Set<String>? done}) async {
      await expectLater(
        endInTheMiddle(done: done),
        _throws(NotForward.putBack),
      );
      expect(before.existsSync(), isTrue);
    }

    Future<void> expectStaysClosed() async {
      final was = contents();
      for (var i = 0; i < 2; i++) {
        await expectLater(
          unlock(),
          throwsA(
            isA<CopyNotPutBack>().having((e) => e.isDamaged, 'isDamaged', true),
          ),
        );
        expect(contents(), was);
      }
      await open!.erase();
      expect(beside(), ['vault.lock']);
    }

    test('is not needed where all steps are done', () async {
      await end();
      for (final name in _names) {
        damage('${before.path}/$name', part: 0.1);
      }
      final session = await unlock();
      expect(before.existsSync(), isFalse);
      await session.bringForward((_, _) async => fail('they are done'));
      expect(await words(session), all('after'));
      expect(beside(), nothingBeside);
    });

    test('nor where only some are', () async {
      await end(done: {'trust', 'work'});
      damage('${before.path}/mail', part: 0.1);
      final session = await unlock();
      expect(before.existsSync(), isFalse);
      expect(session.needsForward, isTrue);
      await session.bringForward((behind, open) {
        expect(behind, {'mail', 'mail_1'});
        expect(before.existsSync(), isTrue);
        return takeSteps(behind, open);
      });
      expect(await words(session), all('after'));
      expect(beside(), nothingBeside);
    });

    test('is noticed wherever the damage is', () async {
      var session = await unlock(version: 1);
      await (await session.openDatabase('mail_1'))
          .execute('CREATE TABLE more AS SELECT hex(randomblob(40000)) AS b');
      await session.close();
      await end();
      damage('${before.path}/mail_1');
      session = await unlock();
      await session.bringForward((_, _) async => fail('they are done'));
      expect(await words(session), all('after'));
    });

    test('and one in which a file is missing gives back the others', () async {
      await end();
      File('${before.path}/work').deleteSync();
      final session = await unlock();
      await session.bringForward((behind, open) {
        expect(behind, {'trust', 'mail', 'mail_1'});
        return takeSteps(behind, open);
      });
      expect(await words(session), all('after'));
      expect(beside(), nothingBeside);
    });

    test('is not needed either if putting it back was cut off after a journal '
        'had gone', () async {
      await end();
      // What the vault says is only in its journals.
      expect(File('${vaultFolder.path}/work-wal').lengthSync(), isPositive);
      File('${vaultFolder.path}/work-wal')
          .renameSync('${before.path}/work-kept');
      damage('${before.path}/mail', part: 0.1);
      final session = await unlock();
      await session.bringForward((_, _) async => fail('they are done'));
      expect(await words(session), all('after'));
      expect(beside(), nothingBeside);
    });

    test('keeps it closed if a database is damaged as well', () async {
      await end();
      damage('${before.path}/mail', part: 0.1);
      damage('${vaultFolder.path}/work', part: 0.5);
      await expectStaysClosed();
    });

    test('and if only a journal of the vault is', () async {
      await end();
      damage('${before.path}/mail', part: 0.1);
      final journal = '${vaultFolder.path}/work-wal';
      expect(File(journal).lengthSync(), isPositive);
      final bytes = File(journal).readAsBytesSync();
      // The number that every part of it has to repeat.
      for (var i = 16; i < 24; i++) {
        bytes[i] ^= 0x5a;
      }
      File(journal).writeAsBytesSync(bytes);
      await expectStaysClosed();
    });

    test('is left to the version that has made it', () async {
      await end();
      damage('${before.path}/mail', part: 0.1);
      final was = contents();
      await expectLater(unlock(version: 1), throwsA(isA<VaultIsNewer>()));
      expect(contents(), was);
      final session = await unlock();
      await session.bringForward((_, _) async => fail('they are done'));
      expect(await words(session), all('after'));
    });

    test('is no try more', () async {
      for (var i = 0; i < 2; i++) {
        await end(done: {'trust', 'work'});
      }
      damage('${before.path}/mail', part: 0.1);
      final session = await unlock();
      await expectLater(
        session.bringForward((_, _) async => fail('not asked for')),
        _throws(NotForward.givenUp),
      );
      await session.bringForward(takeSteps, isAsked: true);
      expect(await words(session), all('after'));
    });
  });

  group('a former version that knows of no copies', () {
    /// What such a version reads before it uses anything.
    Future<Map<String, int>> numbers() async {
      final key = await KeySlots(
        sodium,
        FileSlotStore(vaultFolder),
      ).openPassphraseSlot(oldPassphrase);
      final found = <String, int>{};
      for (final name in _names) {
        final db = await EncryptedDatabase.open(
          '${vaultFolder.path}/$name',
          key,
        );
        found[name] =
            (await db.rawQuery('PRAGMA user_version')).single.values.single!
                as int;
        await EncryptedDatabase.close(db);
      }
      key.dispose();
      return found;
    }

    test('takes the vault for a newer one while there is a copy, and only '
        'then', () async {
      final usual = {for (final name in _names) name: 1};
      expect(await numbers(), usual);
      final session = await unlock();
      await session.bringForward((behind, open) async {
        for (final name in ['trust', 'mail']) {
          final [row] = await (await open(name))
              .rawQuery('PRAGMA user_version');
          expect(row.values.single, 1 + markOfCopy, reason: name);
          // In the file itself: its journal goes first when it is put back.
          final alone = Directory('${root.path}/alone')..createSync();
          File('${vaultFolder.path}/$name').copySync('${alone.path}/$name');
          final key = session.copyKey();
          final db = await EncryptedDatabase.open('${alone.path}/$name', key);
          final [number] = await db.rawQuery('PRAGMA user_version');
          expect(number.values.single, 1 + markOfCopy, reason: '$name alone');
          await EncryptedDatabase.close(db);
          key.dispose();
        }
        await takeSteps(behind, open);
      });
      await session.close();
      await open!.release();
      open = null;
      expect(await numbers(), {
        for (final name in _names) name: name == 'chats' ? 1 : 2,
      });
    });

    test('finds its numbers again after a step that fails', () async {
      final session = await unlock();
      await expectLater(
        session.bringForward((_, _) async => throw const FormatException()),
        _throws(NotForward.putBack),
      );
      await session.close();
      expect(await numbers(), {for (final name in _names) name: 1});
    });

    test('finds them also if a mark was left from an earlier end', () async {
      await expectLater(endInTheMiddle(done: {}), _throws(NotForward.putBack));
      before.renameSync('${before.path}.part');
      final session = await unlock();
      await expectLater(
        session.bringForward((_, _) async => throw const FormatException()),
        _throws(NotForward.putBack),
      );
      await session.close();
      expect(await numbers(), {for (final name in _names) name: 1});
    });

    test('has used one family: only the other one is put back', () async {
      await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
      // Without its mark somebody could have used the chats.
      final key = await KeySlots(
        sodium,
        FileSlotStore(vaultFolder),
      ).openPassphraseSlot(oldPassphrase);
      for (final name in families.first) {
        final db = await EncryptedDatabase.open(
          '${vaultFolder.path}/$name',
          key,
        );
        await db.update('said', {'word': 'later'});
        if (name == 'trust') await db.execute('PRAGMA user_version = 2');
        await EncryptedDatabase.close(db);
      }
      key.dispose();

      final session = await unlock();
      expect(before.existsSync(), isFalse);
      await session.bringForward((behind, open) async {
        expect(behind, {'mail', 'mail_1'});
        for (final name in behind) {
          await setNumber(await open(name), 2);
        }
      });
      expect(await words(session), {
        for (final name in _names)
          name: families.first.contains(name) ? 'later' : 'before',
      });
      expect(beside(), nothingBeside);
    });

    test('may use the vault if the copy could not be made', () async {
      // In the way of the last renaming.
      File(before.path).createSync();
      final session = await unlock();
      await expectLater(
        session.bringForward((_, _) async => fail('there is no copy')),
        _throws(NotForward.notCopied),
      );
      expect(await numbers(), {for (final name in _names) name: 1});
      await session.close();
      expect(await numbers(), {for (final name in _names) name: 1});
    });

    test('may use it after a lock at any point before that', () async {
      addTearDown(() => CopyBefore.onChange = null);
      var isDone = false;
      for (var last = 1; !isDone; last++) {
        final session = await unlock();
        var calls = 0;
        CopyBefore.onChange = () {
          if (++calls == last) unawaited(session.lock());
        };
        try {
          await session.bringForward((_, _) async {
            // From here on the copy counts.
            isDone = true;
            throw const FormatException('invented');
          });
        } on Object {
          // Locked, or put back.
        }
        CopyBefore.onChange = null;
        await session.close();
        await session.released;
        if (isDone) {
          // The two marks, each with its way into the file, were on the way.
          expect(last, greaterThan(5));
          return;
        }
        if (before.existsSync()) {
          // The lock came after the renaming had begun.
          await (await unlock()).close();
        }
        expect(await numbers(), {
          for (final name in _names) name: 1,
        }, reason: 'locked at $last');
      }
    });

    test('a step that loses the mark does not count', () async {
      final session = await unlock();
      await expectLater(
        session.bringForward((behind, open) async {
          await takeSteps(behind, open);
          await (await open('trust')).execute('PRAGMA user_version = 2');
        }),
        _throws(NotForward.putBack),
      );
    });

    test(
      'has erased everything: the vault that was begun anew opens',
      () async {
        await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
        // It knows neither the copy nor the count.
        vaultFolder.deleteSync(recursive: true);
        final anew = Directory.systemTemp.createTempSync('anew-');
        addTearDown(() => anew.deleteSync(recursive: true));
        await makeFormer(sodium, anew, word: 'anew');
        Process.runSync('cp', ['-R', '${anew.path}/vault', root.path]);
        expect(before.existsSync(), isTrue);

        final session = await unlock();
        expect(before.existsSync(), isFalse);
        await session.bringForward((behind, open) async {
          for (final name in behind) {
            await setNumber(await open(name), 2);
          }
        }, isAsked: true);
        expect(await words(session), all('anew'));
        expect(beside(), nothingBeside);
      },
    );
  });

  test('a mark without a copy goes', () async {
    // The end came right after it, before the copy counted.
    await expectLater(endInTheMiddle(done: {}), _throws(NotForward.putBack));
    before.renameSync('${before.path}.part');
    final session = await unlock();
    expect(beside(), ['vault', 'vault.lock', 'vault.tries']);
    await session.bringForward(takeSteps);
    expect(await words(session), all('after'));
    expect(beside(), nothingBeside);
    await session.close();
    final again = await unlock();
    expect(again.needsForward, isFalse);
  });

  test('what counts no more and cannot be deleted closes nothing', () async {
    final part = Directory('${before.path}.part/inside')
      ..createSync(recursive: true);
    File('${part.path}/file').createSync();
    Future<void> rights(String mode) async =>
        expect((await Process.run('chmod', [mode, part.path])).exitCode, 0);
    await rights('500');
    addTearDown(() => part.existsSync() ? rights('700') : null);
    // In the way of a new copy, but not of an open vault.
    var session = await unlock(version: 1);
    expect(session.needsForward, isFalse);
    expect(await words(session), all('before'));
    await session.close();

    session = await unlock();
    await expectLater(
      session.bringForward((_, _) async => fail('there is no copy')),
      _throws(NotForward.notCopied),
    );
    await rights('700');
    await session.bringForward((behind, open) async {
      await takeSteps(behind, open);
      // And now it is the copy itself, as soon as it counts no more.
      final inside = Directory('${before.path}/inside')..createSync();
      File('${inside.path}/file').createSync();
      await Process.run('chmod', ['500', inside.path]);
    });
    expect(before.existsSync(), isFalse);
    expect(part.existsSync(), isTrue);
    expect(await words(session), all('after'));
    await session.close();
    session = await unlock();
    expect(session.needsForward, isFalse);
    expect(await words(session), all('after'));
    await rights('700');
    await session.close();
    await unlock();
    expect(beside(), nothingBeside);
  }, skip: Platform.isWindows);

  test('a disk that is full in a step says so, and is no try', () async {
    final session = await unlock();
    for (final error in <Exception>[
      const NoRoomForStep(),
      const FileSystemException('invented', '', OSError('full', 28)),
    ]) {
      for (var i = 0; i < 3; i++) {
        await expectLater(
          session.bringForward((behind, open) async {
            await takeSteps({'trust'}, open);
            throw error;
          }),
          _throws(NotForward.noRoom),
        );
        expect(tries.existsSync(), isFalse);
      }
    }
    // Without a copy there is more room.
    await session.bringForward((_, _) async => fail(''), withoutCopy: true);
    expect(await words(session), all('before'));
  }, skip: Platform.isWindows);

  group('what somebody else has put there', () {
    for (final (what, bytes) in [
      ('no number', 'invented'.codeUnits),
      ('nothing', <int>[]),
      ('no text', [0xff, 0xfe, 0]),
      ('too high a number', '99'.codeUnits),
      ('one below zero', '-7'.codeUnits),
    ]) {
      test('in place of the count, $what, stops nothing', () async {
        tries.writeAsBytesSync(bytes);
        final session = await unlock();
        await session.bringForward(takeSteps);
        expect(await words(session), all('after'));
        expect(tries.existsSync(), isFalse);
      });
    }

    test('a folder in place of the count stops nothing and goes with '
        'erasing', () async {
      Directory('${tries.path}/invented').createSync(recursive: true);
      final session = await unlock();
      await session.bringForward(takeSteps);
      expect(await words(session), all('after'));
      await open!.erase();
      expect(beside(), ['vault.lock']);
    });

    test('as a copy, that the vault knows nothing of, goes and changes '
        'nothing', () async {
      before.createSync();
      File('${before.path}/work').writeAsBytesSync(List.filled(8192, 7));
      // Not even if it opens: it may be from before the vault was used.
      File('${vaultFolder.path}/mail').copySync('${before.path}/mail');
      final session = await unlock(version: 1);
      expect(before.existsSync(), isFalse);
      expect(session.needsForward, isFalse);
      expect(await words(session), all('before'));
      expect(beside(), nothingBeside);
    });

    test(
      'nor does one come back that is from before the vault was used',
      () async {
        final old = File('${vaultFolder.path}/mail').readAsBytesSync();
        var session = await unlock(version: 1);
        await (await session.openDatabase('mail'))
            .update('said', {'word': 'later'});
        await session.close();
        // It opens with the key, and every page is right.
        before.createSync();
        File('${before.path}/mail').writeAsBytesSync(old);
        session = await unlock(version: 1);
        expect(before.existsSync(), isFalse);
        expect((await words(session))['mail'], 'later');
      },
    );

    test('files of the system in the copy do no harm', () async {
      await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
      File('${before.path}/.DS_Store').writeAsStringSync('invented');
      await expectFormer();
      expect(File('${vaultFolder.path}/.DS_Store').existsSync(), isFalse);
    });
  });

  group('a small disk', skip: Platform.isMacOS ? false : 'needs hdiutil', () {
    late Directory place;

    setUp(() async {
      place = Directory('${root.path}/small')..createSync();
      final image = '${root.path}/small.dmg';
      void run(List<String> arguments) {
        final result = Process.runSync('hdiutil', arguments);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      run(['create', '-size', '6m', '-fs', 'HFS+', '-volname', 'small', image]);
      run(['attach', image, '-mountpoint', place.path, '-nobrowse']);
      addTearDown(() => run(['detach', place.path, '-force']));
      await makeFormer(sodium, place);
    });

    Future<VaultSession> unlockThere({int version = 2}) async {
      await open?.release();
      open = appOf(sodium, place, version: version);
      return open!.unlockWithPassphrase(oldPassphrase);
    }

    test('without room says how much is missing and changes nothing', () async {
      var session = await unlockThere();
      final filling = File('${place.path}/filling');
      filling.writeAsBytesSync(
        List.filled(session.freeSpace()! - 20000, 0),
        flush: true,
      );
      await expectLater(
        session.bringForward((_, _) async => fail('there is no copy')),
        throwsA(
          isA<VaultNotForward>()
              .having((e) => e.reason, 'reason', NotForward.noRoom)
              .having((e) => e.missing, 'missing', inInclusiveRange(1, 300000)),
        ),
      );
      expect(Directory('${place.path}/vault.before').existsSync(), isFalse);
      await session.close();
      // There is room again. Without any not even SQLite opens a file.
      filling.deleteSync();
      session = await unlockThere(version: 1);
      expect(await words(session), all('before'));
      await session.close();
      session = await unlockThere();
      await session.bringForward(takeSteps);
      expect(await words(session), all('after'));
    });

    test('a step that fills it is put back', () async {
      var session = await unlockThere();
      await expectLater(
        session.bringForward((behind, open) async {
          await takeSteps(behind, open);
          final db = await open('work');
          await db.execute('CREATE TABLE large (part BLOB)');
          while (true) {
            await db.execute('INSERT INTO large VALUES (randomblob(200000))');
          }
        }),
        _throws(NotForward.noRoom),
      );
      await session.close();
      session = await unlockThere(version: 1);
      expect(await words(session), all('before'));
    });
  });

  test(
    'a damaged page is not copied, and goes on only without a copy',
    () async {
      var session = await unlock(version: 1);
      await (await session.openDatabase('mail_1'))
          .execute('CREATE TABLE more AS SELECT hex(zeroblob(40000)) AS bytes');
      await session.close();
      final file = File('${vaultFolder.path}/mail_1');
      final bytes = file.readAsBytesSync();
      bytes[bytes.length - 2000] ^= 0xff;
      file.writeAsBytesSync(bytes);

      session = await unlock();
      await expectLater(
        session.bringForward((_, _) async => fail('there is no copy')),
        _throws(NotForward.notCopied),
      );
      expect(beside(), nothingBeside);
      await expectLater(session.openDatabase('work'), throwsStateError);

      await session.bringForward(
        (_, _) async => fail('whoever opens them has them take the steps'),
        withoutCopy: true,
      );
      expect(beside(), nothingBeside);
      expect(await words(session), all('before'));
    },
  );

  test(
    'a lock in the middle is no try, and the next opening begins anew',
    () async {
      for (var i = 0; i < 4; i++) {
        final session = await unlock();
        final begun = Completer<void>();
        final done = session.bringForward((behind, open) async {
          await takeSteps({'trust'}, open);
          begun.complete();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await takeSteps(behind, open);
        });
        final ends = expectLater(done, throwsStateError);
        await begun.future;
        await session.lock();
        await ends;
        expect(before.existsSync(), isTrue);
      }
      final session = await unlock();
      await session.bringForward(takeSteps);
      expect(await words(session), all('after'));
      expect(beside(), nothingBeside);
    },
  );

  test('a lock while it is copied leaves nothing', () async {
    final session = await unlock();
    final ends = expectLater(
      session.bringForward((_, _) async => fail('locked')),
      throwsStateError,
    );
    await session.lock();
    await ends;
    expect(beside(), nothingBeside);
    await expectFormer();
  });

  test('a lock does not wait for the rest of the copy', () async {
    var session = await unlock(version: 1);
    await (await session.openDatabase('chats'))
        .execute('CREATE TABLE more AS SELECT randomblob(40000000) AS bytes');
    await session.close();
    final part = '${root.path}/vault.before.part';
    session = await unlock();
    var isOver = false;
    final ends = expectLater(
      session.bringForward((_, _) async => fail('locked')),
      throwsStateError,
    ).whenComplete(() => isOver = true);
    // The first of them, and the only large one.
    while (!File('$part/chats').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    unawaited(session.lock());
    while (!isOver) {
      expect(File('$part/mail').existsSync(), isFalse, reason: 'it went on');
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    await ends;
    await session.released;
    expect(beside(), nothingBeside);
  });

  test('a phone that puts the app to sleep goes on when it wakes', () async {
    final session = await unlock();
    final begun = Completer<void>();
    final ends = expectLater(
      session.bringForward((behind, open) async {
        await takeSteps(behind, open);
        begun.complete();
        await open('work').then((db) => db.query('said'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await (await open('work')).query('said');
      }),
      throwsStateError,
    );
    await begun.future;
    await session.suspend();
    await ends;
    expect(before.existsSync(), isTrue);
    await session.resume();
    await expectLater(session.openDatabase('work'), throwsStateError);
    await session.bringForward(takeSteps);
    expect(await words(session), all('after'));
    expect(beside(), nothingBeside);
  });

  test('erasing takes the copy and the count with it', () async {
    await expectLater(endInTheMiddle(), _throws(NotForward.putBack));
    expect(beside(), containsAll(['vault.before', 'vault.tries']));
    await appOf(sodium, root).erase();
    expect(beside(), ['vault.lock']);
  });

  test('erasing while it is copied leaves nothing', () async {
    final session = await unlock();
    final ends = expectLater(
      session.bringForward((_, _) async => fail('erased')),
      throwsStateError,
    );
    await open!.erase();
    await ends;
    expect(beside(), ['vault.lock']);
  });

  test('nothing opens if the copy cannot be deleted', () async {
    final session = await unlock();
    Future<void> rights(String mode) async =>
        expect((await Process.run('chmod', [mode, root.path])).exitCode, 0);
    addTearDown(() => rights('700'));
    await expectLater(
      session.bringForward((behind, open) async {
        await takeSteps(behind, open);
        await rights('500');
      }),
      _throws(NotForward.copyStays),
    );
    expect(before.existsSync(), isTrue);
    await expectLater(session.openDatabase('work'), throwsStateError);
    await expectLater(
      session.bringForward((_, _) async => fail('they are done')),
      _throws(NotForward.copyStays),
    );
    await rights('700');
    await session.bringForward((_, _) async => fail('they are done'));
    expect(await words(session), all('after'));
    expect(beside(), nothingBeside);
  }, skip: Platform.isWindows);

  test(
    'if it cannot be put back, the next opening goes on with that',
    () async {
      final session = await unlock();
      Future<void> rights(String mode) async => expect(
        (await Process.run('chmod', [mode, vaultFolder.path])).exitCode,
        0,
      );
      addTearDown(() => rights('700'));
      await expectLater(
        session.bringForward((behind, open) async {
          await takeSteps(behind, open);
          await rights('500');
          throw const FormatException('invented');
        }),
        _throws(NotForward.unfinished),
      );
      await session.close();
      await open!.release();
      open = appOf(sodium, root);
      await expectLater(
        open!.unlockWithRecoveryKey(oldRecoveryKey),
        throwsA(isA<CopyNotPutBack>()),
      );
      await rights('700');
      await expectFormer();
    },
    skip: Platform.isWindows,
  );

  test('the protection does not change before the steps are done', () async {
    final folder = Directory('${root.path}/other')..createSync();
    final keys = Directory('${folder.path}/keys');
    Vault app(int version) => Vault(
      sodium: sodium,
      directory: Directory('${folder.path}/vault'),
      slots: FileSlotStore(Directory('${folder.path}/vault')),
      openKeys: OpenKeys(file: FileOpenKeys(sodium, keys)),
      cost: PassphraseCost.minimum,
      known: (name) => name == 'work' ? {schemaVersion: version} : null,
    );
    final former = app(1);
    var session = await former.createWithoutProtection(
      shown: KeyPlace.file,
      fill: (main) => ProfileStore.write(main, const PersonalProfile()),
    );
    final db = await session.openDatabase('work');
    await db.execute('CREATE TABLE said (word TEXT)');
    await db.execute('PRAGMA user_version = 1');
    await session.close();
    await former.release();

    final vault = app(2);
    session = await vault.openWithoutProtection();
    Future<VaultSession> protect() => vault.addProtection(
      recoveryKey: confirmed(newRecoveryKey),
      passphrase: oldPassphrase,
    );
    await expectLater(protect(), throwsStateError);
    expect(session.isOpen, isTrue);
    await session.bringForward(
      (_, open) async => setNumber(await open('work'), 2),
    );
    // One with the old key would open what is protected from now on.
    Directory('${folder.path}/vault.before').createSync();
    await expectLater(protect(), throwsStateError);
    Directory('${folder.path}/vault.before').deleteSync();
    session = await protect();
    expect(session.isProtected, isTrue);
    await session.close();
    await vault.release();
  });
}
