// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Kills a real process at every point of every kind of write, and looks at what
// the next start finds: all of it or nothing, and never less than was
// confirmed.
@Timeout(Duration(minutes: 10))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';
import 'support/mail_writes.dart';
import 'support/talks.dart';

/// All that a user of the store can see. Random IDs and times of looking are
/// left out, and what nothing leads to.
Future<List<String>> _seen(MailStorage storage, MailStore store) async {
  final result = <String>[];
  for (final account in await store.accounts()) {
    result.add(
      'account ${account.address} ${account.userName} '
      '${account.incoming.host} ${storage.hasSecret(account.id)}',
    );
    final box = await store.box(account.id);
    for (final one in await box.identities()) {
      result.add('identity ${one.address} ${one.isDefault}');
    }
    for (final f in await box.folders()) {
      result.add(
        'folder ${f.id} ${f.path} ${f.role} ${f.uidValidity} ${f.uidNext} '
        '${f.modSeq} ${f.count} ${f.unread} ${await box.subjects(f.id)}',
      );
    }
    final entries = await box.entries();
    for (final e in entries) {
      result.add(
        'entry ${e.id} ${e.mailId} ${e.work.runtimeType} ${e.state} '
        '${e.tries} ${e.problem} ${e.places.length}',
      );
    }
    for (final one in await conversationsOf(box)) {
      result.add(
        'conversation ${one.addresses} ${one.name} ${one.count} '
        '${one.unread} ${one.newest?.id}',
      );
      for (final lane in await lanesOf(box, one.id)) {
        final mails = await filedIn(box, one.id, lane: lane.id);
        result.add(
          'lane ${lane.id} ${lane.name} ${lane.count} ${lane.unread} '
          '${[for (final filed in mails) filed.mail.id]}',
        );
      }
    }
    for (final mail in await box.allMails()) {
      final places = await box.placesOf(mail.id);
      final raw = await box.raw(mail.id);
      if (raw != null) await raw.pieces().drain<void>();
      result.add(
        'mail ${mail.id} ${mail.subject} ${mail.preview} '
        '${mail.verdict?.result} ${(await box.head(mail.id))?.length} '
        '${(await box.partsOf(mail.id)).map((p) => p.path)} '
        '${raw?.length} ${(await box.part(mail.id, '1'))?.length} '
        '${places.map((p) => '${p.folderId}/${p.uid} ${p.flags.bits} '
            '${p.shownFlags.bits} ${p.isLeaving}')}',
      );
    }
    for (final MapEntry(key: name, value: db) in storage.opened.entries) {
      if (!RegExp(r'^mail_\d+$').hasMatch(name)) continue;
      result.add('apart $name ${await db.query('apart')}');
    }
    result.add('due ${await box.checks.due(killedAt)}');
  }
  return result;
}

/// What has to hold between the tables, whatever has happened.
Future<void> _expectWhole(MailStorage storage) async {
  for (final MapEntry(key: name, value: db) in storage.opened.entries) {
    Future<List<Map<String, Object?>>> ask(String sql) => db.rawQuery(sql);
    expect((await ask('PRAGMA integrity_check')).single.values.single, 'ok');
    expect(await ask('PRAGMA foreign_key_check'), isEmpty);
    if (name.endsWith('_raw')) {
      for (final wrong in [
        'SELECT * FROM unfinished',
        'SELECT file_id FROM pieces WHERE file_id NOT IN (SELECT id FROM files)',
        'SELECT id FROM files f WHERE size <> (SELECT sum(length(data)) '
            'FROM pieces WHERE file_id = f.id)',
      ]) {
        expect(await ask(wrong), isEmpty, reason: wrong);
      }
    } else if (name != 'mail') {
      for (final wrong in [
        // What is here from a former mailbox is not lost, see `belongTo`.
        'SELECT id FROM mails WHERE (lost_at IS NULL) = '
            'NOT EXISTS (SELECT 1 FROM places WHERE mail_id = mails.id) '
            'AND NOT (lost_at IS NULL AND is_hidden = 0 '
            "AND (SELECT mailbox FROM owner) = '$otherMailbox')",
        'SELECT id FROM mails WHERE id NOT IN (SELECT mail_id FROM heads)',
        'SELECT mail_id FROM places p WHERE received_at <> '
            '(SELECT received_at FROM mails WHERE id = p.mail_id)',
        "SELECT id FROM entries WHERE state = 'onItsWay'",
        'SELECT id FROM mails WHERE id NOT IN (SELECT mail_id FROM filed)',
        'SELECT id FROM mails WHERE id NOT IN (SELECT mail_id FROM links)',
        'SELECT mail_id FROM filed f WHERE lane_id IS NOT NULL AND NOT EXISTS '
            '(SELECT 1 FROM topics t JOIN filed o ON o.mail_id = t.mail_id '
            'WHERE t.id = f.lane_id AND o.lane_id = f.lane_id '
            'AND t.conversation_id = f.conversation_id)',
        // Lent although the mail that lent it shows there.
        'SELECT l.id FROM loans l JOIN topics t ON t.id = l.topic_id '
            'JOIN filed f ON f.mail_id = l.mail_id AND f.lane_id IS NOT NULL '
            'WHERE f.conversation_id = t.conversation_id',
        'SELECT * FROM unsettled',
        'SELECT id FROM conversations WHERE talk_id IS NULL OR talk_id <> '
            '(SELECT min(id) FROM conversations o WHERE o.id = '
            'conversations.id OR o.together = conversations.together)',
        'SELECT id FROM conversations c WHERE name IS NULL AND side IS NULL '
            'AND NOT EXISTS '
            '(SELECT 1 FROM filed WHERE conversation_id = c.id) AND NOT EXISTS '
            '(SELECT 1 FROM topics WHERE conversation_id = c.id)',
        for (final (table, id) in [
          ('conversation_counts', 'conversation_id'),
          ('lane_counts', 'lane_id'),
        ])
          'SELECT * FROM (SELECT $id, count(*) AS n, sum(is_unread) AS u, '
              'max(received_at) AS t FROM filed WHERE state = 0 '
              'GROUP BY $id) f FULL JOIN $table c ON c.$id = f.$id '
              'WHERE f.n IS NOT c.mails OR f.u IS NOT c.unread '
              'OR f.t IS NOT c.newest_at',
        'SELECT * FROM (SELECT talk_id, sum(mails) AS n, sum(unread) AS u, '
            'max(newest_at) AS t FROM conversation_counts JOIN conversations '
            'ON id = conversation_id GROUP BY talk_id) f '
            'FULL JOIN talk_counts c ON c.talk_id = f.talk_id '
            'WHERE f.n IS NOT c.mails OR f.u IS NOT c.unread '
            'OR f.t IS NOT c.newest_at',
      ]) {
        expect(await ask(wrong), isEmpty, reason: wrong);
      }
    }
  }
}

Future<void> _cleaned(MailStore store) async {
  for (final account in await store.accounts()) {
    await (await store.box(account.id)).rawStore.cleaned;
  }
}

void main() {
  late final MailStorage base;
  late final Directory build;

  setUpAll(() async {
    base = await MailStorage.temporary();
    await prepare(base);
    build = Directory.systemTemp.createTempSync('killed-write-');
    final result = await Process.run(Platform.resolvedExecutable, [
      'build', 'cli', '-t', 'test/support/killed_write.dart', //
      '-o', build.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() async {
    build.deleteSync(recursive: true);
    await base.dispose();
  });

  Future<Process> start(MailStorage at, String write, int point) =>
      Process.start('${build.path}/bundle/bin/killed_write', [
        at.directory.path,
        base64Encode(at.key.extractBytes()),
        write,
        '$point',
      ]);

  /// Opens the store after a kill and looks at everything.
  Future<List<String>> look(MailStorage at, String write) async {
    final store = await openFor(write, at);
    await _cleaned(store);
    final seen = await _seen(at, store);
    await _expectWhole(at);
    // What nothing leads to goes when it is tidied.
    for (final account in await store.accounts()) {
      final box = await store.box(account.id);
      // As if every folder had been read to its end.
      for (final folder in await box.folders()) {
        final uidValidity = folder.uidValidity;
        if (uidValidity == null || folder.uidNext != null) continue;
        await box.applyNews(
          FolderNews(folderId: folder.id, uidValidity: uidValidity, uidNext: 1),
        );
      }
      await box.forgetLost(killedAt);
      await _cleaned(store);
      final ids = {for (final mail in await box.allMails()) mail.id};
      expect(ids, containsAll(await box.rawStore.mailIds()));
      final held = {for (final entry in await box.entries()) entry.mailId};
      for (final id in ids) {
        expect(
          held.contains(id) ||
              (await box.placesOf(id)).isNotEmpty ||
              // They stay without a place until they are found again.
              write == 'belongTo' && await box.conversations.mail(id) != null,
          isTrue,
        );
      }
    }
    final known = (await store.accounts()).length;
    expect(
      at.fileNames.where((name) => name.endsWith('_raw.db')),
      hasLength(known),
    );
    await store.close();
    await at.closeAll();
    return seen;
  }

  test('every method that writes is among them', () {
    final methods = {
      for (final file in [
        'store/mail_box',
        'store/mail_checks',
        'store/mail_store',
        'talks/mail_conversations',
      ])
        for (final match in RegExp(
          r'^  Future<(?:[^()\n]|\(\{[^()\n]*\}\))*?> ([a-z]\w*)\(',
          multiLine: true,
        ).allMatches(File('lib/src/$file.dart').readAsStringSync()))
          match[1]!,
    };
    const reading = {
      'identities', 'folders', 'knownUids', 'mailsOfProvider', 'page', //
      'allMails', 'mail', 'placesOf', 'head', 'partsOf', 'raw', 'part',
      'entries', 'readyEntries', 'accounts', 'box', 'close', 'read',
      'conversation', 'withPerson', 'lanes', 'lane', 'mails', 'thread',
      'candidates', 'alike', 'due', 'toCheck', 'hasWrittenTo', 'oddNames',
      'newestHeads', 'unreadContents', 'knownDomains', 'storedAfter',
      'lost', 'looked', 'knownInSpam', 'falseFrom', 'hiddenRecipients',
      'received', 'calling', 'brief', 'placesOfAll', 'heads', 'sends',
      'nextDue', 'unknownEntries',
      'mailsWith', 'countTo', 'oldestIn', 'openIndex',
      // Only a part of what saveIdentity does, and what settle does.
      'setOwnAddresses', 'settleAll',
    };
    expect(methods.length, greaterThan(30));
    expect(methods.difference(reading), {
      for (final write in mailWrites.keys)
        if (write != 'dropOldAtStart') write,
    });
  });

  for (final write in mailWrites.keys) {
    test('killed at every point of $write', () async {
      final before = await () async {
        final copy = base.snapshot();
        final seen = await look(copy, write);
        await copy.dispose();
        return seen;
      }();
      final results = <(bool, List<String>)>[];
      for (var point = 0; ; point++) {
        final copy = base.snapshot();
        try {
          final process = await start(copy, write, point);
          final errors = process.stderr.transform(utf8.decoder).join();
          final said = await process.stdout.transform(utf8.decoder).join();
          expect(await process.exitCode, -9, reason: await errors);
          final isConfirmed = said.contains('confirmed');
          results.add((isConfirmed, await look(copy, write)));
          if (isConfirmed) break;
        } finally {
          await copy.dispose();
        }
      }
      // The last one was confirmed and killed right after.
      final after = results.last.$2;
      expect(after, switch (write) {
        'dropOldAtStart' => anything,
        // The mail that waits here is due already.
        'rebuildConversations' || 'sendWithoutWaiting' || 'restore' => before,
        _ => isNot(before),
      });
      for (final (point, (_, seen)) in results.indexed) {
        // A mail of which not all was here when it ended leads to nothing.
        final real = write == 'send' && seen.length == before.length + 1
            ? (seen.where((line) => !line.startsWith('mail 14 ')).toList())
            : seen;
        expect(
          real,
          // To undo something, it has to be done first.
          write == 'restore'
              ? anyOf([equals(before), hasLength(before.length - 1)])
              : anyOf([equals(before), equals(after)]),
          reason: 'point $point',
        );
      }
      expect(results.length, greaterThan(1));
    });
  }

  test('killed at any moment, nothing that was confirmed is missing', () async {
    final random = Random(5);
    var most = 0;
    for (var i = 0; i < 15; i++) {
      final copy = base.snapshot();
      try {
        final process = await start(copy, 'stream', 1 << 40);
        final errors = process.stderr.transform(utf8.decoder).join();
        final lines = <String>[];
        await for (final line
            in process.stdout
                .transform(utf8.decoder)
                .transform(const LineSplitter())) {
          lines.add(line);
          if (lines.length != 1 + i) continue;
          // Not in step with the writes.
          await Future<void>.delayed(
            Duration(microseconds: random.nextInt(30000)),
          );
          process.kill(ProcessSignal.sigkill);
        }
        expect(await process.exitCode, -9, reason: await errors);
        most = max(most, lines.length);
        final store = await openFor('stream', copy);
        await _cleaned(store);
        final box = await store.box((await store.accounts()).single.id);
        final entries = {for (final e in await box.entries()) e.id: e};
        final uids = await box.knownUids(1);
        // The line itself can be cut off by the kill.
        for (final line in lines.where((l) => l.split(' ').length == 3)) {
          final [uid, id, entry] = [
            for (final part in line.split(' ')) int.parse(part),
          ];
          if (line == lines.last && !entries.containsKey(entry)) {
            fail('entry $entry was confirmed');
          }
          expect(uids, contains(uid));
          expect((await box.raw(id))!.length, (await box.mail(id))!.size);
          expect(entries[entry]!.state, EntryState.unknown);
        }
        // Where the folder stands and what is in it fit together.
        final folder = (await box.folders()).firstWhere((f) => f.id == 1);
        expect(folder.uidNext, uids.keys.last + 1);
        await _expectWhole(copy);
        await store.close();
      } finally {
        await copy.dispose();
      }
    }
    expect(most, greaterThan(5));
  });

  test('killed at every point while the files are made', () async {
    for (var point = 0; ; point++) {
      final empty = await MailStorage.temporary();
      try {
        final process = await start(empty, 'first', point);
        final errors = process.stderr.transform(utf8.decoder).join();
        final said = await process.stdout.transform(utf8.decoder).join();
        expect(await process.exitCode, -9, reason: await errors);
        final store = await empty.openStore(now: () => killedAt);
        final accounts = await store.accounts();
        for (final account in accounts) {
          await (await store.box(account.id)).folder('INBOX');
        }
        await _cleaned(store);
        await _expectWhole(empty);
        await store.close();
        if (!said.contains('confirmed')) continue;
        expect(accounts, hasLength(1));
        // Each statement of the steps was one of them.
        expect(point, greaterThan(25));
        return;
      } finally {
        await empty.dispose();
      }
    }
  });
}
