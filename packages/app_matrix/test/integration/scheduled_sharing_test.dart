// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/homeserver.dart';
import '../support/shared_devices.dart';

/// The text of a scheduled message that is taken back is a draft like any
/// other: it is stored first, as `bringBack` in the app does it, and then the
/// message is cancelled.
///
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<void> takeBack(SharingApp device, String chat, String text) async {
    final before = device.account.draftOf(chat)?.text ?? '';
    await device.account.saveDraft(
      chat,
      Draft([if (before.isNotEmpty) before, text].join('\n')),
      isUrgent: true,
    );
    final all = device.account.scheduled.all;
    await device.account.scheduled.cancel(all.single.id);
  }

  test('a text that comes back is shared, and takes no draft away', () async {
    // In the time of the wall: this is also about how long it takes.
    final (user, laptop, recoveryKey) = await firstDevice(speed: 1);
    final chat = await laptop.account.createChat([]);
    final phone = await nextDevice(user, recoveryKey, speed: 1);
    await eventually(
      'the chat there',
      () async => phone.account.chats.any((c) => c.id == chat) ? true : null,
    );
    await until(
      laptop.account.scheduled.updates,
      () => laptop.account.scheduled.all,
      (_) => laptop.account.scheduled.limits != null,
    );
    Future<void> schedule(String text) async {
      await laptop.account.scheduled.add(
        chat,
        DateTime.now().add(const Duration(minutes: 10)),
        text,
      );
      await until(
        laptop.account.scheduled.updates,
        () => laptop.account.scheduled.all,
        (all) => all.every((m) => m.state == ScheduleState.scheduled),
      );
    }

    // What has just come from the other device stands before it.
    await schedule('one');
    phone.write(chat, 'from the phone');
    await eventually(
      'the draft of the phone',
      () async => laptop.texts[chat] == 'from the phone' ? true : null,
    );
    final watch = Stopwatch()..start();
    await takeBack(laptop, chat, 'one');
    await eventually(
      'the text on the phone',
      () async => phone.texts[chat] == 'from the phone\none' ? true : null,
    );
    // Two seconds of rest and the way over the server.
    expect(watch.elapsed, lessThan(const Duration(seconds: 15)));
    expect(laptop.account.scheduled.all, isEmpty);
    for (final device in [laptop, phone]) {
      expect(device.account.otherDraftOf(chat), isNull);
    }

    // What the phone writes in the same moment is not lost either.
    phone.write(chat, null);
    await eventually(
      'the empty field',
      () async => laptop.texts[chat] == null ? true : null,
    );
    await schedule('two');
    phone.line.answer = (_) => (502, 'nothing');
    phone.write(chat, 'at the same time');
    await takeBack(laptop, chat, 'two');
    await eventually(
      'the text at the server',
      () async => switch (await laptop.onServer(SharedKind.drafts)) {
        final state?
            when state.records.values.any((r) => r.value?['text'] == 'two') =>
          true,
        _ => null,
      },
    );
    phone.line.answer = null;
    phone.sharing.hurry();
    for (final device in [laptop, phone]) {
      await eventually(
        'both versions',
        () async => device.account.otherDraftOf(chat),
      );
      expect(
        {device.texts[chat], device.account.otherDraftOf(chat)!.text},
        {'two', 'at the same time'},
      );
    }
  });
}
