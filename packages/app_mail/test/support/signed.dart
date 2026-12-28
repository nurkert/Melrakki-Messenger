// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/src/sender/examine.dart';
import 'package:app_mail/src/store/mail_values.dart';
import 'package:app_mail_native/app_mail_native.dart';

final Map<String, Object?> _made = jsonDecode(
  File('test/sender/signed.json').readAsStringSync(),
) as Map<String, Object?>;

/// The mails of test/sender/make_signed.py by their names.
final Map<String, String> signedMails =
    (_made['mails']! as Map<String, Object?>).cast<String, String>();

final Map<String, String> signedKeys = (_made['keys']! as Map<String, Object?>)
    .cast<String, String>();

TxtAnswer foundTxt(List<String> records) => (
  state: TxtState.found,
  records: [for (final one in records) utf8.encode(one)],
);

const TxtAnswer noTxt = (state: TxtState.none, records: []);

/// A name server on which every domain has the keys of the test.
TxtAnswer honestServer(String name) =>
    switch (signedKeys[name.split('.').first]) {
      null => noTxt,
      final key => foundTxt([key]),
    };

/// Examines [mail], and asks [server] for whatever is needed. [asked] gets the
/// names.
Found lookAt(
  String mail, {
  bool isWhole = true,
  List<TrustedServer> trusted = const [],
  TxtAnswer Function(String name) server = honestServer,
  List<String>? asked,
}) {
  final raw = latin1.encode(mail);
  var finding = examine(raw, isWhole: isWhole, trusted: trusted);
  if (finding case NeedsKeys(:final names)) {
    asked?.addAll(names);
    finding = examine(
      Uint8List.fromList(raw),
      isWhole: isWhole,
      trusted: trusted,
      keys: {for (final name in names) name: server(name)},
    );
  }
  return switch (finding) {
    Found() => finding,
    NeedsWhole() => throw StateError('needs the whole mail'),
    NeedsKeys() => throw StateError('asks a second time'),
  };
}

/// What stands on top of a mail that `mx.example.com` has taken.
String taken(String mail, String results, {int received = 1}) =>
    'Authentication-Results: mx.example.com; $results\r\n'
    '${'Received: from a by mx.example.com; Tue, 01 Dec 2026 12:00:01 +0000\r\n' * received}'
    '$mail';
