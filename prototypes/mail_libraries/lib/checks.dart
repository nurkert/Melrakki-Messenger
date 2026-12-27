// SPDX-License-Identifier: AGPL-3.0-or-later
// Calls native/src/lib.rs.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

final _library = DynamicLibrary.open(
    'native/target/release/${Platform.isMacOS ? 'libmail_checks_prototype.dylib' : 'libmail_checks_prototype.so'}');
final _ask = _library.lookupFunction<Pointer<Utf8> Function(Uint32, Pointer<Uint8>, Size, Pointer<Uint8>, Size),
    Pointer<Utf8> Function(int, Pointer<Uint8>, int, Pointer<Uint8>, int)>('mail_checks_ask');
final _free = _library.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('mail_checks_free');

Object? _call(int what, List<int> data, List<int> more) {
  // One byte more, so that the pointer is good even for nothing.
  final all = malloc<Uint8>(data.length + more.length + 1);
  all.asTypedList(data.length + more.length + 1)
    ..setAll(0, data)
    ..setAll(data.length, more);
  final answer = _ask(what, all, data.length, all + data.length, more.length);
  malloc.free(all);
  if (answer == nullptr) throw StateError('the library crashed inside');
  try {
    return jsonDecode(answer.toDartString());
  } finally {
    _free(answer);
  }
}

/// A pass speaks for the body and the signed headers only. [uncovered] names those a reader sees,
/// or that say how to read the body, which anybody on the way can have added or changed.
typedef DkimSignature = ({String result, String? why, String? domain, List<String> headers, List<String> uncovered});

/// Checks every signature with the given keys. The names of missing keys come back.
///
/// With more than one From a signature says nothing about the one that is shown.
({List<DkimSignature> signatures, List<String> missing, int fromHeaders}) checkDkim(List<int> mail, Map<String, List<String>> keys) {
  final answer = _call(0, mail, utf8.encode(jsonEncode(keys))) as Map<String, dynamic>;
  return (
    signatures: [
      for (final Map<String, dynamic> one in (answer['signatures'] as List).cast())
        (
          result: one['result'] as String,
          why: one['why'] as String?,
          domain: one['domain'] as String?,
          headers: ((one['headers'] as List?) ?? const []).cast<String>(),
          uncovered: ((one['uncovered'] as List?) ?? const []).cast<String>(),
        )
    ],
    fromHeaders: (answer['from headers'] as int?) ?? 0,
    missing: ((answer['missing'] as List?) ?? const []).cast<String>(),
  );
}

({String? ascii, String unicode, String? registrable, bool? listed}) checkDomain(String name) {
  final answer = _call(1, utf8.encode(name), const []) as Map<String, dynamic>;
  return (
    ascii: answer['ascii'] as String?,
    unicode: answer['unicode'] as String,
    registrable: answer['registrable'] as String?,
    listed: answer['listed'] as bool?,
  );
}

/// Null when nobody knows the character set.
String? decodeText(String charset, Uint8List bytes) =>
    (_call(2, bytes, utf8.encode(charset)) as Map<String, dynamic>?)?['text'] as String?;

/// Reads a mail with mail-parser: From, subject, number of parts, text.
Map<String, dynamic>? readMail(List<int> mail) => _call(3, mail, const []) as Map<String, dynamic>?;
