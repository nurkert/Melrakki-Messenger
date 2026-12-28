// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

// Comes with the packages of the app.
// ignore: depend_on_referenced_packages
import 'package:ffi/ffi.dart';

/// What the computer has told this start. Dart says on iOS that there is
/// nothing, whatever there is.
String? told(String name) {
  if (!Platform.isIOS) return Platform.environment[name];
  final ask = DynamicLibrary.process()
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>)
      >('getenv');
  return using((arena) {
    final answer = ask(name.toNativeUtf8(allocator: arena));
    return answer == nullptr ? null : answer.toDartString();
  });
}
