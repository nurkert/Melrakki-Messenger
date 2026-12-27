// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show IdentityState;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Logs;

import '../support/bot_talk.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// The chat with the bot of a real bridge, started by
/// tool/with_simulated_bridge.sh.
void main() {
  if (Platform.environment['SIMULATED_BRIDGE'] == null) {
    test(
      'the chat with a real bot',
      () {},
      skip: 'SIMULATED_BRIDGE is not set',
    );
    return;
  }
  final accounts = TestAccounts();
  late Meddler line;
  var seed = DateTime.now().millisecondsSinceEpoch % 5000000;

  Future<MatrixAccount> signedIn(String prefix) async {
    line = Meddler();
    final account = await accounts.signIn(await register(prefix), line: line);
    await account.createIdentity();
    return account;
  }

  Future<Contact> contact(MatrixAccount account) async {
    final contact = await contactWith(account);
    if (contact is NoContact) fail('no contact: ${contact.problem}');
    return contact as Contact;
  }

  SignInMethod way(Contact contact, String flow) =>
      contact.methods.firstWhere((method) => method.id == flow);

  /// Nothing that was entered is anywhere: not in the files, neither as they
  /// are nor opened with their key, not in a log, and in no message of either
  /// side that is not deleted.
  Future<void> expectNoTrace(
    MatrixAccount account,
    Storage storage,
    BotRoom room,
    Set<String> entered, {
    required List<String> printed,
    String? log,
  }) async {
    final chatId = account.botChats.chatIdOf(room);
    final left = await tidied(room);
    expect(left.refused, 0);
    for (final one in await leftIn(account.sdkClient!, chatId)) {
      expect(one.type, 'm.room.message', reason: 'could not be read');
      for (final secret in entered) {
        expect(
          holds(one.text, secret),
          isFalse,
          reason: '$secret: ${one.text}',
        );
      }
    }
    // What the other side has deleted comes with the next sync.
    await account.close();
    final dump = await storage.dump();
    expect(dump, contains(chatId), reason: 'the control');
    if (log != null) expect(log, contains('simulated'), reason: 'the control');
    for (final secret in entered) {
      for (final row in dump.split('\n')) {
        expect(holds(row, secret), isFalse, reason: 'in the files: $row');
      }
      expect(printed.where((line) => holds(line, secret)), isEmpty);
      expect(holds('${Logs().outputEvents}', secret), isFalse);
      expect(
        holds(log ?? '', secret),
        isFalse,
        reason: 'in the log of the bridge',
      );
    }
  }

  /// Runs [body] and gives it everything that is printed.
  Future<void> listening(Future<void> Function(List<String> printed) body) {
    final printed = <String>[];
    return runZoned(
      () => body(printed),
      zoneSpecification: ZoneSpecification(
        print: (_, parent, zone, line) {
          printed.add(line);
          parent.print(zone, line);
        },
      ),
    );
  }

  test('the first contact', () async {
    final account = await signedIn('contact');
    final first = await contact(account);
    expect(first.greeting!.serviceName.value, 'Example');
    expect(first.accounts.logins, isEmpty);
    expect(first.methods, hasLength(10));
    expect(first.talk.version!.program, 'simulated');
    expect(first.room.secretTrail, SecretTrail.encryptedChat);
    expect(account.chats, isEmpty);
    final chatId = account.botChats.chatIdOf(first.room);
    // One talk at a time, and the next one goes on in the same chat.
    final second = await contactWith(account);
    expect((second as NoContact).problem, ContactProblem.isOpen);
    await first.talk.close();
    final third = await contact(account);
    expect(account.botChats.chatIdOf(third.room), chatId);
    await third.talk.close();
  });

  test('a device that nobody has confirmed is told so', () async {
    line = Meddler();
    final account = await accounts.signIn(await register('bare'), line: line);
    await account.ownIdentity.reaches(IdentityState.missing);
    final none = await contactWith(account) as NoContact;
    expect(none.problem, ContactProblem.deviceNotTrusted);
    expect(none.text!.value, contains('not trusted'));
  });

  test('a bridge that wants encryption says so in a readable chat', () async {
    final account = await signedIn('readable');
    final none = await contactWith(account, mayBeReadable: true) as NoContact;
    expect(none.problem, ContactProblem.wantsEncryption);
    expect(none.text!.value, contains('not encrypted'));
  });

  test(
    'nothing entered stays if the bridge is restarted before an answer',
    () async {
      await listening((printed) async {
        final other = await contact(await signedIn('admin'));
        final account = await signedIn('restart');
        final here = await contact(account);
        final entries = Entries(seed++);
        var isRestarted = false;
        final end = await goThrough(
          here.talk.signIn(way(here, 'phone')),
          entries,
          before: (step) async {
            if (step case AskStep(:final fields)
                when fields.single.label.value == 'Password' && !isRestarted) {
              isRestarted = true;
              await other.room.send(
                const Secret('!ex restart'),
                mustVanish: false,
                mayBeReadable: false,
                isWanted: () => true,
              );
              await Future<void>.delayed(const Duration(seconds: 1));
            }
          },
        );
        expect((end as SignInFailed).reason, FailReason.lost);
        await other.talk.close();
        await here.talk.close();
        // What the bridge does not know any more it takes for a command, and
        // writes its first word down. That is out of reach.
        await expectNoTrace(
          account,
          accounts.storages.last,
          here.room,
          entries.entered,
          printed: printed,
        );
      });
    },
  );

  test('nothing entered stays after signing in again', () async {
    await listening((printed) async {
      final account = await signedIn('again');
      final here = await contact(account);
      final entries = Entries(seed++);
      final first = await goThrough(
        here.talk.signIn(way(here, 'phone')),
        entries,
      );
      final login = (first as SignInDone).login.id;
      // The service ends the session, which this invented name brings about.
      await expectLater(
        here.talk.run('resolveIdentifier', {
          'account': login.value,
          'person': 'expire',
        }),
        throwsA(isA<BridgeFailure>()),
      );
      final second = await goThrough(
        here.talk.signIn(way(here, 'phone'), renew: login),
        entries,
      );
      expect(
        second,
        isA<SignInDone>(),
        reason: second is SignInFailed ? '${second.reason}' : null,
      );
      expect((second as SignInDone).login.id, login);
      final log = await bridgeLog();
      await here.talk.signOut(login);
      await here.talk.close();
      await expectNoTrace(
        account,
        accounts.storages.last,
        here.room,
        entries.entered,
        printed: printed,
        log: log,
      );
    });
  });

  for (final flow in [
    ...['phone', 'code', 'cookies', 'select', 'qr'],
    ...['qr-timeout', 'approve', 'passkey', 'late', 'fail'],
  ]) {
    test('nothing entered stays after a sign-in with $flow', () async {
      await listening((printed) async {
        final account = await signedIn('sign-in');
        final here = await contact(account);
        final entries = Entries(seed++);
        final end = await goThrough(here.talk.signIn(way(here, flow)), entries);
        final works = const {
          'phone',
          'code',
          'cookies',
          'select',
          'qr',
          'approve',
        }.contains(flow);
        expect(
          end,
          works ? isA<SignInDone>() : isA<SignInFailed>(),
          reason: end is SignInFailed ? '${end.reason}' : null,
        );
        // The bridge writes down which account is signed out.
        final log = await bridgeLog();
        // An account belongs to one person until then.
        if (end is SignInDone) await here.talk.signOut(end.login.id);
        await here.talk.close();
        await expectNoTrace(
          account,
          accounts.storages.last,
          here.room,
          {...entries.entered, ...entries.shown},
          printed: printed,
          log: log,
        );
      });
    });
  }

  /// Ends the program at a request of a sign-in: before the server has it, or
  /// after that and before the answer. Then the app starts anew with what was
  /// on the disk, and nobody opens the chat.
  Future<bool> killedAt(int point, {required bool isAfter}) async {
    final account = await signedIn('killed');
    final here = await contact(account);
    final chatId = account.botChats.chatIdOf(here.room);
    final entries = Entries(seed++);
    final before = Set.of(accounts.storages);
    var requests = 0;
    Storage? left;
    bool isPoint(Passing request) {
      if (left != null ||
          !request.path.contains('/send/') &&
              !request.path.contains('/redact/') ||
          requests++ < point) {
        return false;
      }
      accounts.storages.add(left = accounts.storages.last.snapshot());
      return true;
    }

    isAfter ? line.cutsAfter = isPoint : line.cutsBefore = isPoint;
    final signIn = here.talk.signIn(way(here, 'phone'));
    final end = goThrough(signIn, entries).then<void>((_) {}, onError: (_) {});
    while (left == null) {
      final isOver = await Future.any([
        end.then((_) => true),
        Future<bool>.delayed(const Duration(milliseconds: 20), () => false),
      ]);
      if (isOver) break;
    }
    await account.close();
    if (left == null) {
      expect(accounts.storages.toSet(), before);
      return false;
    }
    line = Meddler();
    final again = await accounts.open(left!, line);
    await eventually('a chat without secrets, killed at $point', () async {
      final texts = await leftIn(again.sdkClient!, chatId);
      return texts.any(
            (one) =>
                one.type == 'm.room.encrypted' ||
                entries.entered.any((secret) => holds(one.text, secret)),
          )
          ? null
          : true;
    });
    // What the bot has still said to it goes as well.
    await Future<void>.delayed(const Duration(seconds: 1));
    final dump = StringBuffer();
    for (final one in await leftIn(again.sdkClient!, chatId)) {
      dump.writeln(one.text);
    }
    await again.close();
    dump.write(await left!.dump());
    for (final secret in entries.entered) {
      for (final row in '$dump'.split('\n')) {
        expect(holds(row, secret), isFalse, reason: 'at $point: $row');
      }
    }
    return true;
  }

  for (final isAfter in [false, true]) {
    test('nothing entered stays if the app is killed at a request, '
        '${isAfter ? 'after' : 'before'} the server has it', () async {
      var point = 0;
      while (await killedAt(point, isAfter: isAfter)) {
        point++;
      }
      // The command, five entries with their deletions, and the lists.
      expect(point, greaterThan(12));
    }, timeout: const Timeout(Duration(minutes: 12)));
  }
}
