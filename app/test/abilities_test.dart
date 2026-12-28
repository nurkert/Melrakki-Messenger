// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';

const _bot = Person('@whatsappbot:example.org', 'WhatsApp bridge bot');
const _lena = Person('@whatsapp_1:example.org', 'Lena');

/// Nearly as WhatsApp has it, with short limits where a test has to reach them.
ChatAbilities whatsapp({
  AbilitySource source = AbilitySource.bridge,
  Support reaction = Support.fully,
  Set<String>? symbols,
  Support reply = Support.fully,
  Support edit = Support.fully,
  int? mostEdits,
  Support poll = Support.fully,
  Support place = Support.fully,
  int? longestText,
  Map<FileUse, FileRule>? files,
  Set<GroupChange> changes = const {},
}) => ChatAbilities(
  source: source,
  service: 'WhatsApp',
  note: source == AbilitySource.known ? 'a list, 2026-12-28' : null,
  reaction: reaction,
  symbols: symbols == null ? null : ChatAbilities.plainSymbols(symbols),
  reply: reply,
  thread: Support.refused,
  edit: edit,
  editsFor: const Duration(minutes: 15),
  mostEdits: mostEdits,
  delete: Support.fully,
  deletesFor: const Duration(days: 2),
  poll: PollRule(
    start: poll,
    end: Support.replaced,
    hidden: Support.replaced,
    mostOptions: 3,
    longestOption: 20,
  ),
  place: place,
  longestText: longestText,
  files: files,
  changes: changes,
);

Chat _chat({bool isGroup = false, required Message last}) => chat(
  'lena',
  name: 'Lena',
  people: ['Lena'],
  isDirect: !isGroup,
  contactId: isGroup ? null : _lena.id,
  last: last,
  bridge: ChatBridge(
    service: 'whatsapp',
    name: 'WhatsApp',
    bot: _bot,
    hidden: const [_bot],
    people: {_lena.id, if (isGroup) ben},
  ),
);

/// What a service does not take is not offered, or it is said what happens
/// instead.
void main() {
  setUpAll(loadPictureFont);
  tearDown(() => otherClock = null);

  late FakeTimeline timeline;

  Future<AppTester> open(
    WidgetTester tester, {
    ChatAbilities? abilities,
    List<Message>? messages,
    bool isGroup = false,
    Look? look,
    Size size = desktop,
    void Function(AppTester app)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    final all =
        messages ??
        [
          message('Mine', sender: anna),
          message('See you', sender: _lena.id, name: 'Lena'),
        ];
    final one = _chat(isGroup: isGroup, last: all.first);
    final account = app.account = FakeAccount(
      chats: [one],
      messages: {'lena': all},
    );
    account.settings['lena'] = FakeSettings(account, one)
      ..state = ChatSettingsState(
        name: 'Lena',
        isEncrypted: true,
        access: ChatAccess.invited,
        memberCount: 3,
        members: const [],
        hasAllMembers: true,
        rights: SettingsRights(
          canInvite: true,
          canSetName: true,
          canSetTopic: true,
          canSetPicture: true,
        ),
      );
    timeline = account.timelines['lena']!..abilities = abilities ?? whatsapp();
    prepare?.call(app);
    look == null
        ? await app.start(size: size)
        : await app.start(
            locale: look.locale,
            size: look.size,
            textScale: look.scale,
            brightness: look.brightness,
          );
    await app.unlock();
    await app.tap(find.widgetWithText(AppConversationTile, 'Lena'));
    return app;
  }

  Finder field() => find.byType(EditableText).last;
  String typed(WidgetTester tester) =>
      tester.widget<EditableText>(field()).controller.text;
  Future<void> menu(AppTester app, String text) async {
    await app.tester.tap(
      find.descendant(
        of: find.byWidgetPredicate((w) => w is AppBubble && w.text == text),
        matching: find.byType(AppBubbleLook),
      ),
      buttons: kSecondaryButton,
    );
    await app.settle();
  }

  Future<void> close(AppTester app) async {
    await app.tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
  }

  bool can(AppTester app, AppAction action) =>
      ActionScope.registryOf(app.tester.element(find.byType(AppStage))).possible
          .contains(action);
  void later(Duration time) {
    final now = DateTime.now().add(time);
    otherClock = () => now;
  }

  group('changing a message', () {
    testApp('ends with the time of the service, also for the keys', (
      tester,
    ) async {
      final app = await open(tester);
      await menu(app, 'Mine');
      expect(find.text('Edit'), findsOneWidget);
      await close(app);
      expect(can(app, AppAction.editLastMessage), isTrue);

      later(const Duration(minutes: 16));
      timeline.receive(message('news', sender: _lena.id, name: 'Lena'));
      await app.settle();
      expect(can(app, AppAction.editLastMessage), isFalse);
      await menu(app, 'Mine');
      expect(find.text('Edit'), findsNothing);
      // That is never kept from anybody.
      expect(find.text('Delete'), findsOneWidget);
    });

    testApp('that was begun in time keeps every word', (tester) async {
      final app = await open(tester);
      await menu(app, 'Mine');
      await app.tap(find.text('Edit'));
      await tester.enterText(field(), 'Mine, but better');
      await app.settle();
      later(const Duration(minutes: 15));
      // Nothing happens but the time.
      await tester.pump(const Duration(minutes: 15));
      await app.settle();
      expect(find.text('Can no longer be changed'), findsOneWidget);
      expect(
        find.textContaining('WhatsApp takes a change only within 15 minutes'),
        findsOneWidget,
      );
      expect(typed(tester), 'Mine, but better');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(timeline.calls, isEmpty);
      await app.press('Make it a new message');
      expect(typed(tester), 'Mine, but better');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await app.settle();
      await app.tap(find.bySemanticsLabel('Send'));
      expect(timeline.calls, ['send Mine, but better']);
    });

    testApp('that is refused too late can become a new message', (
      tester,
    ) async {
      final app = await open(tester);
      timeline.answer = FakeAnswer.refuses;
      await menu(app, 'Mine');
      await app.tap(find.text('Edit'));
      await tester.enterText(field(), 'Mine, but better');
      await app.tap(find.bySemanticsLabel('Save change'));
      await app.settle();
      timeline.answer = FakeAnswer.accepts;
      expect(typed(tester), isEmpty);
      later(const Duration(minutes: 16));
      await menu(app, 'Mine');
      await app.tap(find.text('Edit'));
      expect(typed(tester), 'Mine, but better');
      expect(find.text('Can no longer be changed'), findsOneWidget);
      timeline.calls.clear();
      await app.press('Make it a new message');
      await app.tap(find.bySemanticsLabel('Send'));
      expect(timeline.calls, ['send Mine, but better']);
    });

    testApp('that was chosen says why, and no other takes its place', (
      tester,
    ) async {
      final app = await open(
        tester,
        messages: [
          message('Newer', sender: anna),
          message(
            'Mine',
            sender: anna,
            time: DateTime.now().subtract(const Duration(minutes: 16)),
          ),
        ],
      );
      await app.run(AppAction.previousMessage);
      await app.run(AppAction.previousMessage);
      await app.run(AppAction.editLastMessage);
      expect(typed(tester), isEmpty);
      expect(find.textContaining('only within 15 minutes'), findsOneWidget);
    });

    testApp('ends also if the clock is set meanwhile', (tester) async {
      final app = await open(tester);
      await menu(app, 'Mine');
      await app.tap(find.text('Edit'));
      final start = DateTime.now();
      otherClock = () => start;
      await tester.enterText(field(), 'Mine, but better');
      await app.settle();
      // By the clock no time has passed.
      await tester.pump(const Duration(minutes: 15));
      await app.settle();
      expect(find.text('Can no longer be changed'), findsNothing);
      otherClock = () => start.add(const Duration(minutes: 15));
      await tester.pump(const Duration(minutes: 15));
      await app.settle();
      expect(find.text('Can no longer be changed'), findsOneWidget);
    });

    testApp('a menu that was open too long says why', (tester) async {
      final app = await open(tester);
      await menu(app, 'Mine');
      later(const Duration(minutes: 16));
      await app.tap(find.text('Edit'));
      expect(find.byType(AppReplyBar), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AppToast),
          matching: find.textContaining('only within 15 minutes'),
        ),
        findsOneWidget,
      );
    });
  });

  testApp('nothing is lost while the abilities change without end', (
    tester,
  ) async {
    final app = await open(tester);
    await menu(app, 'Mine');
    await app.tap(find.text('Edit'));
    await tester.enterText(field(), 'Mine, but better');
    for (var i = 0; i < 40; i++) {
      timeline.abilities = i.isEven
          ? whatsapp(
              edit: Support.refused,
              reply: Support.refused,
              reaction: Support.refused,
              longestText: 5,
              files: const {},
            )
          : whatsapp();
      await tester.pump(const Duration(milliseconds: 25));
      expect(typed(tester), 'Mine, but better');
    }
    await app.settle();
    expect(find.byType(AppReplyBar), findsOneWidget);
    expect(find.text('Can no longer be changed'), findsNothing);
    await app.tap(find.bySemanticsLabel('Save change'));
    expect(timeline.calls.single, endsWith('Mine, but better'));
  });

  group('an answer', () {
    testApp('is not offered where it does not arrive as one', (tester) async {
      final app = await open(
        tester,
        abilities: whatsapp(reply: Support.replaced),
      );
      await menu(app, 'See you');
      expect(find.text('Reply'), findsNothing);
      await close(app);
      expect(can(app, AppAction.reply), isFalse);
    });

    testApp('that was begun says how it arrives', (tester) async {
      final app = await open(tester);
      await menu(app, 'See you');
      await app.tap(find.text('Reply'));
      await tester.enterText(field(), 'Yes');
      timeline.abilities = whatsapp(reply: Support.replaced);
      await app.settle();
      expect(
        find.text('Arrives at WhatsApp without the quote'),
        findsOneWidget,
      );
      expect(typed(tester), 'Yes');
    });
  });

  group('reactions', () {
    testApp('are those that the service takes', (tester) async {
      final app = await open(
        tester,
        abilities: whatsapp(symbols: {'👍', '❤', '🎉'}),
        messages: [
          message(
            'See you',
            sender: _lena.id,
            name: 'Lena',
            reactions: [
              Reaction('🦊', [person(ben)], isMine: false),
            ],
          ),
        ],
      );
      await menu(app, 'See you');
      expect(find.text('👍'), findsOneWidget);
      expect(find.text('❤️'), findsOneWidget);
      expect(find.text('😂'), findsNothing);
      await close(app);
      // Somebody there has used one that is not taken from here.
      await app.tap(find.text('🦊'));
      expect(
        find.textContaining('does not take this reaction'),
        findsOneWidget,
      );
      expect(timeline.calls, isEmpty);
    });

    testApp('are not there where none is taken', (tester) async {
      final app = await open(
        tester,
        abilities: whatsapp(reaction: Support.refused),
      );
      await menu(app, 'See you');
      expect(find.text('👍'), findsNothing);
      await close(app);
      expect(can(app, AppAction.react), isFalse);
    });
  });

  testApp('a text says how much still fits, and waits if it is too long', (
    tester,
  ) async {
    final app = await open(tester, abilities: whatsapp(longestText: 200));
    await tester.enterText(field(), 'x' * 99);
    await app.settle();
    expect(find.textContaining('more characters fit'), findsNothing);
    await tester.enterText(field(), 'x' * 190);
    await app.settle();
    expect(find.textContaining('10 more characters fit'), findsOneWidget);
    await tester.enterText(field(), 'x' * 203);
    await app.settle();
    expect(find.text('3 characters too many'), findsOneWidget);
    expect(find.textContaining('takes at most 200'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    expect(timeline.calls, isEmpty);
    expect(typed(tester).trim(), 'x' * 203);
    await tester.enterText(field(), 'x' * 200);
    await app.settle();
    await app.tap(find.bySemanticsLabel('Send'));
    expect(timeline.calls, hasLength(1));
  });

  group('a poll', () {
    Future<void> write(AppTester app, List<String> lines) async {
      final fields = find.descendant(
        of: find.byType(AppDialog),
        matching: find.byType(EditableText),
      );
      for (final (i, line) in lines.indexed) {
        await app.tester.enterText(fields.at(i), line);
      }
      await app.settle();
    }

    testApp('has only the choices that the service has', (tester) async {
      final app = await open(tester);
      await app.run(AppAction.newPoll);
      expect(find.text('When can people see the result?'), findsNothing);
      await write(app, ['Where to?', 'x' * 21, 'Lake']);
      await app.press('Start poll');
      expect(find.text('1 character too many'), findsOneWidget);
      await write(app, ['Where to?', 'Hut', 'Lake']);
      await app.press('Add an answer');
      expect(find.widgetWithText(AppButton, 'Add an answer'), findsNothing);
      expect(find.text('A poll takes at most 3 answers.'), findsOneWidget);
      // The service takes fewer all at once. What is written stays.
      await write(app, ['Where to?', 'Hut', 'Lake', 'Town']);
      timeline.abilities = const ChatAbilities(
        source: AbilitySource.bridge,
        service: 'WhatsApp',
        poll: PollRule(start: Support.fully, mostOptions: 2),
      );
      await app.settle();
      expect(find.textContaining('At most 2 answers fit'), findsOneWidget);
      expect(find.text('Town'), findsOneWidget);
      timeline.abilities = whatsapp();
      await app.settle();
      await app.press('Start poll');
      expect(timeline.sentNew.single, isA<NewPoll>());
    });

    testApp('goes as a text where there are none, and says so', (tester) async {
      final app = await open(tester, abilities: whatsapp(poll: Support.lost));
      await app.run(AppAction.newPoll);
      expect(
        find.textContaining('WhatsApp takes no poll here'),
        findsOneWidget,
      );
      expect(find.byType(AppChoices<bool>), findsNothing);
      await write(app, ['Where to?', 'x' * 21, 'Lake']);
      await app.press('Send');
      expect(timeline.sentNew.single, isA<NewPoll>());
    });

    testApp('that is too long as a text waits in its form', (tester) async {
      final app = await open(
        tester,
        abilities: whatsapp(poll: Support.lost, longestText: 100),
      );
      await app.run(AppAction.newPoll);
      await write(app, ['Where to?', 'x' * 60, 'y' * 60]);
      expect(find.textContaining('characters too many'), findsOneWidget);
      expect(find.textContaining('takes at most 100'), findsOneWidget);
      expect(
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Send'))
            .onPressed,
        isNull,
      );
      await write(app, ['Where to?', 'x' * 30, 'y' * 30]);
      await app.press('Send');
      expect(timeline.sentNew.single, isA<NewPoll>());
    });

    testApp('is not ended where nobody there would learn of it', (
      tester,
    ) async {
      final app = await open(
        tester,
        messages: [
          message(
            '',
            sender: anna,
            content: PollContent(
              question: 'Where to?',
              options: const [PollOption('a', 'Hut'), PollOption('b', 'Lake')],
              tally: PollTally(),
            ),
          ),
        ],
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AppTimelineView),
          matching: find.byType(AppPoll),
        ),
        buttons: kSecondaryButton,
      );
      await app.settle();
      expect(find.text('Details'), findsOneWidget);
      expect(find.textContaining('End poll'), findsNothing);
      expect(find.textContaining('Change poll'), findsNothing);
    });
  });

  testApp('a place goes as a link where there are none', (tester) async {
    final app = await open(tester, abilities: whatsapp(place: Support.lost));
    await app.run(AppAction.shareLocation);
    expect(find.textContaining('A link to a map goes out'), findsOneWidget);
    timeline.abilities = whatsapp();
    await app.settle();
    expect(find.textContaining('A link to a map goes out'), findsNothing);
  });

  testApp('deleting says what stays there', (tester) async {
    final app = await open(
      tester,
      messages: [
        message(
          'Old',
          sender: anna,
          time: DateTime.now().subtract(const Duration(days: 3)),
        ),
      ],
    );
    await menu(app, 'Old');
    await app.tap(find.text('Delete'));
    expect(find.textContaining('At WhatsApp it stays'), findsOneWidget);
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(timeline.calls.single, startsWith('delete'));
  });

  group('files', () {
    const files = {
      FileUse.picture: FileRule(types: {'image/jpeg': Support.fully}),
      FileUse.sound: FileRule(
        types: {'audio/mpeg': Support.fully},
        caption: Support.lost,
      ),
      FileUse.file: FileRule(
        types: {'*/*': Support.fully},
        caption: Support.fully,
        largest: 2000000,
      ),
    };

    Future<AppTester> choose(
      WidgetTester tester,
      List<ChosenFile> chosen, {
      Map<FileUse, FileRule> rules = files,
    }) async {
      final app = await open(
        tester,
        abilities: whatsapp(files: rules),
        prepare: (app) => app
          ..sound = FakeSound(tester)
          ..files.chosen = PickedFiles(chosen),
      );
      await app.run(AppAction.attachFiles);
      expect(find.byType(SendDialog), findsOneWidget);
      return app;
    }

    bool canSend(WidgetTester tester) =>
        tester
            .widget<AppButton>(find.widgetWithText(AppButton, 'Send'))
            .onPressed !=
        null;

    testApp('that are too large say the limit before anything leaves', (
      tester,
    ) async {
      final app = await choose(tester, [
        ChosenFile.ofBytes('plan.pdf', Uint8List(2000001)),
      ]);
      expect(
        find.text('Too large: WhatsApp takes at most 2.0\u00a0MB.'),
        findsOneWidget,
      );
      expect(canSend(tester), isFalse);
      // The service takes more now.
      timeline.abilities = whatsapp();
      await app.settle();
      expect(find.textContaining('Too large'), findsNothing);
      expect(canSend(tester), isTrue);
    });

    testApp('that are of no kind it takes say so', (tester) async {
      await choose(
        tester,
        [ChosenFile.ofBytes('plan.pdf', Uint8List(20))],
        rules: const {FileUse.picture: FileRule()},
      );
      expect(
        find.text('WhatsApp does not take this kind of file.'),
        findsOneWidget,
      );
      expect(
        find.text('Remove what WhatsApp does not take to go on.'),
        findsOneWidget,
      );
      expect(canSend(tester), isFalse);
    });

    testApp('say what becomes of them and of the words', (tester) async {
      final song = Uint8List(200)..setAll(0, 'ID3'.codeUnits);
      final app = await choose(tester, [ChosenFile.ofBytes('song.mp3', song)]);
      expect(find.textContaining('message of their own'), findsNothing);
      await tester.enterText(field(), 'Listen');
      await app.settle();
      expect(
        find.text('The words go as a message of their own.'),
        findsOneWidget,
      );
      timeline.abilities = whatsapp(
        files: {FileUse.file: files[FileUse.file]!},
      );
      await app.settle();
      expect(
        find.text('Goes to WhatsApp as a file, without a preview.'),
        findsOneWidget,
      );
      expect(canSend(tester), isTrue);
    });
  });

  testApp('a voice message says before the limit what becomes of it', (
    tester,
  ) async {
    late FakeSound sound;
    const voice = FileRule(longest: Duration(minutes: 1));
    final app = await open(
      tester,
      abilities: whatsapp(files: const {FileUse.voice: voice}),
      prepare: (app) => app.sound = sound = FakeSound(tester),
    );
    await app.run(AppAction.recordVoiceMessage);
    await app.until(() => sound.microphone.isOn);
    sound.microphone.speak(const Duration(seconds: 40));
    await app.settle();
    expect(find.textContaining('takes voice messages'), findsNothing);
    sound.microphone.speak(const Duration(seconds: 15));
    await app.settle();
    expect(find.textContaining('up to 1 minute'), findsOneWidget);
    expect(find.textContaining('cannot be sent'), findsOneWidget);
    timeline.abilities = whatsapp(
      files: const {FileUse.voice: voice, FileUse.file: FileRule()},
    );
    await app.settle();
    expect(find.textContaining('longer one goes as a file'), findsOneWidget);
    // Nothing of it is lost either way.
    expect(find.text('0:55'), findsOneWidget);
  });

  testApp('a voice message that is none there says so from the start', (
    tester,
  ) async {
    late FakeSound sound;
    final app = await open(
      tester,
      abilities: whatsapp(files: const {FileUse.file: FileRule()}),
      prepare: (app) => app.sound = sound = FakeSound(tester),
    );
    await app.run(AppAction.recordVoiceMessage);
    await app.until(() => sound.microphone.isOn);
    sound.microphone.speak(const Duration(seconds: 2));
    await app.settle();
    expect(find.textContaining('This one goes as a file'), findsOneWidget);
  });

  testApp('nothing records where no recording is taken', (tester) async {
    final app = await open(tester, abilities: whatsapp(files: const {}));
    expect(can(app, AppAction.recordVoiceMessage), isFalse);
    expect(find.bySemanticsLabel('Record a voice message'), findsNothing);
  });

  group('the chat info', () {
    Finder row(String title) => find.descendant(
      of: find.byType(ChatDialog),
      matching: find.widgetWithText(AppRow, title),
    );

    testApp('of a private chat offers no group', (tester) async {
      final app = await open(tester);
      await app.tap(find.byType(AppTitlePill));
      expect(find.byType(ChatDialog), findsOneWidget);
      expect(row('Technical'), findsOneWidget);
      for (final title in [
        'Invite people',
        'Who can join',
        'What new people can see',
        'Link to this group',
      ]) {
        expect(row(title), findsNothing, reason: title);
      }
      await app.tap(row('Technical'));
      expect(
        find.text('The bridge to WhatsApp says it for this conversation.'),
        findsOneWidget,
      );
    });

    testApp('of a group that is open to strangers says so', (tester) async {
      final app = await open(
        tester,
        isGroup: true,
        prepare: (app) => app.account.settings['lena']!.show(
          ChatSettingsState(
            name: 'Lena',
            isEncrypted: true,
            access: ChatAccess.everybody,
            history: ChatHistory.readableByEverybody,
            memberCount: 3,
            members: const [],
            hasAllMembers: true,
            rights: SettingsRights(),
          ),
        ),
      );
      await app.tap(find.byType(AppTitlePill));
      expect(row('Who can join'), findsOneWidget);
      expect(row('What new people can see'), findsOneWidget);
      expect(row('Link to this group'), findsNothing);
    });

    testApp('of a group offers what the service takes', (tester) async {
      final app = await open(
        tester,
        isGroup: true,
        abilities: whatsapp(
          source: AbilitySource.known,
          changes: {GroupChange.invite, GroupChange.name},
        ),
      );
      await app.tap(find.byType(AppTitlePill));
      expect(row('Invite people'), findsOneWidget);
      await app.tap(row('Name, topic and picture'));
      expect(find.text('Change picture'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ChatDialog),
          matching: find.byType(EditableText),
        ),
        findsOneWidget,
        reason: 'the name, and no topic',
      );
      await app.tap(find.bySemanticsLabel('Back'));
      await app.tap(row('Technical'));
      expect(find.textContaining('a list, 2026-12-28'), findsOneWidget);
    });
  });

  testApp('without a bridge nothing of all this is there', (tester) async {
    final app = await open(tester, abilities: ChatAbilities.all);
    later(const Duration(days: 9));
    await menu(app, 'Mine');
    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Reply'), findsOneWidget);
    expect(find.text('😂'), findsOneWidget);
  });

  testApp('all of it fits on 360 pixels with text of 200 %', (tester) async {
    final app = await open(
      tester,
      look: (
        name: 'narrow',
        locale: const Locale('de'),
        size: const Size(360, 640),
        scale: 2,
        brightness: Brightness.dark,
      ),
      abilities: whatsapp(poll: Support.lost, place: Support.lost),
    );
    // Whatever does not fit fails the test by itself.
    for (final (name, action) in [
      ('poll', AppAction.newPoll),
      ('place', AppAction.shareLocation),
    ]) {
      await app.run(action);
      final said = find.textContaining(RegExp('Umfrage an|Link zu einer'));
      await tester.ensureVisible(said);
      await app.settle();
      expect(said.hitTestable(), findsOneWidget);
      await app.picture('abilities-narrow-$name', isCut: true);
      await close(app);
    }
    await app.run(AppAction.editLastMessage);
    await tester.enterText(field(), 'Mine, but better');
    later(const Duration(minutes: 16));
    timeline.receive(message('news', sender: _lena.id, name: 'Lena'));
    await app.settle();
    final over = find.textContaining(RegExp('icht mehr änder'));
    expect(over, findsOneWidget);
    await app.picture('abilities-narrow-late', isCut: true);
    // One line here. It opens to the whole and the way on.
    if (find.text('Als neue Nachricht').evaluate().isEmpty) {
      await app.tap(over);
    }
    expect(find.textContaining('innerhalb von 15 Minuten'), findsOneWidget);
    await app.tap(find.text('Als neue Nachricht'));
    expect(typed(tester), 'Mine, but better');
  });

  for (final look in looks) {
    testWidgets(
      'looks right: ${look.name}',
      variant: TargetPlatformVariant.only(
        look.size == phone ? TargetPlatform.iOS : TargetPlatform.linux,
      ),
      (tester) async {
        final app = await open(
          tester,
          look: look,
          abilities: whatsapp(longestText: 100),
        );
        await tester.enterText(field(), 'Such a long text. ' * 9);
        await app.settle();
        await app.picture('abilities-long-${look.name}');
        timeline.abilities = whatsapp(poll: Support.lost);
        await app.run(AppAction.newPoll);
        // In sight at once, whatever the size of the text.
        final form = find.textContaining(RegExp('Umfrage an|no poll here'));
        expect(form.hitTestable(), findsOneWidget);
        await app.picture('abilities-poll-${look.name}', isCut: true);
        await close(app);
        timeline.abilities = whatsapp(place: Support.lost);
        await app.run(AppAction.shareLocation);
        final link = find.textContaining(RegExp('Link zu einer|link to a map'));
        expect(link.hitTestable(), findsOneWidget);
        await app.picture('abilities-place-${look.name}', isCut: true);
      },
    );
  }
}
