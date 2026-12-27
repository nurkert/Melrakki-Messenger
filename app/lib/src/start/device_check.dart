// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_vault/app_vault.dart';

/// What the app tries before it asks a person for anything.
enum DevicePart {
  memory(ProtectionPart.memory),
  passphrase(ProtectionPart.passphrase),
  sealing(ProtectionPart.sealing),
  database(ProtectionPart.database),
  messages(null),
  mails(null);

  const DevicePart(this.protection);

  /// Tried by the vault itself.
  final ProtectionPart? protection;
}

/// Tries [part] with invented content, away from the vault. Throws if it does
/// not work here, and can end the program if a library is wrong.
Future<void> tryPart(DevicePart part, Directory folder) =>
    switch (part.protection) {
      final protection? => checkProtection(protection, folder),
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
