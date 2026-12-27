// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_vault/app_vault.dart';

/// What the app tries before it asks a person for anything.
enum DevicePart {
  memory(SafetyPart.memory),
  passphrase(SafetyPart.passphrase),
  sealing(SafetyPart.sealing),
  database(SafetyPart.database),
  messages(null),

  /// Whoever has chats can use them without it.
  mails(null, isNeeded: false);

  const DevicePart(this.safety, {this.isNeeded = true});

  /// Tried by the vault itself.
  final SafetyPart? safety;

  /// Whether the app asks for nothing if this gives a wrong answer.
  final bool isNeeded;
}

/// Tries [part] with invented content, away from the vault. Throws if it does
/// not work here, and can end the program if a library is wrong.
Future<void> tryPart(DevicePart part, Directory folder) =>
    switch (part.safety) {
      final safety? => checkSafety(safety, folder),
      null when part == DevicePart.messages => checkEncryptionLibrary(),
      null => _readInventedMail(),
    };

Future<void> _readInventedMail() async {
  final mail = await readMail(
    utf8.encode('From: a@example.org\r\nSubject: tried\r\n\r\nhello\r\n'),
  );
  if (mail is! MailContent || mail.plain?.trim() != 'hello') {
    throw StateError('the library that reads mails gave another answer');
  }
}
