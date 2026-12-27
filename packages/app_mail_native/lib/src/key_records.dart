// SPDX-License-Identifier: AGPL-3.0-or-later

/// TXT records from the name server, for the keys of signatures. Each system is
/// asked by its own function, so whatever the user has set there stays in charge:
/// a VPN, the network of a company or an encrypted resolver.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'questions.dart';

enum TxtState {
  found,

  /// The name server says that there is none.
  none,

  /// Nobody has answered, or not in a way that can be read. It can be asked again.
  noAnswer,
}

/// Each record is put together from its pieces.
typedef TxtAnswer = ({TxtState state, List<Uint8List> records});

const TxtAnswer noTxtAnswer = (state: TxtState.noAnswer, records: []);
const TxtAnswer _none = (state: TxtState.none, records: []);

/// More records under one name are no answer. A key is one.
const _most = 20;

final _name = RegExp(r'^(?=.{1,253}\.$)([A-Za-z0-9_-]{1,63}\.){2,}$');

/// Whether [name] can be asked for: letters, digits, `-` and `_`, with a dot at
/// its end. Everything else would mean something to one system or another.
bool isTxtName(String name) => _name.hasMatch(name);

/// Asks the system for the TXT records of [name]. The answer always comes, at the
/// latest after [limit]. [done] ends when the system has let go of the question,
/// which can be later: on Linux and Windows nobody can take it back.
({Future<TxtAnswer> answer, Future<void> done}) askForTxt(
  String name, {
  required Duration limit,
}) => askApart(name, limit, _ask);

/// The same with [ask] instead of the system, for tests.
({Future<TxtAnswer> answer, Future<void> done}) askApart(
  String name,
  Duration limit,
  TxtAnswer Function(String name, Duration limit) ask,
) {
  if (!isTxtName(name)) {
    return (answer: Future.value(noTxtAnswer), done: Future.value());
  }
  final port = ReceivePort();
  final answer = Completer<TxtAnswer>(), done = Completer<void>();
  void tell(TxtAnswer said) {
    if (!answer.isCompleted) answer.complete(said);
  }

  final clock = Timer(limit, () => tell(noTxtAnswer));
  port.listen((message) {
    if (message is TxtAnswer) return tell(message);
    // The end of the isolate, or its error.
    tell(noTxtAnswer);
    clock.cancel();
    port.close();
    if (!done.isCompleted) done.complete();
  });
  unawaited(
    Isolate.spawn(
      _work,
      (port.sendPort, name, limit, ask),
      onExit: port.sendPort,
      onError: port.sendPort,
      debugName: 'key record',
    ).then<void>((_) {}, onError: (Object _) => port.sendPort.send(null)),
  );
  return (answer: answer.future, done: done.future);
}

void _work(
  (SendPort, String, Duration, TxtAnswer Function(String, Duration)) work,
) {
  final (port, name, limit, ask) = work;
  port.send(ask(name, limit));
}

TxtAnswer _ask(String name, Duration limit) {
  try {
    if (Platform.isMacOS || Platform.isIOS) return _apple(name, limit);
    if (Platform.isAndroid) return _android(name, limit);
    if (Platform.isLinux) return _linux(name);
    if (Platform.isWindows) return _windows(name);
  } on NativeRefusal {
    // An answer that cannot be read.
  } on ArgumentError {
    // This version of the system has no such function.
  }
  return noTxtAnswer;
}

/// Reads an answer as name servers send it.
TxtAnswer readTxtAnswer(Uint8List message) =>
    askAbout(Question.txtAnswer, message, extraOf([_most]), (answer) {
      final reader = AnswerReader(answer);
      return (
        state: TxtState.values[reader.number()],
        records: [
          for (var i = reader.number(); i > 0; i--)
            Uint8List.fromList(reader.bytes()),
        ],
      );
    });

/// Reads the data of one record.
Uint8List readTxtPieces(Uint8List data) =>
    askAbout(Question.txtPieces, data, extraOf([]), Uint8List.fromList);

const _txt = 16, _internet = 1;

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

typedef _AppleReply = Void Function(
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
TxtAnswer _apple(String name, Duration limit) {
  const moreComing = 0x1, add = 0x2, intermediates = 0x1000;
  const noSuchName = -65538, noSuchRecord = -65554;
  final system = DynamicLibrary.process();
  final query = system
      .lookupFunction<
        Int32 Function(
          Pointer<Pointer<Void>>,
          Uint32,
          Uint32,
          Pointer<Utf8>,
          Uint16,
          Uint16,
          Pointer<NativeFunction<_AppleReply>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Pointer<Void>>,
          int,
          int,
          Pointer<Utf8>,
          int,
          int,
          Pointer<NativeFunction<_AppleReply>>,
          Pointer<Void>,
        )
      >('DNSServiceQueryRecord');
  final fileOf = system
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('DNSServiceRefSockFD');
  final process = system
      .lookupFunction<
        Int32 Function(Pointer<Void>),
        int Function(Pointer<Void>)
      >('DNSServiceProcessResult');
  final free = system
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('DNSServiceRefDeallocate');

  final clock = Stopwatch()..start();
  final found = <Uint8List>[];
  TxtState? state;
  final reply = NativeCallable<_AppleReply>.isolateLocal((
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
    } else if (type == _txt && flags & add != 0) {
      if (found.length <= _most) {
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
        _txt,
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
        TxtState.none => _none,
        TxtState.found when found.length <= _most => (
          state: TxtState.found,
          records: [for (final data in found) readTxtPieces(data)],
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
TxtAnswer _linux(String name) {
  final (library, symbol) = _resolver();
  final query = library
      .lookupFunction<
        Int32 Function(Pointer<Utf8>, Int32, Int32, Pointer<Uint8>, Int32),
        int Function(Pointer<Utf8>, int, int, Pointer<Uint8>, int)
      >(symbol);
  return using((arena) {
    final answer = arena<Uint8>(_room);
    final bytes = answer.asTypedList(_room)..fillRange(0, _room, 0);
    final size = query(
      name.toNativeUtf8(allocator: arena),
      _internet,
      _txt,
      answer,
      _room,
    );
    if (size > _room) return noTxtAnswer;
    if (size >= 0) return readTxtAnswer(Uint8List.sublistView(bytes, 0, size));
    // It says the same for "none" and for "nobody has answered", but the answer
    // of the name server is there if one came. Its first 12 bytes tell.
    const isResponse = 0x80, cut = 0x02, noError = 0, noSuchName = 3;
    final code = bytes[3] & 0x0F;
    return bytes[2] & isResponse != 0 &&
            bytes[2] & cut == 0 &&
            (code == noError || code == noSuchName)
        ? _none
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
TxtAnswer _android(String name, Duration limit) {
  final system = DynamicLibrary.open('libandroid.so');
  final query = system
      .lookupFunction<
        Int32 Function(Uint64, Pointer<Utf8>, Int32, Int32, Uint32),
        int Function(int, Pointer<Utf8>, int, int, int)
      >('android_res_nquery');
  final result = system
      .lookupFunction<
        Int32 Function(Int32, Pointer<Int32>, Pointer<Uint8>, Size),
        int Function(int, Pointer<Int32>, Pointer<Uint8>, int)
      >('android_res_nresult');
  final cancel = system
      .lookupFunction<Void Function(Int32), void Function(int)>(
        'android_res_cancel',
      );
  final clock = Stopwatch()..start();
  return using((arena) {
    // The network that the app uses by itself.
    const usual = 0;
    final file = query(
      usual,
      name.toNativeUtf8(allocator: arena),
      _internet,
      _txt,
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
    return readTxtAnswer(answer.asTypedList(size));
  });
}

/// DNS_RECORDW of windns.h on a system with 64 bits, as far as a TXT record goes.
final class _WindowsRecord extends Struct {
  external Pointer<_WindowsRecord> next;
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
  @Uint32()
  external int count;
}

/// Where in a [_WindowsRecord] the pointers to its pieces begin, behind four bytes
/// that are empty.
const _windowsPieces = 40;

/// DnsQuery_W. Windows ends it by its own times.
TxtAnswer _windows(String name) {
  const noMulticast = 0x800, noNetbios = 0x80, asItIs = 0x1000;
  const noSuchName = 9003, noRecords = 9501, answers = 1, wholeList = 1;
  final system = DynamicLibrary.open('dnsapi.dll');
  final query = system
      .lookupFunction<
        Int32 Function(
          Pointer<Utf16>,
          Uint16,
          Uint32,
          Pointer<Void>,
          Pointer<Pointer<_WindowsRecord>>,
          Pointer<Void>,
        ),
        int Function(
          Pointer<Utf16>,
          int,
          int,
          Pointer<Void>,
          Pointer<Pointer<_WindowsRecord>>,
          Pointer<Void>,
        )
      >('DnsQuery_W');
  final free = system
      .lookupFunction<
        Void Function(Pointer<_WindowsRecord>, Int32),
        void Function(Pointer<_WindowsRecord>, int)
      >('DnsFree');
  return using((arena) {
    final first = arena<Pointer<_WindowsRecord>>()..value = nullptr;
    final error = query(
      name.toNativeUtf16(allocator: arena),
      _txt,
      noMulticast | noNetbios | asItIs,
      nullptr,
      first,
      nullptr,
    );
    if (error == noSuchName || error == noRecords) return _none;
    if (error != 0) return noTxtAnswer;
    try {
      final records = <Uint8List>[];
      for (var at = first.value; at != nullptr; at = at.ref.next) {
        final record = at.ref;
        // Its section stands in the lowest two bits.
        if (record.type != _txt || record.flags & 3 != answers) continue;
        if (records.length == _most) return noTxtAnswer;
        final pieces = (at.cast<Uint8>() + _windowsPieces)
            .cast<Pointer<Utf16>>();
        records.add(
          utf8.encode(
            [for (var i = 0; i < record.count; i++) pieces[i].toDartString()]
                .join(),
          ),
        );
      }
      return records.isEmpty
          ? _none
          : (state: TxtState.found, records: records);
    } finally {
      free(first.value, wholeList);
    }
  });
}
