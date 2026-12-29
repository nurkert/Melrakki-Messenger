// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Who wrote what in a group, for looking at: with GALLERY=<folder> every
// picture is written there. people_in_bubbles_test.dart says what has to hold.
import 'dart:typed_data';

import 'package:app/src/people/avatar_viewer.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/gallery.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';
import 'support/sample_polls.dart';
import 'support/sample_stickers.dart';
import 'support/story.dart';

const _names = {ben: 'Ben', mira: 'Mira', lena: 'Lena', jonas: 'Jonas'};
const _faces = {ben: 'face-ben', mira: 'face-mira', lena: 'face-lena'};

Message _say(
  String sender,
  int minute, [
  String text = '',
  MessageContent? content,
  Message? to,
  List<String> readBy = const [],
]) {
  final time = storyNow.subtract(Duration(minutes: 90 - minute));
  return message(
    text,
    sender: sender,
    name: _names[sender],
    pictureId: _faces[sender],
    time: time,
    content: content,
    replyTo: to == null
        ? null
        : MessageReference(to.id, ReferenceState.found, to),
    readBy: [
      for (final id in readBy)
        ReadReceipt(
          Person(id, person(id).name, pictureId: _faces[id]),
          storyNow,
        ),
    ],
  );
}

/// The oldest first.
void _put(
  AppTester app,
  List<Message> talk, [
  List<MediaMessage> files = const [],
]) {
  final timeline = app.account.timelines['talk'] = FakeTimeline([
    ...talk.reversed,
  ])..rights = const ChatRights(canSend: true, canReact: true);
  for (final m in files) {
    for (final MapEntry(:key, :value) in m.files.entries) {
      timeline.attachments.add(m.message, key, value);
    }
  }
  app.account.chats = [
    ...app.account.chats,
    chat(
      'talk',
      name: 'Boat trip',
      isDirect: false,
      people: ['Ben', 'Mira', 'Jonas', 'Lena'],
      last: talk.last,
    ),
  ];
}

final _everywhere = [onPhone, onPhone.dark, onComputer, onComputer.dark];

void main() {
  late Sample lake;
  late Sample tall;
  late Uint8List fox;
  setUpAll(() async {
    await loadGalleryFonts();
    lake = await sample(Scene.lake, 1200, 800);
    tall = await sample(Scene.forest, 900, 1200);
    fox = await paintedSticker(Figure.fox);
  });

  picture(
    'one-writes-a-lot',
    Topic.conversation,
    'One person writes a lot.',
    places: _everywhere,
    prepare: (app, _) {
      final question = _say(jonas, 24, 'And who has the key?');
      _put(app, [
        _say(ben, 0, 'Is the boat ready for Sunday?'),
        _say(mira, 2, 'Nearly!'),
        _say(mira, 3, 'I painted the hull yesterday and it looks like new'),
        _say(mira, 3, 'The oars are in the shed'),
        _say(
          mira,
          4,
          'We still need four life jackets, a long rope and somebody who '
          'knows how to tie it properly this time',
        ),
        _say(mira, 5, 'Ben?'),
        _say(mira, 6, 'And something to eat of course', null, null, [lena]),
        _say(anna, 20, 'I bring sandwiches and the big thermos'),
        question,
        _say(mira, 25, 'Me', null, question),
        _say(mira, 26, 'It hangs beside my door'),
      ]);
    },
    act: (at) => at.open('talk'),
  );

  for (final (name, end) in [('kinds', false), ('kinds-end', true)]) {
    picture(
      name,
      Topic.conversation,
      'Everything that can begin a block.',
      places: _everywhere,
      prepare: (app, story) {
        final files = <MediaMessage>[];
        Message show(String sender, int minute, MediaMessage what) {
          final said = _say(sender, minute, '', what.message.content);
          files.add((message: said, files: what.files, states: const {}));
          return said;
        }

        _put(app, [
          _say(ben, 4, 'What do you see?'),
          show(mira, 5, pictured(lake, time: storyNow)),
          show(jonas, 10, pictured(lake, time: storyNow)),
          show(jonas, 10, pictured(tall, time: storyNow)),
          show(jonas, 10, pictured(lake, time: storyNow)),
          show(lena, 15, stickered(fox, time: storyNow)),
          _say(lena, 16, 'That is me'),
          show(
            ben,
            20,
            spoken(const Duration(seconds: 23), time: storyNow, seed: 4),
          ),
          show(mira, 22, filed('Map of the lake.pdf', time: storyNow)),
          _say(jonas, 30, '', const RedactedContent()),
          _say(
            lena,
            35,
            '',
            const PlaceContent(point: GeoPoint(51.90732, 10.42108)),
          ),
          _say(
            mira,
            40,
            '',
            samplePoll('When do we leave?', [
              'At nine',
              'At ten',
            ]).counted([sampleVote(ben, 'a'), sampleVote(anna, 'a')]),
          ),
          show(ben, 45, pictured(tall, time: storyNow)),
        ], files);
      },
      act: (at) async {
        await at.open('talk');
        if (!end) await at.scrollTo(find.byType(AppSticker), height: 0.75);
      },
    );
  }

  for (final isLarge in [false, true]) {
    picture(
      isLarge ? 'person-in-large' : 'person',
      Topic.people,
      'A press on a picture leads to the page of that person.',
      places: _everywhere,
      act: (at) async {
        await at.open(Story.house);
        // The list beside it names her too.
        final name = find.descendant(
          of: find.byType(AppBubbleLook),
          matching: find.textContaining('Mira'),
        );
        await at.scrollTo(name);
        await at.tap(name.first);
        expect(find.byType(ChatDialog), findsOneWidget);
        if (isLarge) await at.tap(find.byType(AvatarButton));
      },
    );
  }
}
