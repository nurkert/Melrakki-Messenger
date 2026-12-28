// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/reached.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// Who has written what a real bridge brings, started by server/with_bridge.py.
void main() {
  if (bridgeApi == null || homeserver == null || bridgeIsUnsigned) {
    test('a signed bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    return account;
  }

  Future<TimelineState> shows(
    ChatTimeline timeline,
    String what,
    bool Function(TimelineState state) test,
  ) => eventually(
    what,
    () async => test(timeline.state) ? timeline.state : null,
  );

  Message? said(TimelineState state, String words) =>
      state.messages.where((m) => m.content == TextContent(words)).firstOrNull;

  test('what comes from the service and from the phone', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    await account.signInAs(await register('proof'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    final chat = await openRepeater(account, book);
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    await registry.confirm(one!, accepted: one.warnings);

    final notices = <Notice>[];
    final keeper = NoticeKeeper(
      show: (notice, _) => notices.add(notice),
      withdraw: (_) {},
    )..level = NoticeLevel.full;
    addTearDown(keeper.close);
    account.chatUpdates.listen((chats) => keeper.chats = chats);
    account.news.listen(keeper.take);

    final timeline = await account.openTimeline(chat);
    await shows(
      timeline,
      'the signed bridge',
      (state) => state.bridge?.trust == BridgeTrust.signed,
    );
    await timeline.send('Hello');
    final answer = await shows(
      timeline,
      'an answer',
      (state) => said(state, 'Got: Hello') != null,
    );
    print('answer: ${said(answer, 'Got: Hello')!.protection}');

    await timeline.send('Correct mine: new words');
    await timeline.send('Correct yours: other words');
    await timeline.send('On the phone: from my phone');
    await Future<void>.delayed(const Duration(seconds: 12));
    for (final m in timeline.state.messages.reversed) {
      final content = m.content;
      print(
        '${m.isMine ? 'me' : 'they'} ${m.protection.name} '
        'edited: ${m.edit != null} hidden: ${m.edit?.hidesNewer} '
        '${content is TextContent ? content.text : content}',
      );
    }
    for (final notice in notices) {
      print(
        'notice: ${notice is ChatNotice ? notice.message?.content : notice}',
      );
    }
    final text = [
      for (final m in timeline.state.messages)
        if (m.content case TextContent(:final text)) text,
    ];
    expect(text, contains('other words'));
    expect(
      notices.whereType<ChatNotice>().any((n) => n.message != null),
      isTrue,
      reason: 'a notice says what was written',
    );
    expect(text, contains('new words'));
  });
}
