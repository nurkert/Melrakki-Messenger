// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What docs/screenshots shows. `sh tool/screenshots.sh` draws the pictures;
// AGENTS.md says how to add one.
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/mail/sender_logos.dart' show drawnLogo;
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app_bridges/app_bridges.dart' show LoginState;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show CustomScrollView;
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_connections.dart';
import 'support/fake_identity.dart';
import 'support/fake_mail.dart';
import 'support/fake_services.dart';
import 'support/fake_sign_up.dart';
import 'support/fake_sound.dart';
import 'support/fake_timeline.dart';
import 'support/gallery.dart';
import 'support/media_chat.dart';
import 'support/sample_logos.dart';
import 'support/sample_pictures.dart';
import 'support/story.dart';
import 'support/story_mail.dart';

/// Of what WhatsApp takes only what is seen here.
const _whatsapp = ChatAbilities(
  source: AbilitySource.bridge,
  service: 'WhatsApp',
  edit: Support.fully,
  editsFor: Duration(minutes: 15),
);

void main() {
  setUpAll(loadGalleryFonts);

  picture(
    'chats',
    Topic.chats,
    'All chats in one list, with the ones that matter most at the top.',
    places: [onPhone, onPhone.dark, onComputer.dark],
  );

  picture(
    'request',
    Topic.chats,
    'Somebody new waits quietly between the chats until you answer.',
    places: [onPhone],
    prepare: (app, story) => app.account.directory.entries = Entries(
      invitations: [
        const Invitation(
          chatId: 'jule',
          inviter: Person('@jule:example.net', 'Jule Sommer'),
          name: null,
          topic: null,
          isDirect: true,
          isEncrypted: true,
        ),
      ],
    ),
  );

  picture(
    'swiped-chat',
    Topic.chats,
    'A chat is muted or deleted with one finger, and there is a way back.',
    places: [onPhone.dark],
    act: (at) async {
      final row = find.widgetWithText(AppConversationTile, 'Mira Yılmaz');
      await at.tester.drag(row, const Offset(-150, 0));
      await at.settle();
    },
  );

  picture(
    'pulled-list',
    Topic.chats,
    'Pull the list down to look for mail, and the fox behind it wakes up.',
    places: [onPhone, onPhone.dark],
    prepare: (app, story) => app.mail = storyMail(story),
    act: (at) async {
      final finger = await at.tester.startGesture(
        at.tester.getCenter(find.byType(ChatList)),
      );
      for (var i = 0; i < 9; i++) {
        await finger.moveBy(const Offset(0, 20));
        await at.tester.pump(const Duration(milliseconds: 16));
      }
      await at.settle();
    },
  );

  picture(
    'conversation',
    Topic.conversation,
    'The evening before a trip, with everything a group needs in one place.',
    places: [onComputer.dark, onPhone, onPhone.dark],
    act: (at) => at.open(Story.hut),
  );

  picture(
    'group',
    Topic.conversation,
    'Many people, and still easy to follow.',
    places: [onPhone, onPhone.dark],
    act: (at) => at.open(Story.house),
  );

  picture(
    'poll',
    Topic.conversation,
    'A poll settles when everybody leaves.',
    places: [onPhone, onPhone.german],
    act: (at) async {
      await at.open(Story.hut);
      await at.scrollTo(find.byType(AppPoll), height: 0.55);
    },
  );

  picture(
    'other-version',
    Topic.conversation,
    'If two devices changed the same draft, neither text is lost.',
    places: [onPhone],
    prepare: (app, story) {
      app.account
        ..storedDrafts[anna] = {
          Story.hut: Draft(
            story.t('I can bring the cheese', 'Ich bringe den Käse mit'),
          ),
        }
        ..otherDrafts[Story.hut] = Draft(
          story.t(
            'I can bring the cheese, but somebody else has to take the pans',
            'Ich bringe den Käse mit, aber die Pfännchen muss jemand anders '
                'nehmen',
          ),
        );
    },
    act: (at) => at.open(Story.hut),
  );

  picture(
    'voice',
    Topic.conversation,
    'A voice message plays while the conversation stays in sight.',
    places: [onPhone.dark],
    act: (at) async {
      at.sound.length = const Duration(seconds: 23);
      await at.open(Story.hut);
      final voice = find.byType(AppVoiceMessage);
      await at.scrollTo(voice, height: 0.56);
      // It stops by itself when it does not go on for a while.
      await at.tester.tap(
        find.descendant(
          of: voice,
          matching: find.bySemanticsLabel(at.texts.playPlay),
        ),
      );
      await at.app.settle();
      await at.sound.playTo(const Duration(seconds: 11));
    },
  );

  picture(
    'voice-rest',
    Topic.conversation,
    'Voice messages wait calmly, also those that came without a curve.',
    places: [onPhone, onPhone.dark],
    prepare: (app, story) {
      final timeline = story.account.timelines['mum']!;
      void hear(String who, int minutes, MediaMessage voice) {
        final said = message(
          '',
          sender: who,
          name: story.who(who).name,
          time: storyNow.subtract(Duration(minutes: minutes)),
          content: voice.message.content,
        );
        for (final MapEntry(:key, :value) in voice.files.entries) {
          timeline.attachments.add(said, key, value);
        }
        timeline.receive(said);
      }

      hear(
        mum,
        9,
        spoken(
          const Duration(seconds: 103),
          time: storyNow,
          waveform: const [],
        ),
      );
      hear(anna, 5, spoken(const Duration(seconds: 17), time: storyNow));
      hear(
        mum,
        3,
        spoken(const Duration(seconds: 48), time: storyNow, seed: 3),
      );
    },
    act: (at) => at.open('mum'),
  );

  picture(
    'reactions',
    Topic.conversation,
    'A long press offers the quickest answer first.',
    places: [onPhone],
    act: (at) async {
      await at.open(Story.hut);
      await at.openMenu(find.textContaining('Thirty').last);
    },
  );

  picture(
    'mail',
    Topic.conversation,
    'A mail in calm letters: no picture is loaded from the web without a press, '
        'and a link that leads elsewhere says so.',
    places: [onPhone],
    prepare: (app, story) => app.mail = storyMail(story),
    act: (at) async {
      await at.open(hutsTalk);
      final card = find.byWidgetPredicate(
        (one) => one is MailItemView && one.mail.size > 1000,
      );
      await at.app.until(() => card.evaluate().isNotEmpty);
      final (_, _, open) = at.tester
          .widget<MailItemView>(card.first)
          .ways
          .firstWhere((way) => way.$2 == AppIcons.open);
      open();
      await at.app.until(() => find.byType(MailReading).evaluate().isNotEmpty);
    },
  );

  late (Uint8List, Uint8List) logos;
  setUpAll(() async {
    Future<Uint8List> logo(Color ink, [Color? ground]) async =>
        (await drawnLogo(await sampleIcon(ink, ground: ground)))!;
    logos = (
      await logo(AppColors.light.onColor, AppColors.light.lane3),
      await logo(AppColors.light.linkedin),
    );
  });

  picture(
    'mail-list',
    Topic.chats,
    'Mails stand between the chats, companies with the logo of their own '
        'website, and each service has its sign.',
    places: [onPhone],
    prepare: (app, story) => app.mail = storyMail(story, logos: logos),
    act: (at) => at.app.until(
      () =>
          find
              .byWidgetPredicate((w) => w is AppAvatar && w.isLogo)
              .evaluate()
              .length ==
          2,
    ),
  );

  picture(
    'end-of-list',
    Topic.chats,
    'What you seldom need waits in a row of its own, below everything else.',
    places: [onPhone],
    prepare: (app, story) {
      for (final (i, id) in ['choir', 'house', 'books', 'lena'].indexed) {
        story.account.kept[KeptPlace.end]![id] = i << 20;
      }
      story.account.chats = story.account.chats;
      final mail = app.mail = storyMail(story);
      mail.stored.last.endOrder = 1;
    },
    act: (at) async {
      final list = at.tester
          .widget<CustomScrollView>(
            find.descendant(
              of: find.byType(ChatList),
              matching: find.byWidgetPredicate((w) => w is CustomScrollView),
            ),
          )
          .controller!;
      list.jumpTo(list.position.maxScrollExtent);
      await at.settle();
    },
  );

  picture(
    'mail-conversation',
    Topic.conversation,
    'Mails as a conversation: it always says that an answer goes out as a '
        'mail, and to whom.',
    places: [onPhone],
    prepare: (app, story) => app.mail = storyMail(story),
    act: (at) async {
      await at.open(hutsTalk);
      await at.app.until(
        () => find
            .textContaining('Greta Holm', findRichText: true)
            .evaluate()
            .isNotEmpty,
      );
    },
  );

  picture(
    'mail-lanes',
    Topic.conversation,
    'A company that writes from several addresses is one conversation, with a '
        'lane for each.',
    places: [onPhone],
    prepare: (app, story) =>
        app.mail = storyMail(story)..stored.add(storyShop(story)),
    act: (at) => at.open(teaTalk),
  );

  picture(
    'mail-unsubscribe',
    Topic.conversation,
    'One press unsubscribes from a newsletter, and says before who learns '
        'what.',
    places: [onPhone],
    prepare: (app, story) =>
        app.mail = storyMail(story)..stored.add(storyNewsletter(story)),
    act: (at) async {
      await at.open(lanternTalk);
      await at.app.run(AppAction.unsubscribe);
      await at.app.until(
        () => find
            .textContaining('news.lantern.example.com')
            .evaluate()
            .isNotEmpty,
      );
    },
  );

  picture(
    'mail-join',
    Topic.conversation,
    'Mail that belongs together becomes one line with one press. What is '
        'probably the same stands first.',
    places: [onPhone],
    prepare: (app, story) => app.mail = storyMail(story, hasMore: true),
    act: (at) async {
      await at.openMenu(
        find.byWidgetPredicate((w) => w is MailTile && w.talk.id == hutsTalk),
      );
      await at.tap(find.text(at.story.t('Join with …', 'Zusammenlegen mit …')));
    },
  );

  void Function(AppTester, Story) withFolders({bool isKnown = false}) =>
      (app, story) {
        final lost = storyLost(story);
        final mail = app.mail = storyMail(story)
          ..folderList = storyFolders(story, lost);
        if (isKnown) mail.knownSpam.add(lost);
      };

  picture(
    'mail-spam',
    Topic.conversation,
    'Spam is a folder like the others. Every name there has its address beside '
        'it, and one press brings a mail back.',
    places: [onPhone],
    prepare: withFolders(),
    act: (at) async {
      await at.run(AppAction.openMailFolders);
      await at.tap(find.text(at.texts.mailFolderSpam));
    },
  );

  picture(
    'mail-account',
    Topic.settings,
    'A mail account needs an address and a password. The app finds the '
        'servers by itself.',
    places: [onPhone],
    prepare: (app, story) => app.mail = storyMail(story)
      ..accounts = const []
      ..stored = []
      ..hint = MailProviderHint(
        needsAppPassword: true,
        help: Uri.https('example.org', '/help'),
      ),
    act: (at) async {
      await at.run(AppAction.openAccount);
      await at.tap(find.byType(MailRow));
      await at.type(find.byType(AppTextField).first, ownMail);
      await at.tester.pump(AppDurations.base);
      await at.settle();
    },
  );

  picture(
    'large-picture',
    Topic.conversation,
    'A picture grows out of its place in the conversation and fills the '
        'screen.',
    places: [onPhone.dark],
    act: (at) async {
      await at.open(Story.hut);
      final caption = find.textContaining('looked last year');
      await at.scrollTo(caption);
      await at.tap(
        find
            .descendant(
              of: find.ancestor(of: caption, matching: find.byType(AppBubble)),
              matching: find.byType(AppPicture),
            )
            .first,
      );
    },
  );

  picture(
    'before-sending',
    Topic.conversation,
    'Pictures can be looked at, sorted and described before they leave.',
    places: [onPhone, onComputer],
    act: (at) async {
      final files = (await at.tester.runAsync(
        () async => [
          for (final (scene, name) in <(Painted, String)>[
            (Scene.snow, 'Snow.png'),
            (StoryScene.hut, 'Hut.png'),
          ])
            ChosenFile.ofBytes(name, await paintedPng(scene, 1200, 800)),
          ChosenFile.ofBytes('Packing list.pdf', Uint8List(240000)),
        ],
      ))!;
      at.app.files.chosen = PickedFiles(files);
      await at.open(Story.hut);
      await at.tap(find.bySemanticsLabel(at.texts.attachButton));
      await at.tap(find.text(at.texts.attachFilesEntry));
    },
  );

  picture(
    'link',
    Topic.conversation,
    'In open groups a link shows what is behind it.',
    places: [onPhone],
    act: (at) => at.open(Story.garden),
  );

  picture(
    'threads',
    Topic.threads,
    'Each thread is a line of its own beside the messages, so nothing gets '
        'lost.',
    places: [onComputer, onPhone, onPhone.dark],
    act: (at) async {
      await at.open(Story.hut);
      await at.scrollTo(
        find.textContaining('potatoes and cheese'),
        height: at.place.isPhone ? 0.525 : 0.515,
      );
    },
  );

  picture(
    'thread-answer',
    Topic.threads,
    'The tabs above the field say where the next message goes.',
    places: [onPhone],
    act: (at) async {
      await at.open(Story.hut);
      at.content
          .read(draftsProvider)
          .setThread(Story.hut, at.story.trainThread);
      await at.type(find.byType(AppComposer), 'I bring something to read');
    },
  );

  picture(
    'single-thread',
    Topic.threads,
    'One thread by itself. The others wait behind their tabs.',
    places: [onPhone],
    act: (at) async {
      await at.open(Story.hut);
      final lanes = lanesProvider(Story.hut);
      at.content
          .read(lanes.notifier)
          .showOnly(
            at.content
                .read(lanes)
                .tabs
                .firstWhere((tab) => tab.threadId == at.story.trainThread),
          );
      await at.settle();
    },
  );

  picture(
    'thread-list',
    Topic.threads,
    'All threads of a chat in one place. Old ones open whole, without loading '
        'the chat.',
    places: [onPhone, onComputer.dark],
    act: (at) async {
      await at.open(Story.hut);
      at.content.read(threadsAskedProvider.notifier).ask(Story.hut);
      await at.settle();
    },
  );

  picture(
    'search',
    Topic.finding,
    'The search finds chats, people and every message on this device.',
    places: [onComputer],
    prepare: (app, story) => story.fillSearch(),
    act: (at) async {
      if (!at.place.isPhone) await at.open(Story.hut);
      await at.type(find.byType(AppSearchField), 'hut');
    },
  );

  picture(
    'mail-search',
    Topic.finding,
    'Messages and mails that hold a word stand in one list, whatever way they '
        'came.',
    places: [onPhone],
    prepare: (app, story) {
      story.fillSearch();
      app.mail = storyMail(story);
      app.mail!.search.atServers = {'one': []};
    },
    act: (at) => at.type(
      find.byType(AppSearchField),
      at.place.isGerman ? 'hütte' : 'hut',
    ),
  );

  picture(
    'commands',
    Topic.finding,
    'One shortcut leads to every chat and every command.',
    places: [onComputer.dark],
    act: (at) async {
      await at.open(Story.hut);
      await at.run(AppAction.openPalette);
    },
  );

  picture(
    'new-chat',
    Topic.people,
    'A name is enough to find somebody.',
    places: [onPhone, onPhone.german],
    act: (at) async {
      await at.run(AppAction.newConversation);
      await at.type(find.byType(AppTextField), 'lena');
    },
  );

  picture(
    'own-picture',
    Topic.people,
    'The part of a picture that stands for somebody is chosen with a finger.',
    places: [onPhone],
    act: (at) async {
      at.app.picked = await at.tester.runAsync(
        () => paintedPng(StoryScene.hutByDay, 1200, 800),
      );
      await at.run(AppAction.openAccount);
      await at.tap(find.text(at.texts.pictureChange));
      await at.tap(find.widgetWithText(AppButton, at.texts.pictureChoose));
      await at.tap(find.byType(AppPictureCut));
    },
  );

  picture(
    'chat-info',
    Topic.people,
    'Everything about a group, on one page.',
    places: [onPhone],
    act: (at) async {
      await at.open(Story.hut);
      await at.run(AppAction.chatDetails);
    },
  );

  picture(
    'service-chat',
    Topic.people,
    'A chat from another service looks like any other. How it gets there is '
        'said openly.',
    places: [onPhone],
    prepare: (app, story) =>
        story.account.timelines['mum']!.abilities = _whatsapp,
    act: (at) async {
      await at.open('mum');
      await at.run(AppAction.chatDetails);
      await at.tap(find.text('Technical'));
    },
  );

  picture(
    'one-person',
    Topic.people,
    'Somebody you reach in several ways is one conversation, mail among them, '
        'with a line for each. The field says what you write, and where.',
    places: [onPhone],
    prepare: (app, story) async {
      story.addMiraElsewhere();
      app.mail = FakeMailDesk(
        now: () => storyNow,
        talks: [storyMailOfMira(story)],
      );
      await app.account.joins.join([
        mira,
        '@signal_mira:example.org',
        mailContact(miraMail),
      ]);
    },
    act: (at) async {
      await at.open(Story.miraElsewhere);
      await at.app.pictures();
    },
  );

  picture(
    'same-person',
    Topic.people,
    'Who is the same person is for you to say. Whoever is likely comes first, '
        'with the reason.',
    places: [onPhone],
    prepare: (app, story) => story.addMiraElsewhere(),
    act: (at) async {
      await at.open('mira');
      await at.run(AppAction.chatDetails);
      await at.tap(find.text('Same person'));
    },
  );

  picture(
    'service-names',
    Topic.people,
    'People from another service by name or number, and never by an ID.',
    places: [onPhone],
    prepare: (app, story) => story.addClimbing(),
    act: (at) => at.open(Story.climbing),
  );

  picture(
    'too-late-to-change',
    Topic.people,
    'What another service no longer takes is said in time, and no word of it '
        'is lost.',
    places: [onPhone],
    prepare: (app, story) => story.account.timelines['mum']!.receive(
      message(
        story.t('Yes, there is a stove', 'Ja, es gibt einen Ofen'),
        sender: anna,
        time: storyNow.subtract(const Duration(minutes: 16)),
      ),
    ),
    act: (at) async {
      await at.open('mum');
      await at.run(AppAction.editLastMessage);
      await at.type(
        find.byType(AppComposer),
        at.story.t(
          'Yes, there is a stove. And wood for a week',
          'Ja, es gibt einen Ofen. Und Holz für eine Woche',
        ),
      );
      at.story.account.timelines['mum']!.abilities = _whatsapp;
    },
  );

  picture(
    'first-start',
    Topic.safety,
    'The first start leads through one landscape, one question at a time.',
    places: [onPhone, onComputer.dark],
    hasVault: false,
    isLocked: true,
    prepare: (app, story) => app.deviceKeys = TestDeviceKeys(),
  );

  picture(
    'passphrase',
    Topic.safety,
    'The fox looks away while a passphrase is typed.',
    places: [onPhone.dark],
    hasVault: false,
    isLocked: true,
    act: (at) async {
      await at.app.press(at.texts.welcomeBegin);
      await at.app.press(at.texts.protectNow);
      await at.type(find.byType(AppTextField), 'four invented test words');
    },
  );

  picture(
    'now-or-later',
    Topic.safety,
    'Protecting the device can wait, and the app says what that means.',
    places: [onPhone],
    hasVault: false,
    isLocked: true,
    act: (at) => at.app.press(at.texts.welcomeBegin),
  );

  picture(
    'new-account',
    Topic.safety,
    'An account is made in the app, and a name says at once whether it is free.',
    places: [onPhone, onComputer.dark.german],
    prepare: (app, story) => story.account
      ..desk = FakeSignUp()
      ..state = AccountState.signedOut,
    act: (at) async {
      // The one of the story belongs to the time before the test.
      at.story.account.delay = Future.value();
      await at.app.press(at.texts.accountCreate);
      await at.type(find.byType(AppTextField).first, 'anna.berg');
      await at.type(find.byType(AppTextField).last, 'four invented test words');
      await at.tester.pump(const Duration(seconds: 1));
    },
  );

  picture(
    'locked',
    Topic.safety,
    'While it is locked, nothing can be read, not even who has written.',
    places: [onPhone, onComputer.dark],
    isLocked: true,
  );

  picture(
    'not-arrived',
    Topic.safety,
    'What a bridge cannot read is never shown as if it had arrived.',
    places: [onPhone],
    prepare: (app, story) {
      final timeline = story.account.timelines['mum']!;
      timeline
        ..bridge = BridgeCheck(
          bot: const Person('@whatsappbot:example.org', 'WhatsApp bridge bot'),
          service: 'WhatsApp',
          trust: BridgeTrust.unsigned,
          encrypts: true,
          startsEncryption: true,
        )
        ..unreached = Unreached.everybody
        ..receive(
          message(
            story.t('Yes, there is a stove', 'Ja, es gibt einen Ofen'),
            sender: anna,
            time: storyNow.subtract(const Duration(minutes: 4)),
            unreached: Unreached.everybody,
          ),
        );
    },
    act: (at) => at.open('mum'),
  );

  picture(
    'cannot-be-read',
    Topic.safety,
    'Old messages without a key are one quiet line that says what helps.',
    places: [onPhone],
    prepare: (app, story) {
      final timeline = story.account.timelines['mum']!;
      timeline.older = [
        for (var i = 0; i < 42; i++)
          message(
            'closed $i',
            sender: i.isEven ? anna : ben,
            time: storyNow.subtract(Duration(days: 9, hours: i)),
            content: const UndecryptableContent(isBeforeDevice: true),
          ),
      ];
    },
    act: (at) => at.open('mum'),
  );

  picture(
    'not-taken',
    Topic.conversation,
    'What a service has not taken says so, and why, at the message itself.',
    places: [onPhone],
    prepare: (app, story) {
      Message own(int ago, String en, String de, ServiceReport report) =>
          message(
            story.t(en, de),
            sender: anna,
            time: storyNow.subtract(Duration(minutes: ago)),
            report: report,
          );
      const refused = ServiceReport(
        ServiceAnswer.refused,
        fault: ServiceFault.limited,
      );
      final timeline = story.account.timelines['mum']!;
      timeline.bridge = BridgeCheck(
        bot: const Person('@whatsappbot:example.org', 'WhatsApp bridge bot'),
        service: 'WhatsApp',
        trust: BridgeTrust.signed,
        encrypts: true,
      );
      for (final one in [
        own(
          33,
          'Yes, there is a stove',
          'Ja, es gibt einen Ofen',
          const ServiceReport(ServiceAnswer.arrived),
        ),
        own(
          26,
          'Shall I bring the soup?',
          'Soll ich die Suppe mitbringen?',
          const ServiceReport(ServiceAnswer.unsure),
        ),
        own(19, 'And the bread', 'Und das Brot', refused),
        own(12, 'We leave at eight', 'Wir fahren um acht los', refused),
        own(
          1,
          'See you tomorrow',
          'Bis morgen',
          const ServiceReport(ServiceAnswer.trying),
        ),
      ]) {
        timeline.receive(one);
      }
    },
    act: (at) => at.open('mum'),
  );

  picture(
    'who-cannot-read',
    Topic.safety,
    'Who cannot read along, why, and what helps, without a word about keys.',
    places: [onPhone.dark],
    prepare: (app, story) => story.account.timelines[Story.hut]!.issues = [
      RecipientIssue(
        mira,
        RecipientProblem.unconfirmedDevices,
        name: 'Mira Yılmaz',
        pictureId: story.who(mira).pictureId,
      ),
      RecipientIssue(
        '@lena:example.org',
        RecipientProblem.noKeys,
        name: 'Lena Fischer',
        pictureId: story.who('@lena:example.org').pictureId,
      ),
      RecipientIssue(
        ben,
        RecipientProblem.someDevices,
        name: 'Ben Brandt',
        pictureId: story.who(ben).pictureId,
      ),
    ],
    act: (at) async {
      await at.open(Story.hut);
      await at.app.press(at.texts.issueShow);
    },
  );

  picture(
    'last-end',
    Topic.safety,
    'After an end that nobody chose, the next start says so once.',
    places: [onPhone],
    isLocked: true,
    prepare: (app, story) =>
        StartRecord(app.root, now: () => storyNow, process: '1').opened(null),
  );

  picture(
    'face-id',
    Topic.safety,
    'Face ID opens the app by itself; the other ways come only when they are '
        'needed.',
    places: [onPhone, onPhone.dark],
    isLocked: true,
    hasFaceId: true,
  );

  picture(
    'compare-devices',
    Topic.safety,
    'A new device is confirmed by comparing seven pictures.',
    places: [onPhone, onPhone.dark],
    prepare: (app, story) =>
        story.account.ownIdentity.status = const IdentityStatus(
          state: IdentityState.unconfirmed,
          backup: BackupState.locked,
          takesKey: true,
          hasOtherDevices: true,
        ),
    act: (at) async {
      await at.app.press(at.texts.identityUseDevice);
      at.story.account.ownIdentity.comparison.state = ComparisonState.comparing;
    },
  );

  picture(
    'shortcuts',
    Topic.settings,
    'Every command can have a shortcut of your own.',
    places: [onComputer, onComputer.dark.german],
    act: (at) => at.run(AppAction.openShortcuts),
  );

  picture(
    'recovery-key',
    Topic.settings,
    'A new recovery key takes the place of the old one, and everything else '
        'stays.',
    places: [onPhone.dark],
    act: (at) async {
      await at.run(AppAction.openAccount);
      await at.tap(find.text(at.texts.renewTitleKey));
      await at.type(find.byType(AppTextField), testRecoveryKey);
      await at.app.press(at.texts.next);
    },
  );

  picture(
    'other-services',
    Topic.settings,
    'One question for all services that the server is connected to.',
    places: [onPhone, onComputer],
    prepare: (app, story) => story.account.services.there = [
      foundService('whatsapp', 'WhatsApp', chats: 48, isReserved: true),
      foundService('signal', 'Signal', chats: 12, isReserved: true),
      foundService('telegram', 'Telegram', accounts: ['Anna']),
      foundService('instagram', 'Instagram'),
    ],
    act: (at) => at.app.press(at.texts.servicesShow),
  );

  picture(
    'service-signed-out',
    Topic.settings,
    'A service has signed the user out: one page, one button, and the chats '
        'stay.',
    places: [onPhone, onPhone.dark.german, onComputer.dark],
    prepare: (app, story) {
      const id = 'photos';
      story.account
        ..connections.all[id] = FakeConnection(
          logins: [
            login('17', name: 'mira.on.tour', state: LoginState.signInAgain),
          ],
        )
        ..services.shown = const [
          ShownService(
            id: id,
            service: 'instagram',
            name: 'Instagram',
            bot: '@instagrambot:example.org',
            canSignIn: true,
          ),
        ]
        ..services.signedOut = const [
          SignedOutService(
            id: id,
            service: 'instagram',
            name: 'Instagram',
            account: 'mira.on.tour',
            login: '17',
            chatId: 'talk',
          ),
        ];
    },
    act: (at) => at.app.press(at.texts.serviceSignInAgain),
  );

  picture(
    'chats-signed-out',
    Topic.settings,
    'The chats of a service can go out of the list until you sign in there '
        'again.',
    places: [onPhone],
    prepare: (app, story) => story.account.services
      ..shown = const [
        ShownService(
          id: 'whatsapp',
          service: 'whatsapp',
          name: 'WhatsApp',
          bot: '@whatsappbot:example.org',
          canSignIn: true,
        ),
      ]
      ..out = {
        'whatsapp': AccountsOut(const {'17'}, isAll: true),
      },
    act: (at) async {},
  );

  picture(
    'devices',
    Topic.settings,
    'All devices of an account, and which of them are confirmed.',
    places: [onPhone],
    act: (at) async {
      await at.run(AppAction.openAccount);
      await at.app.press(at.texts.devicesOpen);
    },
  );

  picture(
    'app-icon',
    Topic.settings,
    'The app has more than one icon, and you choose.',
    places: [onPhone, onComputer.dark],
    act: (at) async {
      await at.run(AppAction.openAccount);
      await at.app.tap(find.text(at.texts.appIconTitle));
    },
  );
}
