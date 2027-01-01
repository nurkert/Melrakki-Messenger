// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'fake_account.dart';
import 'fake_sound.dart';
import 'media_chat.dart';
import 'sample_faces.dart';
import 'sample_links.dart';
import 'sample_pictures.dart';
import 'sample_polls.dart';
import 'sample_stickers.dart';

const jonas = '@jonas:example.org';
const lena = '@lena:example.org';
const mum = '@karin:example.org';
const hana = '@hana:example.net';
const omar = '@omar:example.net';

/// It is always this moment in the pictures of the gallery: the evening before
/// four friends drive to a hut in the snow.
final storyNow = DateTime(2026, 1, 8, 18, 42);

/// The one story that all pictures of the gallery tell, in English or German.
/// Everybody and everything in it is invented. Anna holds the device.
///
/// A picture that needs something new adds it here, so that it is there in all
/// others too.
final class Story {
  Story._({required this.isGerman});

  /// Paints its pictures first, so only with real time, see
  /// `WidgetTester.runAsync`.
  static Future<Story> tell({bool isGerman = false}) async {
    final story = Story._(isGerman: isGerman);
    await story._faces();
    await story._hut();
    await story._garden();
    story
      .._others()
      .._people()
      .._devices();
    return story;
  }

  final bool isGerman;
  final account = FakeAccount();

  String t(String en, String de) => isGerman ? de : en;

  /// Of the chats that pictures open.
  static const hut = 'hut';
  static const withBen = 'ben';
  static const garden = 'garden';
  static const house = 'house';

  /// The thread about the train in [hut].
  late final String trainThread;

  /// The one about dinner there, and one from weeks ago.
  late final String foodThread;
  late final String sledThread;

  late final hutName = t('Hut in January', 'Hütte im Januar');
  late final gardenName = t('Community garden', 'Gemeinschaftsgarten');
  static const benName = 'Ben Brandt';

  late final _names = {
    anna: 'Anna',
    ben: 'Ben',
    mira: 'Mira',
    jonas: 'Jonas',
    lena: 'Lena',
    mum: t('Mum', 'Mama'),
    hana: 'Hana',
    omar: 'Omar',
  };

  /// Some have no picture, as in every list.
  static const _drawn = {
    anna: Face.anna,
    ben: Face.ben,
    mira: Face.mira,
    lena: Face.lena,
    mum: Face.mum,
    omar: Face.omar,
  };

  static String? _faceOf(String? id) => switch (_drawn[id]) {
    null => null,
    final face => 'face-${face.name}',
  };

  Future<void> _faces() async {
    for (final face in Face.values) {
      account.pictures.here['face-${face.name}'] = await facePng(face);
    }
    account.pictures.here[hut] = await paintedPng(
      StoryScene.hutByDay,
      256,
      256,
    );
    account.pictures.here[garden] = await paintedPng(StoryScene.bed, 256, 256);
    account.pictures.me = who(anna);
  }

  Person who(String id) => Person(id, _names[id]!, pictureId: _faceOf(id));
  Reaction _reaction(String symbol, List<String> ids) => Reaction(symbol, [
    for (final id in ids) who(id),
  ], isMine: ids.contains(anna));

  static const _rights = ChatRights(
    canSend: true,
    canSendStickers: true,
    canReact: true,
    canDeleteOwn: true,
    canPin: true,
    canStartThread: true,
    sendsThreads: true,
    canStartPoll: true,
    canVote: true,
    canEndPoll: true,
  );

  /// At [clock], as 18.05 for five past six, [daysAgo] days ago.
  static DateTime _at(int daysAgo, double clock) => DateTime(
    storyNow.year,
    storyNow.month,
    storyNow.day - daysAgo,
    clock.floor(),
    ((clock - clock.floor()) * 100).round(),
  );

  Message _say(
    String sender,
    DateTime time,
    String text, {
    MessageContent? content,
    Message? to,
    Message? thread,
    List<Reaction> reactions = const [],
    List<String> readBy = const [],
  }) => message(
    text,
    sender: sender,
    name: _names[sender],
    pictureId: _faceOf(sender),
    time: time,
    content: content,
    replyTo: to == null
        ? null
        : MessageReference(to.id, ReferenceState.found, to),
    threadId: thread?.id,
    reactions: reactions,
    readBy: [
      for (final id in readBy)
        ReadReceipt(who(id), time.add(const Duration(minutes: 1))),
    ],
  );

  /// Puts a chat into the list. [talk] begins with the oldest message.
  void _chat(
    String id,
    String name,
    List<Message> talk, {
    bool isDirect = true,
    String? contactId,
    List<String> people = const [],
    bool isEncrypted = true,
    int unread = 0,
    int? pinOrder,
    ChatNotices notices = ChatNotices.all,
    List<MediaMessage> files = const [],
    ChatBridge? bridge,
  }) {
    final timeline = account.timelines[id] = FakeTimeline([...talk.reversed])
      ..rights = _rights;
    for (final m in files) {
      for (final MapEntry(:key, :value) in m.files.entries) {
        timeline.attachments.add(m.message, key, value);
      }
    }
    if (pinOrder != null) {
      account.kept[KeptPlace.top]![id] = pinOrder << 20;
    }
    account.chats = [
      ...account.chats,
      chat(
        id,
        name: name,
        people: [for (final id in people) _names[id]!],
        isDirect: isDirect,
        contactId: contactId,
        pictureId: isDirect
            ? _faceOf(contactId)
            : account.pictures.here.containsKey(id)
            ? id
            : null,
        isEncrypted: isEncrypted,
        unread: unread,
        notices: notices,
        last: talk.last,
        bridge: bridge,
      ),
    ];
  }

  /// The friends and their weekend, with two threads.
  Future<void> _hut() async {
    final talk = <Message>[];
    final files = <MediaMessage>[];
    Message say(
      String sender,
      DateTime time,
      String en,
      String de, {
      MessageContent? content,
      Message? to,
      Message? thread,
      List<Reaction> reactions = const [],
      List<String> readBy = const [],
    }) {
      final said = _say(
        sender,
        time,
        t(en, de),
        content: content,
        to: to,
        thread: thread,
        reactions: reactions,
        readBy: readBy,
      );
      talk.add(said);
      return said;
    }

    Message show(
      String sender,
      DateTime time,
      MediaMessage what, {
      Message? thread,
      List<Reaction> reactions = const [],
    }) {
      final said = say(
        sender,
        time,
        '',
        '',
        content: what.message.content,
        thread: thread,
        reactions: reactions,
      );
      files.add((message: said, files: what.files, states: const {}));
      return said;
    }

    final view = await sample(StoryScene.hut, 1200, 800);
    final slope = await sample(Scene.snow, 900, 1200);
    final path = await sample(Scene.forest, 900, 1200);
    final day = await sample(StoryScene.hutByDay, 1200, 800);
    final fox = await paintedSticker(Figure.fox);

    say(
      mira,
      _at(1, 19.02),
      'The hut is ours! Friday to Monday 🎉',
      'Die Hütte gehört uns! Freitag bis Montag 🎉',
      reactions: [
        _reaction('🎉', [ben, jonas, anna]),
        _reaction('❤️', [lena]),
      ],
    );
    show(
      mira,
      _at(1, 19.03),
      pictured(
        view,
        time: storyNow,
        content: described(
          view,
          caption: t(
            'This is how it looked last year',
            'So sah es letztes Jahr aus',
          ),
        ),
      ),
    );
    say(
      mira,
      _at(1, 19.05),
      '',
      '',
      content:
          samplePoll(t('When do we leave?', 'Wann fahren wir los?'), [
            t('Friday at three', 'Freitag um drei'),
            t('Friday after work', 'Freitag nach der Arbeit'),
            t('Saturday, early', 'Samstag früh'),
          ]).counted([
            for (final (id, answer) in [
              (ben, 'a'),
              (jonas, 'a'),
              (mira, 'a'),
              (lena, 'b'),
              (anna, 'a'),
            ])
              sampleVote(id, answer),
          ]),
    );
    final food = say(
      lena,
      _at(1, 19.20),
      'Dinner on the first evening: any wishes?',
      'Essen am ersten Abend: Hat jemand Wünsche?',
    );
    say(
      anna,
      _at(1, 19.24),
      'Raclette! I bring the grill and the big pan',
      'Raclette! Ich bringe den Grill und die große Pfanne mit',
      thread: food,
      reactions: [
        _reaction('🧀', [ben, lena]),
      ],
    );
    final train = say(
      ben,
      _at(1, 19.31),
      'Train at 3:42 from platform 9. I have seats for all of us',
      'Zug um 15:42 von Gleis 9. Ich habe Plätze für uns alle',
      reactions: [
        _reaction('🙏', [mira, anna, lena]),
      ],
    );
    trainThread = train.id;
    foodThread = food.id;
    say(
      ben,
      _at(1, 19.33),
      'Then I take care of potatoes and cheese',
      'Dann kümmere ich mich um Kartoffeln und Käse',
      thread: food,
    );
    say(
      jonas,
      _at(1, 19.40),
      'I might be late. Which coach?',
      'Es wird knapp bei mir. Welcher Wagen?',
      thread: train,
    );
    say(ben, _at(1, 19.41), 'Coach 7', 'Wagen 7', thread: train);

    say(
      anna,
      _at(0, 9.12),
      '',
      '',
      content: PlaceContent(
        point: const GeoPoint(51.90732, 10.42108),
        description: t(
          'We meet at the big clock',
          'Wir treffen uns an der großen Uhr',
        ),
      ),
      thread: train,
    );
    show(mira, _at(0, 9.15), stickered(fox, time: storyNow), thread: train);
    show(
      lena,
      _at(0, 12.05),
      spoken(const Duration(seconds: 23), time: storyNow, seed: 4),
    );
    say(
      anna,
      _at(0, 12.10),
      'Yes please, bring the games. And the warm blanket',
      'Ja bitte, bring die Spiele mit. Und die warme Decke',
    );
    show(
      jonas,
      _at(0, 18.10),
      pictured(slope, time: storyNow),
      reactions: [
        _reaction('😍', [mira, lena]),
      ],
    );
    show(jonas, _at(0, 18.10), pictured(path, time: storyNow));
    show(jonas, _at(0, 18.10), pictured(day, time: storyNow));
    final snow = say(
      jonas,
      _at(0, 18.12),
      'Thirty centimetres of snow!',
      'Dreißig Zentimeter Neuschnee!',
    );
    say(
      anna,
      _at(0, 18.20),
      'Then we take the sledges!',
      'Dann nehmen wir die Schlitten mit!',
      to: snow,
      reactions: [
        _reaction('🛷', [jonas, mira]),
      ],
      readBy: [mira, jonas, lena],
    );
    say(
      ben,
      _at(0, 18.40),
      'All packed. See you tomorrow!',
      'Alles gepackt. Bis morgen!',
      reactions: [
        _reaction('👍', [mira, anna]),
      ],
    );
    _chat(
      hut,
      hutName,
      talk,
      isDirect: false,
      people: [ben, mira, jonas, lena],
      pinOrder: 0,
      files: files,
    );
    _threads(talk);
  }

  /// All threads of [hut], also those that nobody has loaded.
  void _threads(List<Message> talk) {
    final timeline = account.timelines[hut]!;
    ThreadSummary summary(List<Message> thread, [int? count]) => ThreadSummary(
      rootId: thread.first.id,
      root: thread.first,
      last: thread.last,
      answers: count ?? thread.length - 1,
      people: [
        for (final id in {for (final m in thread) m.senderId}) who(id),
      ],
    );
    List<Message> old(
      int daysAgo,
      String en,
      String de,
      List<(String, String, String)> answers, {
      required String by,
    }) {
      final root = _say(by, _at(daysAgo, 18.10), t(en, de));
      final thread = [
        root,
        for (final (i, (id, en, de)) in answers.indexed)
          _say(id, _at(daysAgo, 18.20 + i / 50), t(en, de), thread: root),
      ];
      timeline.whole[root.id] = [...thread.reversed];
      return thread;
    }

    List<Message> now(String root) => [
      for (final m in talk)
        if (m.id == root || m.threadId == root) m,
    ];
    final sled = old(
      by: mira,
      9,
      'Who has a sled?',
      'Wer hat einen Schlitten?',
      [
        (
          jonas,
          'Two in the cellar, one of them brakes',
          'Zwei im Keller, einer davon bremst',
        ),
        (lena, 'I take the one that does not 😄', 'Ich nehme den anderen 😄'),
        (anna, 'And I a helmet', 'Und ich einen Helm'),
      ],
    );
    sledThread = sled.first.id;
    timeline.threadPages[null] = ThreadPage([
      summary(now(trainThread)),
      summary(now(foodThread)),
      summary(sled),
      summary(
        old(
          by: ben,
          16,
          'Do we need snow chains?',
          'Brauchen wir Schneeketten?',
          [(mira, 'We take the train', 'Wir nehmen den Zug')],
        ),
      ),
      summary(
        old(
          by: lena,
          24,
          'Which weekend suits all of you?',
          'Welches Wochenende passt euch allen?',
          [
            (ben, 'The second one', 'Das zweite'),
            (mira, 'Same here', 'Mir auch'),
            (jonas, 'Then the second one it is', 'Dann also das zweite'),
            (anna, 'I look for a hut', 'Ich suche eine Hütte'),
          ],
        ),
      ),
    ]);
  }

  /// A room for everybody: not encrypted, so links show what is behind them.
  Future<void> _garden() async {
    final bed = await sample(StoryScene.bed, 1200, 630);
    final link = linked(
      t('Our new ones: ', 'So werden die neuen: '),
      'https://garden.example.org/raised-beds',
      title: t(
        'A raised bed that lasts for many years',
        'Ein Hochbeet, das viele Jahre hält',
      ),
      description: t(
        'Which wood to take, how deep it has to be and what belongs at the '
            'bottom.',
        'Welches Holz sich eignet, wie tief es sein muss und was zuunterst '
            'hineingehört.',
      ),
      picture: linkPicture(width: 1200, height: 630),
      time: _at(0, 15.12),
      sender: hana,
    );
    final talk = [
      _say(
        omar,
        _at(0, 15.02),
        t(
          'Two of the old beds did not survive the winter',
          'Zwei der alten Beete haben den Winter nicht überstanden',
        ),
      ),
      _say(hana, _at(0, 15.12), '', content: link.content),
      _say(
        anna,
        _at(0, 15.30),
        t('I still have boards for it', 'Bretter habe ich noch'),
        reactions: [
          _reaction('💚', [hana, omar]),
        ],
      ),
      _say(
        omar,
        _at(0, 16.45),
        t('We swap seeds on Saturday 🌻', 'Am Samstag tauschen wir Samen 🌻'),
      ),
    ];
    _chat(
      garden,
      gardenName,
      talk,
      isDirect: false,
      people: [hana, omar],
      isEncrypted: false,
      unread: 1,
    );
    account.timelines[garden]!.attachments.addLinkPicture(
      previewOf(link),
      pictureFile(bed.full),
    );
  }

  /// Whom the server knows, and what the group of the hut says about itself.
  void _people() {
    account.directory.people = [
      Person(lena, 'Lena Fischer', pictureId: _faceOf(lena)),
      const Person('@helena:example.net', 'Helena Krüger'),
      const Person('@lena.vogt:example.net', 'Lena Vogt'),
      Person(mira, 'Mira Yılmaz', pictureId: _faceOf(mira)),
      const Person(jonas, 'Jonas Weber'),
    ];
    ChatMember member(String id, [ChatRole role = ChatRole.member]) =>
        ChatMember(
          person: who(id),
          state: MemberState.joined,
          role: role,
          isMe: id == anna,
        );
    final settings = account.settings[hut] = FakeSettings(
      account,
      account.chats.firstWhere((c) => c.id == hut),
    );
    settings.state = ChatSettingsState(
      name: hutName,
      topic: t(
        'From the 9th to the 12th. The key is at the farm.',
        'Vom 9. bis zum 12. Der Schlüssel liegt beim Hof.',
      ),
      pictureId: hut,
      isEncrypted: true,
      access: ChatAccess.invited,
      history: ChatHistory.sinceInvited,
      role: ChatRole.admin,
      memberCount: 5,
      members: [
        member(anna, ChatRole.admin),
        for (final id in [ben, jonas, lena, mira]) member(id),
      ],
      rights: settings.state.rights,
    );
  }

  void _devices() {
    OwnDevice device(
      String id,
      String name,
      double clock,
      int daysAgo, {
      bool isThis = false,
    }) => OwnDevice(
      id: id,
      name: name,
      lastUse: _at(daysAgo, clock),
      isThis: isThis,
      isConfirmed: true,
      canCompare: true,
      isFull: true,
    );
    account.ownIdentity.known = [
      device('QMCVLRTANE', t('Phone', 'Telefon'), 18.42, 0, isThis: true),
      device('JLAFKJWSCS', 'Laptop', 13.20, 0),
      device('BXWGOYTUPD', 'Tablet', 21.10, 4),
    ];
  }

  /// Everything that is written in the chats can be found.
  void fillSearch() => account.search.hits = [
    for (final chat in account.chats)
      for (final m in account.timelines[chat.id]!.state.messages)
        if (m.content case TextContent(:final text))
          SearchHit(
            chatId: chat.id,
            messageId: m.id,
            senderId: m.senderId,
            senderName: m.senderName,
            isMine: m.isMine,
            isNameShared: false,
            time: m.time,
            text: text,
          ),
  ]..sort((a, b) => b.time.compareTo(a.time));

  /// A group at a service. One of them is only a number there, one has not even
  /// that, and two are called the same.
  static const climbing = 'climbing';

  void addClimbing() {
    Person at(String id, String name, String tail) => Person(
      '@whatsapp_$id:example.org',
      name,
      mark: PersonMark(tail, service: 'WhatsApp'),
    );
    final nobody = at('lid-91827364551234', '', '1234');
    final number = at('491713920012', '+49 171 392 0012', '0012');
    final first = at('lid-55500069876', 'Lena', '9876');
    final second = at('lid-55500065432', 'Lena', '5432');
    Message say(Person who, double clock, String en, String de) => message(
      t(en, de),
      sender: who.id,
      name: who.name,
      mark: who.mark,
      isNameShared: who.name == 'Lena',
      time: _at(0, clock),
    );
    _chat(
      climbing,
      t('Climbing', 'Klettern'),
      [
        say(
          nobody,
          16.02,
          'Saturday at nine at the wall?',
          'Samstag um neun an der Wand?',
        ),
        say(
          number,
          16.05,
          'Is there room for one more?',
          'Ist noch Platz für eine Person?',
        ),
        say(first, 16.08, 'I can drive', 'Ich kann fahren'),
        say(
          second,
          16.11,
          'Then I bring the ropes',
          'Dann bringe ich die Seile mit',
        ),
      ],
      isDirect: false,
      bridge: _through('whatsapp', 'WhatsApp'),
    );
  }

  /// Mira also writes at Signal, where she has another name.
  static const miraElsewhere = 'mira-signal';

  void addMiraElsewhere() {
    const there = Person('@signal_mira:example.org', 'Mira Y.');
    Message say(bool isMine, double clock, String en, String de) => message(
      t(en, de),
      sender: isMine ? anna : there.id,
      name: isMine ? _names[anna] : there.name,
      time: _at(0, clock),
    );
    _chat(
      miraElsewhere,
      there.name,
      [
        say(
          false,
          17.48,
          'Are you still up for a walk?',
          'Magst du noch raus?',
        ),
        say(true, 17.52, 'Gladly, after dinner', 'Gern, nach dem Essen'),
        say(false, 18.31, 'Then I ring at eight', 'Dann klingle ich um acht'),
      ],
      contactId: there.id,
      bridge: _through('signal', 'Signal'),
      unread: 1,
    );
    // It has the newest message.
    account.chats = [
      account.chats.last,
      ...account.chats.take(account.chats.length - 1),
    ];
  }

  /// The way to a service, with a bot that nobody sees in the chat.
  static ChatBridge _through(String service, String name) {
    final bot = Person('@${service}bot:example.org', '$name bridge bot');
    return ChatBridge(
      id: service,
      service: service,
      name: name,
      bot: bot,
      hidden: [bot],
      botChatId: '$service-bot',
    );
  }

  void _others() {
    void one(
      String id,
      String name,
      String sender,
      DateTime time,
      String en,
      String de, {
      int? pinOrder,
      int unread = 0,
      ChatNotices notices = ChatNotices.all,
      bool isDirect = true,
      ChatBridge? bridge,
    }) => _chat(
      id,
      name,
      [_say(sender, time, t(en, de))],
      contactId: isDirect ? sender : null,
      isDirect: isDirect,
      people: isDirect ? [sender] : const [],
      pinOrder: pinOrder,
      unread: unread,
      notices: notices,
      bridge: bridge,
    );

    _chat(
      withBen,
      benName,
      [
        _say(
          ben,
          _at(1, 21.05),
          t('Shall I pick you up tomorrow?', 'Soll ich dich morgen abholen?'),
        ),
        _say(
          anna,
          _at(1, 21.10),
          t('That would be lovely', 'Das wäre lieb'),
          readBy: [ben],
        ),
        _say(
          ben,
          _at(0, 18.21),
          t('Half past two at your door 🚲', 'Halb drei vor deiner Tür 🚲'),
        ),
      ],
      contactId: ben,
      people: [ben],
      pinOrder: 1,
      unread: 1,
    );
    one(
      'mum',
      t('Mum', 'Mama'),
      mum,
      _at(0, 17.30),
      'Is the hut heated? Take warm socks 🧦',
      'Ist die Hütte geheizt? Nimm warme Socken mit 🧦',
      pinOrder: 2,
      bridge: _through('whatsapp', 'WhatsApp'),
    );
    one(
      'mira',
      'Mira Yılmaz',
      mira,
      _at(0, 17.12),
      'I found the head torches, they were in the tent',
      'Die Stirnlampen sind da, sie lagen im Zelt',
      unread: 2,
    );
    one(
      'choir',
      t('Choir on Tuesdays', 'Chor am Dienstag'),
      omar,
      _at(1, 20.15),
      'We sing in the old church next time',
      'Nächstes Mal singen wir in der alten Kirche',
      isDirect: false,
      notices: ChatNotices.none,
      bridge: _through('telegram', 'Telegram'),
    );
    one(
      'jonas',
      'Jonas Weber',
      jonas,
      _at(1, 12.40),
      'Thank you for the book!',
      'Danke für das Buch!',
      bridge: _through('signal', 'Signal'),
    );
    // Hardly anybody says two things in a row.
    _chat(
      house,
      t('Neighbours', 'Hausgemeinschaft'),
      [
        for (final (i, (id, en, de, likes)) in [
          (omar, 'Is the lift stuck again?', 'Steckt der Aufzug wieder?', 0),
          (lena, 'Yes, on the third floor', 'Ja, im dritten Stock', 0),
          (ben, 'Nobody in it, I hope', 'Hoffentlich niemand drin', 0),
          (lena, 'Only my shopping 😄', 'Nur mein Einkauf 😄', 4),
          (
            anna,
            'I have called them. They come this evening',
            'Ich habe angerufen. Sie kommen heute Abend',
            2,
          ),
          (hana, 'Thank you!', 'Danke dir!', 0),
          (omar, 'How long did they say?', 'Wie lange dauert es?', 0),
          (anna, 'An hour, perhaps two', 'Eine Stunde, vielleicht zwei', 0),
          (
            mira,
            'I can carry something up for anybody who needs it',
            'Ich trage gern etwas hoch, wenn jemand Hilfe braucht',
            3,
          ),
          (lena, 'My shopping, please', 'Meinen Einkauf, bitte', 0),
          (ben, 'Ha', 'Ha', 0),
          (hana, 'Any news?', 'Gibt es etwas Neues?', 0),
          (omar, 'They have just left', 'Sie sind gerade weg', 0),
          (hana, 'The lift works again', 'Der Aufzug fährt wieder', 0),
        ].indexed)
          _say(
            id,
            _at(2, 17).add(Duration(minutes: i * 9)),
            t(en, de),
            reactions: [
              if (likes > 0)
                _reaction('👍', [ben, mira, omar, hana].take(likes).toList()),
            ],
            readBy: [
              if (i == 7) ...[ben, lena, mira],
            ],
          ),
      ],
      isDirect: false,
      people: [omar, lena, ben, hana, mira],
    );
    one(
      'lena',
      'Lena Fischer',
      lena,
      _at(3, 19.45),
      'I still dream of the hut last year',
      'Ich träume noch von der Hütte letztes Jahr',
    );
    one(
      'books',
      t('Book club', 'Lesekreis'),
      omar,
      _at(11, 18.00),
      'Next we read the one with the lighthouse',
      'Als Nächstes lesen wir das mit dem Leuchtturm',
      isDirect: false,
    );
    // The newest one on top, below those that Anna has put there.
    account.chats = [...account.chats]
      ..sort((a, b) => b.lastMessage!.time.compareTo(a.lastMessage!.time));
  }
}
