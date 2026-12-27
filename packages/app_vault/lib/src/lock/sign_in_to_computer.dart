// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Another word each time that somebody signs in to this computer, or null
/// where the system does not say it.
///
/// Signing out can end a program without a word. On Windows that is also what
/// happens when the computer is switched off: with its fast start, the default,
/// the time since the start of the computer then goes on.
String? signInToComputer() {
  if (Platform.isLinux) return Platform.environment['XDG_SESSION_ID'];
  if (!Platform.isWindows) return null;
  final ask = DynamicLibrary.open('advapi32.dll')
      .lookupFunction<
        Int32 Function(
          Pointer<Void>,
          Int32,
          Pointer<Uint32>,
          Uint32,
          Pointer<Uint32>,
        ),
        int Function(Pointer<Void>, int, Pointer<Uint32>, int, Pointer<Uint32>)
      >('GetTokenInformation');
  return using((arena) {
    // TOKEN_STATISTICS: two numbers of 64 bits come first, that of the token
    // and that of the sign-in. Windows gives none of them twice.
    const statistics = 10, size = 56;
    final answer = arena<Uint32>(size ~/ 4);
    final own = Pointer<Void>.fromAddress(-4); // GetCurrentProcessToken()
    if (ask(own, statistics, answer, size, arena<Uint32>()) == 0) return null;
    return '${answer[3]}-${answer[2]}';
  });
}
