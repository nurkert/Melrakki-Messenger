// SPDX-License-Identifier: AGPL-3.0-or-later

/// Records from the name server: TXT for the keys of signatures, MX and SRV for
/// the servers of a domain. Each system is asked by its own function, so whatever the user has set there stays in charge:
/// a VPN, the network of a company or an encrypted resolver.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'questions.dart';
import 'txt_systems.dart';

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
const TxtAnswer noTxtRecords = (state: TxtState.none, records: []);

/// More records under one name are no answer. A key is one.
const mostTxtRecords = 20;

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
}) => askApart(name, limit, _askTxt);

TxtAnswer _askTxt(String name, Duration limit) =>
    askSystem(name, limit, RecordKind.txt);
TxtAnswer _askMx(String name, Duration limit) =>
    askSystem(name, limit, RecordKind.mx);
TxtAnswer _askSrv(String name, Duration limit) =>
    askSystem(name, limit, RecordKind.srv);

/// What is asked for, with its number in the protocol.
enum RecordKind {
  txt(16),

  /// Who takes mail for a domain.
  mx(15),

  /// Where a service of a domain is.
  srv(33);

  const RecordKind(this.number);
  final int number;
}

/// A server that the name server names. [host] is empty where it says that there
/// is none. An MX record has no weight and no port.
typedef NamedServer = ({int order, int weight, int port, String host});

/// [state] also tells "none" from "nobody has answered".
typedef ServerAnswer = ({TxtState state, List<NamedServer> servers});

/// Asks the system for the records of [kind], which is not [RecordKind.txt]. The
/// answer comes at the latest after [limit]. It is mostly not signed, so whoever
/// controls the network can give another one.
Future<ServerAnswer> askForServers(
  String name,
  RecordKind kind, {
  required Duration limit,
}) async {
  final (:state, :records) = await askApart(
    name,
    limit,
    kind == RecordKind.mx ? _askMx : _askSrv,
  ).answer;
  return (state: state, servers: [for (final one in records) readServer(one)]);
}

/// One record, as [readRecords] and [readRecordData] give it.
NamedServer readServer(Uint8List record) {
  final reader = AnswerReader(record);
  return (
    order: reader.number(),
    weight: reader.number(),
    port: reader.number(),
    host: reader.text(),
  );
}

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

/// Reads an answer as name servers send it.
TxtAnswer readTxtAnswer(Uint8List message) =>
    readRecords(message, RecordKind.txt);

TxtAnswer readRecords(Uint8List message, RecordKind kind) {
  final (question, extra) = kind == RecordKind.txt
      ? (Question.txtAnswer, [mostTxtRecords])
      : (Question.serverAnswer, [kind.number, mostTxtRecords]);
  return askAbout(question, message, extraOf(extra), (answer) {
    final reader = AnswerReader(answer);
    return (
      state: TxtState.values[reader.number()],
      records: [
        for (var i = reader.number(); i > 0; i--)
          Uint8List.fromList(reader.bytes()),
      ],
    );
  });
}

/// Reads the data of one record.
Uint8List readRecordData(Uint8List data, RecordKind kind) =>
    kind == RecordKind.txt
    ? readTxtPieces(data)
    : askAbout(
        Question.serverData,
        data,
        extraOf([kind.number]),
        Uint8List.fromList,
      );

Uint8List readTxtPieces(Uint8List data) =>
    askAbout(Question.txtPieces, data, extraOf([]), Uint8List.fromList);
