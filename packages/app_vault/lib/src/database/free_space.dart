// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Bytes that this app may still use on the disk of [folder]. Null if the
/// system does not say.
int? freeSpaceAt(String folder) {
  try {
    return using((arena) => _ask(folder, arena));
  } on ArgumentError {
    // It does not have the function.
    return null;
  }
}

int? _ask(String folder, Arena arena) {
  if (Platform.isWindows) {
    final free = arena<Uint64>();
    final isKnown = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Void>,
            Pointer<Void>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Void>,
            Pointer<Void>,
          )
        >(
          'GetDiskFreeSpaceExW',
        )(folder.toNativeUtf16(allocator: arena), free, nullptr, nullptr);
    return isKnown == 0 ? null : free.value;
  }
  // Only the systems with 64 bits have this layout of struct statvfs.
  if (sizeOf<IntPtr>() != 8) return null;
  // More than any of them fills.
  final said = arena<Uint8>(512);
  final result = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Pointer<Utf8>, Pointer<Uint8>),
        int Function(Pointer<Utf8>, Pointer<Uint8>)
      >('statvfs')(folder.toNativeUtf8(allocator: arena), said);
  if (result != 0) return null;
  // Two sizes of a block, then how many there are, are free, and are free for
  // this app. Apple counts the blocks with 32 bits.
  final size = said.cast<Uint64>()[1];
  final blocks = Platform.isMacOS || Platform.isIOS
      ? said.cast<Uint32>()[6]
      : said.cast<Uint64>()[4];
  return size * blocks;
}
