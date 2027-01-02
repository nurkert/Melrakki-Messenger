// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';
import 'package:meta/meta.dart';

import '../store/mail_limits.dart';
import 'body_reader.dart';
import 'content_limits.dart';
import 'mail_content.dart';
import 'mail_head.dart';
import 'run_apart.dart';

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
///
/// The answer always comes: one that takes too long is null like one that cannot
/// be read, and never keeps the others away. Whoever writes a mail could
/// otherwise stop all that comes after it.
Future<List<MailHead?>> readHeads(
  List<Uint8List> raw, {
  @visibleForTesting Duration together = ContentLimits.time,
  @visibleForTesting Duration alone = ContentLimits.head,
}) async => [
  for (final (:head, isLate: _) in await readHeadsInTime(
    raw,
    together: together,
    alone: alone,
  ))
    head,
];

/// The same as [readHeads] for whoever stores what it says.
Future<List<HeadInTime>> readHeadsInTime(
  List<Uint8List> raw, {
  Duration together = ContentLimits.time,
  Duration alone = ContentLimits.head,
}) async {
  if (raw.isEmpty) return const [];
  Future<List<MailHead?>?> read(List<Uint8List> some, Duration limit) async {
    final bytes = BytesBuilder(copy: false);
    some.forEach(bytes.add);
    final work = _readAll([for (final one in some) one.length]);
    return (await runApart(bytes.takeBytes(), work, limit)).answer;
  }

  final all = await read(raw, together);
  if (all != null) {
    return [for (final head in all) (head: head, isLate: false)];
  }
  return [
    for (final one in raw)
      switch (await read([one], alone)) {
        null => (head: null, isLate: true),
        final found => (head: found.single, isLate: false),
      },
  ];
}

/// Made here, so that nothing else goes to the other isolate with it.
List<MailHead?> Function(Uint8List) _readAll(List<int> sizes) => (all) {
  MailHead? read(Uint8List one) {
    try {
      return readHeadOnly(one);
    } on Object {
      // Nothing of it may reach a log.
      return null;
    }
  }

  var at = 0;
  return [
    for (final size in sizes) read(Uint8List.sublistView(all, at, at += size)),
  ];
};

/// Whether [raw] is the mail of which the server has sent [head] before. Some
/// servers write the same headers a little differently in the two answers, so
/// beyond the bytes it counts who wrote it, when, and its ID.
Future<bool> isSameMail(Uint8List head, Uint8List raw) async {
  var same = 0;
  while (same < head.length && same < raw.length && head[same] == raw[same]) {
    same++;
  }
  // One without any header is stored as an empty line.
  if (same == head.length || head.length == 2) return true;
  final end = _endOfHead(raw);
  final [one, other] = await readHeads([
    head,
    Uint8List.sublistView(raw, 0, end),
  ]);
  if (one == null || other == null) return false;
  String from(MailHead head) =>
      [for (final person in head.from) person.address].join(' ');
  return one.messageId == other.messageId &&
      from(one) == from(other) &&
      one.date == other.date &&
      (one.messageId != null || one.subject == other.subject);
}

/// Behind the first empty line, as far as one comes soon enough.
int _endOfHead(Uint8List raw) {
  final most = min(raw.length, MailLimits.head);
  for (var i = 0; i + 1 < most; i++) {
    if (raw[i] != 10) continue;
    if (raw[i + 1] == 10) return i + 2;
    if (raw[i + 1] == 13 && i + 2 < most && raw[i + 2] == 10) return i + 3;
  }
  return most;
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

Future<ReadMail?> _apart(
  Uint8List raw,
  ReadMail Function(Uint8List) read,
  Duration limit,
) async {
  final result = await runApart(raw, read, limit);
  return result.isInTime ? result.answer ?? (throw const _Failed()) : null;
}

/// For tests: reads [raw] with [read] instead.
@visibleForTesting
Future<ReadMail?> readApart(
  Uint8List raw,
  ReadMail Function(Uint8List) read,
  Duration limit,
) => _apart(raw, read, limit);
