// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:meta/meta.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

import '../database/encrypted_database.dart';

/// The parts that keep something safe, in the order in which they are tried.
enum SafetyPart {
  /// Keys in memory that nobody else can read, taken and given back.
  memory,

  /// A key from a passphrase.
  passphrase,

  /// Sealing something and opening it again.
  sealing,

  /// A database that only its key opens.
  database,
}

/// A part gave a wrong answer.
final class SafetyFailed implements Exception {
  const SafetyFailed(this.part);

  final SafetyPart part;

  @override
  String toString() => 'SafetyFailed(${part.name})';
}

/// Something could not be written, so nothing is known about the parts. A full
/// disk does that.
final class SafetyNotTried implements Exception {
  const SafetyNotTried();

  @override
  String toString() => 'SafetyNotTried';
}

/// Tries [part] with invented content. Throws if it does not work here.
///
/// A library that was built wrongly can also end the whole program. So whoever
/// calls this should note before that it was begun. No vault is touched. The
/// database lies in [folder], which must be of no other use.
Future<void> checkSafety(SafetyPart part, Directory folder) => switch (part) {
  SafetyPart.memory => _apart(_memory),
  SafetyPart.passphrase => _apart(_passphrase),
  SafetyPart.sealing => _apart(_sealing),
  SafetyPart.database => _database(folder),
};

/// Not where the interface is drawn.
Future<void> _apart(void Function(SodiumSumo sodium) check) =>
    Isolate.run(() async => check(await SodiumSumoInit.init()));

void _expect(bool isRight, SafetyPart part) {
  if (!isRight) throw SafetyFailed(part);
}

/// Often, many at once and in many sizes: with a wrong idea of how large a
/// page of memory is, some of them go well.
void _memory(SodiumSumo sodium) {
  for (var round = 0; round < 4; round++) {
    final keys = [
      for (var i = 0; i < 50; i++) sodium.secureRandom(1 + i * i * 4),
    ];
    for (final (i, key) in keys.indexed) {
      final copy = key.copy();
      _expect(key.length == 1 + i * i * 4 && copy == key, SafetyPart.memory);
      copy.dispose();
      key.dispose();
    }
  }
}

/// The smallest cost: only whether the answer is right.
void _passphrase(SodiumSumo sodium) {
  final hash = sodium.crypto.pwhash;
  final key = hash.callStr(
    outLen: 32,
    password: 'correct horse',
    salt: Uint8List.fromList(List.generate(hash.saltBytes, (i) => i)),
    opsLimit: hash.opsLimitMin,
    memLimit: hash.memLimitMin,
    alg: CryptoPwhashAlgorithm.argon2id13,
  );
  // From OpenSSL: openssl kdf -keylen 32 -kdfopt 'pass:correct horse'
  // -kdfopt hexsalt:000102030405060708090a0b0c0d0e0f -kdfopt iter:1
  // -kdfopt memcost:8 -kdfopt lanes:1 ARGON2ID
  _expect(
    _hex(key.extractBytes()) ==
        '3bfa796a86260b73457e1290b51695931a17e266f601d0fb45563e282fb6865b',
    SafetyPart.passphrase,
  );
  key.dispose();
}

void _sealing(SodiumSumo sodium) {
  final aead = sodium.crypto.aeadXChaCha20Poly1305IETF;
  final key = aead.keygen();
  final nonce = sodium.randombytes.buf(aead.nonceBytes);
  final text = utf8.encode(_text);
  final sealed = aead.encrypt(message: text, nonce: nonce, key: key);
  _expect(
    utf8.decode(aead.decrypt(cipherText: sealed, nonce: nonce, key: key)) ==
        _text,
    SafetyPart.sealing,
  );
  sealed[0] ^= 1;
  var isNoticed = false;
  try {
    aead.decrypt(cipherText: sealed, nonce: nonce, key: key);
  } on SodiumException {
    isNoticed = true;
  }
  key.dispose();
  _expect(isNoticed, SafetyPart.sealing);
}

Future<void> _database(Directory folder) async {
  final sodium = await SodiumSumoInit.init();
  try {
    await _databaseIn(folder, sodium);
  } on FileSystemException {
    throw const SafetyNotTried();
  } on DatabaseException catch (error) {
    throw judgeDatabaseFault(error);
  }
}

/// What a fault of the database says about it. The text of [error] holds what
/// was asked, and with it the key, so nobody gets it.
@visibleForTesting
Exception judgeDatabaseFault(DatabaseException error) =>
    _cannotWrite.contains((error.getResultCode() ?? 0) & 0xFF)
    ? const SafetyNotTried()
    : const SafetyFailed(SafetyPart.database);

/// SQLITE_READONLY, SQLITE_IOERR, SQLITE_FULL and SQLITE_CANTOPEN.
const _cannotWrite = {8, 10, 13, 14};

/// On Windows another program, such as a virus scanner, can hold a new file for
/// a moment. That says nothing about the parts, and the next try deletes it.
void _delete(Directory folder) {
  try {
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  } on FileSystemException {
    return;
  }
}

Future<void> _databaseIn(Directory folder, SodiumSumo sodium) async {
  final key = sodium.secureRandom(32);
  final other = sodium.secureRandom(32);
  try {
    // What a try that was ended has left.
    _delete(folder);
    folder.createSync(recursive: true);
    // Never the same, in case that something of it is still there.
    final file = File('${folder.createTempSync().path}/try.db');
    var database = await EncryptedDatabase.open(file.path, key);
    try {
      await database.execute('CREATE TABLE tried (word TEXT)');
      await database.insert('tried', {'word': _text});
    } finally {
      await EncryptedDatabase.close(database);
    }
    final bytes = latin1.decode(file.readAsBytesSync());
    _expect(
      bytes.length > 1000 &&
          !bytes.contains(_text) &&
          !bytes.startsWith('SQLite'),
      SafetyPart.database,
    );
    database = await EncryptedDatabase.open(file.path, key);
    try {
      // For the whole program: SQLCipher writes a line for every wrong key, and
      // the next one is wrong on purpose. The app says codes and nothing else.
      await database.rawQuery('PRAGMA cipher_log_level = NONE');
      final rows = await database.query('tried');
      _expect(rows.single['word'] == _text, SafetyPart.database);
    } finally {
      await EncryptedDatabase.close(database);
    }
    var isRefused = false;
    try {
      await EncryptedDatabase.close(
        await EncryptedDatabase.open(file.path, other),
      );
    } on DatabaseNotOpened catch (error) {
      isRefused = error.failure == DatabaseFailure.rejected;
    }
    _expect(isRefused, SafetyPart.database);
  } finally {
    key.dispose();
    other.dispose();
    _delete(folder);
  }
}

const _text = 'an invented text that nobody else may read';

String _hex(List<int> bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
