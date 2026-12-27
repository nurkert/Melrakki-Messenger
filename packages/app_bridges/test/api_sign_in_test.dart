// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

import 'api_scene.dart';

void main() {
  for (final speaks in [3, 4]) {
    group('v$speaks:', () {
      void scene(
        String what,
        void Function(ApiScene s) body, {
        Map<String, String> accounts = const {},
      }) => apiScene(what, body, speaks: speaks, accounts: accounts);

      scene('a renewed QR code stays one step, then a password', (s) {
        s
          ..start('qr')
          ..pass();
        final codes = s.steps.whereType<ShowStep>().toList();
        expect(codes.map((code) => code.kind).toSet(), {ShowKind.qr});
        expect(codes.map((code) => code.id).toSet(), hasLength(1));
        expect(codes.map((code) => code.revision), [1, 2, 3]);
        expect(codes.map((code) => code.data.use((data) => data)), [
          for (var i = 1; i < 4; i++) 'https://example.com/link#invented-$i',
        ]);
        expect(
          codes.first.instructions?.value,
          'Scan the QR code with the Example app',
        );
        s.answer({'password': 'right horse'});
        expect(s.done, '15550100');
      });

      scene('a phone number, a wrong code, the right one, a password', (s) {
        s
          ..start('phone')
          ..answer({'phone': '+15550100'});
        final code = s.step as AskStep;
        expect(code.fields.single.kind, FieldKind.code);
        expect(code.problem, isNull);
        expect(code.instructions?.value, 'Enter the login code');
        s.answer({'code': '99999'});
        final again = s.step as AskStep;
        expect(again.id, isNot(code.id));
        expect(again.problem?.reason, FailReason.wrongInput);
        expect(again.problem?.text?.value, 'Incorrect code •••');
        s.answer({'code': '12345'});
        expect((s.step as AskStep).problem, isNull);
        s
          ..answer({'password': 'wrong horse'})
          ..answer({'password': 'right horse'});
        expect(s.done, '15550100');
        // An account is called by its number, also right after it was entered.
        expect((s.step as SignInDone).login.name.value, '+15550100');
      });

      scene('a pairing code', (s) {
        s
          ..start('code')
          ..answer({'phone': '+15550100'});
        final code = s.step as ShowStep;
        expect(code.kind, ShowKind.code);
        expect(code.data.use((data) => data), 'ABCD-EFGH');
        s.pass();
        expect(s.done, '15550100');
      });

      scene('a choice with something optional, then an emoji', (s) {
        s.start('select');
        final step = s.step as AskStep;
        expect(step.fields.map((field) => field.kind), [
          FieldKind.choice,
          FieldKind.username,
        ]);
        expect(step.fields.last.isOptional, isTrue);
        final options = step.fields.first.options;
        expect(options.map((option) => option.value), ['sms', 'app']);
        expect(options.first.label.value, speaks == 4 ? 'By sms' : 'sms');
        expect(s.answer({'way': 'post'}), EntryProblem.notAnOption);
        s.answer({'way': 'app'});
        expect((s.step as ShowStep).kind, ShowKind.emoji);
        s.pass();
        expect(s.done, '15550100');
      });

      scene('waiting for the other device', (s) {
        s.start('approve');
        expect((s.step as WaitStep).instructions?.value, 'Approve it');
        s.pass();
        expect(s.done, '15550100');
      });

      scene('a page with cookies, within the domains of the profile', (s) {
        s.start('cookies');
        final page = (s.step as WebStep).page;
        expect(page.domains, {'example.com'});
        expect(page.needsReview, isFalse);
        expect(page.values.map((value) => value.id), [
          'sessionid',
          'csrftoken',
        ]);
        expect(s.answer({'sessionid': 'x'}), EntryProblem.missing);
        expect(
          s.answer({'sessionid': 'EsT invented', 'csrftoken': 'x'}),
          EntryProblem.isOwnKey,
        );
        s.answer({'sessionid': 'invented-right', 'csrftoken': 'invented-t'});
        expect(s.done, '15550104');
      });

      scene('a passkey', (s) {
        s.start('passkey');
        final step = s.step as PasskeyStep;
        expect(step.origin, Uri.parse('https://example.com'));
        expect(step.relyingParty, 'example.com');
        expect(
          step.options.use(jsonDecode),
          containsPair('rpId', 'example.com'),
        );
        const id = PasskeyStep.answerId;
        expect(s.answer({}), EntryProblem.missing);
        expect(s.answer({id: 'no json'}), EntryProblem.wrongForm);
        s.answer({id: '{"id":"invented","response":{}}'});
        expect(s.done, '15550100');
        expect(
          s.requests('/webauthn').single.body,
          '{"id":"invented","response":{}}',
        );
      });

      scene('a code that runs out', (s) {
        s
          ..start('qr-timeout')
          ..pass();
        expect(
          s.failure,
          speaks == 4 ? FailReason.expired : FailReason.bridgeError,
        );
      });

      scene('a service that is slow and then says nothing more', (s) {
        s
          ..start('late')
          ..pass(const Duration(seconds: 3));
        expect(s.step, isA<WaitStep>());
        s.pass(const Duration(seconds: 2));
        expect(s.step, isA<ShowStep>());
        s.pass();
        expect(s.step, isA<SignInFailed>());
      });

      scene('a sign-in that fails at once, or that nobody knows', (s) {
        s.start('fail');
        expect(s.failure, FailReason.bridgeError);
        s.start('unheard-of');
        expect(s.failure, FailReason.needsOtherMethod);
      });

      scene('signing in again keeps the account', (s) {
        s.start('approve', renew: const LoginId('15550100'));
        expect(
          s.requests('/login/start/').single.query['login_id'],
          '15550100',
        );
        s.pass();
        expect(s.done, '15550100');
      }, accounts: {'15550100': 'BAD_CREDENTIALS'});
    });
  }

  group('only the list of accounts proves it:', () {
    apiScene('a claim without an account', (s) {
      s.api.liesAboutDone = true;
      s
        ..start('approve')
        ..pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.notUnderstood);
    });

    apiScene('a claim about an account that was there', (s) {
      s.api.liesAboutDone = true;
      s
        ..start('approve')
        ..pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.alreadySignedIn);
    }, accounts: {'15550100': 'CONNECTED'});

    apiScene('an account that was only about to connect', (s) {
      s.api.liesAboutDone = true;
      s.start('approve');
      s.api.accounts['15550100'] = 'CONNECTED';
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.notUnderstood);
    }, accounts: {'15550100': 'CONNECTING'});

    apiScene('another account that has come meanwhile', (s) {
      s.api.liesAboutDone = true;
      s.start('approve');
      s.api.accounts['15550177'] = 'CONNECTED';
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.notUnderstood);
    });

    apiScene('an account that connects slowly', (s) {
      s.api.connectTime = const Duration(minutes: 3);
      s
        ..start('approve')
        ..pass(const Duration(minutes: 2));
      expect(s.step, isA<WaitStep>());
      s.pass(const Duration(minutes: 2));
      expect(s.done, '15550100');
    });

    apiScene('another account while the named one still connects', (s) {
      s.api.connectTime = const Duration(hours: 1);
      s
        ..start('approve')
        ..pass(const Duration(minutes: 1));
      s.api.accounts['15550177'] = 'CONNECTED';
      s.pass(const Duration(minutes: 31));
      expect(s.failure, FailReason.noAnswer);
      s.pass(const Duration(hours: 1));
    });

    apiScene('an account that comes back by itself without a claim', (s) {
      s.api.instead = (request) {
        if (!request.path.contains('/step/')) return null;
        s.api.accounts['15550177'] = 'CONNECTING';
        return InventedApi.error(404, 'M_NOT_FOUND');
      };
      s
        ..start('approve')
        ..pass(const Duration(minutes: 1));
      expect(s.step, isA<WaitStep>());
      // Not the one that was entered, and nobody has said that it worked.
      s.async.elapse(const Duration(minutes: 28, seconds: 45));
      s.api.accounts['15550166'] = 'CONNECTED';
      s.pass(const Duration(minutes: 1));
      expect(s.failure, FailReason.noAnswer);
    }, accounts: {'15550166': 'TRANSIENT_DISCONNECT'});

    apiScene('a list with a gap', (s) {
      s.api.instead = (request) => request.path.endsWith('/whoami')
          ? InventedApi.json({
              'bridge_bot': exampleBot,
              'logins': [
                {'id': 'two words'},
              ],
            })
          : null;
      s.start('approve');
      expect(s.failure, FailReason.notUnderstood);
      expect(s.requests('/login/start'), isEmpty);
    });

    apiScene('an unknown account cannot sign in again', (s) {
      s.start('approve', renew: const LoginId('15550177'));
      expect(s.failure, FailReason.notFound);
      expect(s.requests('/login/start'), isEmpty);
    });
  });

  group('an entry', () {
    apiScene('is checked before it leaves', (s) {
      s.start('phone');
      expect(s.answer({'phone': ' '}), EntryProblem.missing);
      expect(s.answer({'phone': '1\n2'}), EntryProblem.notALine);
      expect(s.answer({'phone': '1\u202E2'}), EntryProblem.notALine);
      expect(s.answer({'phone': 'EsT invented'}), EntryProblem.isOwnKey);
      expect(s.answer({'phone': '1', 'pin': '2'}), EntryProblem.wrongForm);
      expect(
        s.answer({'phone': '1'}, to: const StepId(99)),
        EntryProblem.questionClosed,
      );
      expect(s.requests('/step/'), isEmpty);
    });

    apiScene('has to fit the pattern of its field or page', (s) {
      s.api.instead = (request) => request.path.contains('/login/start/')
          ? InventedApi.json({
              'login_id': 'process',
              'step_id': 'step',
              'txn_id': 'turn',
              if (request.path.endsWith('/phone')) ...{
                'type': 'user_input',
                'user_input': {
                  'fields': [
                    {'type': 'token', 'id': 'a', 'name': 'A', 'pattern': '^x'},
                  ],
                },
              } else ...{
                'type': 'cookies',
                'cookies': {
                  'url': 'https://example.com/',
                  'fields': [
                    {
                      'id': 'a',
                      'required': true,
                      'pattern': '^x',
                      'sources': [
                        {'type': 'cookie', 'name': 'a'},
                      ],
                    },
                  ],
                },
              },
            })
          : null;
      for (final flow in ['phone', 'cookies']) {
        s.start(flow);
        expect(s.answer({'a': 'y'}), EntryProblem.wrongForm);
        s
          ..signIn.cancel().ignore()
          ..pass();
      }
      expect(s.requests('/step/'), isEmpty);
    });

    apiScene('counts once, whoever taps twice', (s) {
      s.start('phone');
      final id = s.step.id;
      const entry = SignInAnswer({'phone': Secret('+15550100')});
      unawaited(s.signIn.answer(id, entry));
      expect(s.signIn.answer(id, entry), throwsA(isA<EntryException>()));
      s.pass();
      expect(s.requests('/step/'), hasLength(1));
      expect(s.api.taken, 1);
    });

    apiScene('whose answer is lost is asked for again, and taken once', (s) {
      s.start('phone');
      var lost = 0;
      s.api.instead = (request) {
        final isLost = request.path.contains('/step/') && ++lost < 3;
        s.api.weather = ApiWeather(unanswered: isLost ? 1 : 0);
        return null;
      };
      s
        ..answer({'phone': '+15550100'})
        ..pass(const Duration(seconds: 30));
      expect((s.step as AskStep).fields.single.kind, FieldKind.code);
      expect(lost, greaterThan(1));
      expect(s.api.taken, 1);
    });

    apiScene('that is still looked at is not a wrong one', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'})
        ..answer({'code': '99999'});
      final asked = s.steps.whereType<AskStep>().length;
      s.api.thinkingTime = const Duration(seconds: 90);
      s
        ..answer({'code': '12345'})
        ..pass(const Duration(seconds: 80));
      expect(s.step, isA<WaitStep>());
      s.pass(const Duration(seconds: 20));
      final next = s.step as AskStep;
      expect(next.fields.single.kind, FieldKind.password);
      expect(next.problem, isNull);
      expect(s.steps.whereType<AskStep>(), hasLength(asked + 1));
      expect(s.api.taken, 3);
    });

    apiScene('that is looked at for ever has an end', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'})
        ..answer({'code': '99999'});
      s.api.thinkingTime = const Duration(hours: 2);
      s
        ..answer({'code': '12345'})
        ..pass(const Duration(minutes: 5));
      expect(s.failure, FailReason.noAnswer);
      expect(s.api.open, 0);
      s.pass(const Duration(hours: 2));
    });

    apiScene('is sent once to a bridge that cannot tell steps apart', (s) {
      s.api.instead = (request) {
        if (request.path.contains('/login/start/')) {
          return InventedApi.json({
            'login_id': 'process',
            'type': 'user_input',
            'step_id': 'code',
            'user_input': {
              'fields': [
                {'type': '2fa_code', 'id': 'code', 'name': 'Code'},
              ],
            },
          });
        }
        if (request.path.contains('/step/')) throw const ApiLineBroken();
        return null;
      };
      s
        ..start('phone')
        ..answer({'code': '12345'})
        ..pass(const Duration(minutes: 5));
      expect(s.failure, FailReason.noAnswer);
      expect(s.requests('/step/'), hasLength(1));
    });

    apiScene('does not leave after a cancel', (s) {
      s.start('phone');
      s.pass(const Duration(minutes: 2));
      // Then the bridge is checked again first.
      final checked = Completer<ApiReply?>();
      s.api.instead = (request) =>
          request.path.endsWith('/whoami') ? checked.future : null;
      s.answer({'phone': '+15550100'});
      unawaited(s.signIn.cancel());
      checked.complete(null);
      s.pass();
      expect(s.requests('/step/'), isEmpty);
      expect(s.failure, FailReason.cancelled);
    });
  });

  group('the end', () {
    apiScene('comes at once with a cancel, also at the bridge', (s) {
      s.start('phone');
      CancelResult? result;
      unawaited(s.signIn.cancel().then((value) => result = value));
      s.async.flushMicrotasks();
      expect(s.failure, FailReason.cancelled);
      s.pass();
      expect(result, CancelResult.cancelled);
      expect(s.api.open, 0);
    });

    apiScene('while the bridge has not even begun', (s) {
      s.start('late', time: const Duration(milliseconds: 500));
      CancelResult? result;
      unawaited(s.signIn.cancel().then((value) => result = value));
      s.async.flushMicrotasks();
      expect(s.failure, FailReason.cancelled);
      s.pass();
      expect(result, CancelResult.cancelled);
      expect(s.api.open, 0);
    });

    apiScene('at a bridge that nobody reaches any more', (s) {
      s.start('phone');
      s.api.isDown = true;
      expect(
        s.wait(s.signIn.cancel(), const Duration(minutes: 1)),
        CancelResult.mayRunOutLater,
      );
    });

    apiScene('a restart of the bridge is a lost sign-in', (s) {
      s.start('phone');
      s.api.restart();
      s.answer({'phone': '+15550100'});
      expect(s.failure, FailReason.lost);
    });

    apiScene('a restart while a code is shown', (s) {
      s.start('code');
      s.answer({'phone': '+15550100'});
      s.api.restart();
      s.pass();
      expect(s.step, isA<SignInFailed>());
    });

    apiScene('a sign-in that nobody finishes', (s) {
      s
        ..start('phone')
        ..pass(const Duration(minutes: 29));
      expect(s.step, isA<AskStep>());
      s.pass(const Duration(minutes: 2));
      expect(s.failure, FailReason.expired);
      expect(s.api.open, 0);
    });

    apiScene('a success whose answer was lost with the sign-in', (s) {
      s.start('approve', time: const Duration(milliseconds: 200));
      s.api.instead = (request) => request.path.contains('/step/')
          ? InventedApi.error(404, 'M_NOT_FOUND')
          : null;
      s.api.accounts['15550100'] = 'CONNECTED';
      s.pass();
      expect(s.done, '15550100');
    });

    apiScene('a bridge that goes away while a code is shown', (s) {
      s.start('qr', time: const Duration(milliseconds: 200));
      s.api.isDown = true;
      s.pass(const Duration(minutes: 5));
      expect(s.failure, FailReason.unreachable);
    });

    apiScene('a program in front of the bridge that refuses', (s) {
      s.start('phone');
      s.api.instead = (request) => request.path.contains('/step/')
          ? const ApiReply(403, '<html>Forbidden</html>')
          : null;
      s
        ..answer({'phone': '+15550100'})
        ..pass();
      expect(s.failure, FailReason.notAllowed);
      expect(s.api.open, 0, reason: 'the bridge still waits');
    });

    apiScene('a bridge that suddenly wants the access token', (s) {
      s.start('phone');
      s.api.takesIdentity = false;
      s.answer({'phone': '+15550100'});
      expect(s.failure, FailReason.notAllowed);
      expect(s.tokens.accesses, 0);
      expect(s.api.taken, 0);
    });

    apiScene('a bridge that swallows everything while a code is shown', (s) {
      s.start('qr', time: const Duration(milliseconds: 200));
      s.api.instead = (_) => Completer<ApiReply?>().future;
      s.pass(const Duration(minutes: 8));
      expect(s.failure, FailReason.unreachable);
    });

    apiScene('an answer about the sign-in of somebody else', (s) {
      s.start('phone');
      s.api.instead = (request) => request.path.contains('/step/')
          ? InventedApi.json({
              'login_id': 'another',
              'type': 'user_input',
              'step_id': 'code',
              'txn_id': 'turn',
              'user_input': {
                'fields': [
                  {'type': '2fa_code', 'id': 'code', 'name': 'Code'},
                ],
              },
            })
          : null;
      s.answer({'phone': '+15550100'});
      expect(s.failure, FailReason.notUnderstood);
    });

    apiScene('a bridge that goes on for ever', (s) {
      var i = 0;
      s.api.instead = (request) => request.path.contains('/login/s')
          ? InventedApi.json({
              'login_id': 'process',
              'type': 'display_and_wait',
              'step_id': 'qr',
              'txn_id': 'turn-${++i}',
              'display_and_wait': {'type': 'qr', 'data': 'invented $i'},
            })
          : null;
      s
        ..start('qr')
        ..pass(const Duration(minutes: 3));
      expect(s.failure, FailReason.notUnderstood);
      expect(i, lessThan(310));
    });

    apiScene('a bridge that repeats itself is not asked without a pause', (s) {
      var i = 0;
      s.api.instead = (request) {
        if (!request.path.contains('/login/s')) return null;
        i++;
        return InventedApi.json({
          'login_id': 'process',
          'type': 'display_and_wait',
          'step_id': 'qr',
          'txn_id': 'turn',
          'display_and_wait': {'type': 'qr', 'data': 'invented'},
        });
      };
      s
        ..start('qr')
        ..pass(const Duration(minutes: 1));
      expect(s.steps.whereType<ShowStep>(), hasLength(1));
      expect(i, lessThan(70));
      s.pass(const Duration(minutes: 30));
      expect(s.failure, FailReason.expired);
    });

    apiScene('closing does not wait for a slow bridge', (s) {
      s.start('late', time: const Duration(milliseconds: 200));
      var isClosed = false;
      unawaited(s.connector.close().then((_) => isClosed = true));
      s.pass(const Duration(seconds: 1));
      expect(isClosed, isTrue);
      s.pass();
    });

    apiScene('closing ends it and what waits', (s) {
      s.start('approve', time: const Duration(milliseconds: 200));
      unawaited(s.connector.close());
      s.async.flushMicrotasks();
      expect(s.failure, FailReason.unreachable);
      s.pass();
      expect(s.api.open, 0);
      expect(s.api.isClosed, isTrue);
      expect(
        s.connector.signIn(const SignInMethod(id: 'qr', kind: SignInKind.qr)),
        throwsA(isA<BridgeFailure>()),
      );
      s.pass();
    });
  });

  apiScene('there is one sign-in at a time', (s) {
    s.start('phone');
    const method = SignInMethod(id: 'approve', kind: SignInKind.other);
    expect(
      () => s.wait(s.connector.signIn(method)),
      throwsA(isA<BridgeFailure>()),
    );
    final next = s.wait(s.connector.signIn(method, takeOver: true));
    expect(s.failure, FailReason.cancelled);
    final steps = <SignInStep>[];
    next.steps.listen(steps.add);
    s.pass();
    expect(steps.last, isA<SignInDone>());
  });

  apiScene('a screen that was closed finds the step again', (s) {
    s.start('phone');
    SignInStep? step;
    s.signIn.steps.listen((now) => step = now);
    s.pass();
    expect(step, same(s.step));
    s
      ..signIn.cancel().ignore()
      ..pass();
    final late = <SignInStep>[];
    var isOver = false;
    s.signIn.steps.listen(late.add, onDone: () => isOver = true);
    s.pass();
    expect(late.single, isA<SignInFailed>());
    expect(isOver, isTrue);
  });

  apiScene('a passkey is not offered where the app has none', (s) {
    s.start('passkey');
    expect(s.failure, FailReason.notSupported);
    expect(s.api.open, 0);
    expect(
      s.requests('/login/start').single.body,
      '{"client_capabilities":[]}',
    );
  }, hasPasskeys: false);

  apiScene('nothing that came from a page stays in a text', (s) {
    s.start('cookies');
    s.api.instead = (request) => request.path.contains('/step/')
        ? InventedApi.error(400, 'M_UNKNOWN', 'No session a%3Db-7731')
        : null;
    s.answer({'sessionid': 'a=b-7731', 'csrftoken': 'invented'});
    expect((s.step as SignInFailed).text?.value, 'No session •••');
  });

  apiScene('nothing that was entered stays in a choice either', (s) {
    s.start('phone');
    s.api.instead = (request) => request.path.contains('/step/')
        ? InventedApi.json({
            'login_id': 'process-0',
            'type': 'user_input',
            'step_id': 'way',
            'txn_id': 'turn',
            'user_input': {
              'fields': [
                {
                  'type': 'select',
                  'id': 'way',
                  'name': 'Way',
                  'options': ['SMS to +15550100', 'app'],
                },
                {
                  'type': 'phone_number',
                  'id': 'phone',
                  'name': 'Phone',
                  'default_value': '+15550100',
                },
              ],
            },
          })
        : null;
    s.answer({'phone': '+15550100'});
    final fields = (s.step as AskStep).fields;
    expect(fields.first.options.first.label.value, 'SMS to •••');
    expect(fields.first.options.first.value, 'SMS to +15550100');
    // Covered, it would be sent like that.
    expect(fields.last.initial, isNull);
  });

  apiScene('nothing that was entered stays in a text', (s) {
    s.start('phone');
    s.api.instead = (request) => request.path.contains('/step/')
        ? InventedApi.error(400, 'M_UNKNOWN', 'Bad number +1 555-0100, sorry')
        : null;
    s.answer({'phone': '+15550100'});
    expect((s.step as SignInFailed).text?.value, 'Bad number +•••, sorry');
  });
}
