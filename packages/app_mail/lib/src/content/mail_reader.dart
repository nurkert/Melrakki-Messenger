// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';
import 'package:meta/meta.dart';

import 'body_reader.dart';
import 'content_limits.dart';
import 'mail_content.dart';
import 'mail_head.dart';

/// Reads a mail, on an isolate of its own and with a limit in time.
///
/// [raw] are the bytes as the server has them. The answer always comes: what
/// cannot be read is [SourceOnly], and never an error or an empty mail.
Future<ReadMail> readMail(
  Uint8List raw, {
  Duration limit = ContentLimits.time,
  @visibleForTesting ReadMail Function(Uint8List) read = readContent,
}) async {
  if (raw.length > ContentLimits.mail) {
    return const SourceOnly(SourceReason.tooMuch);
  }
  try {
    return await _apart(raw, read, limit) ??
        const SourceOnly(SourceReason.tookTooLong);
  } on _Failed {
    return const SourceOnly(SourceReason.failed);
  }
}

/// Reads only the headers, of many mails at once. Null where there are none.
/// Each needs the bytes up to its first empty line.
Future<List<MailHead?>> readHeads(List<Uint8List> raw) async {
  final all = [
    for (final one in raw) TransferableTypedData.fromList([one]),
  ];
  return Isolate.run(() {
    MailHead? read(TransferableTypedData one) {
      try {
        return readHeadOnly(one.materialize().asUint8List());
      } on Object {
        // Nothing of it may reach a log.
        return null;
      }
    }

    return [for (final one in all) read(one)];
  });
}

/// The bytes of [file], decoded. [raw] is the mail that [file] was read from.
Future<Uint8List> readFile(Uint8List raw, MailFile file) => decodeFile(
  Uint8List.sublistView(raw, file.start, file.end),
  encoding: file.encoding,
);

/// The same for a part that was loaded alone. [encoding] is that of the
/// [MailFile].
Future<Uint8List> decodeFile(Uint8List body, {required int encoding}) async {
  if (encoding == 0) return Uint8List.fromList(body);
  final sent = TransferableTypedData.fromList([body]);
  final decoded = await Isolate.run(() {
    final bytes = NativeMail(sent.materialize().asUint8List());
    try {
      return TransferableTypedData.fromList([
        bytes.decoded(0, bytes.length, encoding: encoding),
      ]);
    } finally {
      bytes.free();
    }
  });
  return decoded.materialize().asUint8List();
}

/// Opens a mail that is attached to another one. [depth] is how many were
/// opened to get here: 1 for one within the mail of a folder. Beyond
/// [ContentLimits.mails] only its source is shown.
Future<OpenedMail> openMail(
  Uint8List raw,
  MailFile file, {
  required int depth,
}) async {
  final inner = await readFile(raw, file);
  return (
    raw: inner,
    mail: depth > ContentLimits.mails
        ? const SourceOnly(SourceReason.tooMuch)
        : await readMail(inner),
  );
}

final class _Failed implements Exception {
  const _Failed();
}

/// Null after [limit]. Then the isolate ends as soon as it is out of the
/// library, and what it had is freed.
Future<ReadMail?> _apart(
  Uint8List raw,
  ReadMail Function(Uint8List) read,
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
      _work,
      (
        port.sendPort,
        TransferableTypedData.fromList([raw]),
        read,
        room.address,
      ),
      onError: port.sendPort,
      onExit: port.sendPort,
    );
    final result = await done.future.timeout(limit);
    return result is ReadMail ? result : throw const _Failed();
  } on TimeoutException {
    return null;
  } finally {
    // Safe anywhere, because nothing on it makes a finalizer: see [NativeRoom].
    isolate == null ? ended() : isolate.kill(priority: Isolate.immediate);
  }
}

void _work(
  (SendPort, TransferableTypedData, ReadMail Function(Uint8List), int) work,
) {
  final (port, raw, read, room) = work;
  NativeRoom.enter(room);
  Isolate.exit(port, read(raw.materialize().asUint8List()));
}

/// For tests: reads [raw] with [read] instead.
@visibleForTesting
Future<ReadMail?> readApart(
  Uint8List raw,
  ReadMail Function(Uint8List) read,
  Duration limit,
) => _apart(raw, read, limit);
