// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'open_keys.dart';

/// The Data Protection API of Windows: only this user on this computer opens
/// what it has sealed. Every program of the user can ask for it.
///
/// The plugin that keeps our keys elsewhere is not used on Windows. Read in its
/// source, version 4.2.2: it keeps everything in one file whose path contains
/// the name of the product, in the folder that roams; it writes that file in
/// place, so the end of the process can cut it off; and it deletes the file
/// whenever it cannot be opened.
final class WindowsSeal implements KeySeal {
  const WindowsSeal();

  static const _askNobody = 1; // CRYPTPROTECT_UI_FORBIDDEN

  @override
  Uint8List seal(Uint8List key) =>
      _call('CryptProtectData', key) ??
      (throw StateError('Windows did not seal the key'));

  @override
  Uint8List? open(Uint8List sealed) => _call('CryptUnprotectData', sealed);

  /// Both functions take the same: the input, a description, more entropy,
  /// nothing, a prompt, flags and the output.
  static Uint8List? _call(String name, Uint8List input) => using((arena) {
    final function = DynamicLibrary.open('crypt32.dll')
        .lookupFunction<
          Int32 Function(
            Pointer<_Blob>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            Uint32,
            Pointer<_Blob>,
          ),
          int Function(
            Pointer<_Blob>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            Pointer<Void>,
            int,
            Pointer<_Blob>,
          )
        >(name);
    final free = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Pointer<Void> Function(Pointer<Void>),
          Pointer<Void> Function(Pointer<Void>)
        >('LocalFree');
    final bytes = arena<Uint8>(input.length);
    bytes.asTypedList(input.length).setAll(0, input);
    final from = arena<_Blob>();
    final to = arena<_Blob>();
    from.ref
      ..size = input.length
      ..bytes = bytes;
    try {
      final done = function(
        from,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _askNobody,
        to,
      );
      if (done == 0) return null;
      final result = to.ref.bytes.asTypedList(to.ref.size);
      final copy = Uint8List.fromList(result);
      result.fillRange(0, result.length, 0);
      free(to.ref.bytes.cast());
      return copy;
    } finally {
      bytes.asTypedList(input.length).fillRange(0, input.length, 0);
    }
  });
}

/// `DATA_BLOB`.
final class _Blob extends Struct {
  @Uint32()
  external int size;

  external Pointer<Uint8> bytes;
}
