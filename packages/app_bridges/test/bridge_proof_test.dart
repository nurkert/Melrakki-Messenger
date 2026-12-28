// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:app_core/app_core.dart' show Protection;
import 'package:test/test.dart';

import 'support.dart';

const _me = '@alice:example.test';
const _bot = '@whatsappbot:example.test';
const _lena = '@whatsapp_4915550101:example.test';

/// Who else could be named as the sender.
const _strangers = {
  '@carol:example.test': 'a real person of Matrix',
  '@signal_4915550101:example.test': 'a person of another bridge',
  '@whatsapp_4915550101:elsewhere.test': 'the same name on another server',
  '@Whatsapp_4915550101:example.test': 'almost the same name',
  '@whatsapp_:example.test': 'nobody',
  _bot: 'the bot itself',
  '': 'nothing',
  'whatsapp_4915550101': 'no ID',
};

void main() {
  late ConfirmedBridge whatsapp;
  late ConfirmedBridge signal;
  late BotProfile profile;
  late BotProfile other;

  setUpAll(() async {
    final book = ProfileBook.read(bundledProfiles());
    Future<(ConfirmedBridge, BotProfile)> confirm(String name) async {
      final (registry, bridge) = await confirmedForTest(
        bot: '@${name}bot:example.test',
        service: ServiceId(name),
        book: book,
      );
      return (bridge, registry.profileOf(bridge)!);
    }

    (whatsapp, profile) = await confirm('whatsapp');
    (signal, other) = await confirm('signal');
  });

  const good = KeyFacts(
    isOfChat: true,
    isStraight: true,
    owner: _bot,
    isVouched: true,
    hasOtherVouched: false,
  );

  WhoWrote judge({
    Protection now = Protection.unconfirmed,
    String sender = _lena,
    ConfirmedBridge? Function()? bridge,
    bool? holds = true,
    BotProfile? Function()? by,
    KeyFacts? key = good,
  }) => whoWrote(
    now: now,
    sender: sender,
    bridge: bridge == null ? whatsapp : bridge(),
    holds: holds,
    profile: by == null ? profile : by(),
    key: key,
  );

  const nothing = (protection: Protection.unconfirmed, isUnsigned: false);
  const proven = (protection: Protection.bridged, isUnsigned: false);

  test('a person of the bridge, and the user where it writes for them', () {
    expect(judge(), proven);
    expect(judge(sender: _me), proven);
  });

  test('it speaks for nobody else', () {
    for (final MapEntry(key: sender, value: who) in _strangers.entries) {
      expect(judge(sender: sender), nothing, reason: who);
    }
  });

  test('each missing or unknown fact is enough', () {
    KeyFacts key({
      bool? isOfChat = true,
      bool? isStraight = true,
      String? owner = _bot,
      bool? isVouched = true,
    }) => KeyFacts(
      isOfChat: isOfChat,
      isStraight: isStraight,
      owner: owner,
      isVouched: isVouched,
      hasOtherVouched: true,
    );
    expect(judge(key: key()), proven);
    for (final (what, result) in [
      ('no bridge', judge(bridge: () => null)),
      ('stopped', judge(holds: false)),
      ('not known whether it holds', judge(holds: null)),
      ('no profile', judge(by: () => null)),
      ('no key', judge(key: null)),
      ('a key of another chat', judge(key: key(isOfChat: false))),
      ('perhaps of another chat', judge(key: key(isOfChat: null))),
      ('passed on, or from the backup', judge(key: key(isStraight: false))),
      ('perhaps passed on', judge(key: key(isStraight: null))),
      ('a device of a person', judge(key: key(owner: _lena))),
      ('a device of a stranger', judge(key: key(owner: '@m:example.test'))),
      ('a device of another bridge', judge(key: key(owner: signal.bot))),
      ('a device of nobody', judge(key: key(owner: null))),
      ('an unsigned device', judge(key: key(isVouched: false))),
      ('perhaps signed', judge(key: key(isVouched: null))),
      ('nothing known', judge(key: const KeyFacts())),
    ]) {
      expect(result, nothing, reason: what);
    }
  });

  test('another level never changes', () {
    for (final now in Protection.values) {
      expect(
        judge(now: now).protection,
        now == Protection.unconfirmed ? Protection.bridged : now,
      );
    }
  });

  test('only the signature is missing', () {
    const unsigned = KeyFacts(
      isOfChat: true,
      isStraight: true,
      owner: _bot,
      isVouched: false,
      hasOtherVouched: false,
    );
    const once = (protection: Protection.unconfirmed, isUnsigned: true);
    expect(judge(key: unsigned), once);
    expect(judge(key: unsigned, sender: _me), once);
    expect(judge(key: unsigned, holds: false), nothing);
    for (final sender in _strangers.keys) {
      expect(judge(key: unsigned, sender: sender), nothing);
    }
  });

  test('random mixtures', () {
    final random = Random(20261228);
    T pick<T>(List<T> from) => from[random.nextInt(from.length)];
    // The right one often enough that all of it meets.
    T mostly<T>(T right, List<T> wrong) =>
        random.nextInt(8) > 0 ? right : pick(wrong);
    var lifted = 0;
    var unsigned = 0;
    for (var i = 0; i < 5000; i++) {
      final now = mostly(Protection.unconfirmed, Protection.values);
      final isOther = random.nextInt(4) == 0;
      final bridge = mostly(isOther ? signal : whatsapp, [
        null,
        signal,
        whatsapp,
      ]);
      final by = mostly(isOther ? other : profile, [null, other, profile]);
      final sender = pick([
        _lena,
        _me,
        '@signal_0b1c2d3e-0000-4000-8000-000000000001:example.test',
        ..._strangers.keys,
      ]);
      final holds = mostly<bool?>(true, [false, null]);
      final isOfChat = mostly<bool?>(true, [false, null]);
      final isStraight = mostly<bool?>(true, [false, null]);
      final owner = mostly(bridge?.bot, [
        null,
        _bot,
        signal.bot,
        _me,
        ..._strangers.keys,
      ]);
      final isVouched = mostly<bool?>(true, [false, null]);
      final hasOtherVouched = pick(<bool?>[true, false, null]);
      final result = whoWrote(
        now: now,
        sender: sender,
        bridge: bridge,
        holds: holds,
        profile: by,
        key: KeyFacts(
          isOfChat: isOfChat,
          isStraight: isStraight,
          owner: owner,
          isVouched: isVouched,
          hasOtherVouched: hasOtherVouched,
        ),
      );
      // Said once more, in other words than those of the rule.
      final people = {
        profile: RegExp(r'^@whatsapp_[^:]+:example\.test$'),
        other: RegExp(r'^@signal_[^:]+:example\.test$'),
      }[by];
      final faults = [
        if (now != Protection.unconfirmed) 'the level is another one',
        if (bridge == null) 'no bridge',
        if (holds != true) 'does not hold',
        if (isOfChat != true) 'another chat',
        if (isStraight != true) 'not straight',
        if (owner == null || owner != bridge?.bot) 'not of the bot',
        if (sender != _me && !(people?.hasMatch(sender) ?? false))
          'not one of its people',
      ];
      final isRight = faults.isEmpty && isVouched == true;
      expect(
        result.protection,
        isRight ? Protection.bridged : now,
        reason: '$i $sender $faults $isVouched',
      );
      expect(
        result.isUnsigned,
        faults.isEmpty && isVouched == false && hasOtherVouched == false,
        reason: '$i $sender $faults',
      );
      if (isRight) lifted++;
      if (result.isUnsigned) unsigned++;
    }
    expect(lifted, greaterThan(200), reason: 'otherwise this shows nothing');
    expect(unsigned, greaterThan(5));
  });
}
