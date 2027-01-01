// SPDX-License-Identifier: AGPL-3.0-or-later

/// How each system is asked for records. These wait for the answer, so they
/// run on an isolate of their own.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'key_records.dart';
import 'questions.dart';

TxtAnswer askSystem(String name, Duration limit, RecordKind kind) {
  try {
    if (Platform.isMacOS || Platform.isIOS) return _apple(name, limit, kind);
    if (Platform.isAndroid) return _android(name, limit, kind);
    if (Platform.isLinux) return _linux(name, kind);
    if (Platform.isWindows) return _windows(name, kind);
  } on NativeRefusal {
    // An answer that cannot be read.
  } on ArgumentError {
    // This version of the system has no such function.
  }
  return noTxtAnswer;
}

const _internet = 1;

final class _Waiting extends Struct {
  @Int32()
  external int file;
  @Int16()
  external int events;
  @Int16()
  external int returned;
}

/// Whether [file] has something to read before [clock] has reached [limit].
bool _waitFor(int file, Stopwatch clock, Duration limit, Allocator arena) {
  const canRead = 1;
  // A `nfds_t` has 32 bits at Apple and as many as a pointer elsewhere. In a
  // register the small number is the same.
  final poll = DynamicLibrary.process()
      .lookupFunction<
        Int32 Function(Pointer<_Waiting>, UnsignedLong, Int32),
        int Function(Pointer<_Waiting>, int, int)
      >('poll');
  final waiting = arena<_Waiting>();
  waiting.ref
    ..file = file
    ..events = canRead;
  while (true) {
    final left = limit - clock.elapsed;
    if (left <= Duration.zero) return false;
    waiting.ref.returned = 0;
    final count = poll(waiting, 1, left.inMilliseconds + 1);
    if (count > 0) return waiting.ref.returned & canRead != 0;
    // A signal can end it early, so the clock decides.
    if (count < 0) sleep(const Duration(milliseconds: 5));
  }
}

typedef AppleReply = Void Function(
  Pointer<Void> service,
  Uint32 flags,
  Uint32 interface,
  Int32 error,
  Pointer<Utf8> name,
  Uint16 type,
  Uint16 kind,
  Uint16 size,
  Pointer<Uint8> data,
  Uint32 seconds,
  Pointer<Void> context,
);

/// DNSServiceQueryRecord in dns_sd.h. The question ends with the time limit.
TxtAnswer _apple(String name, Duration limit, RecordKind kind) {
  final system = DynamicLibrary.process();
  int Function(Pointer<Void>) function(String name) =>
      system.lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >(name);
  return askApple(
    name,
    limit,
    system.lookupFunction<
      Int32 Function(
        Pointer<Pointer<Void>>,
        Uint32,
        Uint32,
        Pointer<Utf8>,
        Uint16,
        Uint16,
        Pointer<NativeFunction<AppleReply>>,
        Pointer<Void>,
      ),
      AppleQuery
    >('DNSServiceQueryRecord'),
    function('DNSServiceRefSockFD'),
    function('DNSServiceProcessResult'),
    system.lookupFunction<
      Void Function(Pointer<Void>),
      void Function(Pointer<Void>)
    >('DNSServiceRefDeallocate'),
    kind: kind,
  );
}

typedef AppleQuery = int Function(
  Pointer<Pointer<Void>> service,
  int flags,
  int interface,
  Pointer<Utf8> name,
  int type,
  int kind,
  Pointer<NativeFunction<AppleReply>> reply,
  Pointer<Void> context,
);

TxtAnswer askApple(
  String name,
  Duration limit,
  AppleQuery query,
  int Function(Pointer<Void>) fileOf,
  int Function(Pointer<Void>) process,
  void Function(Pointer<Void>) free, {
  RecordKind kind = RecordKind.txt,
}) {
  const moreComing = 0x1, add = 0x2, intermediates = 0x1000;
  const noSuchName = -65538, noSuchRecord = -65554;
  final clock = Stopwatch()..start();
  final found = <Uint8List>[];
  TxtState? state;
  final reply = NativeCallable<AppleReply>.isolateLocal((
    Pointer<Void> _,
    int flags,
    int _,
    int error,
    Pointer<Utf8> _,
    int type,
    int _,
    int size,
    Pointer<Uint8> data,
    int _,
    Pointer<Void> _,
  ) {
    if (error == noSuchName || error == noSuchRecord) {
      state = TxtState.none;
    } else if (error != 0) {
      state = TxtState.noAnswer;
    } else if (type == kind.number && flags & add != 0) {
      if (found.length <= mostTxtRecords) {
        found.add(Uint8List.fromList(data.asTypedList(size)));
      }
      if (flags & moreComing == 0) state = TxtState.found;
    }
    // Everything else only leads there, such as another name for this one.
  });
  try {
    return using((arena) {
      final service = arena<Pointer<Void>>();
      final begun = query(
        service,
        intermediates,
        0,
        name.toNativeUtf8(allocator: arena),
        kind.number,
        _internet,
        reply.nativeFunction,
        nullptr,
      );
      if (begun != 0) return noTxtAnswer;
      try {
        final file = fileOf(service.value);
        while (state == null) {
          if (!_waitFor(file, clock, limit, arena) ||
              process(service.value) != 0) {
            return noTxtAnswer;
          }
        }
      } finally {
        free(service.value);
      }
      return switch (state!) {
        TxtState.none => noTxtRecords,
        TxtState.found when found.length <= mostTxtRecords => (
          state: TxtState.found,
          records: [for (final data in found) readRecordData(data, kind)],
        ),
        _ => noTxtAnswer,
      };
    });
  } finally {
    reply.close();
  }
}

/// The largest answer there is.
const _room = 65535;

/// res_query, which glibc and musl have. The C library ends it by its own times.
TxtAnswer _linux(String name, RecordKind kind) {
  final (library, symbol) = _resolver();
  return askLinux(
    name,
    library.lookupFunction<
      Int32 Function(Pointer<Utf8>, Int32, Int32, Pointer<Uint8>, Int32),
      ResQuery
    >(symbol),
    kind: kind,
  );
}

typedef ResQuery = int Function(
  Pointer<Utf8> name,
  int kind,
  int type,
  Pointer<Uint8> answer,
  int room,
);

TxtAnswer askLinux(
  String name,
  ResQuery query, {
  RecordKind kind = RecordKind.txt,
}) {
  return using((arena) {
    final answer = arena<Uint8>(_room);
    final bytes = answer.asTypedList(_room)..fillRange(0, _room, 0);
    final size = query(
      name.toNativeUtf8(allocator: arena),
      _internet,
      kind.number,
      answer,
      _room,
    );
    if (size > _room) return noTxtAnswer;
    if (size >= 0) {
      return readRecords(Uint8List.sublistView(bytes, 0, size), kind);
    }
    // It says the same for "none" and for "nobody has answered", but the answer
    // of the name server is there if one came. Its first 12 bytes tell.
    const isResponse = 0x80, cut = 0x02, noError = 0, noSuchName = 3;
    final code = bytes[3] & 0x0F;
    return bytes[2] & isResponse != 0 &&
            bytes[2] & cut == 0 &&
            (code == noError || code == noSuchName)
        ? noTxtRecords
        : noTxtAnswer;
  });
}

(DynamicLibrary, String) _resolver() {
  for (final open in [
    () => DynamicLibrary.open('libresolv.so.2'),
    DynamicLibrary.process,
  ]) {
    try {
      final library = open();
      for (final symbol in ['res_query', '__res_query']) {
        if (library.providesSymbol(symbol)) return (library, symbol);
      }
    } on ArgumentError {
      continue;
    }
  }
  throw ArgumentError('no resolver');
}

/// android/multinetwork.h, from Android 10 on.
TxtAnswer _android(String name, Duration limit, RecordKind kind) {
  final system = DynamicLibrary.open('libandroid.so');
  final AndroidQuery query = system
      .lookupFunction<
        Int32 Function(Uint64, Pointer<Utf8>, Int32, Int32, Uint32),
        int Function(int, Pointer<Utf8>, int, int, int)
      >('android_res_nquery');
  final AndroidResult result = system
      .lookupFunction<
        Int32 Function(Int32, Pointer<Int32>, Pointer<Uint8>, Size),
        int Function(int, Pointer<Int32>, Pointer<Uint8>, int)
      >('android_res_nresult');
  final cancel = system
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'android_res_cancel',
      );
  return askAndroid(name, limit, query, result, cancel, kind: kind);
}

typedef AndroidQuery = int Function(
  int network,
  Pointer<Utf8> name,
  int kind,
  int type,
  int flags,
);
typedef AndroidResult = int Function(
  int file,
  Pointer<Int32> code,
  Pointer<Uint8> answer,
  int room,
);

TxtAnswer askAndroid(
  String name,
  Duration limit,
  AndroidQuery query,
  AndroidResult result,
  void Function(int file) cancel, {
  RecordKind kind = RecordKind.txt,
}) {
  final clock = Stopwatch()..start();
  return using((arena) {
    // The network that the app uses by itself.
    const usual = 0;
    final file = query(
      usual,
      name.toNativeUtf8(allocator: arena),
      _internet,
      kind.number,
      0,
    );
    if (file < 0) return noTxtAnswer;
    if (!_waitFor(file, clock, limit, arena)) {
      cancel(file);
      return noTxtAnswer;
    }
    final code = arena<Int32>(), answer = arena<Uint8>(_room);
    // Closes the file as well.
    final size = result(file, code, answer, _room);
    if (size <= 0) return noTxtAnswer;
    return readRecords(answer.asTypedList(size), kind);
  });
}

/// DNS_RECORDW of windns.h on a system with 64 bits, as far as the kinds here have
/// it in common. Behind it lies what is their own.
final class WindowsRecord extends Struct {
  external Pointer<WindowsRecord> next;
  external Pointer<Utf16> name;
  @Uint16()
  external int type;
  @Uint16()
  external int length;
  @Uint32()
  external int flags;
  @Uint32()
  external int seconds;
  @Uint32()
  external int reserved;

  /// Of pieces, in a TXT record. A server has the first half of its name here.
  @Uint32()
  external int count;
}

/// Where in a [WindowsRecord] the pointers to its pieces begin, behind four bytes
/// that are empty.
const windowsPieces = 40;

/// The same for the pointer to the name in an MX or SRV record. The numbers follow
/// it: the order, and for SRV the weight and the port.
const windowsName = 32;

/// DnsQuery_W. Windows ends it by its own times.
TxtAnswer _windows(String name, RecordKind kind) {
  final system = DynamicLibrary.open('dnsapi.dll');
  final query = system
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Uint16,
          Uint32,
          Pointer<Void>,
          Pointer<Pointer<WindowsRecord>>,
          Pointer<Void>,
        ),
        WindowsQuery
      >('DnsQuery_W');
  final free = system
      .lookupFunction<
        Void Function(Pointer<WindowsRecord>, Int32),
        void Function(Pointer<WindowsRecord>, int)
      >('DnsFree');
  return askWindows(name, query, free, kind: kind);
}

typedef WindowsQuery = int Function(
  Pointer<Utf16> name,
  int type,
  int options,
  Pointer<Void> servers,
  Pointer<Pointer<WindowsRecord>> found,
  Pointer<Void> reserved,
);

TxtAnswer askWindows(
  String name,
  WindowsQuery query,
  void Function(Pointer<WindowsRecord> first, int kind) free, {
  RecordKind kind = RecordKind.txt,
}) {
  const noMulticast = 0x800, noNetbios = 0x80, asItIs = 0x1000;
  const noSuchName = 9003, noRecords = 9501, answers = 1, wholeList = 1;
  return using((arena) {
    final first = arena<Pointer<WindowsRecord>>()..value = nullptr;
    final error = query(
      name.toNativeUtf16(allocator: arena),
      kind.number,
      noMulticast | noNetbios | asItIs,
      nullptr,
      first,
      nullptr,
    );
    if (error == noSuchName || error == noRecords) return noTxtRecords;
    if (error != 0) return noTxtAnswer;
    try {
      final records = <Uint8List>[];
      for (var at = first.value; at != nullptr; at = at.ref.next) {
        final record = at.ref;
        // Its section stands in the lowest two bits.
        if (record.type != kind.number || record.flags & 3 != answers) continue;
        if (records.length == mostTxtRecords) return noTxtAnswer;
        if (kind != RecordKind.txt) {
          records.add(_windowsServer(at, kind));
          continue;
        }
        final pieces = (at.cast<Uint8>() + windowsPieces)
            .cast<Pointer<Utf16>>();
        records.add(
          utf8.encode(
            [for (var i = 0; i < record.count; i++) pieces[i].toDartString()]
                .join(),
          ),
        );
      }
      return records.isEmpty
          ? noTxtRecords
          : (state: TxtState.found, records: records);
    } finally {
      free(first.value, wholeList);
    }
  });
}

/// As [readServer] reads it.
Uint8List _windowsServer(Pointer<WindowsRecord> record, RecordKind kind) {
  final name = (record.cast<Uint8>() + windowsName).cast<Pointer<Utf16>>();
  final numbers = (name + 1).cast<Uint16>();
  final text = name.value.toDartString();
  final host = utf8.encode(
    text.endsWith('.') ? text.substring(0, text.length - 1) : text,
  );
  final isService = kind == RecordKind.srv;
  return (BytesBuilder()
        ..add(
          extraOf([
            numbers[0],
            isService ? numbers[1] : 0,
            isService ? numbers[2] : 0,
            host.length,
          ]),
        )
        ..add(host))
      .takeBytes();
}
