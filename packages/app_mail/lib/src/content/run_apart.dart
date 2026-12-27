// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

/// Works on a mail on an isolate of its own. Not in time after [limit]: then the
/// isolate ends as soon as it is out of the library, and what it had is freed.
/// Without an answer although it was in time, [work] has failed, and nothing is
/// said about how: it could hold words of the mail.
Future<({bool isInTime, R? answer})> runApart<R extends Object>(
  Uint8List raw,
  R Function(Uint8List) work,
  Duration limit,
) async {
  final port = ReceivePort();
  final done = Completer<Object?>();
  port.listen((message) {
    if (!done.isCompleted) done.complete(message);
  });
  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(
      _work<R>,
      (port.sendPort, TransferableTypedData.fromList([raw]), work),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    final result = await done.future.timeout(limit);
    return (isInTime: true, answer: result is R ? result : null);
  } on TimeoutException {
    return (isInTime: false, answer: null);
  } finally {
    isolate?.kill(priority: Isolate.immediate);
    port.close();
  }
}

void _work<R extends Object>(
  (SendPort, TransferableTypedData, R Function(Uint8List)) work,
) {
  final (port, raw, read) = work;
  Isolate.exit(port, read(raw.materialize().asUint8List()));
}
