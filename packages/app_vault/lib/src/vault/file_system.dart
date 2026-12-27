// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

// What Dart cannot do with files itself.

/// Creates [folder] so that only this user can look into it. On Windows the
/// folder of the user's data has these rights already.
void createPrivateFolder(Directory folder) {
  folder.createSync(recursive: true);
  _restrict(folder.path, 0x1C0); // rwx------
}

/// Creates an empty [file] that only this user can read. The rights come
/// before the content, so nobody else can ever open it with content.
void createPrivateFile(File file) {
  if (file.existsSync()) file.deleteSync();
  file.createSync(exclusive: true);
  _restrict(file.path, 0x180); // rw-------
}

void _restrict(String path, int rights) {
  if (Platform.isWindows) return;
  final change = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Pointer<Utf8>, UnsignedInt),
        int Function(Pointer<Utf8>, int)
      >('chmod');
  using((arena) => change(path.toNativeUtf8(allocator: arena), rights));
  // Some file systems, such as those of a USB stick, have no rights.
  if (FileStat.statSync(path).mode & 0x1FF != rights) {
    throw FileSystemException('others may read it', path);
  }
}

/// Brings the names in [folder] onto the disk, for the case that the power
/// fails. Files are brought there by whoever writes them. Windows has nothing
/// like it.
void flushFolder(Directory folder) {
  if (Platform.isWindows) return;
  final library = DynamicLibrary.process();
  final open = library
      .lookupFunction<
        Int Function(Pointer<Utf8>, Int),
        int Function(Pointer<Utf8>, int)
      >('open');
  final flush = library.lookupFunction<Int Function(Int), int Function(int)>(
    'fsync',
  );
  final close = library.lookupFunction<Int Function(Int), int Function(int)>(
    'close',
  );
  using((arena) {
    final file = open(folder.path.toNativeUtf8(allocator: arena), 0);
    if (file < 0) throw FileSystemException('not opened', folder.path);
    // Some file systems refuse this for folders. The order of the steps still
    // holds there, as after the end of a process.
    flush(file);
    close(file);
  });
}
