// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart' show NativeRoom;

/// Works on a mail on an isolate of its own. Not in time after [limit]: then the
/// isolate ends as soon as it is out of the library, and what it had is freed.
/// [work] must make no finalizer, see [NativeRoom].
/// Without an answer although it was in time, [work] has failed, and nothing is
/// said about how: it could hold words of the mail.
Future<({bool isInTime, R? answer})> runApart<R extends Object>(
  Uint8List raw,
  R Function(Uint8List) work,
  Duration limit,
) async {
  final room = NativeRoom();
  final port = ReceivePort();
  final done = Completer<Object?>();
  void ended() {
    port.close();
    room.close();
  }

  port.listen((message) {
    if (!done.isCompleted) done.complete(message);
    // The last message of an isolate, also of one that was ended. Until then it
    // may still be in the library.
    if (message == null) ended();
  });
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _work<R>,
      (
        port.sendPort,
        TransferableTypedData.fromList([raw]),
        work,
        room.address,
      ),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    final result = await done.future.timeout(limit);
    // An error comes as a list, which can be an R too.
    return (isInTime: true, answer: result is (R,) ? result.$1 : null);
  } on TimeoutException {
    return (isInTime: false, answer: null);
  } finally {
    // Safe anywhere, because nothing on it makes a finalizer.
    isolate == null ? ended() : isolate.kill(priority: Isolate.immediate);
  }
}

void _work<R extends Object>(
  (SendPort, TransferableTypedData, R Function(Uint8List), int) work,
) {
  final (port, raw, read, room) = work;
  NativeRoom.enter(room);
  Isolate.exit(port, (read(raw.materialize().asUint8List()),));
}
