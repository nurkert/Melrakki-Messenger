// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Two invented groups in which nearly every message is from somebody else, to
// measure how many of them fit on a screen.
import 'package:app_core/app_core.dart';

import 'fake_account.dart';
import 'story.dart';

const _tim = '@tim:example.org';
const _names = {
  anna: 'Anna',
  ben: 'Ben',
  mira: 'Mira',
  jonas: 'Jonas',
  lena: 'Lena',
  _tim: 'Tim',
};

/// Behind a bridge two people can have the same name.
const _bridged = {
  anna: ('@anna:example.org', 'Anna'),
  ben: ('@whatsapp_ben:example.org', 'Alex Winter'),
  mira: ('@whatsapp_mira:example.org', 'Mira Yılmaz'),
  jonas: ('@whatsapp_jonas:example.org', 'Alex Winter'),
  lena: ('@whatsapp_lena:example.org', 'Lena Fischer'),
  _tim: ('@whatsapp_tim:example.org', 'Tim Berger'),
};

const _talk = [
  (mira, 'Who is in for the lake on Saturday?'),
  (ben, 'Me!'),
  (jonas, 'If it does not rain'),
  (lena, 'It will not. I looked it up'),
  (anna, 'Then I bring the big blanket and something to drink'),
  (ben, 'I have a grill'),
  (ben, 'And coal is still in the cellar from last summer'),
  (mira, 'Perfect'),
  (_tim, 'Can I bring my sister? She is here until Sunday'),
  (mira, 'Of course'),
  (jonas, 'When do we meet?'),
  (lena, 'Ten at the station?'),
  (anna, 'Ten is fine'),
  (ben, 'Ten thirty, please. I have to get the bread first'),
  (jonas, 'Ten thirty then'),
  (_tim, 'Good for us'),
  (mira, 'Who has a net for the ball?'),
  (lena, 'I do'),
  (anna, 'The one from the garden is broken, by the way'),
  (jonas, 'I can mend it'),
  (ben, 'Since when?'),
  (jonas, 'Since the last time you broke it 😄'),
  (lena, 'Ha'),
  (mira, 'Salad or melon?'),
  (_tim, 'Melon!'),
  (anna, 'Both'),
  (ben, 'Who eats salad at a lake'),
  (lena, 'I do, and so does Mira'),
  (mira, 'Then I make a small one'),
  (jonas, 'I bring plates, cups and a knife for the melon'),
  (_tim, 'My sister asks whether there is shade'),
  (lena, 'Under the old willows, right beside the water'),
  (anna, 'See you there'),
  (ben, 'I am looking forward to it'),
  (mira, 'Me too'),
  (jonas, 'Train or bikes?'),
  (lena, 'Bikes, it is not far'),
  (_tim, 'We need two bikes then'),
  (anna, 'You can have mine and the red one'),
  (_tim, 'Thank you!'),
];

const busyRights = ChatRights(
  canSend: true,
  canReact: true,
  canDeleteOwn: true,
  canPin: true,
);

Person _who(String id, {required bool isBridged}) => isBridged
    ? Person(_bridged[id]!.$1, _bridged[id]!.$2)
    : Person(id, _names[id]!);

/// The oldest first. What came before this device was there is from the backup.
List<Message> busyTalk({bool isBridged = false}) => [
  for (final (i, (id, text)) in _talk.indexed)
    () {
      final who = _who(id, isBridged: isBridged);
      return Message(
        id: 'busy$i',
        senderId: who.id,
        senderName: who.name,
        isNameShared: isBridged && (id == ben || id == jonas),
        time: DateTime(
          storyNow.year,
          storyNow.month,
          storyNow.day - (i < 22 ? 1 : 0),
          9,
        ).add(Duration(minutes: i * 3)),
        content: TextContent(text),
        protection: i < 34 ? Protection.restored : Protection.confirmed,
        delivery: id == anna ? Delivery.sent : null,
        edit: i == 13 ? MessageEdit(storyNow) : null,
        reactions: [
          if (i == 5 || i == 21 || i == 33)
            Reaction('👍', [
              _who(mira, isBridged: isBridged),
              _who(_tim, isBridged: isBridged),
            ], isMine: false),
        ],
        readBy: [
          if (i == 38) ReadReceipt(_who(mira, isBridged: isBridged), storyNow),
        ],
      );
    }(),
];

Chat busyChat({bool isBridged = false}) => chat(
  isBridged ? 'bridged' : 'busy',
  name: 'Lake on Saturday',
  isDirect: false,
  people: [
    for (final id in _names.keys)
      if (id != anna) _who(id, isBridged: isBridged).name,
  ],
  last: busyTalk(isBridged: isBridged).last,
);
