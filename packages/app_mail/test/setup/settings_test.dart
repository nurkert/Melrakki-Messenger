// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/setup/published_settings.dart';
import 'package:app_mail/src/store/mail_passwords.dart';
import 'package:app_mail/src/sync/folder_names.dart';
import 'package:app_mail/src/sync/signal.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart' show silentKeys;
import '../support/mail_storage.dart';

const _published = '''
<?xml version="1.0"?>
<clientConfig version="1.1"><emailProvider id="example.org">
  <incomingServer type="pop3"><hostname>pop.example.org</hostname><port>995</port>
    <socketType>SSL</socketType></incomingServer>
  <incomingServer type="imap"><hostname>plain.example.org</hostname><port>143</port>
    <socketType>plain</socketType></incomingServer>
  <incomingServer type="imap"><hostname>late.example.org</hostname><port>143</port>
    <socketType>STARTTLS</socketType><username>%EMAILADDRESS%</username></incomingServer>
  <incomingServer type="imap"><hostname>imap.%EMAILDOMAIN%</hostname><port>993</port>
    <socketType>SSL</socketType><authentication>password-cleartext</authentication>
    <username>%EMAILLOCALPART%</username></incomingServer>
  <outgoingServer type="smtp"><hostname>smtp.example.org</hostname><port>587</port>
    <socketType>STARTTLS</socketType></outgoingServer>
</emailProvider></clientConfig>''';

void main() {
  const address = 'anna@example.org';

  group('published settings', () {
    test('the best of those with encryption count', () {
      final found = readSettings(_published, address)!;
      expect(found.userName, 'anna');
      expect(
        found.incoming,
        MailServer(
          host: 'imap.example.org',
          port: 993,
          security: TransportSecurity.tls,
        ),
      );
      expect(found.outgoing.security, TransportSecurity.startTls);
    });

    test('what is broken, without encryption or an odd name is none', () {
      for (final (from, to) in [
        ('<clientConfig', '<<'),
        ('<port>587</port>', '<port>x</port>'),
        ('smtp.example.org', '127.0.0.1'),
        ('smtp.example.org', 'localhost'),
        ('smtp.example.org', 'a b'),
        ('<hostname>smtp.example.org</hostname>', ''),
        (
          '>587</port>\n    <socketType>STARTTLS',
          '>25</port><socketType>plain',
        ),
        ('type="smtp"', ''),
      ]) {
        final text = _published.replaceFirst(from, to);
        expect(text, isNot(_published));
        expect(readSettings(text, address), isNull, reason: to);
      }
      expect(readSettings('<a>' * 20000, address), isNull);
      // Such a server takes only a sign-in on a page.
      expect(
        readSettings(
          _published.replaceFirst(
            '</socketType></outgoingServer>',
            '</socketType><authentication>OAuth2</authentication></outgoingServer>',
          ),
          address,
        ),
        isNull,
      );
    });

    test('an address without encryption is not asked', () async {
      expect(await fetchSettings(Uri.parse('http://127.0.0.1:1/')), isNull);
      expect(await fetchSettings(Uri.parse('https://127.0.0.1:1/')), isNull);
    });
  });

  group('the desk proposes', () {
    late MailStorage storage;
    late VaultMailDesk desk;
    final asked = <Uri>[];
    String? answer;

    setUp(() async {
      asked.clear();
      answer = null;
      storage = await MailStorage.temporary();
      addTearDown(storage.dispose);
      desk = await VaultMailDesk.open(
        databases: storage,
        profile: const PersonalProfile(),
        keys: silentKeys(),
        fetch: (address) async {
          asked.add(address);
          return answer;
        },
      );
      addTearDown(desk.close);
    });

    test('what the app knows, without asking anybody', () async {
      final [found] = await desk.proposeSettings(
        'Anna@GMail.com',
        asksProvider: true,
      );
      expect(found.source, MailSettingsSource.builtIn);
      expect(found.needsAppPassword, isTrue);
      expect(found.help!.isScheme('https'), isTrue);
      expect(found.settings.incoming.host, 'imap.gmail.com');
      expect(asked, isEmpty);
    });

    test('a guess, unless the provider may be asked', () async {
      final [guess] = await desk.proposeSettings(address);
      expect(guess.source, MailSettingsSource.guess);
      expect(asked, isEmpty);

      expect(
        await desk.proposeSettings(address, asksProvider: true),
        hasLength(1),
      );
      expect(asked.map((one) => '$one'), [
        'https://autoconfig.example.org/mail/config-v1.1.xml',
        'https://example.org/.well-known/autoconfig/mail/config-v1.1.xml',
      ]);
      answer = _published;
      final found = await desk.proposeSettings(address, asksProvider: true);
      expect(found.map((one) => one.source), [
        MailSettingsSource.provider, MailSettingsSource.guess, //
      ]);
      // A domain of one's own at a large provider.
      answer = _published.replaceFirst('imap.%EMAILDOMAIN%', 'imap.gmail.com');
      expect(
        (await desk.proposeSettings(
          address,
          asksProvider: true,
        )).first.needsAppPassword,
        isTrue,
      );
    });

    test('nothing for what is no address, or takes no password', () async {
      for (final (address, failure) in [
        ('anna', MailFailure.invalidAddress),
        ('änna@example.org', MailFailure.invalidAddress),
        ('anna@outlook.com', MailFailure.passwordNotTaken),
      ]) {
        await expectLater(
          desk.proposeSettings(address),
          throwsA(
            isA<MailException>().having((e) => e.failure, 'why', failure),
          ),
        );
      }
    });
  });

  test(
    'a password is kept, changed and forgotten, and only in the vault',
    () async {
      final storage = await MailStorage.temporary();
      addTearDown(storage.dispose);
      final passwords = await MailPasswords.open(storage);
      await passwords.keep('a', 'Marker7391');
      await passwords.keep('a', 'Marker7392');
      await passwords.keep('b', 'other');
      expect(await passwords.of('a'), 'Marker7392');
      await passwords.forget('a');
      expect(await passwords.of('a'), isNull);
      expect(await passwords.of('b'), 'other');
      await expectLater(
        passwords.keep('a', ''),
        throwsA(isA<AccountException>()),
      );
    },
  );

  test('nothing of a former password stays in its file', () async {
    final storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final passwords = await MailPasswords.open(storage);
    bool isThere(String text) => storage.directory
        .listSync()
        .whereType<File>()
        .any((file) => latin1.decode(file.readAsBytesSync()).contains(text));
    await passwords.keep('a', 'Marker7391');
    expect(isThere('Marker7391'), isTrue);
    await passwords.keep('a', 'Marker7392');
    expect(isThere('Marker7391'), isFalse);
    await passwords.forget('a');
    expect(isThere('Marker7392'), isFalse);
  });

  test('folders without a role get one by their usual names', () {
    ListedFolder folder(String path, {FolderRole? role, bool canOpen = true}) =>
        ListedFolder(path: path, delimiter: '.', role: role, canOpen: canOpen);
    final found = withUsualRoles([
      folder('INBOX', role: FolderRole.inbox),
      folder('INBOX.Sent'),
      folder('Gel&APY-scht'),
      folder('Archive', canOpen: false),
      folder('Old.Drafts'),
      folder('Spam'),
      folder('Bulk', role: FolderRole.junk),
    ]);
    expect(
      {for (final one in found) one.path: one.role},
      {
        'INBOX': FolderRole.inbox, 'INBOX.Sent': FolderRole.sent, //
        'Gel&APY-scht': FolderRole.trash, 'Archive': null, 'Old.Drafts': null,
        'Spam': null, 'Bulk': FolderRole.junk,
      },
    );
  });

  test('a signal is kept until somebody waits, and given to one', () async {
    final signal = Signal()..give();
    await signal.wait();
    var isOver = false;
    final waiting = signal.wait().then((_) => isOver = true);
    await Future<void>.delayed(Duration.zero);
    expect(isOver, isFalse);
    signal.release();
    await waiting;
    signal.release();
    await signal.wait(const Duration(milliseconds: 1));
  });
}
