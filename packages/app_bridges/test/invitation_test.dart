// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:test/test.dart';

import 'invented_server.dart';
import 'support.dart';

void main() {
  final bot = here('whatsappbot');
  late InventedServer server;
  late BridgeRegistry registry;
  final book = ProfileBook.read(bundledProfiles());

  Future<BridgeId> confirm(String bot, ServiceId service) async {
    final one = await BridgeSearch(server, book, registry).typed(bot, service);
    return (await registry.confirm(one!, accepted: one.warnings)).id;
  }

  setUp(() async {
    server = InventedServer();
    registry = await BridgeRegistry.open(server, MemoryRecords(), book);
  });

  InvitationWay way(String? inviter, {bool isSpace = false}) =>
      BridgeInvitation.wayOf(registry, inviter: inviter, isSpace: isSpace);

  test('only the bot of a confirmed bridge brings chats by itself', () async {
    expect(way(bot), InvitationWay.ask, reason: 'nobody has said yes');
    final id = await confirm(bot, whatsapp);
    expect(way(bot), InvitationWay.join);
    expect(way(bot, isSpace: true), InvitationWay.leaveOut);
    for (final other in [
      null,
      '',
      alice,
      here('whatsappbot2'),
      here('Whatsappbot'),
      '@whatsappbot:elsewhere.test',
      // Its own people, those of another bridge, and another bot.
      here('whatsapp_1'),
      here('signal_1'),
      here('signalbot'),
    ]) {
      expect(way(other), InvitationWay.ask, reason: other);
      expect(way(other, isSpace: true), InvitationWay.ask, reason: other);
    }
    await registry.remove(id);
    expect(way(bot), InvitationWay.ask);
    expect(
      BridgeInvitation.wayOf(null, inviter: bot, isSpace: false),
      InvitationWay.ask,
    );
  });

  test('a confirmed bot on another server asks all the same', () async {
    const far = '@whatsappbot:elsewhere.test';
    await confirm(far, whatsapp);
    expect(way(far), InvitationWay.ask);
  });

  test('a bridge that stops ends it in the same moment', () async {
    server.identities[bot] = 'one';
    await confirm(bot, whatsapp);
    expect(way(bot), InvitationWay.join);
    server.seen[bot] = 'two';
    expect(way(bot), InvitationWay.ask);
    registry.close();
    expect(way(bot), InvitationWay.ask);
  });

  test('what a bridge brings along from before is no news', () {
    final added = DateTime.utc(2026, 12, 27, 12);
    bool isNews(Duration after) =>
        BridgeInvitation.isNews(added: added, written: added.add(after));
    expect(isNews(const Duration(minutes: -1)), isFalse);
    expect(isNews(Duration.zero), isTrue);
    expect(isNews(const Duration(minutes: 1)), isTrue);
    expect(BridgeInvitation.isNews(added: null, written: added), isTrue);
  });
}
