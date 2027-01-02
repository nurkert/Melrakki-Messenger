// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A server that does not take the password any more, while another connection of
// the same account is still on its way. Needs sh tool/with_mail_server.sh.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }

  test(
    'the one that is ended by it does not hide what the user has to do',
    () async {
      final user = someone('stopped');
      final storage = await MailStorage.temporary(isPlain: true);
      addTearDown(storage.dispose);
      final proxy = await Fault.open({'to': 'imaps'});
      addTearDown(proxy.shut);
      var desk = await openDesk(storage);
      addTearDown(() => desk.close());
      await desk.addAccount(
        address: user,
        password: password,
        settings: settingsOf(user, incoming: serverAt(proxy.port)),
        confirmed: typedHere,
      );
      await comes(
        'the first round',
        () =>
            desk.accounts.single.state == MailAccountState.online &&
            !desk.accounts.single.isFirstSync,
      );
      await desk.close();
      await storage.closeAll();
      await proxy.change({
        'greeting': '* OK hello\r\n',
        'script': [
          ['CAPABILITY', '* CAPABILITY IMAP4rev1 AUTH=PLAIN\r\n{tag} OK\r\n'],
          ['LOGIN|AUTHENTICATE', '{tag} NO [AUTHENTICATIONFAILED] no\r\n'],
          ['', '{tag} OK\r\n'],
        ],
      });
      // The connection of the inbox is the first one. It gets no answer before the
      // other one is refused.
      var dialled = 0;
      desk = await openDesk(
        storage,
        dial: (host, port) async => dialled++ == 0
            ? ConnectionTask.fromSocket(Completer<Socket>().future, () {})
            : await Socket.startConnect(host, port),
      );
      await comes(
        'the word about the password',
        () => desk.accounts.single.problem == MailFailure.wrongPassword,
      );
      expect(dialled, 2);
      await staysSo(
        () => (desk.accounts.single.state, desk.accounts.single.problem),
        (MailAccountState.stopped, MailFailure.wrongPassword),
        time: const Duration(seconds: 1),
      );
    },
  );
}
