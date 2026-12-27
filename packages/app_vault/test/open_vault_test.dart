// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A vault without protection, and the way there and back.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;

import 'file_key_store.dart';
import 'protection_support.dart';
import 'vault_child.dart';

/// Asks for biometrics until the test answers.
class AskingKeyStore extends FileKeyStore {
  AskingKeyStore(super.directory);

  Completer<void>? asks;
  final isAsked = Completer<void>();

  @override
  Future<String?> readGuarded(String name) async {
    if (asks case final asks?) {
      if (!isAsked.isCompleted) isAsked.complete();
      await asks.future;
    }
    return super.readGuarded(name);
  }
}

/// Answers nothing, as while the device is locked.
class LockedKeyStore extends FileKeyStore {
  LockedKeyStore(super.directory);

  bool isLocked = false;

  /// As on Android, if one of the entries cannot be read any more.
  bool cannotList = false;

  void _ask() => isLocked ? throw const FormatException('invented') : null;

  @override
  Future<Set<String>> names() async {
    if (cannotList) throw const FormatException('invented');
    _ask();
    return super.names();
  }

  @override
  Future<void> deleteAll() async {
    cannotList = false;
    await super.deleteAll();
  }

  @override
  Future<String?> read(String name) async {
    _ask();
    return super.read(name);
  }

  @override
  Future<void> delete(String name) async {
    _ask();
    return super.delete(name);
  }
}

void main() {
  late final SodiumSumo sodium;
  late Directory root;

  setUpAll(() async => sodium = await SodiumSumoInit.init());
  setUp(() => root = Directory.systemTemp.createTempSync('open-vault-'));
  tearDown(() => root.deleteSync(recursive: true));

  Vault open(Kind kind, {FileKeyStore? keyStore}) =>
      vaultOf(sodium, root, kind, keyStore: keyStore);
  Directory folder([String part = '']) => Directory('${root.path}/vault$part');
  Set<String> names() => {
    for (final entry in root.listSync(recursive: true))
      entry.path.substring(root.path.length + 1),
  };
  Matcher notOpened(Slot slot, SlotFailure failure) => throwsA(
    isA<SlotNotOpened>()
        .having((e) => e.slot, 'slot', slot)
        .having((e) => e.failure, 'failure', failure),
  );
  Matcher notChanged(ProtectionFailure failure) => throwsA(
    isA<ProtectionNotChanged>().having((e) => e.failure, 'failure', failure),
  );

  void copy(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final entry in from.listSync()) {
      final name = entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      entry is Directory
          ? copy(entry, Directory('${to.path}/$name'))
          : (entry as File).copySync('${to.path}/$name');
    }
  }

  for (final kind in Kind.values) {
    group('${kind.name}:', () {
      test('a vault without protection opens by itself', () async {
        final vault = open(kind);
        expect(await vault.newKeyPlace(), kind.place);
        final session = await createOpen(vault, kind);
        expect(session.isProtected, isFalse);
        await session.close();
        await vault.release();

        final again = open(kind);
        expect(await again.isCreated(), isTrue);
        expect(await again.isProtected(), isFalse);
        expect(await again.keyPlace(), kind.place);
        expect(await again.waysIn(), {Slot.open});
        await requireWhole(await again.openWithoutProtection());
        await again.release();
        // Encrypted all the same.
        for (final file in folder().listSync().whereType<File>()) {
          final content = latin1.decode(file.readAsBytesSync());
          expect(content, isNot(contains(marker)));
          expect(content, isNot(contains('SQLite format 3')));
        }
      });

      test('protection is added and removed, each time a new key', () async {
        final vault = open(kind);
        final keys = <SecureKey>[];
        final first = await createOpen(vault, kind);
        keys.add(first.copyKey());
        final progress = <ProtectionProgress>[];
        final size = await vault.sizeToCopy();
        final protected = await vault.addProtection(
          recoveryKey: confirmed(newRecoveryKey),
          passphrase: newPassphrase,
          deviceSlot: kind == Kind.keyStore,
          onProgress: progress.add,
        );
        expect(first.isClosed, isTrue);
        expect(first.isLocked, isFalse);
        expect(() => first.openDatabase('matrix'), throwsStateError);
        expect(protected.isProtected, isTrue);
        await requireWhole(protected);
        keys.add(protected.copyKey());
        // Numbers for a bar: from nothing to all, never back.
        expect(progress.first.done, 0);
        expect(progress.last.done, progress.last.total);
        expect(progress.last.total, greaterThanOrEqualTo(size));
        for (var i = 1; i < progress.length; i++) {
          expect(progress[i].done, greaterThanOrEqualTo(progress[i - 1].done));
          expect(progress[i].total, progress.first.total);
        }
        expect(await vault.keyPlace(), isNull);
        expect(names().where((n) => n.contains('/open.')), isEmpty);

        await expectLater(
          vault.addProtection(
            recoveryKey: confirmed(newRecoveryKey),
            passphrase: 'another',
          ),
          throwsStateError,
        );

        final openAgain = await vault.removeProtection(
          shown: kind.place,
          recoveryKey: newRecoveryKey,
        );
        expect(protected.isLocked, isTrue);
        await requireWhole(openAgain);
        keys.add(openAgain.copyKey());
        for (var i = 0; i < 3; i++) {
          expect(keys[i] == keys[(i + 1) % 3], isFalse);
        }
        // What only a protected vault has is gone.
        expect(
          names().where(
            (n) => n.contains(
              RegExp('/(passphrase|recovery|device|protected|marked)'),
            ),
          ),
          isEmpty,
        );
        expect(names().where((n) => n.startsWith('vault.')), {
          'vault.lock',
          if (names().contains('vault.keys')) 'vault.keys',
          if (kind == Kind.files)
            ...names().where((n) => n.startsWith('vault.keys/open.')),
        });
        await vault.release();
      });

      test('settings of the databases outlast the change', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        final session = await protect(vault, kind);
        final db = await session.openDatabase('matrix');
        Future<Object?> setting(String name) async =>
            (await db.rawQuery('PRAGMA $name')).single.values.single;
        expect(await setting('user_version'), 7);
        expect(await setting('journal_mode'), 'wal');
        await vault.release();
      });

      test('the old keys and pages are in no file afterwards', () async {
        final vault = open(kind);
        final session = await createOpen(vault, kind);
        final old = session.copyKey();
        await session.close();
        await session.released;
        final marks = <String, List<int>>{
          'vault key': old.extractBytes(),
          'vault key, hexadecimal': utf8.encode(
            [
              for (final b in old.extractBytes())
                b.toRadixString(16).padLeft(2, '0'),
            ].join(),
          ),
          'vault key, base64': utf8.encode(base64.encode(old.extractBytes())),
          for (final file in folder().listSync().whereType<File>())
            'page of ${file.uri.pathSegments.last}': file
                .readAsBytesSync()
                .sublist(0, 60),
          for (final file in [
            ...folder('.keys').existsSync()
                ? folder('.keys').listSync().whereType<File>()
                : <File>[],
            ...keyStoreIn(root).directory.existsSync()
                ? keyStoreIn(root).directory.listSync().whereType<File>()
                : <File>[],
          ])
            'open key': file.readAsBytesSync(),
        };
        Set<String> found() => {
          for (final file in root.listSync(recursive: true).whereType<File>())
            for (final MapEntry(:key, :value) in marks.entries)
              if (_contains(file.readAsBytesSync(), value)) key,
        };
        // The control: whatever lies in a file is found. The vault key does not.
        expect(
          found(),
          marks.keys.where((key) => !key.startsWith('vault key')).toSet(),
        );
        File('${root.path}/control').writeAsBytesSync([
          1,
          for (final mark in marks.values) ...[...mark, 2],
        ]);
        expect(found(), marks.keys.toSet());
        File('${root.path}/control').deleteSync();

        await vault.openWithoutProtection();
        await protect(vault, kind);
        expect(found(), isEmpty);
        await vault.release();
        expect(found(), isEmpty);
      });

      test('a copy from before opens with none of the later keys', () async {
        final vault = open(kind);
        final before = await createProtected(vault, kind);
        final oldKey = before.copyKey();
        await before.close();
        await before.released;
        final kept = Directory('${root.path}/kept');
        copy(folder(), kept);
        await vault.unlockWithPassphrase(oldPassphrase);
        final session = await vault.removeProtection(
          shown: kind.place,
          passphrase: oldPassphrase,
        );
        final laterKey = session.copyKey();
        await vault.release();
        await expectLater(
          EncryptedDatabase.open('${kept.path}/matrix', laterKey),
          throwsA(isA<DatabaseNotOpened>()),
        );
        // The control.
        final db = await EncryptedDatabase.open('${kept.path}/matrix', oldKey);
        expect(await db.query('notes'), hasLength(rows));
        await db.close();
      });

      test('protection stays with a wrong secret', () async {
        final vault = open(kind);
        final session = await createProtected(vault, kind);
        for (final wrong in [
          () => vault.removeProtection(shown: kind.place, passphrase: 'wrong'),
          () => vault.removeProtection(
            shown: kind.place,
            recoveryKey: newRecoveryKey,
          ),
        ]) {
          await expectLater(
            wrong(),
            throwsA(
              isA<SlotNotOpened>().having(
                (e) => e.failure,
                'failure',
                SlotFailure.rejected,
              ),
            ),
          );
          expect(session.isOpen, isTrue);
        }
        // Guessing is as slow here as at the lock.
        for (var i = 0; i < 4; i++) {
          await expectLater(
            vault.removeProtection(shown: kind.place, passphrase: 'wrong'),
            throwsA(isA<SlotNotOpened>()),
          );
        }
        await expectLater(
          vault.removeProtection(shown: kind.place, passphrase: oldPassphrase),
          throwsA(isA<TooManyAttempts>()),
        );
        expect(await vault.isProtected(), isTrue);
        await requireWhole(session);
        await vault.release();
      });

      test('a workplace device cannot be without protection', () async {
        final vault = open(kind);
        for (final fill in <Future<void> Function(Database)>[
          (main) =>
              ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
          // It does not say whose device it is.
          (main) => main.execute('CREATE TABLE other (a TEXT)'),
        ]) {
          await expectLater(
            vault.createWithoutProtection(shown: kind.place, fill: fill),
            throwsA(isA<ProtectionRequired>()),
          );
          expect(await vault.isCreated(), isFalse);
          expect(
            names().difference({'vault.lock', 'vault.keys', 'keychain'}),
            isEmpty,
          );
        }
        final session = await vault.create(
          recoveryKey: confirmed(oldRecoveryKey),
          passphrase: oldPassphrase,
          fill: (main) =>
              ProfileStore.write(main, const WorkplaceProfile(KeptDays.seven)),
        );
        await expectLater(
          vault.removeProtection(shown: kind.place, passphrase: oldPassphrase),
          throwsA(isA<ProtectionRequired>()),
        );
        expect(session.isOpen, isTrue);
        expect(await vault.isProtected(), isTrue);
        await vault.release();
      });

      test('it cannot be locked, and gets no secret beside its key', () async {
        final vault = open(kind);
        final session = await createOpen(vault, kind);
        expect(session.canLock, isFalse);
        await expectLater(session.lock(), throwsA(isA<NotProtected>()));
        expect(session.isOpen, isTrue);
        final notProtected = throwsA(isA<NotProtected>());
        expect(() => session.changePassphrase('invented'), notProtected);
        expect(
          () => session.replaceRecoveryKey(confirmed(newRecoveryKey)),
          notProtected,
        );
        expect(session.renewDeviceSlot, notProtected);
        await expectLater(
          vault.removeProtection(shown: kind.place, passphrase: 'invented'),
          notProtected,
        );
        // Sleep of a phone.
        await session.suspend();
        expect(session.isOpen, isFalse);
        await session.resume();
        await requireWhole(session);
        await session.close();
        expect(session.isClosed, isTrue);
        expect(session.isLocked, isFalse);
        await vault.release();
      });

      test('erasing takes the keys and every copy along', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        for (final part in ['.next', '.ready', '.previous']) {
          File('${folder(part).path}/matrix').createSync(recursive: true);
        }
        await vault.erase();
        expect(await vault.isCreated(), isFalse);
        expect(
          names().difference({'vault.lock', 'vault.keys', 'keychain'}),
          isEmpty,
        );
        // Another one can follow.
        await requireWhole(await createOpen(vault, kind));
        await vault.release();
      });

      test('stopped, the vault is as it was', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        VaultSession? before;
        try {
          await protect(vault, kind, stop: Future.value());
          fail('it was not stopped');
        } on ProtectionNotChanged catch (e) {
          expect(e.failure, ProtectionFailure.stopped);
          before = e.session;
        }
        expect(before!.isProtected, isFalse);
        await requireWhole(before);

        await protect(vault, kind);
        try {
          await vault.removeProtection(
            shown: kind.place,
            passphrase: newPassphrase,
            stop: Future.value(),
          );
          fail('it was not stopped');
        } on ProtectionNotChanged catch (e) {
          expect(e.failure, ProtectionFailure.stopped);
          // A stop was a lock.
          expect(e.session, isNull);
        }
        expect(await vault.isProtected(), isTrue);
        expect(names().where((n) => n.contains('/open.')), isEmpty);
        await requireWhole(await vault.unlockWithPassphrase(newPassphrase));
        await vault.release();
      });

      test('a damaged database is named, and nothing is lost', () async {
        final vault = open(kind);
        final session = await createOpen(vault, kind);
        await session.close();
        await session.released;
        final file = File('${folder().path}/matrix_files');
        final bytes = file.readAsBytesSync();
        file.writeAsBytesSync(
          Uint8List.fromList(bytes)..[bytes.length - 99] ^= 1,
        );
        await vault.openWithoutProtection();
        VaultSession? before;
        try {
          await protect(vault, kind);
          fail('it did not notice');
        } on ProtectionNotChanged catch (e) {
          expect(e.failure, ProtectionFailure.damaged);
          expect(e.database, 'matrix_files');
          expect('$e', 'ProtectionNotChanged(damaged)');
          before = e.session;
        }
        final other = await before!.openDatabase('matrix');
        expect(await other.query('notes'), hasLength(rows));
        await before.close();
        await before.released;
        file.writeAsBytesSync(bytes);
        await vault.openWithoutProtection();
        await requireWhole(await protect(vault, kind));
        await vault.release();
      });

      test('a new vault that does not open makes way for the old', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        vault.onceInPlace = () async {
          final main = File('${folder().path}/${VaultSession.mainDatabase}');
          main.writeAsBytesSync(Uint8List(main.lengthSync()));
        };
        try {
          await protect(vault, kind);
          fail('it opened');
        } on ProtectionNotChanged catch (e) {
          expect(e.failure, ProtectionFailure.failed);
          expect(e.session!.isProtected, isFalse);
          await requireWhole(e.session!);
        }
        expect(await vault.isProtected(), isFalse);
        expect(
          names().where((n) => n.contains(RegExp('next|ready|prev'))),
          isEmpty,
        );
        vault.onceInPlace = null;
        await requireWhole(await protect(vault, kind));
        await vault.release();
      });

      test('what nobody knows is never left behind', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        final later = '${folder().path}/later';
        for (final strange in [
          () => File('${folder().path}/.later')..writeAsStringSync('invented'),
          () => Directory(later)..createSync(),
        ]) {
          final entry = strange();
          await expectLater(
            protect(vault, kind),
            throwsA(isA<ProtectionNotChanged>()),
          );
          expect(entry.existsSync(), isTrue);
          entry.deleteSync();
        }
        await requireWhole(await protect(vault, kind));
        await vault.release();
      });

      test('a new vault that lacks something never replaces the old', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        await vault.release();
        final other = Directory('${root.path}/other');
        copy(folder(), Directory('${other.path}/vault'));
        for (final part in ['vault.keys', 'keychain']) {
          final keys = Directory('${root.path}/$part');
          if (keys.existsSync()) copy(keys, Directory('${other.path}/$part'));
        }
        final changed = vaultOf(sodium, other, kind);
        await changed.openWithoutProtection();
        await protect(changed, kind);
        await changed.release();
        // As if the power had failed right after the decision, on a disk that
        // had not kept everything.
        for (final lost in ['matrix', 'recovery.slot']) {
          copy(Directory('${other.path}/vault'), folder('.ready'));
          File('${folder('.ready').path}/$lost').deleteSync();
          expect(await vault.isCreated(), isTrue);
          expect(await vault.isProtected(), isFalse, reason: lost);
          await requireWhole(await vault.openWithoutProtection());
          await vault.release();
        }
      });

      test('a file that is no database stops the change', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        File('${folder().path}/.DS_Store').writeAsStringSync('of the system');
        final strange = File('${folder().path}/strange')
          ..writeAsStringSync('invented ' * 1000);
        await expectLater(
          protect(vault, kind),
          notChanged(ProtectionFailure.damaged),
        );
        strange.deleteSync();
        // One that was created and never written is a database.
        File('${folder().path}/empty').createSync();
        await requireWhole(await protect(vault, kind));
        expect(names(), contains('vault/empty'));
        await vault.release();
      });

      test('without its database it opens nothing, and makes none', () async {
        final vault = open(kind);
        final session = await createOpen(vault, kind);
        await session.close();
        await session.released;
        final main = File('${folder().path}/${VaultSession.mainDatabase}')
          ..deleteSync();
        await expectLater(
          vault.openWithoutProtection(),
          throwsA(isA<DatabaseNotOpened>()),
        );
        expect(main.existsSync(), isFalse);
        await vault.release();
      });

      test('nothing is printed, and no failure names a secret', () async {
        final printed = <String>[];
        final said = <String>[];
        final secrets = <String>[];
        await runZoned(
          () async {
            final vault = open(kind);
            void note(VaultSession session) {
              final key = session.copyKey().extractBytes();
              secrets.addAll([
                base64.encode(key),
                [for (final b in key) b.toRadixString(16).padLeft(2, '0')]
                    .join(),
              ]);
              said.add('$session');
            }

            note(await createOpen(vault, kind));
            Future<void> fails(Future<Object?> Function() action) async {
              try {
                await action();
                fail('it did not fail');
              } catch (e, trace) {
                said.add('$e $trace');
              }
            }

            await fails(() => protect(vault, kind, stop: Future.value()));
            File('${folder().path}/strange').writeAsStringSync('a' * 9000);
            await fails(() => protect(vault, kind));
            File('${folder().path}/strange').deleteSync();
            note(await protect(vault, kind));
            await fails(
              () => vault.removeProtection(shown: kind.place, passphrase: 'no'),
            );
            note(
              await vault.removeProtection(
                shown: kind.place,
                passphrase: newPassphrase,
              ),
            );
            said.add('$vault ${vault.openKeys} ${await vault.newKeyPlace()}');
            await vault.release();
          },
          zoneSpecification: ZoneSpecification(
            print: (_, _, _, line) => printed.add(line),
          ),
        );
        expect(printed, isEmpty);
        expect(said, hasLength(7));
        for (final secret in [...secrets, newPassphrase, newRecoveryKey]) {
          expect(said.join(), isNot(contains(secret)));
        }
      });
    });
  }

  group('a vault from before', () {
    for (final (kind, name) in [
      (Kind.keyStore, 'before-with-key-store'),
      (Kind.files, 'before-with-files'),
      (Kind.keyring, 'before-with-files'),
    ]) {
      test('opens as it did, and can change: ${kind.name}', () async {
        copy(Directory('test/data/$name'), root);
        final vault = open(kind);
        expect(await vault.isCreated(), isTrue);
        expect(await vault.isProtected(), isTrue);
        expect(await vault.waysIn(), {
          if (kind == Kind.keyStore) Slot.device,
          Slot.passphrase,
          Slot.recovery,
        });
        await expectLater(
          vault.openWithoutProtection(),
          notOpened(Slot.open, SlotFailure.missing),
        );
        Future<void> hasNote(VaultSession session) async => expect(
          await (await session.openDatabase('matrix')).query('notes'),
          [
            {'text': marker},
          ],
        );
        for (final unlock in [
          () => vault.unlockWithPassphrase(oldPassphrase),
          () => vault.unlockWithRecoveryKey(oldRecoveryKey),
          if (kind == Kind.keyStore) vault.unlockWithDevice,
        ]) {
          final session = await unlock();
          await hasNote(session);
          await session.lock();
        }
        await vault.unlockWithPassphrase(oldPassphrase);
        await hasNote(
          await vault.removeProtection(
            shown: kind.place,
            passphrase: oldPassphrase,
          ),
        );
        await hasNote(await protect(vault, kind));
        await vault.release();
      });
    }
  });

  group('a stranger who can write files', () {
    /// A vault of his own, with its key in a file.
    Future<Directory> forge() async {
      final other = Directory('${root.path}/forged')..createSync();
      final vault = vaultOf(sodium, other, Kind.files);
      await createOpen(vault, Kind.files);
      await vault.release();
      return other;
    }

    void replace(Directory forged) {
      for (final part in ['', '.keys', '.previous', '.next', '.ready']) {
        if (folder(part).existsSync()) folder(part).deleteSync(recursive: true);
      }
      copy(Directory('${forged.path}/vault'), folder());
      copy(Directory('${forged.path}/vault.keys'), folder('.keys'));
    }

    for (final kind in [Kind.keyStore, Kind.keyring]) {
      test('cannot put an open vault in the place: ${kind.name}', () async {
        final forged = await forge();
        // The control: nothing is protected here, so there is nothing to say
        // that it is a forgery.
        replace(forged);
        final before = open(kind);
        expect(await before.isProtected(), isFalse);
        await before.openWithoutProtection();
        await before.erase();

        await createProtected(before, kind);
        await before.release();
        replace(forged);
        final vault = open(kind);
        expect(await vault.isCreated(), isTrue);
        expect(await vault.isProtected(), isTrue);
        expect(await vault.waysIn(), isNot(contains(Slot.open)));
        await expectLater(
          vault.openWithoutProtection(),
          notOpened(Slot.open, SlotFailure.missing),
        );
        await vault.release();
      });

      test('nor have the app do it for him: ${kind.name}', () async {
        final forged = await forge();
        final vault = open(kind);
        await createProtected(vault, kind);
        await vault.release();
        final own = Directory('${root.path}/own');
        copy(folder(), own);

        // As if a removal had only to be finished.
        copy(Directory('${forged.path}/vault'), folder('.ready'));
        copy(Directory('${forged.path}/vault.keys'), folder('.keys'));
        expect(await vault.isCreated(), isTrue);
        expect(await vault.isProtected(), isTrue);
        await requireWhole(await vault.unlockWithPassphrase(oldPassphrase));
        await vault.release();

        // As if only the remains of one had to be deleted.
        for (final part in ['.previous', '.next']) {
          replace(forged);
          folder(part).createSync();
          expect(await vault.isCreated(), isTrue);
          expect(await vault.isProtected(), isTrue, reason: part);
          await expectLater(
            vault.openWithoutProtection(),
            notOpened(Slot.open, SlotFailure.missing),
          );
        }
        // Nothing the vault needs was deleted.
        for (final part in ['', '.previous', '.next']) {
          if (folder(part).existsSync()) {
            folder(part).deleteSync(recursive: true);
          }
        }
        copy(own, folder());
        await requireWhole(await vault.unlockWithPassphrase(oldPassphrase));
        await vault.release();
      });

      test('nor bring back the vault from before: ${kind.name}', () async {
        final vault = open(kind);
        await createOpen(vault, kind);
        await vault.release();
        final kept = Directory('${root.path}/kept');
        copy(folder(), kept);
        await vault.openWithoutProtection();
        await protect(vault, kind);
        await vault.release();
        folder().deleteSync(recursive: true);
        copy(kept, folder());
        final again = open(kind);
        expect(await again.isProtected(), isTrue);
        await expectLater(
          again.openWithoutProtection(),
          notOpened(Slot.open, SlotFailure.missing),
        );
        await again.release();
      });
    }

    test('after the first unlocking also for a vault from before', () async {
      final forged = await forge();
      copy(Directory('test/data/before-with-files'), root);
      final vault = open(Kind.keyring);
      await vault.unlockWithPassphrase(oldPassphrase);
      await vault.release();
      replace(forged);
      expect(await open(Kind.keyring).isProtected(), isTrue);
    });

    test('an open slot beside others does not count', () async {
      final forged = await forge();
      final vault = open(Kind.files);
      await createProtected(vault, Kind.files);
      await vault.release();
      File('${forged.path}/vault/open.slot')
          .copySync('${folder().path}/open.slot');
      copy(Directory('${forged.path}/vault.keys'), folder('.keys'));
      final again = open(Kind.files);
      expect(await again.isProtected(), isTrue);
      expect(await again.waysIn(), {Slot.passphrase, Slot.recovery});
      await expectLater(
        again.openWithoutProtection(),
        notOpened(Slot.open, SlotFailure.missing),
      );
      await requireWhole(await again.unlockWithPassphrase(oldPassphrase));
      await again.release();
    });

    test('cannot name another file as the key', () async {
      final vault = open(Kind.files);
      await createOpen(vault, Kind.files);
      await vault.release();
      final slot = File('${folder().path}/open.slot');
      final bytes = slot.readAsBytesSync();
      final split = bytes.indexOf(0x0a);
      final header = jsonDecode(
        utf8.decode(bytes.sublist(0, split)),
      ) as Map<String, dynamic>;
      slot.writeAsBytesSync([
        ...utf8.encode(jsonEncode({...header, 'keyId': '../../outside'})),
        ...bytes.sublist(split),
      ]);
      await expectLater(
        vault.openWithoutProtection(),
        notOpened(Slot.open, SlotFailure.damaged),
      );
      await vault.release();
    });
  });

  group('the key store', () {
    test('that does not answer deletes nothing', () async {
      final store = LockedKeyStore(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyStore, keyStore: store);
      final session = await createOpen(vault, Kind.keyStore);
      await session.close();
      // As if the process had ended while protection was added.
      folder('.next').createSync();
      store.isLocked = true;
      expect(await vault.isCreated(), isTrue);
      expect(vault.hasRemains, isTrue);
      expect(await vault.isProtected(), isFalse);
      await expectLater(
        vault.openWithoutProtection(),
        notOpened(Slot.open, SlotFailure.unavailable),
      );
      store.isLocked = false;
      expect(await vault.isCreated(), isTrue);
      expect(vault.hasRemains, isFalse);
      expect(folder('.next').existsSync(), isFalse);
      await requireWhole(await vault.openWithoutProtection());
      await vault.release();
    });

    test(
      'that does not answer takes back a removal that was decided',
      () async {
        final store = LockedKeyStore(Directory('${root.path}/keychain'));
        final vault = open(Kind.keyStore, keyStore: store);
        await createProtected(vault, Kind.keyStore);
        await vault.release();
        final own = Directory('${root.path}/own');
        copy(folder(), own);
        await vault.unlockWithPassphrase(oldPassphrase);
        await vault.removeProtection(
          shown: KeyPlace.system,
          passphrase: oldPassphrase,
        );
        await vault.release();
        // As after an end of the process between the two folders.
        folder().renameSync(folder('.ready').path);
        own.renameSync(folder('.previous').path);
        store.isLocked = true;
        expect(await vault.isCreated(), isTrue);
        store.isLocked = false;
        expect(await vault.isCreated(), isTrue);
        expect(await vault.isProtected(), isTrue);
        expect(names().where((n) => n.contains('/open.')), isEmpty);
        await requireWhole(await vault.unlockWithRecoveryKey(oldRecoveryKey));
        await vault.release();
      },
    );

    test('that cannot list its entries loses none of them', () async {
      final store = LockedKeyStore(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyStore, keyStore: store);
      final session = await createOpen(vault, Kind.keyStore);
      await session.close();
      folder('.next').createSync();
      store.cannotList = true;
      expect(await vault.isCreated(), isTrue);
      expect(vault.hasRemains, isTrue);
      await requireWhole(await vault.openWithoutProtection());
      // Only erasing may take them all.
      await vault.erase();
      expect(store.files, isEmpty);
      expect(await vault.isCreated(), isFalse);
      await vault.release();
    });

    test('that keeps the old key has it deleted at the next start', () async {
      final store = LockedKeyStore(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyStore, keyStore: store);
      await createOpen(vault, Kind.keyStore);
      // Refuses from the last step of the copy on.
      final session = await vault.addProtection(
        recoveryKey: confirmed(newRecoveryKey),
        passphrase: newPassphrase,
        onProgress: (p) => store.isLocked = p.done == p.total,
      );
      expect(vault.hasRemains, isTrue);
      expect(names().any((n) => n.contains('keychain/open.')), isTrue);
      await requireWhole(session);
      store.isLocked = false;
      expect(await vault.isCreated(), isTrue);
      expect(vault.hasRemains, isFalse);
      expect(names().any((n) => n.contains('keychain/open.')), isFalse);
      expect(folder('.previous').existsSync(), isFalse);
      await requireWhole(session);
      await vault.release();
    });

    test('is missing: the key lies in a file, and that is said', () async {
      final keyring = Keyring(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyring, keyStore: keyring);
      keyring.answers = false;
      expect(await vault.newKeyPlace(), KeyPlace.file);
      // The person was told something better.
      await expectLater(
        createOpen(vault, Kind.keyring),
        throwsA(isA<KeyStoreUnavailable>()),
      );
      expect(await vault.isCreated(), isFalse);
      await createOpen(vault, Kind.files);
      expect(await vault.keyPlace(), KeyPlace.file);
      await vault.release();

      // Later there is one. The vault opens, and the change ends well.
      keyring.answers = true;
      final again = open(Kind.keyring, keyStore: keyring);
      expect(await again.isProtected(), isFalse);
      await again.openWithoutProtection();
      await requireWhole(await protect(again, Kind.keyring));
      expect(names().where((n) => n.contains('/open.')), isEmpty);
      await again.release();
    });

    test('is shared by two vaults that leave each other alone', () async {
      final keyring = Keyring(Directory('${root.path}/keychain'));
      Vault at(String name) => vaultOf(
        sodium,
        Directory('${root.path}/$name')..createSync(),
        Kind.keyring,
        keyStore: keyring,
        owner: name,
      );
      final one = at('one'), other = at('other');
      await createOpen(one, Kind.keyring);
      await one.release();
      // Creating erases what is left of an earlier vault.
      await createOpen(other, Kind.keyring);
      await requireWhole(await one.openWithoutProtection());
      await requireWhole(await protect(other, Kind.keyring));
      await one.release();
      await requireWhole(await one.openWithoutProtection());
      await other.erase();
      await one.release();
      await requireWhole(await one.openWithoutProtection());
      await one.release();

      // One whose key lies in a file does not take the other for its own mark.
      keyring.answers = false;
      final third = at('third');
      await createOpen(third, Kind.files);
      await third.release();
      keyring.answers = true;
      await createProtected(other, Kind.keyring);
      expect(await third.isProtected(), isFalse);
      await requireWhole(await third.openWithoutProtection());
      await third.release();
      await other.release();
    });

    test('still opens a vault whose folder has moved', () async {
      final vault = open(Kind.keyring);
      await createOpen(vault, Kind.keyring);
      await vault.release();
      final moved = Directory('${root.path}/moved')..createSync();
      folder().renameSync('${moved.path}/vault');
      final again = vaultOf(
        sodium,
        moved,
        Kind.keyring,
        keyStore: keyStoreIn(root),
        owner: 'moved',
      );
      await requireWhole(await again.openWithoutProtection());
      // And its key goes with the protection, as anywhere.
      await requireWhole(await protect(again, Kind.keyring));
      expect(names().where((n) => n.contains('/open.')), isEmpty);
      await again.release();
    });

    test('is not asked for a vault with a passphrase while closed', () async {
      final keyring = Keyring(Directory('${root.path}/keychain'))
        ..isReady = false;
      final vault = open(Kind.keyring, keyStore: keyring);
      final session = await createProtected(vault, Kind.keyring);
      await session.lock();
      await vault.unlockWithPassphrase(oldPassphrase);
      await vault.release();
      final again = open(Kind.keyring, keyStore: keyring);
      expect(await again.isCreated(), isTrue);
      await again.unlockWithPassphrase(oldPassphrase);
      await again.erase();
      expect(await again.isCreated(), isFalse);
      expect(keyring.asked, 0);

      // As soon as it is open, the mark goes there without a question.
      await createProtected(again, Kind.keyring);
      await again.release();
      expect(keyring.files, isEmpty);
      keyring.isReady = true;
      final third = open(Kind.keyring, keyStore: keyring);
      await third.unlockWithPassphrase(oldPassphrase);
      await third.release();
      expect(keyring.files.single, startsWith('protected'));
    });

    test('is asked to erase a vault whose key it holds', () async {
      final keyring = Keyring(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyring, keyStore: keyring);
      await createOpen(vault, Kind.keyring);
      keyring.isReady = false;
      await vault.erase();
      expect(keyring.files, isEmpty);
      await vault.release();
    });

    test('is closed: what it may hold is not forgotten', () async {
      final keyring = Keyring(Directory('${root.path}/keychain'));
      final vault = open(Kind.keyring, keyStore: keyring);
      final session = await createProtected(vault, Kind.keyring);
      keyring.answers = false;
      await expectLater(
        vault.newKeyPlace(),
        throwsA(isA<KeyStoreUnavailable>()),
      );
      await expectLater(
        vault.removeProtection(shown: KeyPlace.file, passphrase: oldPassphrase),
        throwsA(isA<KeyStoreUnavailable>()),
      );
      expect(session.isOpen, isTrue);
      await session.lock();
      // It does not stand in the way of opening or erasing.
      await requireWhole(await vault.unlockWithPassphrase(oldPassphrase));
      await vault.erase();
      expect(await vault.isCreated(), isFalse);
      await vault.release();
    });
  });

  test('a key file can be read by nobody else and is in no backup', () async {
    final vault = open(Kind.files);
    await createOpen(vault, Kind.files);
    await vault.release();
    String rights(FileSystemEntity entry) =>
        entry.statSync().modeString().substring(0, 9);
    expect(rights(folder('.keys')), 'rwx------');
    final [key] = folder('.keys').listSync();
    expect(rights(key), 'rw-------');
    if (Platform.isMacOS) {
      final result = Process.runSync('xattr', ['-l', folder('.keys').path]);
      expect(result.stdout, contains('com_apple_backup_excludeItem'));
    }
  });

  test('the new folder of the vault is in no backup either', () async {
    final vault = open(Kind.files);
    await createOpen(vault, Kind.files);
    await protect(vault, Kind.files);
    await vault.release();
    if (Platform.isMacOS) {
      final result = Process.runSync('xattr', ['-l', folder().path]);
      expect(result.stdout, contains('com_apple_backup_excludeItem'));
    }
  });

  test('a slot that is written late does not reach the new vault', () async {
    final store = AskingKeyStore(Directory('${root.path}/keychain'));
    final vault = open(Kind.keyStore, keyStore: store);
    final session = await createProtected(vault, Kind.keyStore);
    final asks = store.asks = Completer<void>();
    // Written into the new vault, it would keep it from opening for ever.
    final renewal = session.renewDeviceSlot().then<void>(
      (_) {},
      onError: (_) {},
    );
    await store.isAsked.future;
    vault.onceInPlace = () {
      asks.complete();
      return renewal;
    };
    await vault.removeProtection(
      shown: KeyPlace.system,
      passphrase: oldPassphrase,
    );
    await vault.release();
    expect(await vault.isProtected(), isFalse);
    await requireWhole(await vault.openWithoutProtection());
    await vault.release();
  });

  test('an unlocking from before a change does not open the old', () async {
    final store = AskingKeyStore(Directory('${root.path}/keychain'));
    final vault = open(Kind.keyStore, keyStore: store);
    await createProtected(vault, Kind.keyStore);
    final asks = store.asks = Completer<void>();
    final late = expectLater(
      vault.unlockWithDevice(),
      notOpened(Slot.device, SlotFailure.missing),
    );
    await store.isAsked.future;
    vault.onceInPlace = () {
      asks.complete();
      return late;
    };
    await requireWhole(
      await vault.removeProtection(
        shown: KeyPlace.system,
        passphrase: oldPassphrase,
      ),
    );
    await vault.release();
  });

  test('biometrics that refuse leave the vault as it was', () async {
    final store = keyStoreIn(root);
    final vault = open(Kind.keyStore, keyStore: store);
    await createOpen(vault, Kind.keyStore);
    store.releases = false;
    try {
      await protect(vault, Kind.keyStore);
      fail('it did not notice');
    } on ProtectionNotChanged catch (e) {
      expect(e.failure, ProtectionFailure.keyRefused);
      await requireWhole(e.session!);
    }
    expect((await store.names()).where((n) => !n.startsWith('open.')), isEmpty);
    await vault.release();
  });

  test(
    'a disk that is full in the middle leaves the vault as it was',
    () async {
      final image = '${root.path}/small.dmg';
      final place = Directory('${root.path}/small')..createSync();
      void run(List<String> arguments) {
        final result = Process.runSync('hdiutil', arguments);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      }

      run(['create', '-size', '4m', '-fs', 'HFS+', '-volname', 'small', image]);
      run(['attach', image, '-mountpoint', place.path, '-nobrowse']);
      addTearDown(() => run(['detach', place.path, '-force']));
      final vault = vaultOf(sodium, place, Kind.files);
      final session = await createOpen(vault, Kind.files);
      final db = await session.openDatabase('matrix_files');
      await db.execute('CREATE TABLE large (part BLOB)');
      for (var i = 0; i < 40; i++) {
        await db.insert('large', {'part': Uint8List(65536)});
        await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      }
      try {
        await protect(vault, Kind.files);
        fail('it had room');
      } on ProtectionNotChanged catch (e) {
        expect(e.failure, ProtectionFailure.diskFull);
        expect(e.session!.isProtected, isFalse);
        await requireWhole(e.session!);
      }
      expect(Directory('${place.path}/vault.next').existsSync(), isFalse);
      await vault.release();
    },
    skip: Platform.isMacOS ? false : 'needs hdiutil',
  );

  test('the vault for tests of other packages can be open', () async {
    final vault = await testVault(folder(), openKeys: TestDeviceKeys());
    await createOpen(vault, Kind.keyStore);
    final session = await vault.addProtection(
      recoveryKey: confirmed(newRecoveryKey),
      passphrase: newPassphrase,
    );
    await requireWhole(session);
    await vault.release();
  });

  test('without a place for its key every vault is protected', () async {
    final vault = await testVault(folder());
    expect(await vault.isProtected(), isTrue);
    await expectLater(vault.newKeyPlace(), throwsStateError);
    await expectLater(createOpen(vault, Kind.files), throwsStateError);
    expect(await vault.isCreated(), isFalse);
    await vault.release();
  });
}

bool _contains(List<int> all, List<int> part) =>
    latin1.decode(all).contains(latin1.decode(part));
