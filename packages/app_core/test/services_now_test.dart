// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  ChatBridge through(String id, {String? account}) => ChatBridge(
    id: id,
    account: account,
    service: 'photos',
    name: 'Photos',
    bot: const Person('@photosbot:example.org', 'Photos'),
  );
  ServicesNow now({required bool isAll}) => ServicesNow(
    out: {
      'one': AccountsOut({'17'}, isAll: isAll),
    },
  );

  test('only the chats of an account that is signed out say so', () {
    final some = now(isAll: false);
    expect(some.isOut(through('one', account: '17')), isTrue);
    expect(some.isOut(through('one', account: '18')), isFalse);
    expect(some.isOut(through('other', account: '17')), isFalse);
    expect(ServicesNow().isOut(through('one', account: '17')), isFalse);
  });

  test('a chat of nobody knows which account only if there is no other', () {
    expect(now(isAll: false).isOut(through('one')), isFalse);
    expect(now(isAll: true).isOut(through('one')), isTrue);
  });

  test('what is wrong with a service stands apart from the rest', () {
    const well = ShownService(id: 'one', service: 'a', name: 'A', bot: '@a:b');
    final wrong = ShownService(
      id: 'two',
      service: 'b',
      name: 'B',
      bot: '@b:b',
      stop: ServiceStop(otherNames: {'C'}),
    );
    expect(ServicesNow(shown: [well, wrong]).stopped, [wrong]);
    expect(well.canSignIn, isFalse);
    expect(well.hasAccounts, isFalse);
    expect(ServicesNow(missing: ['C']).missing, ['C']);
  });

  test('two finds are the same only if all about them is', () {
    FoundService found({int? chats, Set<ServiceDoubt> doubts = const {}}) =>
        FoundService(
          id: 'one',
          service: 'a',
          name: 'A',
          bot: '@a:b',
          chats: chats,
          doubts: doubts,
        );
    expect(found(chats: 2), found(chats: 2));
    expect(found(chats: 2).hashCode, found(chats: 2).hashCode);
    expect(found(chats: 2), isNot(found(chats: 3)));
    expect(found(), isNot(found(doubts: {ServiceDoubt.several})));
    expect(found().isSure, isTrue);
  });
}
