// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A voice message at the ear, through the whole Dart side, with a phone that is
// played by the test. What is said to it stands in one list, because the order
// counts.
import 'dart:async';

import 'package:app_player/app_player.dart';
import 'package:app_player/src/player_channel.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/microphone.dart';

final class FakePhone {
  FakePhone() {
    PlayerChannel.forget();
    MediaPlayer.wasReady = true;
    _messenger
      ..setMockMethodCallHandler(_players, (call) async {
        final values = call.arguments as Map<Object?, Object?>?;
        if (call.method == 'position') return position;
        calls.add([call.method, ?values?['ms'], ?values?['value']].join(' '));
        if (call.method == 'open') isVoice = values!['isVoice'];
        return switch (call.method) {
          'reset' => true,
          'open' => 100 + (values!['id']! as int),
          _ => null,
        };
      })
      ..setMockMethodCallHandler(_ear, (call) async {
        calls.add('${call.method} ${call.arguments}');
        return true;
      });
  }

  static const _players = MethodChannel('app/player');
  static const _ear = MethodChannel('app/ear');
  static TestDefaultBinaryMessenger get _messenger =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final calls = <String>[];
  Object? isVoice;
  int position = 0;

  void _tell(MethodChannel channel, String method, Object? arguments) =>
      unawaited(
        _messenger.handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        ),
      );

  void near({required bool isNear}) => _tell(_ear, 'near', isNear);

  void taken() => _tell(_ear, 'taken', null);

  void tell(
    MediaPlayer player,
    String event, [
    Map<String, Object?> values = const {},
  ]) => _tell(_players, event, {'id': player.textureId! - 100, ...values});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakePhone phone;
  late AppPlayer app;
  const second = Duration(seconds: 1);

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    phone = FakePhone();
    app = AppPlayer(microphone: FakeMicrophone.new);
    body(async);
    debugDefaultTargetPlatformOverride = null;
  });

  MediaPlayer opened(FakeAsync async, {bool isVoice = true}) {
    final player = app.open(
      MediaSource.memory(Uint8List(1000), type: 'audio/mpeg'),
      isVoice: isVoice,
    );
    async.flushMicrotasks();
    phone.tell(player, 'ready', {
      'ms': 60000,
      'width': 0,
      'height': 0,
      'turns': 0,
    });
    async.flushMicrotasks();
    phone.calls.clear();
    return player;
  }

  MediaPlayer atEar(FakeAsync async) {
    final player = opened(async);
    unawaited(player.play());
    phone.position = 9000;
    async.elapse(second);
    phone.near(isNear: true);
    async.elapse(second);
    return player;
  }

  test('says everything in the right order', () {
    run((async) {
      final player = atEar(async);
      expect(phone.isVoice, isTrue);
      expect(phone.calls, [
        'play',
        'watch true',
        'hold true',
        'ear true',
        'seek 7000',
        'hold false',
      ]);
      expect(app.isAtEar.value, isTrue);
      expect(player.isPlaying, isTrue);
      phone.calls.clear();

      phone.near(isNear: false);
      async.elapse(second);
      // First the pause: nothing may come from the loudspeaker.
      expect(phone.calls.take(3), ['pause', 'ear false', 'watch false']);
      expect(player.isPlaying, isFalse);
      expect(app.isAtEar.value, isFalse);
      unawaited(app.closeAll());
      async.elapse(second);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('gives everything back whatever ends the sound', () {
    final ends = <String, void Function(MediaPlayer)>{
      'pause': (player) => unawaited(player.pause()),
      'a call': (player) => phone.tell(player, 'paused'),
      'close': (player) => unawaited(player.close()),
      'a fault': (player) =>
          phone.tell(player, 'failed', {'reason': 'damaged'}),
      'the lock': (_) => unawaited(app.closeAll()),
      'the switch': (_) => app.listensAtEar = false,
      'a recording': (_) => app.record(),
      'another sound': (_) => unawaited(
        app.open(MediaSource.memory(Uint8List(9), type: 'audio/mpeg')).play(),
      ),
    };
    for (final MapEntry(key: name, value: end) in ends.entries) {
      // At the ear, and on the way there.
      for (final wait in [second, const Duration(milliseconds: 100)]) {
        run((async) {
          final player = opened(async);
          unawaited(player.play());
          phone.near(isNear: true);
          async.elapse(wait);
          final wasAtEar = app.isAtEar.value;
          expect(wasAtEar, wait == second);
          phone.calls.clear();
          end(player);
          async.elapse(const Duration(milliseconds: 100));
          expect(phone.calls, contains('watch false'), reason: name);
          expect(phone.calls.contains('ear false'), wasAtEar, reason: name);
          expect(app.isAtEar.value, isFalse, reason: name);
          // Nothing is loud on its way out. While it is closed it is silent.
          final gone = phone.calls.indexOf('ear false');
          final silent = phone.calls.indexWhere(
            (call) => call == 'pause' || call == 'close',
          );
          if (wasAtEar && name != 'a call') {
            expect(silent, inInclusiveRange(0, gone), reason: name);
          }
          unawaited(app.closeAll());
          async.elapse(const Duration(seconds: 15));
        });
      }
    }
  });

  test('a recording gets the phone back before the microphone begins', () {
    run((async) {
      final player = atEar(async);
      phone
        ..calls.clear()
        ..tell(player, 'ended');
      async.flushMicrotasks();
      expect(player.endedAtEar, isTrue);
      expect(phone.calls, isEmpty, reason: 'the next one may follow');
      app.record();
      async.flushMicrotasks();
      expect(phone.calls, ['ear false', 'watch false']);
      unawaited(app.closeAll());
      async.elapse(second);
    });
  });

  test('leaves the phone to a recording that waits', () {
    run((async) {
      app.record();
      final player = opened(async);
      unawaited(player.play());
      async.elapse(second);
      expect(phone.calls, ['play']);
      unawaited(app.closeAll());
      async.elapse(second);
    });
  });

  test('other sounds and films never ask the sensor', () {
    run((async) {
      final player = opened(async, isVoice: false);
      expect(phone.isVoice, isNull);
      unawaited(player.play());
      async.elapse(second);
      expect(phone.calls, ['play']);
      unawaited(app.closeAll());
      async.elapse(second);
    });
  });

  test('headphones get the sound and the sensor rests', () {
    run((async) {
      final player = atEar(async);
      phone
        ..calls.clear()
        ..taken();
      async.elapse(second);
      expect(phone.calls, ['ear false', 'watch false']);
      expect(player.isPlaying, isTrue);
      unawaited(app.closeAll());
      async.elapse(second);
    });
  });

  test('tells again and again that somebody listens', () {
    run((async) {
      var uses = 0;
      app.onUse = () => uses++;
      final player = atEar(async);
      expect(uses, 1);
      for (var i = 0; i < 60; i++) {
        phone.position += 1000;
        async.elapse(second);
      }
      expect(uses, 7);
      expect(player.isPlaying, isTrue);
      unawaited(app.closeAll());
      async.elapse(second * 60);
      expect(uses, 7);
    });
  });

  test('only a phone is asked whether it can', () async {
    phone = FakePhone();
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in TargetPlatform.values) {
      debugDefaultTargetPlatformOverride = platform;
      expect(
        await AppPlayer().canListenAtEar,
        platform == TargetPlatform.iOS || platform == TargetPlatform.android,
      );
    }
    expect(phone.calls, ['isThere null', 'isThere null']);
  });
}
