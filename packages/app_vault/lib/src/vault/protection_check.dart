// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

import '../database/encrypted_database.dart';

/// The parts that keep something safe, in the order in which they are tried.
enum ProtectionPart {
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
final class ProtectionFailed implements Exception {
  const ProtectionFailed(this.part);

  final ProtectionPart part;

  @override
  String toString() => 'ProtectionFailed(${part.name})';
}

/// Something could not be written, so nothing is known about the parts. A full
/// disk does that.
final class ProtectionNotTried implements Exception {
  const ProtectionNotTried();

  @override
  String toString() => 'ProtectionNotTried';
}

/// Tries [part] with invented content. Throws if it does not work here.
///
/// A library that was built wrongly can also end the whole program. So whoever
/// calls this should note before that it was begun. No vault is touched. The
/// database lies in [folder], which must be of no other use.
Future<void> checkProtection(ProtectionPart part, Directory folder) =>
    switch (part) {
      ProtectionPart.memory => _apart(_memory),
      ProtectionPart.passphrase => _apart(_passphrase),
      ProtectionPart.sealing => _apart(_sealing),
      ProtectionPart.database => _database(folder),
    };

/// Not where the interface is drawn.
Future<void> _apart(void Function(SodiumSumo sodium) check) =>
    Isolate.run(() async => check(await SodiumSumoInit.init()));

void _expect(bool isRight, ProtectionPart part) {
  if (!isRight) throw ProtectionFailed(part);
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
      _expect(
        key.length == 1 + i * i * 4 && copy == key,
        ProtectionPart.memory,
      );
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
    ProtectionPart.passphrase,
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
    ProtectionPart.sealing,
  );
  sealed[0] ^= 1;
  var isNoticed = false;
  try {
    aead.decrypt(cipherText: sealed, nonce: nonce, key: key);
  } on SodiumException {
    isNoticed = true;
  }
  key.dispose();
  _expect(isNoticed, ProtectionPart.sealing);
}

Future<void> _database(Directory folder) async {
  final sodium = await SodiumSumoInit.init();
  try {
    await _databaseIn(folder, sodium);
  } on FileSystemException {
    throw const ProtectionNotTried();
  } on DatabaseException {
    throw const ProtectionNotTried();
  }
}

Future<void> _databaseIn(Directory folder, SodiumSumo sodium) async {
  final key = sodium.secureRandom(32);
  final other = sodium.secureRandom(32);
  final file = File('${folder.path}/try.db');
  // What a try that was ended has left.
  if (folder.existsSync()) folder.deleteSync(recursive: true);
  folder.createSync(recursive: true);
  try {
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
      ProtectionPart.database,
    );
    database = await EncryptedDatabase.open(file.path, key);
    try {
      final rows = await database.query('tried');
      _expect(rows.single['word'] == _text, ProtectionPart.database);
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
    _expect(isRefused, ProtectionPart.database);
  } finally {
    key.dispose();
    other.dispose();
    // Before the first page nothing of it may be left, but a file that cannot
    // be deleted holds nothing.
    if (folder.existsSync()) folder.deleteSync(recursive: true);
  }
}

const _text = 'an invented text that nobody else may read';

String _hex(List<int> bytes) =>
    [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')].join();
