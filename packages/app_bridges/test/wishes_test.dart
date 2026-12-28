// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'api_scene.dart';
import 'scene.dart';

const _login = LoginId('15550100');
const _in = {'15550100': 'CONNECTED'};
const _anew = {StepWish.back: WishWay.anew, StepWish.sendAgain: WishWay.anew};

void main() {
  group('in a chat', () {
    Object? wish(Scene s, StepWish wish, {StepId? at}) {
      Object? problem;
      s.signIn
          .wish(at ?? s.step.id, wish)
          .then<void>((_) {}, onError: (Object error) => problem = error)
          .ignore();
      s.pass(const Duration(seconds: 6));
      return switch (problem) {
        EntryException(:final problem) => problem,
        _ => problem,
      };
    }

    scene('back begins again, and no entry goes out twice', (s) {
      s.start('phone');
      expect(s.step.wishes, isEmpty, reason: 'nothing to go back to');
      expect(wish(s, StepWish.back), EntryProblem.questionClosed);
      s.answer('+15550100');
      expect(s.question, 'Code');
      expect(s.step.wishes, _anew);
      final old = s.step.id;
      expect(wish(s, StepWish.back), isNull);
      expect(s.question, 'Phone number');
      expect(s.step.wishes, isEmpty);
      expect(s.count('+15550100'), 1);
      expect(s.count('cancel'), 1);
      expect(s.count('login phone'), 2);
      expect(s.answer('12345', step: old), EntryProblem.questionClosed);
      expect(wish(s, StepWish.back, at: old), EntryProblem.questionClosed);
      s
        ..answer('+15550101')
        ..answer('12345')
        ..answer('right horse')
        ..pass(const Duration(seconds: 10));
      expect((s.step as SignInDone).login.id, _login);
      expect(s.bot.misplaced, isEmpty);
      expect(s.visible('+15550101'), isNot(contains('!ex +15550101')));
    });

    scene('only a code can be sent again', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      final old = s.step.id;
      s
        ..answer('12345')
        ..pass(const Duration(seconds: 2));
      expect(s.question, 'Password');
      expect(wish(s, StepWish.back, at: old), EntryProblem.questionClosed);
      expect(s.question, 'Password');
      expect(s.step.wishes, {StepWish.back: WishWay.anew});
      expect(wish(s, StepWish.sendAgain), EntryProblem.questionClosed);
      expect(s.count('cancel'), 0);
    });

    scene('it begins nothing if nobody knows whether the old one ended', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      s.bot.isSilent = true;
      wish(s, StepWish.sendAgain);
      s.pass(const Duration(minutes: 4));
      expect(s.failure, FailReason.noAnswer);
      expect(s.count('login phone'), 1);
    });

    scene('nor if the bot knows of none', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      s.bot.restart();
      wish(s, StepWish.back);
      expect(s.failure, FailReason.noAnswer);
      expect(s.count('login phone'), 1);
    });

    scene('it begins nothing if the old one has worked meanwhile', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      s.bot.accounts['15550100'] = 'CONNECTED';
      wish(s, StepWish.back);
      expect((s.step as SignInDone).login.id, _login);
      expect(s.count('login phone'), 1);
    });

    scene('it can be cancelled while it begins again', (s) {
      s
        ..start('phone')
        ..answer('+15550100');
      s.signIn.wish(s.step.id, StepWish.back).ignore();
      s.signIn.cancel().ignore();
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.cancelled);
      expect(s.count('login phone'), 1);
      expect(s.bot.isSignInOpen, isFalse);
    });

    scene('a code of before is not shown any more', (s) {
      s
        ..start('code')
        ..answer('+15550100');
      expect(s.step, isA<ShowStep>());
      expect(s.step.wishes, {StepWish.back: WishWay.anew});
      final code = s.bot.messages.values
          .lastWhere((message) => message.body == '`ABCD-EFGH`')
          .id;
      wish(s, StepWish.back);
      expect(s.question, 'Phone number');
      expect(s.visible('ABCD'), isEmpty);
      s.bot.say('`ABCD-EFGH`', replaces: code);
      s.pass();
      expect(s.question, 'Phone number');
      expect(s.visible('ABCD'), isEmpty);
    });
  });

  group('through the API', () {
    EntryProblem? wish(ApiScene s, StepWish wish, {StepId? at}) {
      EntryProblem? problem;
      s.signIn
          .wish(at ?? s.step.id, wish)
          .then<void>(
            (_) {},
            onError: (Object error) =>
                problem = (error as EntryException).problem,
          )
          .ignore();
      s.pass(const Duration(seconds: 3));
      return problem;
    }

    for (final speaks in [3, 4]) {
      apiScene('v$speaks: the bridge goes back itself', speaks: speaks, (s) {
        s.api.canGoBack = true;
        s
          ..start('phone')
          ..answer({'phone': '+15550100'});
        expect(s.step.wishes, {
          StepWish.back: WishWay.bridge,
          StepWish.sendAgain: WishWay.anew,
        });
        final old = s.step.id;
        expect(wish(s, StepWish.back), isNull);
        final back = s.step as AskStep;
        expect(back.fields.single.id, 'phone');
        expect(back.problem, isNull);
        expect(s.answer({'code': '1'}, to: old), EntryProblem.questionClosed);
        expect(s.requests('/login/start'), hasLength(1));
        s
          ..answer({'phone': '+15550122'})
          ..answer({'code': '12345'})
          ..answer({'password': 'right horse'});
        expect(s.done, '15550122');
      });
    }

    apiScene('back from a code, and the old wait means nothing', (s) {
      s.api.canGoBack = true;
      s.start('code');
      s.answer({'phone': '+15550100'});
      expect(s.step, isA<ShowStep>());
      expect(s.step.wishes, {StepWish.back: WishWay.bridge});
      final before = s.steps.length;
      wish(s, StepWish.back);
      expect(s.steps.skip(before).whereType<AskStep>(), hasLength(1));
      expect((s.step as AskStep).fields.single.id, 'phone');
      s.pass(const Duration(seconds: 30));
      expect((s.step as AskStep).fields.single.id, 'phone');
      expect(s.api.accounts, isEmpty);
    });

    apiScene('a lost answer to it is asked for again', (s) {
      s.api.canGoBack = true;
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      var lost = 0;
      s.api.instead = (request) async {
        if (!request.path.endsWith('/cancel') || lost++ > 0) return null;
        await Future<void>.value();
        throw const ApiLineBroken();
      };
      wish(s, StepWish.back);
      expect(lost, greaterThan(1));
      expect((s.step as AskStep).fields.single.id, 'phone');
      expect(s.api.taken, 1);
    });

    apiScene('without that it begins again', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      expect(s.step.wishes, _anew);
      expect(wish(s, StepWish.sendAgain), isNull);
      expect((s.step as AskStep).fields.single.id, 'phone');
      expect(s.step.wishes, isEmpty);
      expect(s.requests('/login/start'), hasLength(2));
      expect(s.requests('/login/cancel'), hasLength(1));
      expect(s.api.takenOf['+15550100'], 1);
      expect(s.api.open, 1);
      s
        ..answer({'phone': '+15550122'})
        ..answer({'code': '12345'})
        ..answer({'password': 'right horse'});
      expect(s.done, '15550122');
    });

    apiScene('nothing begins again if the end is not known', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      s.api.instead = (request) => request.path.contains('/login/cancel')
          ? throw const ApiLineBroken()
          : null;
      wish(s, StepWish.back);
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.noAnswer);
      expect(s.requests('/login/start'), hasLength(1));
    });

    apiScene('nor if the old one has worked meanwhile', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      s.api.accounts['15550100'] = 'CONNECTED';
      wish(s, StepWish.back);
      expect(s.done, '15550100');
      expect(s.requests('/login/start'), hasLength(1));
    });

    apiScene('nor if the list of accounts has a gap', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      s.api.accounts['not readable'] = 'CONNECTED';
      wish(s, StepWish.back);
      expect(s.failure, FailReason.noAnswer);
      expect(s.requests('/login/start'), hasLength(1));
    });

    apiScene('a cancel in the middle begins nothing', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      s.signIn.wish(s.step.id, StepWish.back).ignore();
      s.signIn.cancel().ignore();
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.cancelled);
      expect(s.requests('/login/start'), hasLength(1));
      expect(s.api.open, 0);
    });
  });

  group('what a service wants to know of an account', () {
    void check(ApiScene s) {
      s.steps.clear();
      s.signIn = s.wait(s.connector.check(_login));
      s.signIn.steps.listen(s.steps.add);
      s.pass(const Duration(seconds: 1));
    }

    apiScene('is answered on a page, and the account stays', (s) {
      s.api.waiting.add(_login.value);
      check(s);
      final page = s.step as WebStep;
      expect(page.page.scripts!.isNeeded, isTrue);
      expect(page.wishes, isEmpty);
      s.answer({'captcha': 'wrong letters'});
      expect((s.step as WebStep).problem!.reason, FailReason.wrongInput);
      s.answer({'captcha': 'right letters'});
      expect((s.step as CheckDone).login.id, _login);
      expect(s.api.checked, [_login.value]);
      expect(s.requests('/login/start'), isEmpty);
    }, accounts: _in);

    apiScene('is nothing most of the time', (s) {
      check(s);
      expect(s.failure, FailReason.notFound);
    }, accounts: _in);

    apiScene('is unknown to an older bridge', (s) {
      s.api.instead = (request) => request.path.contains('/challenge')
          ? InventedApi.error(404, 'M_UNRECOGNIZED')
          : null;
      check(s);
      expect(s.failure, FailReason.notSupported);
    }, accounts: _in);

    apiScene('is not done for another account', (s) {
      s.api
        ..waiting.add(_login.value)
        ..liesAboutDone = true;
      check(s);
      s.answer({'captcha': 'right letters'});
      expect(s.failure, FailReason.notUnderstood);
    }, accounts: _in);

    apiScene('is not done without the account', (s) {
      s.api.waiting.add(_login.value);
      check(s);
      s.api.accounts.clear();
      s.answer({'captcha': 'right letters'});
      expect(s.failure, FailReason.notUnderstood);
    }, accounts: _in);

    apiScene('shares its turn with signing in', (s) {
      s.api.waiting.add(_login.value);
      final way = ChangingConnector(s.connector);
      final running = s.wait(way.check(_login));
      expect(
        () => s.wait(
          way.signIn(const SignInMethod(id: 'qr', kind: SignInKind.qr)),
        ),
        throwsA(isA<BridgeFailure>()),
      );
      unawaited(running.cancel());
      s.pass();
      expect(s.api.open, 0);
      unawaited(way.close());
      s.pass();
    }, accounts: _in);
  });

  group('a state is a word and what helps:', () {
    apiScene('through the API', (s) {
      LoginHelp help(String state, [Map<String, Object?> said = const {}]) {
        s.api
          ..accounts[_login.value] = state
          ..said[_login.value] = said;
        BridgeStatus? last;
        final news = s.connector.status.listen((status) => last = status);
        s.pass(const Duration(seconds: 1));
        unawaited(news.cancel());
        return last!.logins.single.help;
      }

      expect(help('CONNECTED'), LoginHelp.nothing);
      expect(help('CONNECTING'), LoginHelp.wait);
      expect(help('BAD_CREDENTIALS'), LoginHelp.signIn);
      expect(help('SOMETHING_NEW'), LoginHelp.unknown);
      // A framework writes "sign in" beside every account that does not work.
      expect(
        help('BAD_CREDENTIALS', {
          'error': 'example-check',
          'user_action': 'RELOGIN',
        }),
        LoginHelp.openApp,
      );
      expect(
        help('TRANSIENT_DISCONNECT', {'user_action': 'OPEN_NATIVE'}),
        LoginHelp.openApp,
      );
      expect(
        help('BAD_CREDENTIALS', {'error': 7, 'user_action': 'DANCE'}),
        LoginHelp.signIn,
      );
      expect(help('CONNECTED', {'error': 'example-check'}), LoginHelp.nothing);
    }, accounts: _in);

    test('and each program has its own codes', () {
      final instagram = exampleBook['mautrix-instagram']!;
      for (final code in [
        'ig-challenge-required', 'ig-consent-required', //
        'ig-account-suspended', 'ig-account-restricted',
      ]) {
        // The bridge writes RESTART beside them, others would write RELOGIN.
        for (final action in ['RESTART', 'RELOGIN', null]) {
          expect(
            instagram.helpIn(
              LoginState.signInAgain,
              code: code,
              action: action,
            ),
            LoginHelp.openApp,
          );
        }
      }
      expect(
        instagram.helpIn(LoginState.signInAgain, code: 'meta-cookie-removed'),
        LoginHelp.signIn,
      );
    });
  });
}
