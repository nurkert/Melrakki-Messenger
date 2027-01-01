// SPDX-License-Identifier: AGPL-3.0-or-later
// Where the servers of a domain come from, and what is said when there are none.
// Servers that really answer are in found_servers_test.dart.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/server/wire.dart';
import 'package:app_mail/src/setup/in_order.dart';
import 'package:app_mail/src/setup/known_providers.dart';
import 'package:app_mail/src/setup/server_names.dart';
import 'package:app_mail/src/setup/server_search.dart';
import 'package:app_mail/src/store/known_servers.dart';
import 'package:app_mail_native/app_mail_native.dart';
import 'package:test/test.dart';

const _quick = SearchTimes(
  server: Duration(milliseconds: 600),
  records: Duration(milliseconds: 600),
  website: Duration(milliseconds: 600),
  known: Duration(milliseconds: 300),
  patience: Duration(milliseconds: 200),
  whole: Duration(seconds: 3),
);

MailServer _at(String text) {
  final [host, port] = text.split(':');
  return MailServer(
    host: host,
    port: int.parse(port),
    security: const {'143', '587'}.contains(port)
        ? TransportSecurity.startTls
        : TransportSecurity.tls,
  );
}

String _text(MailServer? server) =>
    server == null ? '-' : '${server.host}:${server.port}';

String _published(String incoming, String outgoing, {String user = ''}) {
  String server(String kind, String type, String text) {
    final [host, port] = text.split(':');
    return '<$kind type="$type"><hostname>$host</hostname><port>$port</port>'
        '<socketType>${port == '587' ? 'STARTTLS' : 'SSL'}</socketType>'
        '<username>$user</username></$kind>';
  }

  return '<clientConfig>${server('incomingServer', 'imap', incoming)}'
      '${server('outgoingServer', 'smtp', outgoing)}</clientConfig>';
}

/// A world of names, and what each server in it does.
final class _World {
  /// A word for what is at a server, by its name and port: `good`, `silent`,
  /// `refused`, `oauth`, `plain` (no encryption), or names in its certificate.
  final servers = <String, String>{};

  /// Names that exist. Ports of them that are not in [servers] are refused.
  final names = <String>{};
  final records = <String, List<NamedServer>>{};
  var hasNameServer = true;
  final website = <String, String>{};

  final tried = <String>[];
  final asked = <String>[];

  Future<bool> tryServer(
    MailServer server,
    MailProtocol protocol, {
    required Duration limit,
    Ending? ending,
    void Function(X509Certificate certificate)? refused,
  }) async {
    final name = _text(server);
    tried.add(name);
    await null;
    final what = servers[name];
    Never fail(MailProblem problem) => throw MailFault(problem);
    switch (what) {
      case null:
        final exists =
            names.contains(server.host) ||
            servers.keys.any((one) => one.startsWith('${server.host}:'));
        fail(exists ? MailProblem.unreachable : MailProblem.notFound);
      case 'good':
        return true;
      case 'late':
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return true;
      case 'oauth':
        return false;
      case 'plain':
        fail(MailProblem.noEncryption);
      case 'silent':
        await Future.any([Future<void>.delayed(limit), ?ending?.asked]);
        fail(MailProblem.silent);
      default:
        refused!(_Certificate(what.split(' ')));
        fail(MailProblem.untrusted);
    }
  }

  Future<ServerAnswer> askFor(
    String name,
    RecordKind kind, {
    required Duration limit,
  }) async {
    asked.add(name);
    final found = records[name] ?? const [];
    return !hasNameServer
        ? (state: TxtState.noAnswer, servers: const <NamedServer>[])
        : (
            state: found.isEmpty ? TxtState.none : TxtState.found,
            servers: found,
          );
  }

  Future<SearchEnd> search({
    String domain = 'example.org',
    KnownServer? known,
    KnownProvider? listed,
    bool isMailReachable = false,
    String? incoming,
    String? outgoing,
    SearchTimes times = _quick,
  }) => ServerSearch(
    domain,
    tryServer: tryServer,
    fetch: (address) async {
      asked.add(address.host);
      return website[address.host];
    },
    records: askFor,
    known: known,
    listed: listed,
    isMailReachable: isMailReachable,
    times: times,
  ).run(incoming: incoming, outgoing: outgoing);
}

final class _Certificate implements X509Certificate {
  _Certificate(List<String> names)
    : subject = '/CN=${names.first}',
      der = Uint8List.fromList([
        for (final name in names) ...[
          0x82,
          name.length,
          ...latin1.encode(name),
        ],
        0x30,
      ]);

  @override
  final String subject;
  @override
  final Uint8List der;
  @override
  DateTime get startValidity => DateTime(2020);
  @override
  DateTime get endValidity => DateTime(2100);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

NamedServer _service(String text, {int order = 0, int weight = 0}) {
  final [host, port] = text.split(':');
  return (order: order, weight: weight, port: int.parse(port), host: host);
}

void main() {
  late _World world;
  setUp(() => world = _World());

  /// Both servers, where they are from, and who has to be shown before.
  String shown(MailServersFound found) =>
      '${_text(found.incoming.server)} ${_text(found.outgoing.server)} '
      '${found.source.name}${found.strangers.map((one) => ' ?$one').join()}';

  void usual() => world.servers.addAll({
    'imap.example.org:993': 'good',
    'smtp.example.org:465': 'good',
  });

  group('the order:', () {
    final known = (
      incoming: _at('old.example.net:993'),
      outgoing: _at('old.example.net:587'),
      incomingUser: UserNameForm.localPart,
      outgoingUser: null,
    );

    test('what worked before is asked first, and alone', () async {
      usual();
      world.servers.addAll({
        'old.example.net:993': 'good',
        'old.example.net:587': 'good',
      });
      final (:found, named: _) = await world.search(known: known);
      expect(
        shown(found),
        'old.example.net:993 old.example.net:587 remembered',
      );
      expect(world.tried, hasLength(2));
      expect(world.asked, isEmpty);
    });

    test('if it works no more, everything else is', () async {
      usual();
      world.servers['old.example.net:993'] = 'silent';
      final (:found, named: _) = await world.search(known: known);
      expect(shown(found), 'imap.example.org:993 smtp.example.org:465 guess');
    });

    test('then the list, if it was another one before', () async {
      final (:found, named: _) = await world.search(
        domain: 'gmx.de',
        known: known,
        listed: KnownProvider.of('gmx.de'),
      );
      expect(shown(found), 'imap.gmx.net:993 mail.gmx.net:465 builtIn');
    });

    test('a provider of the list that takes the mail of the domain', () async {
      usual();
      world.records['example.org.'] = [
        _service('other.example.net:0', order: 20),
        _service('aspmx.l.google.com:0', order: 1),
      ];
      final (:found, named: _) = await world.search();
      expect(
        shown(found),
        'imap.gmail.com:993 smtp.gmail.com:465 nameServer',
        reason: 'the list has it, so nobody is asked',
      );
      expect(found.needsAppPassword, isTrue);
      expect(found.help!.isScheme('https'), isTrue);
    });

    test('the records of the domain, by their order and weight', () async {
      usual();
      world.servers.addAll({
        'b.example.org:993': 'good',
        'c.example.org:993': 'good',
        'd.example.org:587': 'good',
      });
      world.records.addAll({
        '_imaps._tcp.example.org.': [
          _service('c.example.org:993', order: 2),
          _service('a.example.org:993'),
          _service('b.example.org:993', order: 1, weight: 5),
          _service('d.example.org:993', order: 1),
          _service('b.localhost:993'),
        ],
        '_submissions._tcp.example.org.': [_service(':0')],
        '_submission._tcp.example.org.': [_service('d.example.org:587')],
      });
      final (:found, named: _) = await world.search();
      expect(shown(found), 'b.example.org:993 d.example.org:587 nameServer');
      expect(world.tried, isNot(contains('b.localhost:993')));
    });

    test('what the domain publishes, then usual names', () async {
      usual();
      world.servers.addAll({
        'in.example.org:993': 'late',
        'out.example.org:587': 'late',
      });
      world.website['example.org'] = _published(
        'in.example.org:993',
        'out.example.org:587',
        user: '%EMAILLOCALPART%',
      );
      var found = (await world.search()).found;
      expect(shown(found), 'in.example.org:993 out.example.org:587 provider');
      expect(found.userName, '%EMAILLOCALPART%');
      // Published, but not there.
      world.servers.remove('in.example.org:993');
      found = (await world.search()).found;
      expect(shown(found), 'imap.example.org:993 out.example.org:587 guess');
      expect(found.userName, isNull);
    });

    test('a better one is waited for, but not for long', () async {
      final clock = Stopwatch()..start();
      world.servers.addAll({
        'imap.example.org:993': 'late',
        'mail.example.org:993': 'good',
        'smtp.example.org:465': 'silent',
        'smtp.example.org:587': 'good',
      });
      final (:found, named: _) = await world.search(
        times: const SearchTimes(
          server: Duration(minutes: 1),
          patience: Duration(milliseconds: 200),
        ),
      );
      expect(shown(found), 'imap.example.org:993 smtp.example.org:587 guess');
      expect(clock.elapsed, lessThan(const Duration(seconds: 15)));
    });

    test('a department has its mail with the whole house', () async {
      world.servers.addAll({
        'imap.example.org:143': 'good',
        'mail.example.org:587': 'good',
      });
      final (:found, named: _) = await world.search(
        domain: 'history.example.org',
      );
      expect(shown(found), 'imap.example.org:143 mail.example.org:587 guess');
    });
  });

  group('who is shown before:', () {
    void named(String host) {
      world.servers.addAll({'$host:993': 'good', '$host:587': 'good'});
      world.records.addAll({
        '_imaps._tcp.example.org.': [_service('$host:993')],
        '_submission._tcp.example.org.': [_service('$host:587')],
      });
    }

    test('a stranger that only the name server has named', () async {
      named('mail.example.net');
      final (:found, named: said) = await world.search();
      expect(found.strangers, ['mail.example.net']);
      expect(said, isEmpty);
    });

    test('not if the website of the domain names it too', () async {
      named('mail.example.net');
      world.website['autoconfig.example.org'] = _published(
        'mail.example.net:993',
        'mail.example.net:587',
      );
      final (:found, named: said) = await world.search();
      expect(found.source, MailSettingsSource.nameServer);
      expect(found.strangers, isEmpty);
      expect(said, {'mail.example.net'});
    });

    test('nor one of the same owner, or of the list', () async {
      named('post.example.org');
      expect((await world.search()).found.strangers, isEmpty);
      world = _World();
      named('imap.fastmail.com');
      expect((await world.search()).found.strangers, isEmpty);
    });
  });

  group('certificates for other names:', () {
    test('another name of the same owner is asked anew', () async {
      world.servers.addAll({
        'mail.example.org:993': 'www.example.org in.example.org',
        'in.example.org:993': 'good',
        'mail.example.org:587': 'good',
      });
      final (:found, named: _) = await world.search();
      expect(shown(found), 'in.example.org:993 mail.example.org:587 guess');
      expect(world.tried, contains('www.example.org:993'));
    });

    test('but not if it does not hold there either', () async {
      world.servers.addAll({
        'mail.example.org:993': 'in.example.org',
        'in.example.org:993': 'mail.example.org',
      });
      final (:found, named: _) = await world.search();
      expect(found.incoming.server, isNull);
      expect(found.incoming.failure, MailFailure.wrongName);
      expect(found.incoming.host, 'mail.example.org');
    });

    test('one of a stranger is only told', () async {
      world.servers['mail.example.org:993'] = 'srv7.example.net';
      world.servers['srv7.example.net:993'] = 'good';
      final (:found, named: _) = await world.search();
      expect(found.incoming.server, isNull);
      expect(found.incoming.failure, MailFailure.wrongName);
      expect(found.incoming.otherName, 'srv7.example.net');
      expect(found.incoming.didYouMean, 'srv7.example.net');
      expect(world.tried, isNot(contains('srv7.example.net:993')));
    });
  });

  group('typed in:', () {
    test('the port follows from what is there', () async {
      world.servers.addAll({
        'post.example.org:143': 'good',
        'post.example.org:587': 'good',
      });
      for (final text in [
        'post.example.org', 'POST.example.org.', 'imap://post.example.org/', //
        ' post.example.org:143 ',
      ]) {
        final (:found, named: _) = await world.search(
          incoming: text,
          outgoing: '',
        );
        expect(
          shown(found),
          'post.example.org:143 post.example.org:587 hand',
          reason: text,
        );
      }
    });

    test('a port that is typed counts', () async {
      world.servers.addAll({
        'post.example.org:993': 'good',
        'post.example.org:10993': 'good',
        'post.example.org:465': 'good',
      });
      final (:found, named: _) = await world.search(
        incoming: 'post.example.org:10993',
        outgoing: 'post.example.org:587',
      );
      expect(_text(found.incoming.server), 'post.example.org:10993');
      expect(found.outgoing.server, isNull);
    });

    test('a slip of the finger is told at its field', () async {
      usual();
      final (:found, named: _) = await world.search(
        incoming: 'imap.exmaple.org',
        outgoing: 'smtp.example.org',
      );
      expect(found.failure, isNull);
      expect(found.incoming.failure, MailFailure.serverNotFound);
      expect(found.incoming.host, 'imap.exmaple.org');
      expect(found.incoming.didYouMean, 'imap.example.org');
      expect(_text(found.outgoing.server), 'smtp.example.org:465');
      final odd = await world.search(incoming: 'a b', outgoing: 'x@y');
      expect(odd.found.incoming.failure, MailFailure.serverNotFound);
      expect(odd.found.outgoing.failure, MailFailure.serverNotFound);
    });

    test('a stranger that is typed needs no other question', () async {
      world.servers.addAll({
        'mail.example.net:993': 'imap.example.net',
        'imap.example.net:993': 'good',
        'mail.example.net:465': 'good',
      });
      final (:found, named: _) = await world.search(
        incoming: 'mail.example.net',
        outgoing: 'mail.example.net',
      );
      expect(shown(found), 'imap.example.net:993 mail.example.net:465 hand');
    });
  });

  group('nothing is there:', () {
    Future<MailFailure?> why({bool isMailReachable = false}) async =>
        (await world.search(isMailReachable: isMailReachable)).found.failure;

    test('no such domain', () async {
      expect(await why(), MailFailure.domainNotFound);
    });

    test('a domain without mail', () async {
      world.names.add('example.org');
      expect(await why(), MailFailure.unknownSettings);
      final found = (await world.search()).found;
      expect(found.incoming.host, 'imap.example.org');
      expect(found.incoming.failure, MailFailure.unknownSettings);
      expect(found.outgoing.host, 'smtp.example.org');
    });

    test('no connection at all', () async {
      world.hasNameServer = false;
      expect(await why(), MailFailure.noConnection);
      expect(
        (await world.search(incoming: 'a.example.org')).found.failure,
        MailFailure.noConnection,
      );
    });

    test('the ports are blocked, unless another account has mail', () async {
      world.servers.addAll({
        'imap.example.org:993': 'silent',
        'mail.example.org:465': 'silent',
      });
      expect(await why(), MailFailure.portsBlocked);
      expect(await why(isMailReachable: true), MailFailure.unknownSettings);
      final found = (await world.search()).found;
      expect(found.incoming.host, 'imap.example.org');
      expect(found.incoming.failure, MailFailure.noConnection);
      expect(
        (await world.search(incoming: 'imap.example.org')).found.failure,
        MailFailure.portsBlocked,
      );
    });

    test('a provider that takes no password', () async {
      world.records['example.org.'] = [
        _service('example-org.mail.protection.outlook.com:0'),
      ];
      expect(await why(), MailFailure.passwordNotTaken);
      // It can pass the mail on to a server that does.
      usual();
      expect(await why(), isNull);
      world.servers['imap.example.org:993'] = 'oauth';
      final found = (await world.search()).found;
      expect(found.incoming.failure, MailFailure.passwordNotTaken);
    });

    test('one without encryption, and one with a bad certificate', () async {
      world.servers.addAll({
        'mail.example.org:143': 'plain',
        'smtp.example.org:587': 'mail.example.net',
        'smtp.example.org:465': 'silent',
      });
      final found = (await world.search()).found;
      expect(found.failure, isNull);
      expect(found.incoming.failure, MailFailure.notEncrypted);
      expect(found.incoming.host, 'mail.example.org');
      expect(found.outgoing.failure, MailFailure.wrongName);
    });

    test('everything hangs', () async {
      for (final name in ['imap', 'mail', 'smtp', 'pop', 'pop3']) {
        for (final port in [993, 143, 465, 587]) {
          world.servers['$name.example.org:$port'] = 'silent';
        }
      }
      expect(await why(), MailFailure.portsBlocked);
    });
  });

  test('the first in order counts, with some patience', () async {
    const patience = Duration(milliseconds: 60);
    Future<String?> after(int millis, [String? value]) =>
        Future.delayed(Duration(milliseconds: millis), () => value);
    Future<String?> first(List<Future<String?>> ranked) =>
        firstInOrder(ranked, patience: patience);
    expect(await first([]), isNull);
    expect(await first([after(1), after(5)]), isNull);
    expect(await first([after(20, 'a'), after(1, 'b')]), 'a');
    expect(await first([after(20), after(1, 'b'), after(1, 'c')]), 'b');
    expect(await first([after(900, 'a'), after(1, 'b')]), 'b');
    expect(await first([Future.error('x'), after(1, 'b')]), 'b');
  });

  test('names in a certificate are found, and only as a hint', () {
    List<int> der(List<String> names) => _Certificate(names).der;
    final long = '${'m' * 47}.example.org';
    expect(
      ownNamesInBytes(
        der([
          'IMAP.example.org', '*.mail.example.org', 'example.org', long, //
          'example.org.evil.test', 'notexample.org', 'a.example.net',
        ]),
        'example.org',
      ),
      containsAll([
        'imap.example.org', '*.mail.example.org', 'example.org', long, //
      ]),
    );
    expect(
      ownNamesInBytes(der(['example.org.evil.test']), 'example.org'),
      <String>{},
    );
    expect(areFor({'*.example.org'}, 'a.example.org'), isTrue);
    expect(areFor({'*.example.org'}, 'a.b.example.org'), isFalse);
    expect(areFor({'*.example.org'}, 'example.org'), isFalse);
    expect(nameOn(_Certificate(['mail.example.org'])), 'mail.example.org');
    expect(nameOn(_Certificate(['Somebody'])), isNull);
  });

  test('only the owner of a domain is the same owner', () {
    expect(isSameOwner('mail.example.org', 'a.example.org'), isTrue);
    expect(isSameOwner('mail.example.co.uk', 'other.co.uk'), isFalse);
    expect(isSameOwner('example.org.evil.test', 'example.org'), isFalse);
    expect(isSameOwner('localhost', 'localhost'), isFalse);
  });

  test('a provider that was nearly typed', () {
    for (final (typed, meant) in [
      ('gmial.com', 'gmail.com'), ('gmail.co', 'gmail.com'), //
      ('GMAIL.con', 'gmail.com'), ('icloudd.com', 'icloud.com'),
      ('gmail.com', null), ('mx.de', null), ('web.dd', null),
      ('example.org', null), ('gmxx.de', null),
    ]) {
      expect(KnownProvider.nearlyNamed(typed), meant, reason: typed);
    }
    expect(KnownProvider.ofReceiver('notgoogle.com'), isNull);
    expect(KnownProvider.hasServer('SMTP.gmail.com'), isTrue);
  });
}
