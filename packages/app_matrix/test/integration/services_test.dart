// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/bot_talk.dart' show Entries, goThrough;
import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

const _lena = '@example_15550111:matrix.test';
const _ben = '@example_15550112:matrix.test';

/// The one question about bridges beside a real bot, started by
/// server/with_bridge.py.
void main() {
  if (bridgeApi == null || homeserver == null) {
    test('the simulated bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();
  BridgeConnector? way;
  tearDown(() async {
    await way?.close();
    way = null;
  });

  Future<MatrixAccount> open(
    Storage storage, {
    http.Client? line,
    DeviceProfile profile = const PersonalProfile(),
    Set<String>? chosen,
  }) async {
    final account = await storage.openAccount(
      loadProfiles: () async => book,
      httpClient: line,
      profile: profile,
      chosenChats: chosen,
    );
    accounts.accounts.add(account);
    return account;
  }

  Future<Chat> looks(
    MatrixAccount account,
    String id,
    bool Function(Chat chat) test,
  ) => eventually('the look of $id', () async {
    final chat = account.chats.where((chat) => chat.id == id).firstOrNull;
    return chat != null && test(chat) ? chat : null;
  });

  Future<FoundService> found(MatrixAccount account) async {
    await eventually(
      'a reason to look',
      () async =>
          account.services.now.unanswered.contains(exampleBot) ? true : null,
    );
    await account.services.look();
    return account.services.now.found!.single;
  }

  /// Another app of [account] signs in at the service. Here nobody has said yes
  /// to anything.
  Future<(BridgeConnector, LoginId)> connect(MatrixAccount account) async {
    final (_, bridge) = await confirmedForOtherApp(account, book);
    final address = ApiAddress(
      bridgeApi!,
      isNamedByServer: true,
      allowLoopback: true,
    );
    final opening = await openApi(
      bridge: bridge,
      address: address,
      profile: book['example']!,
      line: WatchedLine(),
      tokens: account.apiTokens,
      holds: () => true,
      looksLikeOwnKey: (_) => false,
      hasPasskeys: false,
      consent: ApiConsent(
        bridge: bridge.id,
        bot: bridge.bot,
        address: address.value,
        risks: const {ApiRisk.newAddress},
      ),
    );
    final connector = way = (opening as ApiOpened).connector;
    final done = await goThrough(
      await connector.signIn(
        const SignInMethod(id: 'phone', kind: SignInKind.phone),
      ),
      Entries(DateTime.now().microsecondsSinceEpoch % 10000000),
    );
    return (connector, (done as SignInDone).login.id);
  }

  /// The service ends the session, so there is no answer to that either.
  Future<void> expire(BridgeConnector connector, LoginId login) => expectLater(
    connector.people!.resolve(login, 'expire'),
    throwsA(isA<BridgeFailure>()),
  );

  test('one yes makes the chats native, here, on a new and on a workplace '
      'device, and nobody hears of it', () async {
    final account = await open(await accounts.newStorage());
    final user = await register('asked');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final (connector, login) = await connect(account);
    final private = await connector.people!.startChat(login, '15550111');
    final group = (await connector.groups!.create(login, [
      _lena,
      _ben,
    ], name: 'Hiking')).chat;

    final service = await found(account);
    expect(service.bot, exampleBot);
    expect(service.isSure, isTrue, reason: '${service.doubts}');
    expect(service.isReserved, isTrue);
    expect(service.accounts, hasLength(1), reason: 'from its own collection');
    expect(service.accounts.single, contains(login.value));
    expect(await account.services.show(service), isNull);
    await looks(account, private, (chat) => chat.isDirect);
    await looks(account, group, (chat) => chat.bridge?.people.length == 2);

    // A new device, of which every request is noted.
    final line = _Noted();
    final storage = await accounts.newStorage();
    final second = await open(storage, line: line);
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await looks(second, private, (chat) => !chat.isDirect);
    final there = await found(second);
    expect(there.isSure, isTrue);
    expect(line.written, isEmpty);
    expect(await second.services.show(there), isNull);
    await looks(second, private, (chat) => chat.isDirect);
    await looks(second, group, (chat) => chat.bridge?.people.length == 2);
    expect(line.written, isEmpty, reason: 'not after the yes either');
    await second.close();
    final again = await open(storage);
    expect(
      again.chats.firstWhere((chat) => chat.id == private).isDirect,
      isTrue,
    );

    final work = await open(
      await accounts.newStorage(),
      profile: const WorkplaceProfile(KeptDays.seven),
      chosen: {private},
    );
    await work.signInAs(user);
    await work.reaches(AccountState.online);
    expect(await work.services.show(await found(work)), isNull);
    await looks(work, private, (chat) => chat.isDirect);
    expect(work.chats, hasLength(1));
  });

  test('a user without any chat of the bridge finds it by its name, and signs '
      'in after one yes', () async {
    final line = _Noted();
    final account = await open(await accounts.newStorage(), line: line);
    await account.signInAs(await register('newcomer'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    line.written.clear();
    await account.services.look();
    expect(account.services.now.found, isEmpty);
    expect(account.services.now.byName, isNull);

    await account.services.search();
    final service = account.services.now.byName!.singleWhere(
      (one) => one.bot == exampleBot,
    );
    expect(service.isReserved, isTrue, reason: 'Synapse keeps its name');
    expect(service.isSure, isFalse);
    expect(service.doubts, {ServiceDoubt.noChats});
    expect(await account.services.show(service), isNull);
    expect(account.chats, isEmpty);
    expect(account.chatsWithBots, isEmpty);
    expect(line.written, isEmpty, reason: 'neither before nor by the yes');

    // The page of the service, and "Sign in" there.
    final shown = account.services.now.shown.single;
    expect(shown.canSignIn, isTrue);
    final connection = account.connections[BridgeId(shown.id)]!;
    await connection.open();
    expect(connection.now.problem, isNull);
    expect(connection.now.logins, isEmpty);
    await connection.signIn();
    final now = await eventually(
      'the page',
      () async => connection.now.step is WebStep || !connection.now.isSigningIn
          ? connection.now
          : null,
    );
    final time = DateTime.now().microsecondsSinceEpoch;
    await connection.answer(
      (now.step! as WebStep).id,
      SignInAnswer({
        'session': Secret('newcomer-invented%3A$time'),
        'visible': Secret('visible-$time'),
      }),
    );
    final done = await eventually(
      'the end',
      () async => connection.now.isSigningIn ? null : connection.now,
    );
    expect(done.step, isA<SignInDone>());
    expect(done.logins!.single.state, LoginState.connected);
    expect(account.chatsWithBots, hasLength(1));
  });

  test('chats come without a question, and signed out is said', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    // The bridge may not act as a user of such a name, see
    // server/config/doublepuppet.yaml.in.
    await account.signInAs(await register('alone'));
    await account.reaches(AccountState.online);
    // Bridges give their keys only to devices that belong to an identity.
    await account.createIdentity();
    final (connector, login) = await connect(account);
    final asked = <String>{};
    account.directory.entryUpdates.listen(
      (entries) => asked.addAll(entries.invitations.map((i) => i.chatId)),
    );
    final first = await connector.people!.startChat(login, '15550111');
    await eventually(
      'the invitation',
      () async => asked.contains(first) ? true : null,
    );
    await account.directory.accept(first);
    expect(await account.services.show(await found(account)), isNull);
    await looks(account, first, (chat) => chat.isDirect);

    asked.clear();
    final news = <String>{};
    account.news.listen((n) => news.addAll(n.invitations));
    final next = await connector.people!.startChat(login, '15550112');
    final chat = await looks(account, next, (chat) => chat.isDirect);
    expect(chat.contactId, _ben);
    expect(asked, isEmpty);
    expect(news, isEmpty);
    // The collection that the bridge makes for the account is no chat.
    expect(account.chats.map((chat) => chat.id).toSet(), {first, next});

    // The service ends the session. The bridge opens a chat to say so.
    await expire(connector, login);
    final out = await eventually(
      'that it is signed out',
      () async => account.services.now.signedOut.firstOrNull,
    );
    expect(out.name, 'Example');
    expect(out.account, contains(login.value));
    expect(account.chats.map((c) => c.id), isNot(contains(out.chatId)));
    expect(account.chatsWithBots.map((c) => c.id), contains(out.chatId));
    expect(asked, isEmpty, reason: 'nor for that chat');
    await account.services.dismiss(out);
    expect(account.services.now.signedOut, isEmpty);
    await account.close();
    final later = await open(storage);
    await later.reaches(AccountState.online);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(later.services.now.signedOut, isEmpty);
  });

  test('signed out is found in the old chat with the bot', () async {
    final user = await register('old');
    final account = await open(await accounts.newStorage());
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    final key = await account.createIdentity();
    // From another app: the first chat with the bot is where it reports.
    final raw = RawUser.of(account.sdkClient!);
    final old = await raw.createRoom(invite: [exampleBot], isDirect: true);
    await eventually('the bot', () async {
      final members = await raw.call(
        'GET',
        '/rooms/${Uri.encodeComponent(old)}/joined_members',
      );
      return (members['joined']! as Map).containsKey(exampleBot) ? true : null;
    });
    await raw.send(old, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'help',
    });
    final (connector, login) = await connect(account);
    final chat = await connector.people!.startChat(login, '15550111');
    await looks(account, chat, (_) => true);
    await expire(connector, login);
    // The bot encrypts, whatever the chat is. This device puts the key into the
    // backup.
    expect(await account.services.show(await found(account)), isNull);
    await eventually(
      'that it is signed out, on the first device',
      () async => account.services.now.signedOut.firstOrNull,
    );
    await eventually('the backup', () async {
      final left = await account.sdkClient!.database
          .getInboundGroupSessionsToUpload();
      return left.isEmpty ? true : null;
    });

    // A device that was not there yet. Until the yes the chat is in the list.
    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await looks(second, old, (_) => true);
    final service = await found(second);
    expect(second.services.now.signedOut, isEmpty);
    expect(await second.services.show(service), isNull);
    // Until its key is there nobody can know what the bot has said.
    await Future<void>.delayed(const Duration(seconds: 2));
    expect(second.services.now.signedOut, isEmpty);
    await second.ownIdentity.confirmWithKey(key);
    final out = await eventually(
      'that it is signed out',
      () async => second.services.now.signedOut.firstOrNull,
    );
    expect(out.chatId, old);
    expect(second.chats.map((c) => c.id), isNot(contains(old)));
  });
}

/// The bridge as another app of the user knows it. The registry of the account
/// that is tested stays as it is.
Future<(BridgeRegistry, ConfirmedBridge)> confirmedForOtherApp(
  MatrixAccount account,
  ProfileBook book,
) => confirmedForTest(
  account: account.identity!.userId,
  bot: exampleBot,
  book: book,
);

/// Notes what could be seen by anybody but the user's own server.
final class _Noted extends http.BaseClient {
  final _inner = http.Client();
  final written = <String>[];

  static const _quiet = ['/filter', '/keys/', '/login', '/sync', '/room_keys'];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final path = request.url.path;
    if (request.method != 'GET' && !_quiet.any(path.contains)) {
      written.add('${request.method} $path');
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
