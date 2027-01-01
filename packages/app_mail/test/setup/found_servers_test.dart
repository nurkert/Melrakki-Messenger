// SPDX-License-Identifier: AGPL-3.0-or-later
// An account that is added with nothing but address and password, against real
// servers and such that misbehave. Every host is this computer: what a name leads
// to stands in [_Net].
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/setup/server_search.dart';
import 'package:app_mail/src/store/known_servers.dart';
import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

const _marker = 'Marker7391';
const _quick = SearchTimes(
  server: Duration(seconds: 3),
  records: Duration(seconds: 2),
  website: Duration(seconds: 2),
  patience: Duration(seconds: 1),
  whole: Duration(seconds: 10),
);

const _imapGreeting = '* OK hello\r\n';
const _smtpGreeting = '220 hello\r\n';

/// An IMAP server that only says what it can, and takes [taken] as a name.
Map<String, Object?> _imap(String tls, {String can = '', String? taken}) => {
  'tls': tls,
  'greeting': _imapGreeting,
  'script': [
    [r'^\S+ CAPABILITY', '* CAPABILITY IMAP4rev1 $can\r\n{tag} OK done\r\n'],
    if (taken != null) ['LOGIN "$taken"', '{tag} OK signed in\r\n'],
    ['LOGIN', '{tag} NO [AUTHENTICATIONFAILED] wrong\r\n'],
    ['.', '{tag} OK done\r\n'],
  ],
};

/// The same for SMTP. AUTH PLAIN has the name and the password in base64.
Map<String, Object?> _smtp(
  String tls, {
  String auth = '250 AUTH PLAIN',
  String? taken,
}) => {
  'tls': tls,
  'greeting': _smtpGreeting,
  'script': [
    ['^EHLO', '250-hello\r\n$auth\r\n'],
    if (taken != null)
      [
        RegExp.escape(
          base64.encode(utf8.encode('$taken\u0000$taken\u0000$password')),
        ),
        '235 2.7.0 fine\r\n',
      ],
    ['^AUTH', '535 5.7.8 wrong\r\n'],
    ['.', '250 fine\r\n'],
  ],
};

/// Which port of this computer a name and a port lead to. Names that are not here
/// do not exist.
final class _Net {
  final _ports = <String, int>{};
  final silent = <String>{}, refused = <String>{};
  final dialled = <String>[];
  final faults = <Fault>[];

  Future<Fault> open(List<String> places, Map<String, Object?> plan) async {
    final fault = await Fault.open(plan);
    addTearDown(fault.shut);
    faults.add(fault);
    for (final place in places) {
      _ports[place] = fault.port;
    }
    return fault;
  }

  Future<ConnectionTask<Socket>> dial(String host, int port) async {
    final place = '$host:$port';
    dialled.add(place);
    if (host == 'localhost') return Socket.startConnect(host, port);
    if (silent.contains(place)) {
      // As if every packet were dropped.
      final never = Completer<Socket>();
      return ConnectionTask.fromSocket(never.future, () {});
    }
    final at = _ports[place];
    final exists =
        at != null ||
        [
          ..._ports.keys,
          ...refused,
          ...silent,
        ].any((one) => one.startsWith('$host:'));
    if (!exists) throw const SocketException('Failed host lookup: nobody');
    if (at == null) throw const SocketException('Connection refused');
    return Socket.startConnect('127.0.0.1', at);
  }

  /// Everything that any server has heard.
  Future<String> heard() async => [
    for (final fault in faults)
      for (final one in await fault.records()) one['heard'],
  ].join('\n');
}

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  late MailStorage storage;
  late VaultMailDesk desk;
  late _Net net;
  late String user;
  final records = <String, List<NamedServer>>{};
  final website = <String, String>{};
  Duration? slowNames;

  Future<VaultMailDesk> opened() => openDesk(
    storage,
    dial: net.dial,
    searchTimes: _quick,
    records: (name, kind, {required limit}) async {
      if (slowNames case final time?) {
        await Future<void>.delayed(time < limit ? time : limit);
        if (time > limit) {
          return (state: TxtState.noAnswer, servers: const <NamedServer>[]);
        }
      }
      final found = records[name] ?? const [];
      return (
        state: found.isEmpty ? TxtState.none : TxtState.found,
        servers: found,
      );
    },
    fetch: (address) async => website['$address'],
  );

  setUp(() async {
    records.clear();
    website.clear();
    slowNames = null;
    net = _Net();
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    desk = await opened();
    addTearDown(() => desk.close());
    user = someone('anna');
  });

  String shown(MailServersFound found) => [
    for (final one in [found.incoming, found.outgoing])
      one.server == null
          ? '${one.host} ${one.failure?.name}'
          : '${one.host}:${one.server!.port} ${one.server!.security.name}',
  ].join(', ');

  Future<String?> failure(Future<Object?> work) async {
    try {
      await work;
      return null;
    } on MailException catch (error) {
      return error.failure.name;
    }
  }

  /// The one from the plan: nothing is published, one machine has several names
  /// and the certificate not all of them, and the domain itself is silent.
  Future<void> university() async {
    await net.open(
      ['imap.example.org:993', 'mail.example.org:993'],
      {'to': 'imaps', 'tls': 'names:imap.example.org'},
    );
    net._ports['mail.example.org:587'] = server('SMTP').port;
    for (final name in ['mail', 'smtp']) {
      net.refused.add('$name.example.org:465');
    }
    for (final port in [993, 143, 465, 587]) {
      net.silent.add('example.org:$port');
    }
  }

  test('nothing is published, and address and password are enough', () async {
    await university();
    final clock = Stopwatch()..start();
    final found = await desk.findServers(user);
    printOnFailure('${clock.elapsed}');
    expect(
      shown(found),
      'imap.example.org:993 tls, mail.example.org:587 startTls',
    );
    expect(found.strangers, isEmpty);
    // Until here nobody has heard who it is.
    expect(await net.heard(), isNot(contains('anna')));
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: found.settings!,
    );
    await comes(
      'the connection',
      () => desk.accounts.single.state == MailAccountState.online,
    );
    expect(account.settings!.userName, user);

    // The next one there needs no search, also after this one was removed.
    await desk.removeAccount(account.id);
    await desk.close();
    desk = await opened();
    net.dialled.clear();
    final again = await desk.findServers(someone('ben'));
    expect(again.source, MailSettingsSource.remembered);
    expect(shown(again), shown(found));
    expect(net.dialled.toSet(), {
      'imap.example.org:993', 'mail.example.org:587', //
    });
  });

  test(
    'a certificate for another name of the same owner leads there',
    () async {
      await net.open(
        ['mail.example.org:993', 'in.example.org:993'],
        {'to': 'imaps', 'tls': 'names:in.example.org,www.example.org'},
      );
      await net.open(
        ['mail.example.org:465'],
        {'to': 'smtps', 'tls': 'names:*.example.org'},
      );
      final found = await desk.findServers(user);
      expect(shown(found), 'in.example.org:993 tls, mail.example.org:465 tls');
    },
  );

  test('one of a stranger is refused, and nothing is said to it', () async {
    final bad = await net.open([
      'mail.example.org:993', 'mail.example.org:465', //
    ], _imap('names:srv7.example.net', taken: user));
    final found = await desk.findServers(user);
    expect(
      shown(found),
      'mail.example.org wrongName, mail.example.org wrongName',
    );
    expect(found.incoming.otherName, 'srv7.example.net');
    expect(found.settings, isNull);
    // Whoever insists gets no further.
    expect(
      await failure(
        desk.addAccount(
          address: user,
          password: _marker,
          settings: MailSettings(
            incoming: MailServer(
              host: 'mail.example.org',
              port: 993,
              security: TransportSecurity.tls,
            ),
            outgoing: server('SMTPS'),
          ),
          confirmed: typedHere,
        ),
      ),
      'badCertificate',
    );
    expect([
      for (final one in await bad.records()) one['received'],
    ], everyElement(0));
  });

  for (final kind in ['expired', 'stranger']) {
    test('a certificate that does not hold, $kind', () async {
      final bad = await net.open(['imap.example.org:993'], _imap(kind));
      final found = await desk.findServers(user);
      // Those of the test are for other names as well, where that can be told.
      expect(
        found.incoming.failure,
        kind == 'expired' ? MailFailure.badCertificate : MailFailure.wrongName,
      );
      expect([
        for (final one in await bad.records()) one['received'],
      ], everyElement(0));
    });
  }

  test('only STARTTLS is there', () async {
    net._ports['mail.example.org:143'] = server('IMAP').port;
    net._ports['mail.example.org:587'] = server('SMTP').port;
    final found = await desk.findServers(user);
    expect(
      shown(found),
      'mail.example.org:143 startTls, mail.example.org:587 startTls',
    );
    await desk.addAccount(
      address: user,
      password: password,
      settings: found.settings!,
    );
    expect(desk.accounts, hasLength(1));
  });

  test('somebody takes the encryption away', () async {
    final imap = await net.open(
      ['imap.example.org:143'],
      {
        'tls': null,
        'greeting': _imapGreeting,
        'script': [
          ['STARTTLS', '{tag} BAD unknown\r\n'],
          ['.', '{tag} OK done\r\n'],
        ],
      },
    );
    final smtp = await net.open(
      ['smtp.example.org:587'],
      {
        'tls': null,
        'greeting': _smtpGreeting,
        'script': [
          ['^EHLO', '250-hello\r\n250 AUTH PLAIN\r\n'],
          ['.', '502 unknown\r\n'],
        ],
      },
    );
    final found = await desk.findServers(user);
    expect(
      shown(found),
      'imap.example.org notEncrypted, smtp.example.org notEncrypted',
    );
    expect((await imap.records()).single['heard'], 's STARTTLS\r\n');
    expect(
      (await smtp.records()).single['heard'],
      'EHLO [127.0.0.1]\r\nSTARTTLS\r\n',
    );
  });

  test('ports that are refused, and ports that are silent', () async {
    net.refused.addAll(['imap.example.org:993', 'smtp.example.org:465']);
    var found = await desk.findServers(user);
    expect(found.failure, MailFailure.portsBlocked);
    net.silent.addAll([
      for (final name in ['imap', 'mail', 'smtp'])
        for (final port in [993, 143, 465, 587]) '$name.example.org:$port',
    ]);
    final clock = Stopwatch()..start();
    found = await desk.findServers(user);
    expect(found.failure, MailFailure.portsBlocked);
    expect(found.incoming.failure, MailFailure.noConnection);
    expect(clock.elapsed, lessThan(const Duration(seconds: 30)));
    // A server that takes the connection and never says a word.
    await net.open(
      ['imap.example.org:993'],
      {
        'greeting': <Object>[],
        'tls': 'names:imap.example.org',
        'script': <Object>[],
      },
    );
    net.silent.clear();
    found = await desk.findServers(user);
    expect(found.incoming.failure, MailFailure.noConnection);
  });

  test('a slow name server holds nobody up', () async {
    await university();
    slowNames = const Duration(hours: 1);
    final found = await desk.findServers(user);
    expect(found.source, MailSettingsSource.guess);
    expect(found.settings, isNotNull);
  });

  test('the name server names a stranger: one question before', () async {
    await net.open(
      ['mail.example.net:993'],
      {'to': 'imaps', 'tls': 'names:mail.example.net'},
    );
    await net.open(
      ['mail.example.net:465'],
      {'to': 'smtps', 'tls': 'names:mail.example.net'},
    );
    for (final (name, port) in [('_imaps', 993), ('_submissions', 465)]) {
      records['$name._tcp.example.org.'] = [
        (order: 0, weight: 0, port: port, host: 'mail.example.net'),
      ];
    }
    final found = await desk.findServers(user);
    expect(found.strangers, ['mail.example.net']);
    Future<void> add({Set<String> confirmed = const {}}) => desk.addAccount(
      address: user,
      password: password,
      settings: found.settings!,
      confirmed: confirmed,
    );
    expect(await failure(add()), 'refused');
    expect(await failure(add(confirmed: {'example.net.evil.test'})), 'refused');
    expect(await net.heard(), isNot(contains('anna')));
    await add(confirmed: {...found.strangers});
    expect(desk.accounts.single.address, user);
  });

  test('the website of the domain names it: no question', () async {
    await net.open(
      ['mail.example.net:993'],
      {'to': 'imaps', 'tls': 'names:mail.example.net'},
    );
    await net.open(
      ['mail.example.net:465'],
      {'to': 'smtps', 'tls': 'names:mail.example.net'},
    );
    website['https://autoconfig.example.org/mail/config-v1.1.xml'] =
        '<clientConfig><incomingServer type="imap"><hostname>mail.example.net'
        '</hostname><port>993</port><socketType>SSL</socketType><username>'
        '%EMAILADDRESS%</username></incomingServer><outgoingServer type="smtp">'
        '<hostname>mail.example.net</hostname><port>465</port><socketType>SSL'
        '</socketType></outgoingServer></clientConfig>';
    final found = await desk.findServers(user);
    expect(found.source, MailSettingsSource.provider);
    expect(found.userName, user);
    await desk.addAccount(
      address: user,
      password: password,
      settings: found.settings!,
    );
    expect(desk.accounts, hasLength(1));
  });

  group('the name for signing in:', () {
    const both = 'names:imap.example.org,smtp.example.org';

    Future<String> heard(Fault fault) async =>
        [for (final one in await fault.records()) one['heard']].join();

    test('the part before the @ comes second, and is remembered', () async {
      final local = user.split('@').first;
      final imap = await net.open([
        'imap.example.org:993',
      ], _imap(both, taken: local));
      final smtp = await net.open([
        'smtp.example.org:465',
      ], _smtp(both, taken: user));
      final found = await desk.findServers(user);
      final account = await desk.addAccount(
        address: user,
        password: password,
        settings: found.settings!,
      );
      expect(account.settings!.userName, local);
      // Sending wanted the address after all.
      expect(account.settings!.outgoingUserName, user);
      expect('AUTH'.allMatches(await heard(smtp)), hasLength(2));
      expect(await heard(imap), contains('LOGIN "$local"'));
      await desk.close();
      final store = await storage.openStore();
      final known = await store.servers.of('example.org');
      expect(known!.incomingUser, UserNameForm.localPart);
      expect(known.outgoingUser, UserNameForm.address);
      await store.close();
    });

    test('never more than two tries, and then it says so', () async {
      final imap = await net.open(['imap.example.org:993'], _imap(both));
      final smtp = await net.open(['smtp.example.org:465'], _smtp(both));
      final found = await desk.findServers(user);
      expect(found.settings, isNotNull);
      Future<void> add() => desk.addAccount(
        address: user,
        password: _marker,
        settings: found.settings!,
      );
      expect(await failure(add()), 'wrongPassword');
      expect('LOGIN'.allMatches(await heard(imap)), hasLength(2));
      expect(await heard(smtp), isNot(contains('AUTH')));
      // Receiving works, sending does not.
      await imap.change(_imap(both, taken: user));
      expect(await failure(add()), 'sendingRefused');
      expect('AUTH'.allMatches(await heard(smtp)), hasLength(2));
    });

    for (final (words, expected) in [
      ('[LIMIT] too many', 'tooManyAttempts'),
      ('[ALERT] Your account is not enabled for IMAP use.', 'imapOff'),
      ('Application-specific password required', 'appPasswordNeeded'),
    ]) {
      test('no second try after "$words"', () async {
        final imap = await net.open(
          ['imap.example.org:993'],
          {
            ..._imap(both),
            'script': [
              [
                r'^\S+ CAPABILITY',
                '* CAPABILITY IMAP4rev1\r\n{tag} OK done\r\n',
              ],
              ['LOGIN', '{tag} NO $words\r\n'],
            ],
          },
        );
        await net.open(['smtp.example.org:465'], _smtp(both));
        final found = await desk.findServers(user);
        expect(
          await failure(
            desk.addAccount(
              address: user,
              password: _marker,
              settings: found.settings!,
            ),
          ),
          expected,
        );
        expect('LOGIN'.allMatches(await heard(imap)), hasLength(1));
      });
    }

    test('a server that takes no password at all', () async {
      await net.open([
        'imap.example.org:993',
      ], _imap(both, can: 'LOGINDISABLED'));
      await net.open([
        'smtp.example.org:465',
      ], _smtp(both, auth: '250 AUTH XOAUTH2'));
      final found = await desk.findServers(user);
      expect(
        shown(found),
        'imap.example.org passwordNotTaken, smtp.example.org passwordNotTaken',
      );
    });
  });

  test('an account moves to other servers, and keeps its mails', () async {
    await deliver(user, [inventedMail(to: user)]);
    final account = await desk.addAccount(
      address: user,
      password: password,
      settings: settingsOf(user),
      confirmed: typedHere,
    );
    await comes('the mail', () => desk.talks.length == 1);
    await university();
    final found = await desk.findServers(
      user,
      incoming: 'mail.example.org',
      outgoing: 'mail.example.org',
    );
    expect(found.source, MailSettingsSource.hand);
    expect(found.incoming.host, 'imap.example.org');
    await desk.changeServers(account.id, found.settings!);
    await desk.rename(account.id, 'Anna Berg');
    final now = desk.accounts.single;
    expect(now.settings!.incoming.host, 'imap.example.org');
    expect(now.name, 'Anna Berg');
    await comes(
      'the connection',
      () =>
          desk.accounts.single.state == MailAccountState.online &&
          net.dialled.last == 'imap.example.org:993',
    );
    await deliver(user, [inventedMail(to: user, subject: 'Second')]);
    await comes('the second', () => desk.talks.single.count == 2);
    // A server that does not work is not taken.
    expect(
      await failure(
        desk.changeServers(
          account.id,
          MailSettings(
            incoming: MailServer(
              host: 'none.example.org',
              port: 993,
              security: TransportSecurity.tls,
            ),
            outgoing: found.outgoing.server!,
          ),
        ),
      ),
      'serverNotFound',
    );
    expect(desk.accounts.single.settings!.incoming.host, 'imap.example.org');
    await desk.close();
    desk = await opened();
    expect(desk.accounts.single.name, 'Anna Berg');
    expect(desk.accounts.single.settings!.incoming.host, 'imap.example.org');
  });

  test('a search ends at once when the vault closes', () async {
    net.silent.addAll(['imap.example.org:993', 'smtp.example.org:465']);
    final found = failure(desk.findServers(user));
    await comes('the search', () => net.dialled.isNotEmpty);
    await desk.close();
    final clock = Stopwatch()..start();
    expect(await found, 'closed');
    expect(clock.elapsed, lessThan(_quick.server));
  });
}
