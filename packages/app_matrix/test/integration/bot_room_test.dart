// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bot_talk.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/test_accounts.dart';

void main() {
  if (Platform.environment['SIMULATED_BRIDGE'] == null) {
    test('the chat with a real bot', () {}, skip: 'SIMULATED_BRIDGE is not set');
    return;
  }
  final accounts = TestAccounts();
  late Meddler line;

  Future<MatrixAccount> signedIn(String prefix) async {
    line = Meddler();
    final account = await accounts.signIn(await register(prefix), line: line);
    await account.createIdentity();
    return account;
  }

  test('the first contact', () async {
    final account = await signedIn('contact');
    final watch = Stopwatch()..start();
    final contact = await contactWith(account);
    print('${watch.elapsedMilliseconds} ms $contact ${contact is NoContact ? contact.problem : ''}');
    contact as Contact;
    expect(contact.greeting!.serviceName.value, 'Example');
    expect(contact.accounts.logins, isEmpty);
    expect(contact.methods, hasLength(10));
    expect(account.chats, isEmpty);
    await contact.talk.close();
  });
}
