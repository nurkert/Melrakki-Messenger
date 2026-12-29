// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// Chats and groups that the user begins at the service, with the real bot in
/// its chat, as the screens do it.
void main() {
  if (bridgeApi == null || homeserver == null) {
    test('the simulated bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  Future<(MatrixAccount, BridgeConnection)> connected(String name) async {
    final account = await (await accounts.newStorage()).openAccount(
      loadProfiles: () async => book,
    );
    accounts.accounts.add(account);
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    final registry = await account.bridgeRegistry();
    final candidate = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    final bridge = await registry.confirm(
      candidate!,
      accepted: candidate.warnings,
    );
    final connection = account.connections[bridge.id]!;
    await connection.open();
    await connection.signIn();
    final step = await eventually(
      'the page',
      () async => switch (connection.now.step) {
        final WebStep step => step,
        _ => null,
      },
    );
    final now = DateTime.now().microsecondsSinceEpoch;
    await connection.answer(
      step.id,
      SignInAnswer({
        'session': Secret('start-invented%3A$now'),
        'visible': Secret('visible-$now'),
      }),
    );
    await eventually(
      'the account',
      () async => connection.now.step is SignInDone ? true : null,
    );
    connection.leave();
    return (account, connection);
  }

  test('somebody by number: one chat, a private one from the start', () async {
    final (account, connection) = await connected('starter');
    final starts = connection.starts!;
    final login = connection.now.logins!.single.id;
    final seen = <List<Chat>>[];
    final news = <AccountNews>[];
    final lists = account.chatUpdates.listen(seen.add);
    final told = account.news.listen(news.add);

    final wish = starts.wishesFor('+1 555 011 1').single;
    final found = await starts.find(login, wish);
    expect(found.single.shown!.mark?.service, isNotNull);
    final result = await starts.startChat(login, found.single.person);
    final id = (result as StartedChat).chat;
    final chat = account.chats.singleWhere((chat) => chat.id == id);
    expect(chat.isDirect, isTrue);
    expect(chat.bridge, isNotNull);

    // Again, by another way: the same chat, and the bot is not asked.
    final again = await starts.startChat(login, found.single.person);
    expect((again as StartedChat).chat, id);
    expect(await account.directory.startChat(found.single.person.user!), id);
    // It never looked like a group, a request or news.
    await Future<void>.delayed(const Duration(seconds: 3));
    for (final list in seen) {
      for (final one in list.where((chat) => chat.id == id)) {
        expect((one.isDirect, one.bridge != null), (true, true));
      }
    }
    expect(account.directory.entries.invitations, isEmpty);
    expect(news.expand((one) => one.invitations), isEmpty);
    expect(
      news.expand((one) => one.chats).expand((one) => one.unread),
      isEmpty,
    );

    expect(
      await starts.find(login, const StartWish(StartKind.person, 'nobody')),
      isEmpty,
    );
    final many = await starts.find(login, starts.wishesFor('Person').single);
    expect(many, hasLength(2));
    await lists.cancel();
    await told.cancel();
  });

  test('a group in a room of its own', () async {
    final (account, connection) = await connected('founder');
    final starts = connection.starts!;
    final login = connection.now.logins!.single.id;
    final seen = <List<Chat>>[];
    final lists = account.chatUpdates.listen(seen.add);
    String of(String number) => '@example_$number:matrix.test';
    final people = {of('15550111'), of('15550199')};

    await expectLater(
      starts.createGroup(login, {of('15550111')}, name: 'Garden'),
      throwsA(isA<BridgeFailure>()),
    );
    expect(account.chats, isEmpty);

    final result = await starts.createGroup(login, people, name: 'Garden');
    final StartedChat(:chat, :notAdded) = result as StartedChat;
    expect(notAdded, {of('15550199')});
    final group = await eventually(
      'the group',
      () async => account.chats.where((one) => one.id == chat).firstOrNull,
    );
    expect(group.name, 'Garden');
    expect(group.isDirect, isFalse);
    expect(group.bridge?.people, containsAll([of('15550111')]));
    for (final list in seen) {
      expect(list.where((one) => one.bridge == null), isEmpty);
    }
    // The command and the answer are taken out again.
    final timeline = await account.openTimeline(chat);
    await eventually(
      'a clean chat',
      () async =>
          timeline.state.messages.every(
            (one) => !'${one.content}'.contains('create'),
          )
          ? true
          : null,
    );
    await timeline.close();
    // It is a group now and no left-over room, whatever else the news bring.
    await Future<void>.delayed(const Duration(seconds: 3));
    final other = await account.directory.startChat(
      '@${await register('friend')}:${exampleBot.split(':').last}',
    );
    await eventually(
      'other news',
      () async => account.chats.where((one) => one.id == other).firstOrNull,
    );
    expect(account.chats.map((one) => one.id), contains(chat));
    await lists.cancel();
  });
}
