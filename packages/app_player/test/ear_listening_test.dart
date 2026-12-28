// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Which way a voice message takes, with a phone that is played by the test.
import 'dart:async';
import 'dart:math';

import 'package:app_player/src/ear/ear_listening.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

/// A phone with its sensor. It notes what was heard where.
final class FakePhone implements EarSystem {
  FakePhone(this.async);

  final FakeAsync async;
  final calls = <String>[];
  EarListener? listener;

  /// What the sensor would say, whether it is on or not.
  var isCovered = false;
  var hasHeadphones = false;
  var isSensorOn = false;
  var isEarpiece = false;

  /// How long the way to the ear takes, and whether it works.
  var turning = const Duration(milliseconds: 80);
  var turns = true;

  @override
  Future<bool> get isThere async => true;

  @override
  void listen(EarListener listener) => this.listener = listener;

  @override
  void watch({required bool isOn}) {
    calls.add('watch $isOn');
    expect(isOn, isNot(isSensorOn), reason: 'said twice');
    if (isOn && hasHeadphones) {
      isSensorOn = true;
      return _later(() => listener!.taken());
    }
    isSensorOn = isOn;
    if (isOn && isCovered) _tell();
  }

  @override
  Future<bool> toEar() async {
    calls.add('ear true');
    expect(isEarpiece, isFalse, reason: 'said twice');
    isEarpiece = true;
    await Future<void>.delayed(turning);
    return turns;
  }

  @override
  void giveBack() {
    calls.add('ear false');
    expect(isEarpiece, isTrue, reason: 'nothing to give back');
    isEarpiece = false;
  }

  void _later(void Function() then) => Timer(Duration.zero, then);

  void _tell() {
    final isNear = isCovered;
    _later(() => listener!.near(isNear: isNear));
  }

  void cover({required bool isNear}) {
    if (isCovered == isNear) return;
    isCovered = isNear;
    if (isSensorOn) _tell();
  }

  void plugIn({required bool isIn}) {
    if (hasHeadphones == isIn) return;
    hasHeadphones = isIn;
    if (isIn && isSensorOn) _later(() => listener!.taken());
  }
}

/// A voice message whose time passes only while something is heard.
final class FakeVoice implements EarSound {
  FakeVoice(this.ear, this.length);

  final EarListening ear;
  final Duration length;
  @override
  Duration place = Duration.zero;
  var isPlaying = false;
  var isHeld = false;
  final holds = <bool>[];

  bool get isHeard => isPlaying && !isHeld;

  void play() {
    isPlaying = true;
    ear.begins(this);
  }

  @override
  Future<void> pause() async {
    if (!isPlaying) return;
    isPlaying = false;
    ear.stops(this);
  }

  @override
  void hold({required bool isHeld}) {
    holds.add(isHeld);
    this.isHeld = isHeld;
  }

  @override
  Future<void> seek(Duration to) async => place = to;

  /// True at its end.
  bool pass(Duration time) {
    if (!isHeard) return false;
    place += time;
    if (place < length) return false;
    isPlaying = false;
    ear.stops(this, hasEnded: true);
    return true;
  }
}

void main() {
  const step = Duration(milliseconds: 20);

  void run(
    void Function(FakeAsync async, FakePhone phone, EarListening ear) body, {
    bool Function()? mayBegin,
    void Function()? onUse,
  }) => fakeAsync((async) {
    final phone = FakePhone(async);
    body(
      async,
      phone,
      EarListening(phone, mayBegin: mayBegin ?? () => true, onUse: onUse),
    );
  });

  void pass(FakeAsync async, FakeVoice voice, Duration time) {
    for (var t = Duration.zero; t < time; t += step) {
      async.elapse(step);
      voice.pass(step);
    }
  }

  const second = Duration(seconds: 1);

  test('goes to the ear a little earlier, and is paused when it leaves', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second * 5);
      expect(phone.calls, ['watch true']);
      final before = voice.place;
      phone.cover(isNear: true);
      async.elapse(step);
      expect(voice.isHeard, isFalse, reason: 'never loud at the ear');
      expect(phone.isEarpiece, isFalse);
      async.elapse(EarListening.settling + phone.turning);
      expect(voice.isHeard, isTrue);
      expect(ear.isAtEar, isTrue);
      expect(voice.place, before - EarListening.back);
      expect(phone.calls, ['watch true', 'ear true']);

      pass(async, voice, second * 10);
      final left = voice.place;
      phone.cover(isNear: false);
      pass(async, voice, EarListening.leaving + step);
      expect(voice.isPlaying, isFalse);
      expect(voice.place, left);
      expect(voice.isHeld, isFalse);
      expect(phone.calls.skip(2), ['ear false', 'watch false']);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('begins at the start if it had hardly begun', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second);
      phone.cover(isNear: true);
      async.elapse(second);
      expect(voice.place, Duration.zero);
      ear.close();
    });
  });

  test('a hand over the sensor changes nothing and costs no word', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second * 5);
      for (var i = 0; i < 20; i++) {
        final place = voice.place;
        phone.cover(isNear: true);
        async.elapse(const Duration(milliseconds: 200));
        phone.cover(isNear: false);
        async.elapse(step);
        expect(voice.place, place);
        expect(voice.isHeard, isTrue);
        pass(async, voice, const Duration(milliseconds: 100));
      }
      expect(phone.calls, ['watch true']);
      ear.close();
    });
  });

  test('a phone that moves at the ear stays there', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      phone.cover(isNear: true);
      pass(async, voice, second);
      for (var i = 0; i < 20; i++) {
        phone.cover(isNear: false);
        pass(async, voice, const Duration(milliseconds: 400));
        phone.cover(isNear: true);
        pass(async, voice, const Duration(milliseconds: 100));
        expect(voice.isHeard, isTrue);
      }
      expect(phone.calls, ['watch true', 'ear true']);
      ear.close();
    });
  });

  test('stays at the ear for the next message, but not for long', () {
    run((async, phone, ear) {
      final first = FakeVoice(ear, second * 5)..play();
      phone.cover(isNear: true);
      pass(async, first, second * 6);
      expect(first.isPlaying, isFalse);
      expect(ear.isAtEar, isTrue);
      final next = FakeVoice(ear, second * 5)..play();
      pass(async, next, second);
      expect(next.isHeard, isTrue);
      expect(next.place, second, reason: 'nothing of it was heard before');
      expect(phone.calls, ['watch true', 'ear true']);
      pass(async, next, second * 5);
      expect(ear.isAtEar, isTrue);
      async.elapse(EarListening.lingering);
      expect(phone.calls.skip(2), ['ear false', 'watch false']);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('does not wait longer because the phone moved after the end', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 5)..play();
      phone.cover(isNear: true);
      pass(async, voice, second * 6);
      phone.cover(isNear: false);
      async.elapse(const Duration(milliseconds: 200));
      phone.cover(isNear: true);
      async.elapse(EarListening.lingering);
      expect(phone.isEarpiece, isFalse, reason: 'music may go on');
      expect(phone.isSensorOn, isFalse);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('the next one stops too if the phone was leaving already', () {
    run((async, phone, ear) {
      final first = FakeVoice(ear, second * 5)..play();
      phone.cover(isNear: true);
      pass(async, first, second * 6);
      phone.cover(isNear: false);
      async.elapse(const Duration(milliseconds: 200));
      final next = FakeVoice(ear, second * 5)..play();
      pass(async, next, second);
      expect(next.isPlaying, isFalse, reason: 'nobody hears it in the hand');
      expect(next.place, Duration.zero);
      expect(phone.isEarpiece || phone.isSensorOn, isFalse);
    });
  });

  test('gives everything back if the phone leaves after the end', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 5)..play();
      phone.cover(isNear: true);
      pass(async, voice, second * 6);
      phone.cover(isNear: false);
      async.elapse(EarListening.leaving + step);
      expect(ear.isAtEar, isFalse);
      expect(phone.calls.skip(2), ['ear false', 'watch false']);
      expect(async.pendingTimers, isEmpty);
    });
  });

  test('headphones win, before and while it plays', () {
    run((async, phone, ear) {
      phone
        ..hasHeadphones = true
        ..isCovered = true;
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second);
      expect(phone.calls, ['watch true', 'watch false']);
      expect(voice.isHeard, isTrue);
      unawaited(voice.pause());
      phone
        ..calls.clear()
        ..hasHeadphones = false;
      voice.play();
      pass(async, voice, second);
      expect(ear.isAtEar, isTrue);
      phone.plugIn(isIn: true);
      pass(async, voice, step);
      expect(phone.calls.skip(2), ['ear false', 'watch false']);
      expect(voice.isHeard, isTrue);
    });
  });

  test('is silent rather than loud if there is no way to the ear', () {
    for (final turning in [Duration.zero, const Duration(days: 1)]) {
      run((async, phone, ear) {
        phone
          ..turns = false
          ..turning = turning;
        final voice = FakeVoice(ear, second * 60)..play();
        phone.cover(isNear: true);
        async.elapse(EarListening.settling + EarListening.patience + step * 2);
        expect(voice.isPlaying, isFalse);
        expect(voice.isHeld, isFalse);
        expect(phone.calls.last, 'watch false');
      });
    }
  });

  test('an answer that comes too late changes nothing', () {
    for (final turns in [true, false]) {
      run((async, phone, ear) {
        phone
          ..turns = turns
          ..turning = second;
        final voice = FakeVoice(ear, second * 60)..play();
        pass(async, voice, second * 5);
        phone.cover(isNear: true);
        async.elapse(EarListening.settling + step * 5);
        expect(ear.isAtEar, isTrue);
        phone.plugIn(isIn: true);
        async.elapse(step);
        final place = voice.place;
        async.elapse(second * 3);
        expect(voice.isHeard, isTrue, reason: 'in the headphones');
        expect(voice.place, place);
      });
    }
  });

  test('asks no sensor while it is off or a recording waits', () {
    run((async, phone, ear) {
      ear.isOn = false;
      phone.isCovered = true;
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second);
      expect(phone.calls, isEmpty);
      ear.isOn = true;
      pass(async, voice, second);
      expect(phone.calls, ['watch true', 'ear true']);
      ear.isOn = false;
      expect(voice.isPlaying, isFalse);
      expect(phone.calls.skip(2), ['ear false', 'watch false']);
    });
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      pass(async, voice, second);
      expect(phone.calls, isEmpty);
    }, mayBegin: () => false);
  });

  test('listening is use, but not without an end', () {
    var uses = 0;
    run((async, phone, ear) {
      final voice = FakeVoice(ear, const Duration(hours: 3))..play();
      async.elapse(second * 60);
      expect(uses, 0, reason: 'nobody holds it');
      phone.cover(isNear: true);
      async.elapse(second * 60);
      expect(uses, inInclusiveRange(6, 7));
      async.elapse(const Duration(hours: 1));
      expect(uses, 91);
      unawaited(voice.pause());
      phone.cover(isNear: false);
      voice.play();
      phone.cover(isNear: true);
      async.elapse(second);
      expect(uses, 92);
      ear.close();
      async.elapse(const Duration(hours: 1));
      expect(uses, 92);
    }, onUse: () => uses++);
  });

  test('a row of messages does not begin the time anew', () {
    var uses = 0;
    run((async, phone, ear) {
      var voice = FakeVoice(ear, second * 60)..play();
      phone.cover(isNear: true);
      for (var i = 0; i < 40; i++) {
        pass(async, voice, second * 63);
        expect(voice.isPlaying, isFalse);
        expect(ear.isAtEar, isTrue);
        voice = FakeVoice(ear, second * 60)..play();
      }
      expect(uses, inInclusiveRange(80, 91));
      ear.close();
    }, onUse: () => uses++);
  });

  test('is silent when it is closed on the way to the ear', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      phone.cover(isNear: true);
      async.elapse(const Duration(milliseconds: 100));
      expect(voice.isHeld, isTrue);
      ear.close();
      expect(voice.isPlaying, isFalse);
      expect(phone.isSensorOn, isFalse);
    });
  });

  test('never loud at the ear when it is closed', () {
    run((async, phone, ear) {
      final voice = FakeVoice(ear, second * 60)..play();
      phone.cover(isNear: true);
      pass(async, voice, second);
      ear.close();
      expect(voice.isPlaying, isFalse);
      expect(phone.isEarpiece, isFalse);
      voice.play();
      async.elapse(second);
      expect(phone.isSensorOn, isFalse);
    });
  });

  // The model is only what a person notices: what is heard, where, and whether
  // the phone is as it was.
  test('whatever happens, nothing is loud, lost or kept', () {
    for (var seed = 0; seed < 1500; seed++) {
      final random = Random(seed);
      run((async, phone, ear) {
        final log = <String>[];
        var voice = FakeVoice(ear, second * (1 + random.nextInt(20)));
        var isOn = true;

        /// How long the phone was at the ear without a break.
        var covered = Duration.zero;
        var uncovered = Duration.zero;
        var sinceSound = Duration.zero;

        /// Up to where [voice] was heard, for as long as nobody else moved it.
        var heard = Duration.zero;
        void check() {
          final why = 'seed $seed: ${log.join(', ')}';
          covered = phone.isCovered ? covered + step : Duration.zero;
          uncovered = phone.isCovered ? Duration.zero : uncovered + step;
          sinceSound = voice.isPlaying ? Duration.zero : sinceSound + step;
          if (voice.isHeard &&
              !phone.isEarpiece &&
              isOn &&
              !phone.hasHeadphones) {
            expect(covered, lessThanOrEqualTo(step * 2), reason: 'loud, $why');
          }
          if (voice.isHeard && phone.isEarpiece) {
            expect(
              uncovered,
              lessThanOrEqualTo(EarListening.leaving + step * 2),
              reason: 'in the hand, $why',
            );
          }
          if (voice.isHeard) {
            expect(voice.place - step, lessThanOrEqualTo(heard), reason: why);
            if (voice.place > heard) heard = voice.place;
          }
          if (!voice.isPlaying) expect(voice.isHeld, isFalse, reason: why);
          if (!isOn) expect(phone.isSensorOn, isFalse, reason: why);
          if (sinceSound > EarListening.lingering) {
            expect(phone.isSensorOn || phone.isEarpiece, isFalse, reason: why);
          }
          expect(ear.isAtEar, phone.isEarpiece, reason: why);
        }

        void wait(Duration time) {
          for (var t = Duration.zero; t < time; t += step) {
            async.elapse(step);
            voice.pass(step);
            check();
          }
        }

        for (var i = 0; i < 40; i++) {
          final what = random.nextInt(14);
          log.add('$what');
          switch (what) {
            case 0 || 1 || 2:
              phone.cover(isNear: true);
            case 3 || 4:
              phone.cover(isNear: false);
            case 5 || 6:
              if (!voice.isPlaying) {
                if (voice.place >= voice.length) {
                  // The next one of the row.
                  voice = FakeVoice(ear, second * (1 + random.nextInt(20)));
                  heard = Duration.zero;
                }
                voice.play();
              }
            case 7:
              // By the user, a call or a recording.
              unawaited(voice.pause());
            case 8:
              phone.plugIn(isIn: !phone.hasHeadphones);
              // Both systems pause when headphones are taken off.
              if (!phone.hasHeadphones) unawaited(voice.pause());
            case 9:
              isOn = !isOn;
              ear.isOn = isOn;
            case 10:
              phone
                ..turns = random.nextInt(4) != 0
                ..turning = step * random.nextInt(20);
            case 11:
              heard = voice.place = second * random.nextInt(20);
              if (voice.place >= voice.length) heard = voice.place = second * 0;
            case 12 when voice.isPlaying:
              // To its end, and then the phone moves.
              heard = voice.place = voice.length - step;
              wait(step * 3);
              phone.cover(isNear: random.nextBool());
              wait(step * random.nextInt(30));
              phone.cover(isNear: random.nextBool());
              wait(step * random.nextInt(30));
              if (random.nextBool() && !voice.isPlaying) {
                voice = FakeVoice(ear, second * (1 + random.nextInt(20)));
                heard = Duration.zero;
                voice.play();
              }
            case 13:
              wait(second * 11);
          }
          wait(step * (1 + random.nextInt(random.nextBool() ? 10 : 200)));
        }
        final why = 'seed $seed: ${log.join(', ')}';
        // One of the ways in which it ends.
        switch (random.nextInt(3)) {
          case 0:
            final wasNear = phone.isCovered && isOn && !phone.hasHeadphones;
            ear.close();
            if (wasNear) expect(voice.isHeard, isFalse, reason: 'loud, $why');
          case 1:
            unawaited(voice.pause());
            async.elapse(EarListening.lingering + step);
          case 2:
            phone.cover(isNear: false);
            async.elapse(EarListening.leaving + step * 30);
            unawaited(voice.pause());
        }
        expect(phone.isSensorOn, isFalse, reason: why);
        expect(phone.isEarpiece, isFalse, reason: why);
        expect(voice.isHeld, isFalse, reason: why);
        async.elapse(second * 3);
        expect(async.pendingTimers, isEmpty, reason: why);
      });
    }
  });
}
