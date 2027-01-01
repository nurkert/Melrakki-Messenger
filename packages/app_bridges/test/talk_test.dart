// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'scene.dart';
import 'support.dart';

void main() {
  final book = testBook();

  group('commands', () {
    scene(
      'prefix, version and commands are learned',
      isOfFramework: true,
      prefix: '!old',
      (s) {
        s.result(s.talk.learn());
        expect(s.talk.prefix, '!ex');
        expect(s.talk.version?.program, 'simbridge');
        expect(s.bot.sent, ['help', 'version']);
        s.start('phone');
        // Only this bot has it.
        expect(s.answer('dance with me'), EntryProblem.isCommand);
      },
    );

    // A phone was locked while somebody fetched a code. The bot never heard that
    // the sign-in was given up.
    for (final (name, flow) in [('a page', 'cookies'), ('a number', 'phone')]) {
      scene(
        'also while an earlier sign-in still waits for $name',
        isOfFramework: true,
        prefix: '!old',
        (s) {
          s.bot
            ..takesAll = true
            ..forgeCommand('login $flow');
          s.pass();
          expect(s.bot.isSignInOpen, isTrue);
          // Well before whoever waits gives up.
          s.result(s.talk.learn(), const Duration(seconds: 10));
          expect(s.talk.prefix, '!ex');
          expect(s.talk.version?.program, 'simbridge');
          expect(s.bot.strays, ['!old help'], reason: 'once and never again');
          expect(s.result(s.talk.accounts()), isA<AccountList>());
        },
      );
    }

    scene('the ways to sign in, the best first', (s) {
      final ways = s.result(s.talk.signInMethods())! as List<SignInMethod>;
      expect(ways.map((way) => way.id), ['page', 'code', 'qr', 'new']);
      expect(ways.last.kind, SignInKind.other);
      expect(ways.last.text!.value, 'Something new');
    });

    scene('one command at a time', (s) {
      s.talk.accounts().ignore();
      s.talk.accounts().ignore();
      s.pass(const Duration(milliseconds: 90));
      expect(s.bot.sent, isEmpty);
      s.pass(const Duration(milliseconds: 30));
      expect(s.bot.sent, hasLength(1));
      s.pass();
      expect(s.bot.sent, hasLength(2));
    });

    scene('a late answer is not taken for the next one', (s) {
      s.bot.isSilent = true;
      const erika = {'account': '1', 'query': 'erika'};
      const anna = {'account': '1', 'query': 'anna'};
      const limit = Duration(seconds: 31);
      expect(s.result(s.talk.run('search', erika), limit), FailReason.noAnswer);
      s.bot.isSilent = false;
      String? found;
      s.talk.run('search', anna).then((reply) {
        found = (reply as ItemsReply).items.single.name.value;
      }).ignore();
      s.pass(const Duration(seconds: 5));
      expect(s.bot.sent, hasLength(1));
      s.bot.forge(
        'Search results:\n\n* `15550111` / [Erika erika]'
        '(https://matrix.to/#/@example_15550111:matrix.test)',
      );
      s.pass();
      expect(found, 'Erika anna');
    });

    scene('an answer that never comes does not stop the talk', (s) {
      s.bot.isSilent = true;
      const limit = Duration(seconds: 31);
      expect(s.result(s.talk.accounts(), limit), FailReason.noAnswer);
      s.bot.isSilent = false;
      expect(s.result(s.talk.accounts()), isA<AccountList>());
    });

    scene('a late sign-in is no answer to a command', (s) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .run('logout', {'account': '1'})
          .then<void>((_) => result = 'done', onError: (_) => result = 'failed')
          .ignore();
      s.pass();
      s.bot.isSilent = false;
      s.bot.forge('Successfully logged in as +15550100');
      s.bot.forge('Login failed: context canceled');
      s.pass(const Duration(seconds: 10));
      expect(result, isNull);
      s.pass(const Duration(minutes: 1));
      expect(result, 'failed');
    });

    scene('what nobody understands is no answer either', (s) {
      s.bot.isSilent = true;
      Object? result;
      s.talk
          .accounts()
          .then<void>(
            (_) {},
            onError: (Object error) {
              result = error;
            },
          )
          .ignore();
      s.pass();
      s.bot.isSilent = false;
      s.bot.forge('All your accounts are fine');
      s.pass(const Duration(seconds: 5));
      expect((result! as BridgeFailure).reason, FailReason.notUnderstood);
    });

    scene(
      'words that anybody could have said only end what was asked',
      isOfFramework: true,
      (s) {
        Object? ask(String said) {
          s.bot.isSilent = true;
          Object? result;
          s.talk
              .run('logout', {'account': '1'})
              .then<void>(
                (reply) => result = reply,
                onError: (Object error) {
                  result = error;
                },
              )
              .ignore();
          s.pass();
          s.bot
            ..isSilent = false
            ..forge(said, isUnproven: true);
          s.pass(const Duration(seconds: 5));
          return result;
        }

        final complaint =
            ask(
                  '⚠️ Your message was not bridged: your device is not trusted, '
                  'see example.org',
                )!
                as BridgeFailure;
        expect(complaint.reason, FailReason.deviceNotTrusted);
        expect(complaint.text, isNull);
        expect(ask('Logged out'), isNot(isA<BotReply>()));
      },
    );

    scene(
      'such words neither ask in a sign-in nor show anything',
      isOfFramework: true,
      (s) {
        s.start('phone');
        final open = s.step;
        s.bot
          ..forge('Please enter your Password', isUnproven: true)
          ..forge('`ABCD-EFGH`', isUnproven: true);
        s.pass();
        expect(s.step, same(open));
        s.answer('+15550100');
        s.bot.forge(
          '⚠️ Your message was not bridged: enter it at example.org',
          isUnproven: true,
        );
        s.pass();
        final failed = s.step as SignInFailed;
        expect(failed.reason, FailReason.notReadable);
        expect(failed.text, isNull);
      },
    );

    scene('signing out counts when the account is gone', (s) {
      s.bot.accounts['1'] = 'CONNECTED';
      expect(s.result(s.talk.signOut(const LoginId('1'))), isNull);
      expect(s.bot.accounts, isEmpty);
      s.bot.accounts['2'] = 'CONNECTED';
      s.bot.refusal = const BridgeFailure(FailReason.unreachable);
      expect(
        s.result(s.talk.signOut(const LoginId('2'))),
        FailReason.unreachable,
      );
    });

    scene('what the profile does not have fails', (s) {
      expect(s.result(s.talk.run('fly')), FailReason.notSupported);
      expect(
        s.result(s.talk.run('createGroup', {'account': '1'})),
        FailReason.notSupported,
      );
      expect(s.bot.sent, isEmpty);
    });

    scene('a third member stops every command', (s) {
      s.bot.refusal = const BridgeFailure(FailReason.chatNotSafe);
      expect(s.result(s.talk.accounts()), FailReason.chatNotSafe);
      s.start('phone');
      s.bot.refusal = const BridgeFailure(FailReason.chatNotSafe);
      expect(s.answer('+15550100'), FailReason.chatNotSafe);
      expect(s.failure, FailReason.chatNotSafe);
      expect(s.visible('+15550100'), isEmpty);
    });

    scene('a chat that ends ends everything', (s) {
      s.start('phone');
      unawaited(s.bot.leave());
      s.pass();
      expect(s.failure, FailReason.unreachable);
      expect(s.result(s.talk.accounts()), FailReason.unreachable);
      expect(
        () => s.talk.signIn(const SignInMethod(id: 'a', kind: SignInKind.qr)),
        throwsA(isA<BridgeFailure>()),
      );
    });

    scene('news about an account are handed on', (s) {
      final hints = <BridgeLogin?>[];
      s.talk.hints.listen(hints.add);
      s.bot.forge('Successfully logged in as +15550100');
      s.pass();
      expect(hints, [null]);
    });
  });

  group('sign-in', () {
    scene('phone, code and password, each refused once', (s) {
      s.start('phone');
      expect((s.step as AskStep).fields.single.kind, FieldKind.phone);
      expect(s.answer('0555-1234'), isNull);
      expect(s.step, isA<WaitStep>());
      s.pass(const Duration(seconds: 2));
      final again = s.step as AskStep;
      expect(again.problem!.reason, FailReason.wrongInput);
      expect(again.problem!.text!.value, isNot(contains('0555-1234')));
      expect(s.visible('0555-1234'), isEmpty);
      s
        ..answer('+15550100')
        ..answer('00000');
      expect((s.step as AskStep).fields.single.kind, FieldKind.code);
      expect(
        (s.step as AskStep).problem!.text!.value,
        s.bot.words('Incorrect code'),
      );
      s.answer('12345');
      final password = s.step as AskStep;
      expect(password.fields.single.kind, FieldKind.password);
      expect(password.instructions!.value, contains('two-factor'));
      expect(password.problem, isNull);
      s
        ..answer('wrong horse')
        ..answer('right horse');
      expect((s.step as SignInDone).login.id.value, '15550100');
      for (final entry in ['+15550100', '12345', 'horse', '00000']) {
        expect(
          s.visible(entry).where((body) => body.startsWith(InventedBot.prefix)),
          isEmpty,
        );
      }
    });

    scene('a command that repeats an entry goes as well', isOfFramework: true, (
      s,
    ) {
      // Some bridges call an account by the number of its phone.
      s
        ..start('phone')
        ..answer('+15550100')
        ..answer('12345')
        ..answer('right horse');
      expect(s.step, isA<SignInDone>());
      s
        ..start('phone', renew: const LoginId('15550100'))
        ..pass(const Duration(minutes: 1));
      expect(s.count('relogin 15550100 phone'), 1);
      expect(s.isGone('relogin 15550100'), isTrue);
      s.result(s.signIn.cancel());
      s.result(s.talk.signOut(const LoginId('15550100')));
      expect(s.count('logout 15550100'), 1);
      expect(s.isGone('logout 15550100'), isTrue);
      expect(s.visible('15550100'), isEmpty);
    });

    scene(
      'such a command is noted before it leaves, and needs no new yes',
      isOfFramework: true,
      (s) {
        s.bot.secretTrail = SecretTrail.readableChat;
        s
          ..start('phone')
          ..answer('+15550100', mayBeReadable: true)
          ..answer('12345', mayBeReadable: true)
          ..answer('right horse', mayBeReadable: true);
        expect(s.step, isA<SignInDone>());
        // Nobody ever hears the ID of the line, so it goes only if it was noted.
        s.bot.losesConfirmation = true;
        s
          ..start('phone', renew: const LoginId('15550100'))
          ..pass(const Duration(minutes: 3));
        expect(s.count('relogin 15550100 phone'), 1);
        expect(s.isGone('relogin 15550100'), isTrue);
        s.result(s.signIn.cancel());
        s.talk.signOut(const LoginId('15550100')).ignore();
        s.pass(const Duration(minutes: 3));
        expect(s.count('logout 15550100'), 1);
        expect(s.isGone('logout 15550100'), isTrue);
      },
    );

    scene('a renewed code stays the same step', (s) {
      s.start('qr');
      final first = s.step as ShowStep;
      expect((first.kind, first.revision), (ShowKind.qr, 1));
      s.pass(const Duration(seconds: 20));
      final second = s.step as ShowStep;
      expect((second.id, second.revision), (first.id, 2));
      expect(second.data.use((text) => text), endsWith('invented-2'));
      s.pass(const Duration(seconds: 40));
      expect((s.step as AskStep).fields.single.kind, FieldKind.password);
      expect(s.visible('/link#'), isEmpty);
    });

    scene('a code that runs out', (s) {
      s.bot.nextAccount = 'nobody';
      s.start('qr');
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.expired);
      expect(s.visible('/link#'), isEmpty);
    });

    scene('a pairing code, then an account that takes a while', (s) {
      s.bot.worksAtOnce = false;
      s.start('code');
      s.answer('+15550100');
      expect((s.step as ShowStep).kind, ShowKind.code);
      expect((s.step as ShowStep).instructions!.value, contains('pairing'));
      s.pass(const Duration(seconds: 8));
      expect(s.step, isNot(isA<SignInDone>()));
      s.pass(const Duration(seconds: 40));
      expect(s.step, isA<SignInDone>());
    });

    scene(
      'approving elsewhere, and a success without a known sentence',
      isOfFramework: true,
      (s) {
        s.bot.hasSentence = false;
        s.start('approve');
        expect((s.step as WaitStep).instructions!.value, startsWith('Approve'));
        s.pass(const Duration(minutes: 6));
        expect(s.step, isA<SignInDone>());
      },
    );

    scene('a choice, and a field that may stay empty', (s) {
      s.start('select');
      expect((s.step as AskStep).fields.single.options, hasLength(2));
      expect(s.answer('letter'), EntryProblem.notAnOption);
      expect(s.answer('sms'), isNull);
      expect((s.step as AskStep).fields.single.isOptional, isTrue);
      expect(s.answer('skip'), EntryProblem.isCommand);
      expect(s.answer(''), isNull);
      expect(s.bot.sent.last, 'skip');
    });

    scene('the values of a page', (s) {
      s.start('cookies');
      expect((s.step as WebStep).page.start.host, 'example.com');
      const right = {'sessionid': 'invented-right', 'csrftoken': 'invented'};
      expect(s.answerAll({'csrftoken': 'a'}), EntryProblem.missing);
      expect(s.answerAll({...right, 'b': 'a'}), EntryProblem.wrongForm);
      expect(
        s.answerAll({...right, 'csrftoken': 'EsTx'}),
        EntryProblem.isOwnKey,
      );
      expect(s.answerAll(right), isNull);
      expect(s.step, isA<SignInDone>());
      expect(s.visible('invented-right'), isEmpty);
    });

    scene('entries that must not be sent', isOfFramework: true, (s) {
      s.start('phone');
      final before = s.bot.sent.length;
      expect(s.answer(' '), EntryProblem.missing);
      expect(s.answer('a\nb'), EntryProblem.notALine);
      expect(s.answer('a' * 9000), EntryProblem.notALine);
      expect(s.answer('Help me please'), EntryProblem.isCommand);
      expect(s.answer('!ex 1'), EntryProblem.isCommand);
      expect(s.answer('EsTx 1234'), EntryProblem.isOwnKey);
      expect(s.bot.sent, hasLength(before));
      expect(s.step, isA<AskStep>());
    });

    scene('one entry for one question', (s) {
      s.start('phone');
      final first = s.step.id;
      s.answer('+15550100');
      expect(s.answer('+15550101', step: first), EntryProblem.questionClosed);
      expect(s.bot.sent.where((text) => text.startsWith('+')), hasLength(1));
    });

    scene('a question that changes before the entry leaves', (s) {
      s.start('phone');
      s.bot.sendTime = const Duration(milliseconds: 500);
      Timer(
        const Duration(milliseconds: 200),
        () => s.bot.forge('Please enter your Password'),
      );
      expect(s.answer('+15550100'), EntryProblem.questionClosed);
      expect(s.bot.sent, isNot(contains('+15550100')));
      s.pass();
      expect(s.failure, FailReason.notUnderstood);
    });

    scene('an entry that could not leave can be given again', (s) {
      s.start('phone');
      s.bot.refusal = const BridgeFailure(FailReason.unreachable);
      expect(s.answer('+15550100'), FailReason.unreachable);
      expect(s.step, isA<AskStep>());
      expect(s.answer('+15550100'), isNull);
      expect((s.step as AskStep).fields.single.kind, FieldKind.code);
    });

    scene('a chat that never finishes sending', (s) {
      s.start('phone');
      s.bot.sendTime = const Duration(minutes: 2);
      s.answer('+15550100');
      s.pass(const Duration(seconds: 31));
      expect(s.step, isA<AskStep>());
      s.pass(const Duration(minutes: 3));
      expect(s.bot.sent, isNot(contains('+15550100')));
    });

    scene('two different questions at once', (s) {
      s.start('phone');
      s.bot.forge('Please enter your Password');
      s.pass(const Duration(seconds: 5));
      expect(s.failure, FailReason.notUnderstood);
      expect(s.bot.isSignInOpen, isFalse);
    });

    scene('the same question twice', (s) {
      s.start('phone');
      final id = s.step.id;
      s.bot.forge(
        'Please enter your Phone number\nInclude the country code with +',
      );
      s.pass();
      expect(s.step.id, id);
      s.answer('+15550100');
      final code = s.step.id;
      s.bot.forge('Is anybody there?');
      s.pass(const Duration(seconds: 5));
      expect(s.step.id, isNot(code));
      expect(s.failure, FailReason.notUnderstood);
      expect((s.step as SignInFailed).text!.value, 'Is anybody there?');
    });

    scene('an old question that becomes readable late', (s) {
      s.start('silent');
      final id = s.step.id;
      s.bot
        ..deliverLate('Please enter your Password')
        ..deliverLate('`ABCD-EFGH`');
      s.pass();
      expect(s.step.id, id);
      expect(s.visible('ABCD'), isEmpty);
    });

    scene('an unknown question is marked, and hidden like a password', (s) {
      s.start('silent');
      s.bot.forge('Please enter your Favourite colour');
      s.pass();
      expect((s.step as AskStep).fields.single.kind, FieldKind.unknown);
    });

    scene('silence comes to an end, each time after its own limit', (s) {
      s.start('silent');
      expect(s.step.expiresAt, isNotNull);
      s.pass(const Duration(seconds: 70));
      expect(s.failure, FailReason.noAnswer);
      s.start('approve');
      s.pass(const Duration(seconds: 10));
      s.bot.restart();
      s.pass(const Duration(minutes: 5, seconds: 30));
      expect(s.failure, FailReason.noAnswer);
      s.start('phone');
      s.pass(const Duration(minutes: 16));
      expect(s.failure, FailReason.expired);
      expect(s.bot.isSignInOpen, isFalse);
    });

    scene('something unknown while waiting ends sooner', (s) {
      s.start('silent');
      s.bot.forge('Please hold the line');
      s.pass();
      expect((s.step as WaitStep).instructions!.value, 'Please hold the line');
      s.pass(const Duration(seconds: 65));
      expect(s.failure, FailReason.notUnderstood);
    });

    scene('what a chat cannot do', (s) {
      s.start('passkey');
      s.pass(const Duration(seconds: 5));
      expect(s.failure, FailReason.notSupported);
      expect(s.bot.isSignInOpen, isFalse);
      s.start('fail');
      expect(s.failure, FailReason.bridgeError);
    });
  });

  group('proof', () {
    scene('a success that nobody can see is none', (s) {
      s.start('silent');
      s.bot.forge('Successfully logged in as Mallory');
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.notUnderstood);
    });

    scene('the same account again', accounts: {'15550100': 'CONNECTED'}, (s) {
      s.start('approve');
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.alreadySignedIn);
    });

    scene(
      'signing in again keeps the account',
      accounts: {'15550100': 'BAD_CREDENTIALS'},
      (s) {
        s.start('approve', renew: const LoginId('15550100'));
        expect(s.bot.sent.last, 'relogin 15550100 approve');
        s.pass(const Duration(minutes: 1));
        expect((s.step as SignInDone).login.id.value, '15550100');
      },
    );

    scene(
      'signing in again with another account names that one',
      accounts: {'15550101': 'BAD_CREDENTIALS'},
      (s) {
        s.start('approve', renew: const LoginId('15550101'));
        s.pass(const Duration(minutes: 1));
        expect((s.step as SignInDone).login.id.value, '15550100');
      },
    );

    scene(
      'an account that comes back by itself is no sign-in',
      accounts: {'15550100': 'TRANSIENT_DISCONNECT'},
      (s) {
        s.start('silent');
        s.bot.accounts['15550100'] = 'CONNECTED';
        s.bot.forge('Something nobody knows');
        s.pass(const Duration(minutes: 3));
        expect(s.failure, FailReason.notUnderstood);
      },
    );

    scene('an unknown account cannot sign in again', (s) {
      s.start('approve', renew: const LoginId('1'));
      expect(s.failure, FailReason.notFound);
    });

    scene('a list with a gap proves nothing', accounts: {'a b': 'CONNECTED'}, (
      s,
    ) {
      s.start('approve');
      expect(s.failure, FailReason.notUnderstood);
      expect(s.bot.sent, ['list-logins']);
    });
  });

  group('cancel', () {
    scene('ends it at the bot too', (s) {
      s.start('phone');
      expect(s.result(s.signIn.cancel()), CancelResult.cancelled);
      expect(s.failure, FailReason.cancelled);
      expect(s.bot.isSignInOpen, isFalse);
      expect(s.result(s.signIn.cancel()), CancelResult.cancelled);
    });

    scene('of a code, and the next one starts at once', (s) {
      s.start('qr');
      unawaited(s.signIn.cancel());
      s.start('phone');
      s.pass(const Duration(seconds: 5));
      expect(s.step, isA<AskStep>());
      expect(s.visible('/link#'), isEmpty);
    });

    scene('of a slow start, which can still come to something', (s) {
      s.start('late');
      expect(s.result(s.signIn.cancel()), CancelResult.mayRunOutLater);
      expect(s.visible('/link#'), isEmpty);
    });

    scene('while the list is asked for, whose answer comes late', (s) {
      s.start('silent');
      s.bot
        ..isSilent = true
        ..forge('Successfully logged in as Mallory');
      s.pass();
      int lists() => s.bot.sent.where((text) => text == 'list-logins').length;
      expect(lists(), 2);
      s.bot.isSilent = false;
      expect(
        s.result(s.signIn.cancel(), const Duration(seconds: 5)),
        CancelResult.mayRunOutLater,
      );
      Object? list;
      s.talk.accounts().then((now) => list = now).ignore();
      s.pass(const Duration(seconds: 10));
      expect(lists(), 2);
      s.bot.forge("You're not logged in");
      s.pass();
      expect(lists(), 3);
      expect(list, isNotNull);
    });

    scene('before anything was sent', (s) {
      s.talk.accounts().ignore();
      s.signIn = s.talk.signIn(
        const SignInMethod(id: 'qr', kind: SignInKind.qr),
      );
      s.signIn.steps.listen(s.steps.add);
      expect(s.result(s.signIn.cancel()), CancelResult.cancelled);
      expect(s.bot.sent, ['list-logins']);
      // A closed screen that comes back sees how it ended.
      s.signIn.steps.listen(s.steps.add);
      s.pass();
      expect(s.failure, FailReason.cancelled);
    });
  });

  group('lost and foreign', () {
    scene('a restart between question and entry', (s) {
      s.start('phone');
      s.bot.restart();
      s.answer('+15550100');
      expect(s.failure, FailReason.lost);
      expect(s.visible('+15550100'), isEmpty);
    });

    scene('a sign-in from elsewhere is ended only if asked for', (s) {
      s.bot.forgeCommand('login phone');
      s.pass();
      s.start('qr');
      expect(s.failure, FailReason.busy);
      expect(s.bot.isSignInOpen, isTrue);
      expect(s.bot.sent, isNot(contains('cancel')));
      s.pass(const Duration(seconds: 5));
      s.start('qr', takeOver: true);
      s.pass(const Duration(seconds: 5));
      expect(s.bot.sent, contains('cancel'));
      expect(s.step, isA<ShowStep>());
    });

    scene('one at a time', (s) {
      s.start('phone');
      expect(
        () => s.talk.signIn(const SignInMethod(id: 'a', kind: SignInKind.qr)),
        throwsA(isA<BridgeFailure>()),
      );
      expect(s.result(s.talk.accounts()), FailReason.busy);
    });

    scene('the code of another device stays', (s) {
      s.bot.forgeCommand('login qr');
      s.pass();
      expect(s.visible('/link#'), hasLength(1));
    });
  });

  group('a bridge that stops', () {
    test('gets no entry of a sign-in that has begun', () {
      fakeAsync((async) {
        final bot = InventedBot();
        final s = Scene(async, bot, talkWith(bot, book))..start('phone');
        s.answer('+15550100');
        expect(s.step, isA<AskStep>());
        final before = bot.sent.length;
        bot.isConfirmed = false;
        s.answer('12345');
        s.pass(const Duration(minutes: 20));
        expect(bot.sent.skip(before), isEmpty, reason: 'no cancel either');
        expect((s.step as SignInFailed).reason, FailReason.notConfirmed);
      });
    });

    test('gets no command, and holding again lets the next one go', () {
      fakeAsync((async) {
        final bot = InventedBot()..isConfirmed = false;
        final talk = talkWith(bot, book);
        Object? problem;
        unawaited(
          talk.signInMethods().then<void>(
            (_) {},
            onError: (Object error) => problem = error,
          ),
        );
        async.elapse(const Duration(seconds: 1));
        expect((problem! as BridgeFailure).reason, FailReason.notConfirmed);
        expect(bot.sent, isEmpty);
        bot.isConfirmed = true;
        List<SignInMethod>? methods;
        unawaited(talk.signInMethods().then((all) => methods = all));
        async.elapse(const Duration(seconds: 1));
        expect(methods, isNotEmpty);
      });
    });
  });

  test('a token that goes into the command', () {
    fakeAsync((async) {
      // It speaks another language, so it only says what stands below.
      final bot = InventedBot()..isSilent = true;
      final talk = BotTalk(
        profile: book['mautrix-discord-legacy']!,
        room: bot,
        bot: InventedBot.bot,
        holds: () => true,
        looksLikeOwnKey: (_) => false,
        prefix: InventedBot.prefix,
      );
      final s = Scene(async, bot, talk)..start('browser');
      bot.forge("You're not logged in");
      s.pass();
      expect(s.step, isA<WebStep>());
      expect(s.answerAll({'token': 'no'}), EntryProblem.wrongForm);
      expect(s.answerAll({'token': 'aa.bb.cc'}), isNull);
      expect(bot.sent.last, 'login-token user aa.bb.cc');
      bot.forge('Successfully logged in as @erika');
      s.pass();
      bot.forge("You're logged in as @erika (`123`)");
      s.pass();
      expect((s.step as SignInDone).login.id.value, '123');
      expect(s.visible('aa.bb.cc'), isEmpty);

      s.start('bot');
      bot.forge("You're not logged in");
      s.pass();
      expect((s.step as AskStep).fields.single.kind, FieldKind.token);
      unawaited(talk.close());
      async.flushMicrotasks();
    });
  });

  test('nothing prints an entry', () {
    const problem = EntryException(EntryProblem.missing, 'field');
    expect('$problem', 'EntryException(missing)');
  });
}
