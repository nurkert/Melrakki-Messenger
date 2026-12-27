// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 15))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:enough_mail/enough_mail.dart' hide MailException;
import 'package:mail_libraries_prototype/imap.dart';
import 'package:mail_libraries_prototype/mirror.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:mail_libraries_prototype/smtp.dart';
import 'package:mail_libraries_prototype/wire.dart';
import 'package:test/test.dart';

final cuts = int.parse(Platform.environment['CUTS'] ?? '1000');
final seed = int.parse(Platform.environment['SEED'] ?? '1');

Future<ImapSession> open(String user, Asking asking, {int? at, Limits limits = const Limits()}) async {
  final session = await imap(user, at: at ?? port(asking == Asking.compare ? 'OLD_IMAPS' : 'IMAPS'), limits: limits);
  if (asking == Asking.qresync) await session.run((c) => c.enable(['QRESYNC']));
  return session;
}

/// Compares with what Dovecot itself says, not over IMAP.
Future<void> expectEqual(Mirror mirror, String user, Asking asking, {bool content = false}) async {
  final truth = await control('state', {'user': user, 'server': asking == Asking.compare ? 'old' : 'dovecot'}) as Map<String, dynamic>;
  expect({for (final MapEntry(:key, :value) in mirror.flags.entries) '$key': value.where((f) => f != r'\Recent').toList()..sort()},
      {for (final MapEntry(:key, :value) in truth.entries) key: (value as List)[0]});
  if (!content) return;
  final here = {
    for (final MapEntry(:key, :value) in mirror.bytes.entries)
      '$key': sha256.convert(utf8.encode(utf8.decode(value).replaceAll('\r\n', '\n').trimRight())).toString()
  };
  expect(here, {for (final MapEntry(:key, :value) in truth.entries) key: (value as List)[1]});
}

void main() {
  for (final asking in Asking.values) {
    final server = asking == Asking.compare ? 'old' : 'dovecot';

    test('1,000 changes by another program are seen: ${asking.name}', () async {
      final user = someone(asking.name);
      await control('fill', {'user': user, 'count': 300, 'server': server});
      final mirror = Mirror();
      final session = await open(user, asking);
      await mirror.update(session, asking);
      await expectEqual(mirror, user, asking);
      final done = <String, int>{};
      for (var round = 0; round < 20; round++) {
        final some = await control('stir', {'user': user, 'count': 50, 'seed': seed * 100 + round, 'server': server}) as Map<String, dynamic>;
        some.forEach((what, count) => done[what] = (done[what] ?? 0) + (count as int));
        await mirror.update(session, asking);
        await expectEqual(mirror, user, asking);
      }
      printOnFailure('$done');
      expect(done.values.reduce((a, b) => a + b), 1000);
      // Another validity means that every number may mean another mail.
      await session.leave();
      await control('uidvalidity', {'user': user, 'value': 4000000000, 'server': server});
      final after = await open(user, asking);
      await mirror.update(after, asking);
      expect(mirror.validity, 4000000000);
      await expectEqual(mirror, user, asking);
      await after.leave();
    });

    test('$cuts cut connections: ${asking.name}', () async {
      final random = Random(seed);
      final user = someone('cut${asking.name}');
      await control('fill', {'user': user, 'count': 60, 'server': server});
      final to = asking == Asking.compare ? 'oldImaps' : 'imaps';
      final proxy = await Fault.open({'to': to});
      addTearDown(proxy.shut);
      const limits = Limits(connect: Duration(seconds: 5), silence: Duration(seconds: 1), whole: Duration(seconds: 6));

      Future<void> round(Mirror mirror) async {
        final session = await open(user, asking, at: proxy.port, limits: limits);
        try {
          await mirror.update(session, asking);
          await mirror.download(session, portion: 1500);
          if (mirror.flags.isNotEmpty) {
            final uid = mirror.flags.keys.elementAt(random.nextInt(mirror.flags.length));
            await session.run((c) => c.uidStore(MessageSequence.fromId(uid, isUid: true), [r'\Seen']));
            await session.run((c) => c.noop());
          }
        } finally {
          session.close();
        }
      }

      // How much there is to cut, measured with nothing cut.
      await round(Mirror());
      final first = (await proxy.records()).single;
      final mirror = Mirror();
      final results = <String, int>{};
      var slowest = Duration.zero;
      // Those that were through before their cut do not count.
      for (var i = 0, whole = 0; i - whole < cuts; i++) {
        final down = random.nextInt(10) < 8;
        // Now and then from nothing, so that much is on its way when it is cut.
        final fresh = i % 5 == 0;
        final all = (down ? first['sent'] : first['received']) as int;
        // An update of what is known needs little more than signing in and choosing the folder.
        final at = 1 + random.nextInt(fresh ? all : min(all, down ? 2500 : 600));
        final how = i % 25 == 0 ? 'stall' : ['close', 'reset'][random.nextInt(2)];
        await proxy.change({'to': to, 'cut${down ? 'Down' : 'Up'}': at, 'how': how, 'piece': [7, 100, 65536][random.nextInt(3)]});
        if (i % 5 == 0) await control('stir', {'user': user, 'count': 3, 'seed': seed * 100000 + i, 'server': server});
        final used = fresh ? Mirror() : mirror;
        final clock = Stopwatch()..start();
        String result;
        try {
          await round(used).timeout(const Duration(seconds: 10), onTimeout: () => fail('open after 10 s: cut $i at $at, $how'));
          result = 'done before the cut';
          whole++;
        } on MailFault catch (fault) {
          result = fault.problem.name;
        }
        if (clock.elapsed > slowest) slowest = clock.elapsed;
        results[result] = (results[result] ?? 0) + 1;
        if (i % 50 == 49) {
          final clean = await open(user, asking);
          await mirror.update(clean, asking);
          await mirror.download(clean);
          await expectEqual(mirror, user, asking, content: true);
          await clean.leave();
        }
      }
      print('${asking.name}: $results, slowest ${slowest.inMilliseconds} ms, ${mirror.flags.length} mails at the end');
      expect(results.keys, isNot(contains('unreadable')));
    });
  }

  test('SMTP cut after every byte: nothing that arrived is called "not sent"', () async {
    final to = someone('cutsmtp');
    final proxy = await Fault.open({'to': 'smtps'});
    addTearDown(proxy.shut);
    const limits = Limits(connect: Duration(seconds: 5), silence: Duration(seconds: 2), whole: Duration(seconds: 8), taking: Duration(seconds: 2));
    final results = <String, Sending>{};
    Future<void> attempt(String name) async {
      try {
        final session = await smtp('anna@example.org', at: proxy.port, limits: limits);
        results[name] = (await session.send(invented(name, to: to), from: 'anna@example.org', to: [to])).$1;
        session.close();
      } on MailFault {
        results[name] = Sending.notSent;
      }
    }

    await attempt('whole');
    expect(results['whole'], Sending.sent);
    final first = (await proxy.records()).single;
    for (final (way, all) in [('Down', first['sent'] as int), ('Up', first['received'] as int)]) {
      for (var at = 1; at <= all + 1; at++) {
        await proxy.change({'to': 'smtps', 'cut$way': at, 'how': at.isEven ? 'close' : 'reset'});
        await attempt('$way$at');
      }
    }
    // Postfix hands over within moments; two equal counts in a row are the end.
    final reading = await imap(to);
    final arrived = <String>{};
    var before = -1;
    while (arrived.length != before) {
      before = arrived.length;
      await Future<void>.delayed(const Duration(seconds: 2));
      final box = await reading.run((c) => c.selectInbox());
      final found = await reading.run((c) => c.uidFetchMessages(MessageSequence.fromRange(1, box.uidNext!, isUidSequence: true), '(UID ENVELOPE)'));
      final all = [for (final m in found.messages) m.envelope!.subject!];
      expect(all.toSet().length, all.length, reason: 'a mail arrived twice');
      arrived.addAll(all);
    }
    await reading.leave();
    final table = <String, int>{};
    results.forEach((name, sending) {
      final key = '${sending.name}, ${arrived.contains(name) ? 'arrived' : 'did not arrive'}';
      table[key] = (table[key] ?? 0) + 1;
    });
    print('SMTP: $table');
    expect(table.keys, isNot(contains('notSent, arrived')));
    expect(table.keys, isNot(contains('sent, did not arrive')));
  });
}
