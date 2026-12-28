// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Files that go out later, with a real server. That the program ends in
/// between is tested in `scheduled_test.dart`.
///
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  /// Servers know no more than milliseconds.
  DateTime after(int seconds) => DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch + seconds * 1000,
    isUtc: true,
  );

  Uint8List jpeg(int seed) => Uint8List.fromList([
    ...[0xFF, 0xD8, 0xFF, 0xE0],
    for (var i = 0; i < 40000; i++) (i * 31 + seed) % 256,
  ]);

  NewAttachment picture(int i, {String caption = ''}) => NewAttachment(
    kind: AttachmentKind.picture,
    name: 'sea $i.jpg',
    bytes: Stream.value(jpeg(i)),
    caption: caption,
    width: 40,
    height: 30,
    preview: AttachmentPreview(jpeg(100 + i), width: 8, height: 6),
  );

  Future<List<ScheduledMessage>> shows(
    MatrixAccount account,
    bool Function(List<ScheduledMessage> all) matches,
  ) => until(
    account.scheduled.updates,
    () => account.scheduled.all,
    matches,
    timeout: const Duration(minutes: 1),
    describe: (all) => [for (final m in all) m.state.name].join(', '),
  );

  Future<void> hands(MatrixAccount account) => shows(
    account,
    (all) => all.every((m) => m.state == ScheduleState.scheduled),
  );

  List<AttachmentContent> filesIn(ChatTimeline timeline) => [
    for (final message in timeline.state.messages.reversed)
      if (message.content case final AttachmentContent file) file,
  ];

  test('an album of five arrives whole and in its order, with its device off', () async {
    final alice = await signedIn(await register('alice'));
    await alice.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await alice.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));
    await shows(alice, (_) => alice.scheduled.limits != null);
    final atBob = await bob.openTimeline(chat);
    final due = after(25);
    await alice.scheduled.addFiles(chat, due, [
      for (var i = 0; i < 4; i++) picture(i, caption: i == 0 ? 'Look' : ''),
      NewAttachment(
        kind: AttachmentKind.voice,
        name: 'voice.ogg',
        bytes: Stream.value(Uint8List.fromList([...'OggS'.codeUnits, 1, 2])),
        duration: const Duration(seconds: 2),
        waveform: const [1, 2, 3],
      ),
    ]);
    await hands(alice);
    // An album that would reach into the next minute goes there as a whole, so
    // what counts is what the account says, up to a minute later.
    final planned = [for (final m in alice.scheduled.all) m.time];
    expect(planned.first.isBefore(due), isFalse);
    await alice.close();
    expect(DateTime.now().toUtc().isBefore(due), isTrue);

    await until(
      atBob.states,
      () => atBob.state,
      (_) => filesIn(atBob).length == 5,
      timeout: const Duration(minutes: 2),
      describe: (_) => filesIn(atBob).map((file) => file.name).join(', '),
    );
    expect(
      [for (final file in filesIn(atBob)) file.name],
      [for (var i = 0; i < 4; i++) 'sea $i.jpg', 'voice.ogg'],
    );
    expect(filesIn(atBob).first.caption, 'Look');
    expect(filesIn(atBob).last.kind, AttachmentKind.voice);
    final arrived = [
      for (final message in atBob.state.messages.reversed)
        if (message.content is AttachmentContent) message,
    ];
    for (final (i, message) in arrived.indexed) {
      expect(message.protection, Protection.confirmed);
      // At its time, and not only after the one before.
      final late = message.time.difference(planned[i]);
      expect(late.isNegative, isFalse, reason: '$i: $late');
      expect(late, lessThan(const Duration(seconds: 20)), reason: '$i');
      if (i == 4) continue;
      final file = await atBob.attachments.load(
        message.id,
        AttachmentPart.full,
      );
      expect(await file!.readAll(), jpeg(i));
      final small = await atBob.attachments.load(
        message.id,
        AttachmentPart.preview,
      );
      expect(await small!.readAll(), jpeg(100 + i));
    }
    // One album for whoever looks at it.
    expect(continuesAlbum(arrived[0], arrived[1]), isTrue);
  });

  test('another device gives a file other words, and cancels one', () async {
    final name = await register('alice');
    final laptop = await signedIn(name);
    final key = await laptop.createIdentity();
    final bob = await signedIn(await register('bob'));
    await bob.createIdentity();
    final chat = await laptop.createChat([bob.identity!.userId]);
    await enter(bob.sdkClient!, RoomId(chat));
    await shows(laptop, (_) => laptop.scheduled.limits != null);
    final phone = await signedIn(name);
    await phone.ownIdentity.confirmWithKey(key);
    await phone.ownIdentity.shows((s) => s.isComplete);
    await eventually(
      'the chat on the phone',
      () async => phone.sdkClient!.getRoomById(RoomId(chat)),
    );
    await shows(phone, (_) => phone.scheduled.limits != null);
    await eventually('the phone at the laptop', () async {
      final own = laptop.sdkClient!.userDeviceKeys[laptop.identity!.userId];
      return (own?.deviceKeys[phone.sdkClient!.deviceID]?.verified ?? false)
          ? true
          : null;
    });

    // Late enough to be changed, see ScheduledMessages.leastToChange.
    final due = after(170);
    await laptop.scheduled.addFiles(chat, due, [picture(1), picture(2)]);
    await hands(laptop);
    await phone.scheduled.refresh();
    final there = await shows(
      phone,
      (all) => all.length == 2 && all.every((m) => m.content != null),
    );
    await phone.scheduled.change(there.first.id, text: 'from the phone');
    await phone.scheduled.cancel(there.last.id);
    await shows(
      phone,
      (all) => all.length == 1 && all.single.state == ScheduleState.scheduled,
    );
    await laptop.scheduled.refresh();
    // Whatever the laptop thinks of its own, it sends nothing twice.
    await laptop.close();

    final atBob = await bob.openTimeline(chat);
    final state = await until(
      atBob.states,
      () => atBob.state,
      (_) => filesIn(atBob).isNotEmpty,
      timeout: const Duration(minutes: 4),
    );
    final message = state.messages.firstWhere(
      (m) => m.content is AttachmentContent,
    );
    expect((message.content as AttachmentContent).caption, 'from the phone');
    expect(message.protection, Protection.confirmed);
    final file = await atBob.attachments.load(message.id, AttachmentPart.full);
    expect(await file!.readAll(), jpeg(1));
    expect(filesIn(atBob), hasLength(1));
  });
}
