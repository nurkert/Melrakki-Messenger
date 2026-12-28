// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Signs in at the simulated bridge and kills itself at one of the requests that
// change something in the chat, before or after the server has it. Started by
// bot_room_test.dart as:
// killed_sign_in <package> <folder> <key> <user> <seed> <point>
// <before or after> <flow>
// Prints the ID of the chat, and "over" if it has no such point.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_vault/testing.dart';
import 'package:http/http.dart' as http;

import 'bot_talk.dart';
import 'homeserver.dart';
import 'storage.dart';

final class _KillingLine extends http.BaseClient {
  _KillingLine(this._left, {required this._isAfter});

  final _inner = http.Client();
  int _left;
  final bool _isAfter;

  static Future<void> _die() {
    Process.killPid(pid, ProcessSignal.sigkill);
    // The signal can take a moment, and nothing else may go on in it: the
    // process could even end as if nothing had happened.
    sleep(const Duration(seconds: 5));
    return Completer<void>().future;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final isPoint =
        (path.contains('/send/') || path.contains('/redact/')) && _left-- == 0;
    if (isPoint && !_isAfter) await _die();
    final response = await _inner.send(request);
    if (isPoint) {
      // The server has answered, so it has it.
      await _die();
    }
    return response;
  }
}

Future<void> main(List<String> arguments) async {
  final [root, folder, key, user, seed, point, side, flow] = arguments;
  await loadLibrary(root: root);
  final storage = Storage(Directory(folder), await testKey(base64Decode(key)));
  final account = await storage.openAccount(
    httpClient: _KillingLine(int.parse(point), isAfter: side == 'after'),
    load: () => loadLibrary(root: root),
  );
  await account.signInAs(user);
  await account.createIdentity();
  final contacting = contactWith(account);
  // The first request can already be the point.
  while (account.sdkClient!.rooms.isEmpty) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  stdout.writeln(account.sdkClient!.rooms.single.id);
  await stdout.flush();
  final contact = await contacting as Contact;
  await goThrough(
    contact.talk.signIn(
      contact.methods.firstWhere((method) => method.id == flow),
    ),
    Entries(int.parse(seed)),
  );
  await contact.talk.close();
  await account.close();
  stdout.writeln('over');
  await stdout.flush();
  exit(0);
}
