// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show IdentityState;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Logs;

import '../support/bot_talk.dart';
import '../support/bridge.dart';
import '../support/homeserver.dart';
import '../support/meddler.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// What the bridge writes into its log from now on.
final class LogPart {
  LogPart._(this._start);

  static Future<LogPart> begin() async => LogPart._((await bridgeLog()).length);

  final int _start;

  Future<void> expectClean(Set<String> entered) async {
    final whole = await bridgeLog();
    expect(whole, contains('Bridge started'), reason: 'the control');
    for (final row in whole.substring(_start).split('\n')) {
      // It writes down which account is signed out, here a phone number. It
      // was told that by the service, not by the entry.
      if (row.contains('"message":"Deleting user login"')) continue;
      for (final secret in entered) {
        expect(holds(row, secret), isFalse, reason: '$secret in the log: $row');
      }
    }
  }
}

/// The chat with the bot of a real bridge, started by
/// server/with_bridge.py.
void main() {
  if (bridgeApi == null) {
    test('the chat with a real bot', () {}, skip: 'BRIDGE_API is not set');
    return;
  }
  final accounts = TestAccounts();
  late Meddler line;
  late final Directory build;
  setUpAll(() async {
    build = Directory.systemTemp.createTempSync('killed-sign-in-');
    final dart = '${Platform.environment['FLUTTER_ROOT']}/bin/dart';
    final result = await Process.run(dart, [
      'build', 'cli', '-t', 'test/support/killed_sign_in.dart', //
      '-o', build.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
  tearDownAll(() => build.deleteSync(recursive: true));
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
    required LogPart log,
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
    await log.expectClean(entered);
    for (final secret in entered) {
      for (final row in dump.split('\n')) {
        expect(holds(row, secret), isFalse, reason: 'in the files: $row');
      }
      expect(printed.where((line) => holds(line, secret)), isEmpty);
      expect(holds('${Logs().outputEvents}', secret), isFalse);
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
    // That came without encryption, so anybody could have said it.
    expect(none.text, isNull);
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
        final log = await LogPart.begin();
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
        await expectNoTrace(
          account,
          accounts.storages.last,
          here.room,
          entries.entered,
          printed: printed,
          log: log,
        );
      });
    },
  );

  test('nothing entered stays after signing in again', () async {
    await listening((printed) async {
      final log = await LogPart.begin();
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
    ...['phone', 'code', 'cookies', 'page', 'select', 'qr'],
    ...['qr-timeout', 'approve', 'passkey', 'late', 'fail'],
  ]) {
    test('nothing entered stays after a sign-in with $flow', () async {
      await listening((printed) async {
        final log = await LogPart.begin();
        final account = await signedIn('sign-in');
        final here = await contact(account);
        final entries = Entries(seed++);
        final end = await goThrough(here.talk.signIn(way(here, flow)), entries);
        final works = const {
          'phone',
          'code',
          'cookies',
          'page',
          'select',
          'qr',
          'approve',
        }.contains(flow);
        expect(
          end,
          works ? isA<SignInDone>() : isA<SignInFailed>(),
          reason: end is SignInFailed ? '${end.reason}' : null,
        );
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

  /// Kills the program at a request of a sign-in: before the server has it, or
  /// after that and before the answer. Then the app starts anew with what is on
  /// the disk, and nobody opens the chat. False if there is no such request.
  Future<bool> killedAt(
    int point, {
    required bool isAfter,
    required String flow,
  }) async {
    final log = await LogPart.begin();
    final storage = await accounts.newStorage();
    final number = seed++;
    final app = await Process.start('${build.path}/bundle/bin/killed_sign_in', [
      Directory.current.path,
      storage.directory.path,
      base64Encode(storage.key.extractBytes()),
      await register('killed'),
      '$number',
      '$point',
      isAfter ? 'after' : 'before',
      flow,
    ]);
    final errors = app.stderr.transform(utf8.decoder).join();
    final output = await app.stdout
        .transform(utf8.decoder)
        .join()
        .timeout(
          const Duration(minutes: 1),
          onTimeout: () {
            app.kill(ProcessSignal.sigkill);
            return '';
          },
        );
    final code = await app.exitCode;
    final printed = '$output${await errors}';
    if (code == 0) {
      expect(output, contains('over'));
      return false;
    }
    expect(code, -ProcessSignal.sigkill.signalNumber, reason: printed);
    final chatId = output.trim();
    expect(chatId, startsWith('!'), reason: printed);

    final entered = {
      ...{Entries(number).phone, Entries.code, Entries.wrongCode},
      ...{Entries.password, Entries.wrongPassword},
      ...{'session-${Entries(number).nickname}'},
      ...{'visible-${Entries(number).nickname}'},
    };
    line = Meddler();
    final again = await accounts.open(storage, line);
    Future<void> isClean() =>
        eventually('a chat without secrets, killed at $point', () async {
          final texts = await leftIn(again.sdkClient!, chatId);
          return texts.any(
                (one) =>
                    one.type == 'm.room.encrypted' ||
                    entered.any((secret) => holds(one.text, secret)),
              )
              ? null
              : true;
        });
    await isClean();
    // The bot can still answer what was asked last. That goes as well.
    await Future<void>.delayed(const Duration(seconds: 1));
    await isClean();
    final left = StringBuffer(printed);
    for (final one in await leftIn(again.sdkClient!, chatId)) {
      left.writeln(one.text);
    }
    await again.close();
    left.write(await storage.dump());
    expect('$left', contains(chatId), reason: 'the control');
    for (final secret in entered) {
      for (final row in '$left'.split('\n')) {
        expect(holds(row, secret), isFalse, reason: 'at $point: $row');
      }
    }
    await log.expectClean(entered);
    return true;
  }

  for (final (flow, least) in [
    // The command, five entries with their deletions, and the lists.
    ('phone', 12),
    // What the page has given, in one line.
    ('page', 5),
  ]) {
    for (final isAfter in [false, true]) {
      test('nothing entered stays if the app is killed at a request, '
          '${isAfter ? 'after' : 'before'} the server has it, $flow', () async {
        var point = 0;
        while (await killedAt(point, isAfter: isAfter, flow: flow)) {
          point++;
        }
        expect(point, greaterThan(least));
      }, timeout: const Timeout(Duration(minutes: 12)));
    }
  }
}
