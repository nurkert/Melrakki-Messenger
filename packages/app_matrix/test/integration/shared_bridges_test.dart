// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/bridge.dart';
import '../support/homeserver.dart';
import '../support/shared_devices.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

const _service = ServiceId('example');

/// Confirmed bridges between two devices, through a real server and with the
/// keys of the app. The rules themselves are in `shares_test.dart` of
/// app_bridges.
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }
  final accounts = TestAccounts();
  final book = testProfiles();
  Future<ProfileBook> profiles() async => book;

  Future<Client> signedBot() async {
    final bot = await accounts.signIn(await register('bot'));
    await bot.createIdentity();
    return bot.sdkClient!;
  }

  Future<KnownBridge> known(SharingApp app, String bot) async =>
      (await app.account.bridgeRegistry()).bridges.singleWhere(
        (one) => one.bridge.bot == bot,
      );

  Future<ShownService> shows(
    SharingApp app,
    String bot,
    bool Function(ShownService service) test,
  ) => eventually('the service on ${app.client.deviceID}', () async {
    final one = app.account.services.now.shown
        .where((one) => one.bot == bot)
        .firstOrNull;
    return one != null && test(one) ? one : null;
  });

  Future<void> confirm(SharingApp app, String bot) async {
    final registry = await app.account.bridgeRegistry();
    final one = (await BridgeSearch(
      app.account.bridges,
      book,
      registry,
    ).typed(bot, _service))!;
    await registry.confirm(one, accepted: one.warnings);
  }

  test('a yes, the chat with the bot, a stop and a removal are on the other '
      'device, also after a restart', () async {
    final bot = await signedBot();
    final id = bot.userID!;
    final (user, phone, recoveryKey) = await firstDevice(
      loadProfiles: profiles,
    );
    await confirm(phone, id);

    // The chat with the bot, made on the first one.
    final opening = phone.account.botChats.open(
      id,
      mayBeReadable: false,
      isComplaint: (_) => false,
      holds: () => true,
    );
    final chatId = await eventually(
      'the invitation',
      () async => bot.rooms
          .where((room) => room.membership == Membership.invite)
          .firstOrNull
          ?.id,
    );
    await enter(bot, chatId);
    expect(await opening, isA<BotChatOpened>());

    // A new device offers the service at once. An entry alone is not enough:
    // the server could have left out that it was stopped since.
    final mac = await nextDevice(user, recoveryKey, loadProfiles: profiles);
    final offered = await shows(mac, id, (one) => one.stop!.isOnlyNew);
    expect(mac.account.chats.any((chat) => chat.id == chatId), isTrue);
    expect(await mac.account.services.showAgain(offered), isNull);
    final there = await shows(mac, id, (one) => one.stop == null);
    expect(there.name, (await known(phone, id)).shown.serviceName.value);
    await eventually(
      'the chat is hidden',
      () async =>
          mac.client.getRoomById(RoomId(chatId))?.membership ==
                  Membership.join &&
              mac.account.chats.every((chat) => chat.id != chatId)
          ? true
          : null,
    );
    final again = await mac.account.botChats.open(
      id,
      mayBeReadable: false,
      isComplaint: (_) => false,
      holds: () => true,
    );
    expect(
      mac.account.botChats.chatIdOf((again as BotChatOpened).room),
      chatId,
    );
    await agree([phone, mac]);

    // It calls itself something else on one device: that stops it on both.
    final bridge = (await known(phone, id)).bridge;
    (await phone.account.bridgeRegistry()).introduced(
      bridge,
      RecognisedBot(
        profile: book['mautrix-whatsapp']!,
        serviceName: BridgeText('WhatsApp'),
        isGeneral: false,
      ),
    );
    final stopped = await shows(mac, id, (one) => one.stop != null);
    expect(stopped.stop!.isTold, isTrue);
    expect(stopped.stop!.otherNames, {'whatsapp'});
    await agree([phone, mac]);

    await mac.kill();
    await mac.reaches(SharingState.active);
    final still = await shows(mac, id, (one) => one.stop != null);

    // The yes of the user on one is the yes on both.
    expect(await mac.account.services.showAgain(still), isNull);
    await shows(phone, id, (one) => one.stop == null);
    await agree([phone, mac]);

    await phone.account.services.stopShowing(
      phone.account.services.now.shown.single.id,
    );
    await eventually(
      'gone there too',
      () async => mac.account.services.now.shown.isEmpty ? true : null,
    );
    await agree([phone, mac]);
  });

  test('another identity of the bot than the one confirmed is not trusted, '
      'and an old entry changes nothing', () async {
    final bot = await signedBot();
    final id = bot.userID!;
    final (user, phone, recoveryKey) = await firstDevice(
      loadProfiles: profiles,
    );
    await confirm(phone, id);
    final type = types.of(SharedKind.services);
    await eventually(
      'the entry',
      () async =>
          (await phone.onServer(SharedKind.services))?.records.isNotEmpty ??
              false
          ? true
          : null,
    );
    final old = (await RawUser.of(phone.client).entry(type))!;

    // As if the user had seen another one on the first device.
    final key = SharedBridges.keyOfYes((bot: id, service: _service.value));
    final yes = phone.sharing.valuesOf(SharedKind.services)[key]!;
    await phone.sharing.setValue(SharedKind.services, key, {
      ...yes,
      'at': [(yes['at']! as List).first as int, 'zzz'],
      'identity': 'another',
    });
    final mac = await nextDevice(user, recoveryKey, loadProfiles: profiles);
    final other = await shows(
      mac,
      id,
      (one) => one.stop?.hasOtherIdentity ?? false,
    );
    expect(other.stop!.isProposal, isTrue);

    await RawUser.of(phone.client).setEntry(type, old);
    await agree([phone, mac]);
    expect(
      mac.account.services.now.shown.single.stop?.hasOtherIdentity,
      isTrue,
    );
  });

  test('a workplace device takes no part', () async {
    final bot = await signedBot();
    final (user, phone, _) = await firstDevice(loadProfiles: profiles);
    await confirm(phone, bot.userID!);
    final storage = await accounts.newStorage();
    final work = await storage.openAccount(
      profile: const WorkplaceProfile(KeptDays.seven),
      loadProfiles: profiles,
    );
    accounts.accounts.add(work);
    await work.signInAs(user);
    await work.reaches(AccountState.online);
    expect(work.sharing, isNull);
    expect(work.services.now.shown, isEmpty);
  });
}
