// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The signs of several ways at a picture, and who has read up to where, in the
// story of the gallery. To look at them: GALLERY=<folder> flutter test ...
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/gallery.dart';
import 'support/story.dart';
import 'support/story_mail.dart';

ChatBridge _through(String service, String name) => ChatBridge(
  id: service,
  service: service,
  name: name,
  bot: Person('@${service}bot:example.org', '$name bridge bot'),
);

DateTime _at(int hour, int minute) =>
    DateTime(storyNow.year, storyNow.month, storyNow.day, hour, minute);

/// Another way to somebody of the story, with words of both, the oldest first.
/// The one with [readAt] has been read up to there.
String _addWay(
  Story story,
  String of,
  String service,
  String name, {
  List<(bool, int, int, String)> talk = const [],
  int? readAt,
}) {
  final there = Person('@${service}_${of.hashCode}:example.org', name);
  final id = '$service-${of.hashCode}';
  final said = [
    for (final (i, (isMine, hour, minute, text)) in talk.indexed)
      message(
        text,
        sender: isMine ? anna : there.id,
        name: isMine ? 'Anna' : name,
        time: _at(hour, minute),
        readBy: [if (i == readAt) ReadReceipt(there, _at(hour, minute + 1))],
      ),
  ];
  story.account.timelines[id] = FakeTimeline([...said.reversed]);
  story.account.chats = [
    chat(
      id,
      name: name,
      people: [name],
      contactId: there.id,
      bridge: _through(service, service),
      last: said.last,
    ),
    ...story.account.chats,
  ];
  return there.id;
}

const _ofMira = '@mira-two', _ofBen = '@ben-two';

Future<void> _joined(AppTester app, Story story) async {
  app.mail = FakeMailDesk(
    now: () => storyNow,
    talks: [storyMailOfMira(story), storyShop(story)],
  );
  final whatsapp = _addWay(
    story,
    _ofMira,
    'whatsapp',
    'Mira Y.',
    talk: const [
      (false, 17, 10, 'Are you still up for a walk?'),
      (true, 17, 14, 'Gladly, after dinner'),
      (true, 17, 15, 'I bring the dog, if it does not rain again'),
      (true, 18, 2, 'Half past seven?'),
    ],
    readAt: 2,
  );
  final instagram = _addWay(
    story,
    _ofMira,
    'instagram',
    'mira.y',
    talk: const [
      (false, 17, 30, 'Look at this place'),
      (true, 17, 41, 'That is where we have to go'),
      (true, 18, 20, 'In March, perhaps'),
    ],
    readAt: 1,
  );
  await app.account.joins.join([
    mira,
    whatsapp,
    instagram,
    mailContact(miraMail),
  ]);
  final signal = _addWay(
    story,
    _ofBen,
    'signal',
    'Ben B.',
    talk: const [(false, 16, 5, 'The tickets are there')],
  );
  await app.account.joins.join([ben, signal]);
}

/// A group of which each has read up to another place.
void _reading(AppTester app, Story story) {
  final who = [
    for (final id in [ben, mira, lena, omar, mum]) story.who(id),
  ];
  Message say(int i, String by, String text, [List<Person> read = const []]) =>
      message(
        text,
        sender: by,
        name: story.who(by).name,
        pictureId: story.who(by).pictureId,
        time: _at(17, 10 + 4 * i),
        readBy: [for (final one in read) ReadReceipt(one, _at(18, i))],
      );
  final said = [
    say(0, ben, 'Who has the key to the cellar?'),
    say(1, anna, 'I think Lena has it'),
    say(2, anna, 'Or it still hangs beside the door, where it was last week'),
    say(3, lena, 'Yes, here. I bring it at six', [who[4]]),
    say(4, anna, 'Thank you!', [who[0]]),
    say(5, anna, 'Then we can take the chairs down today', who),
    say(6, mira, 'I help you carry them', [who[3], who[2]]),
    say(7, anna, 'Perfect', who.sublist(0, 3)),
    say(8, anna, 'I bring tea for everybody', [who[1], who[3]]),
    say(9, anna, 'And the biscuits'),
  ];
  story.account.timelines['cellar'] = FakeTimeline([...said.reversed]);
  story.account.chats = [
    chat(
      'cellar',
      name: 'Cellar',
      people: [for (final one in who) one.name],
      isDirect: false,
      last: said.last,
    ),
    ...story.account.chats,
  ];
}

void main() {
  setUpAll(loadGalleryFonts);
  final everywhere = [onPhone, onPhone.dark, onComputer, onComputer.dark];

  picture(
    'signs-list',
    Topic.people,
    'Who is reached in several ways has a thin ring.',
    places: everywhere,
    prepare: _joined,
  );

  picture(
    'signs-person',
    Topic.people,
    'Each way says by itself how far somebody has read.',
    places: everywhere,
    prepare: _joined,
    act: (at) async {
      await at.open('whatsapp-${_ofMira.hashCode}');
      await at.app.pictures();
    },
  );

  picture(
    'signs-group',
    Topic.people,
    'Who has read up to where stands beside the time.',
    places: everywhere,
    prepare: _reading,
    act: (at) => at.open('cellar'),
  );
}
