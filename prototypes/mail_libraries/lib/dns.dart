// SPDX-License-Identifier: AGPL-3.0-or-later
// Reads TXT records through what the system itself uses, so that a VPN, a company network or
// an encrypted resolver set by the reader stays in charge. No server is chosen here.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// The records, each put together from its pieces. Empty when there are none, null when
/// nobody answered.
Future<List<String>?> lookUpTxt(String name) => Isolate.run(() {
      if (Platform.isMacOS || Platform.isIOS) return _apple(name);
      if (Platform.isLinux) return _glibc(name);
      throw UnsupportedError('Windows has DnsQuery_W, Android from version 10 on android_res_nquery; neither is tried');
    });

/// A TXT record is a row of pieces, each with its length before it.
String? _pieces(Uint8List data) {
  final all = BytesBuilder();
  for (var at = 0; at < data.length;) {
    final end = at + 1 + data[at];
    if (end > data.length) return null;
    all.add(Uint8List.sublistView(data, at + 1, end));
    at = end;
  }
  return latin1.decode(all.takeBytes());
}

typedef _Reply = Void Function(Pointer<Void>, Uint32, Uint32, Int32, Pointer<Utf8>, Uint16, Uint16, Uint16, Pointer<Uint8>, Uint32, Pointer<Void>);

/// DNSServiceQueryRecord of dns_sd.h, which asks mDNSResponder.
List<String>? _apple(String name) {
  const moreComing = 0x1, add = 0x2, intermediates = 0x1000, timeout = 0x10000;
  final system = DynamicLibrary.process();
  final query = system.lookupFunction<
      Int32 Function(Pointer<Pointer<Void>>, Uint32, Uint32, Pointer<Utf8>, Uint16, Uint16, Pointer<NativeFunction<_Reply>>, Pointer<Void>),
      int Function(Pointer<Pointer<Void>>, int, int, Pointer<Utf8>, int, int, Pointer<NativeFunction<_Reply>>, Pointer<Void>)>('DNSServiceQueryRecord');
  final process = system.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('DNSServiceProcessResult');
  final free = system.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('DNSServiceRefDeallocate');
  final found = <String>[];
  var done = false, answered = false;
  final reply = NativeCallable<_Reply>.isolateLocal((Pointer<Void> _, int flags, int _, int error, Pointer<Utf8> _, int type, int _,
      int size, Pointer<Uint8> data, int _, Pointer<Void> _) {
    // -65554: there is no such record.
    answered = error == 0 || error == -65554;
    if (error == 0 && type == 16 && flags & add != 0) {
      if (_pieces(Uint8List.fromList(data.asTypedList(size))) case final text?) found.add(text);
    }
    done = error != 0 || flags & moreComing == 0;
  });
  return using((arena) {
    final service = arena<Pointer<Void>>();
    if (query(service, timeout | intermediates, 0, name.toNativeUtf8(allocator: arena), 16, 1, reply.nativeFunction, nullptr) != 0) return null;
    while (!done) {
      if (process(service.value) != 0) break;
    }
    free(service.value);
    reply.close();
    return answered ? found : null;
  });
}

/// res_query of glibc, with its own reader of the answer.
List<String>? _glibc(String name) {
  final resolver = DynamicLibrary.open('libresolv.so.2');
  final query = resolver.lookupFunction<Int32 Function(Pointer<Utf8>, Int32, Int32, Pointer<Uint8>, Int32),
      int Function(Pointer<Utf8>, int, int, Pointer<Uint8>, int)>('res_query');
  final open = resolver.lookupFunction<Int32 Function(Pointer<Uint8>, Int32, Pointer<Uint8>), int Function(Pointer<Uint8>, int, Pointer<Uint8>)>('ns_initparse');
  final read = resolver.lookupFunction<Int32 Function(Pointer<Uint8>, Int32, Int32, Pointer<Uint8>), int Function(Pointer<Uint8>, int, int, Pointer<Uint8>)>('ns_parserr');
  return using((arena) {
    final answer = arena<Uint8>(65535), message = arena<Uint8>(256), record = arena<Uint8>(2048);
    final size = query(name.toNativeUtf8(allocator: arena), 1, 16, answer, 65535);
    // No record and no answer look the same without the thread's h_errno, which Dart may
    // have lost by now: a real binding needs a line of C for it.
    if (size < 0) return null;
    if (open(answer, size, message) != 0) return null;
    final found = <String>[];
    // Section 1 holds the answers. In ns_rr of a 64-bit system the type is at 1026, the
    // length at 1036 and the pointer to the data at 1040.
    for (var i = 0; read(message, 1, i, record) == 0; i++) {
      if ((record + 1026).cast<Uint16>().value != 16) continue;
      final data = (record + 1040).cast<Pointer<Uint8>>().value.asTypedList((record + 1036).cast<Uint16>().value);
      if (_pieces(Uint8List.fromList(data)) case final text?) found.add(text);
    }
    return found;
  });
}
