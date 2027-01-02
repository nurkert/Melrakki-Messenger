// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The app on a real system against a real Matrix server, with an invented
// account. tool/test_real_app.sh runs it three times: the second process finds
// what the first one left, and the third is a workplace device.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show ImageByteFormat, PictureRecorder;

import 'package:app/src/app.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/mail/mail_accounts_dialog.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/polls/poll_dialog.dart';
import 'package:app/src/scheduled/schedule_dialog.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/quiet.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app/src/workplace/kept_chats_dialog.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_matrix/testing.dart';
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing.dart' show testKey;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';

import '../../packages/app_matrix/test/support/disk_search.dart';
import '../../packages/app_matrix/test/support/kept_tables.dart';
import 'support/files_with.dart';
import 'support/generated_voice.dart';
import 'support/real_mail.dart';

const homeserver = String.fromEnvironment('HOMESERVER');
const run = String.fromEnvironment('RUN');

/// The mail servers of tool/with_mail_server.sh as JSON in base64, because the
/// password has every sign that can go wrong. Empty without them.
const mailServers = String.fromEnvironment('MAIL');

/// In every message, so that it can be searched for everywhere.
const marker = 'zebrafinch';
const passphrase = 'invented words for a test';
const password = 'invented-password-of-a-test';

/// The name of a field that tells tool/check_accessibility.swift to stop.
const readUntil = 'The test is over';

final folder = Directory('${Directory.systemTemp.path}/app-test-$run');
final vaultFolder = Directory('${folder.path}/vault');
final note = File('${folder.path}/recovery');

void main() {
  // Every frame is drawn, as for people who use the app. See the same line in
  // player_test.dart for what can happen otherwise.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final isSecondRun = note.existsSync();
  setUpAll(() async {
    expect(homeserver, isNotEmpty, reason: 'use tool/test_real_app.sh');
    folder.createSync(recursive: true);
  });

  _testApp('first run', skip: isSecondRun, (tester) async {
    // The first one is made by the app.
    final names = [
      'anna-${DateTime.now().microsecondsSinceEpoch}',
      await _register('ben'),
    ];
    final app = _App(tester);
    await app.start();

    // First start.
    expect(app.phase, isA<FirstStart>());
    await app.press('Get started');
    await app.press('Protect now');
    await app.choosePassphrase();
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have kept it');
    expect(vaultFolder.existsSync(), isFalse);
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');

    // Somebody who has an account, and one slip.
    await app.useProvider(homeserver);
    await app.press('I have one');
    await app.waitFor(find.text('User name'));
    await tester.enterText(find.byType(EditableText).first, names.last);
    await tester.enterText(find.byType(EditableText).last, 'wrong');
    await app.press('Sign in');
    await app.waitFor(find.textContaining('is not right'));
    await app.tap(find.byType(BackCorner));

    // A new account, made here. A name that somebody has shows while it is typed.
    await app.press('Create an account');
    await app.waitFor(find.text('New account'));
    await tester.enterText(find.byType(EditableText).first, names.last);
    await app.waitFor(find.textContaining('This name is taken'));
    await tester.enterText(find.byType(EditableText).first, names.first);
    await app.waitFor(find.textContaining('is free'));
    await tester.enterText(find.byType(EditableText).last, password);
    await app.press('Create an account');

    // Its identity comes without a question. The key is put off, and then kept.
    await app.waitFor(find.text('So that you lose nothing'));
    final accountKey = tester
        .widget<AppKeySheet>(find.byType(AppKeySheet))
        .text;
    expect(accountKey, isNot(key));
    await app.press('Later');
    final reminder = find.text('Keep the key of your account');
    await app.tap(reminder);
    await app.waitFor(find.byType(AppKeySheet));
    expect(
      tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text,
      accountKey,
    );
    await app.press('I have kept it');
    await tester.enterText(find.byType(EditableText), accountKey);
    await app.press('Done');
    await app.waitFor(find.byType(AppSheetOpened));
    await app.waitFor(reminder, isGone: true);
    final keys = [
      key,
      for (final between in ['-', ' ', '']) accountKey.split('-').join(between),
    ];

    // The window may have any width, so only what is always there is used.
    await app.waitFor(find.text('New chats appear here.'));

    // Somebody else with the same app, but without a screen.
    final ben = await _sideDoor(names.last);

    // A new chat and a message in each direction.
    await app.shortcut(LogicalKeyboardKey.keyE);
    await tester.enterText(
      find
          .descendant(
            of: find.byType(AppDialog),
            matching: find.byType(EditableText),
          )
          .first,
      names.last,
    );
    // Found by the exact name, although no list shows them.
    final found = find.descendant(
      of: find.byType(AppDialog),
      matching: find.textContaining('@${names.last}:'),
    );
    await app.waitFor(found);
    await tester.tap(found);
    await tester.pump();
    await app.waitFor(find.byType(AppComposer));
    while (!await ben.join()) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The sender has to learn that the other side can read. Another notice, above
    // the chats, asks about notifications where the system wants to be asked.
    await app.waitFor(
      find.descendant(
        of: find.byType(ConversationView),
        matching: find.byType(AppNotice),
      ),
      isGone: true,
    );
    await app.send('$marker one');
    await app.waitFor(_onItsWay, isGone: true);
    expect(find.text('Not sent'), findsNothing);
    await app.waitForValue(
      () => ben.texts.contains('$marker one') ? true : null,
    );
    await ben.send('$marker two');
    await app.waitFor(find.text('$marker two'));

    // An answer, a reaction and a change, as the other side gets them.
    await app.act(LogicalKeyboardKey.keyA);
    await app.waitFor(find.byType(AppReplyBar));
    await app.send('$marker answer');
    await app.waitForValue(
      () => ben.answeredBy('$marker answer') == '$marker two' ? true : null,
    );
    await app.act(LogicalKeyboardKey.keyR);
    await app.tap(find.text('👍').hitTestable());
    await app.waitForValue(
      () => ben.reactionsTo('$marker two').contains('👍') ? true : null,
    );
    await app.act(LogicalKeyboardKey.keyB);
    await app.waitFor(find.byType(AppReplyBar));
    await app.send('$marker changed');
    await app.waitForValue(
      () => ben.versionsOf('$marker changed').firstOrNull == '$marker answer'
          ? true
          : null,
    );
    await app.waitFor(_onItsWay, isGone: true);
    expect(find.text('Not sent'), findsNothing);

    // Sent later, by keys alone. Undo brings the text back, and the second time
    // it waits for the second run. The last moment that is offered is hours away
    // at any time of day.
    await app.waitForValue(() => app.canRun(AppAction.scheduleMessage));
    await tester.enterText(find.byType(EditableText).last, '$marker later');
    for (final isUndone in [true, false]) {
      await app.shortcut(LogicalKeyboardKey.enter, shift: true);
      await app.waitFor(find.byType(ScheduleDialog));
      await app.tabTo<AppPressable>(
        (_) =>
            tester
                .widget<AppChoices<DateTime>>(find.byType(AppChoices<DateTime>))
                .choices
                .last
                .title ==
            app.focusedText,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await app.tabTo<AppButton>((b) => b.label.startsWith('Schedule for'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.waitFor(find.byType(ScheduleDialog), isGone: true);
      await app.waitFor(find.byType(AppToast));
      await app.waitFor(_strip);
      if (!isUndone) break;
      await app.act(LogicalKeyboardKey.keyZ);
      await app.waitFor(_strip, isGone: true);
      await app.waitFor(find.text('$marker later'));
    }
    expect(find.text('$marker later'), findsNothing);

    // A poll. What was begun outlasts the lock, and nobody can read it.
    Finder field(int i) => find
        .descendant(
          of: find.byType(PollDialog),
          matching: find.byType(EditableText),
        )
        .at(i);
    await app.shortcut(LogicalKeyboardKey.keyY, shift: true);
    await app.waitFor(find.byType(PollDialog));
    for (final (i, words) in ['question', 'yes'].indexed) {
      await tester.enterText(field(i), '$marker $words');
      await tester.pump(const Duration(milliseconds: 100));
    }
    List<String> typed() => [
      for (final field in tester.widgetList<EditableText>(
        find.descendant(
          of: find.byType(PollDialog),
          matching: find.byType(EditableText),
        ),
      ))
        field.controller.text,
    ];
    final before = typed();
    expect(before.take(2), ['$marker question', '$marker yes']);
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase]);
    await app.unlock();
    // The field is there before the conversation is, and a poll needs both.
    await app.waitFor(find.text('$marker two'));
    await app.shortcut(LogicalKeyboardKey.keyY, shift: true);
    await app.waitFor(find.byType(PollDialog));
    expect(typed(), before);
    await tester.enterText(field(2), '$marker no');
    await app.press('Start poll');
    await app.waitFor(find.byType(PollDialog), isGone: true);
    AppPoll? card() =>
        tester.widgetList<AppPoll>(find.byType(AppPoll)).firstOrNull;
    await app.waitForValue(card);
    card()!.options.first.onPressed!();
    await app.waitForValue(
      () => (card()?.options.first.isOwn ?? false) && !card()!.isWaiting
          ? true
          : null,
    );
    final answered = await app.openChat();
    PollTally? tally() => answered.state.messages
        .map((m) => m.content)
        .whereType<PollContent>()
        .firstOrNull
        ?.tally;
    await app.waitForValue(
      () => (tally()?.voterCount ?? 0) == 1 && !tally()!.isOwnSending
          ? true
          : null,
    );
    await answered.close();
    _expectNothingReadable([...names, ...keys, passphrase]);

    // A picture, dropped into the window as a file of this computer. It is
    // drawn again before it goes out.
    final drawing = File('${folder.path}/$marker.png');
    drawing.writeAsBytesSync(await _drawing());
    (app.phase as Unlocked).content.read(fileDropsProvider).drop([
      drawing.path,
    ]);
    await app.waitFor(find.byType(SendDialog));
    await tester.enterText(
      find.descendant(
        of: find.byType(SendDialog),
        matching: find.byType(EditableText),
      ),
      '$marker caption',
    );
    await app.press('Send');
    await app.waitFor(find.byType(SendDialog), isGone: true);
    // What waits to be sent is in the vault, and needs the file no longer.
    drawing.deleteSync();
    await app.waitFor(find.text('$marker caption'));
    await app.waitFor(_onItsWay, isGone: true);
    await app.waitFor(find.textContaining('Being sent, '), isGone: true);
    expect(find.textContaining('Not sent'), findsNothing);
    final got = await app.waitForFile(() => ben.loadFile('$marker.png'));
    expect(got.sublist(1, 4), 'PNG'.codeUnits);
    final shown = find.descendant(
      of: find.byType(AppTimelineView),
      matching: find.byWidgetPredicate(
        (w) => w is AppPicture && w.image != null,
      ),
    );
    await app.waitFor(shown);
    await app.tap(shown);
    await app.waitFor(find.byType(AppViewer));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppViewer), isGone: true);

    // A file there, and one back. The library that encrypts them is loaded once
    // more in a helper, from where this app has it.
    final timeline = await app.openChat();
    await timeline.attachments.send([
      NewAttachment(
        kind: AttachmentKind.file,
        name: '$marker.txt',
        bytes: Stream.value(_file('there')),
      ),
    ]);
    await app.waitFor(find.textContaining('$marker.txt'));
    expect(
      await app.waitForFile(() => ben.loadFile('$marker.txt')),
      _file('there'),
    );
    await app.waitFor(_onItsWay, isGone: true);
    expect(find.text('Not sent'), findsNothing);
    await ben.sendFile('$marker back.txt', _file('back'));
    expect(
      await app.waitForFile(
        () => TestPerson.loadFrom(timeline, '$marker back.txt'),
      ),
      _file('back'),
    );
    await timeline.close();

    // A voice message, sent, received and played. Its sound is generated, and
    // nobody hears it.
    await app.waitFor(find.textContaining('$marker back.txt'));
    await app.shortcut(LogicalKeyboardKey.keyR, shift: true);
    await app.waitFor(_isRecording);
    await tester.pump(const Duration(seconds: 2));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.waitFor(find.byType(AppVoiceRecorder), isGone: true);
    await app.waitFor(find.byType(AppVoiceMessage));
    await app.waitFor(_onItsWay, isGone: true);
    await app.waitFor(find.textContaining('Being sent, '), isGone: true);
    expect(find.textContaining('Not sent'), findsNothing);
    final voice = await app.waitForFile(ben.loadVoice);
    expect(voice.take(4), 'OggS'.codeUnits);
    await ben.sendVoice(voice, const Duration(seconds: 2));
    final voices = find.byType(AppVoiceMessage);
    await app.waitForValue(() => voices.evaluate().length == 2 ? true : null);
    final received = find.byWidgetPredicate(
      (w) => w is AppVoiceMessage && !w.onAccent,
    );
    expect(tester.widget<AppVoiceMessage>(received).isUnheard, isTrue);
    await app.tap(
      find.descendant(of: received, matching: find.byType(AppPlayButton)),
    );
    await app.waitForValue(
      () => tester.widget<AppVoiceMessage>(received).value > 0.1 ? true : null,
    );
    await app.waitForValue(
      () => tester.widget<AppVoiceMessage>(received).isPlaying ? null : true,
    );
    expect(tester.widget<AppVoiceMessage>(received).warning, isNull);
    expect(tester.widget<AppVoiceMessage>(received).isUnheard, isFalse);
    // The lock keeps what is being recorded, but not where others can read it.
    await app.shortcut(LogicalKeyboardKey.keyR, shift: true);
    await app.waitFor(_isRecording);
    await tester.pump(const Duration(seconds: 1));
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase, ..._recorded]);
    expect(
      filesWith([
        Uint8List.sublistView(voice, voice.length ~/ 2, voice.length ~/ 2 + 48),
      ], writableFolders()),
      isEmpty,
    );
    await app.unlock();
    await app.waitFor(
      find.byWidgetPredicate(
        (w) => w is AppVoiceRecorder && w.state == AppRecorderState.resting,
      ),
    );
    await app.tap(
      find
          .descendant(
            of: find.byType(AppVoiceRecorder),
            matching: find.byType(AppIconButton),
          )
          .first,
    );
    await app.waitFor(find.byType(AppVoiceRecorder), isGone: true);
    // The recording lies in the vault, the messages come from the account, which
    // can take longer after the lock.
    await app.waitForValue(() => voices.evaluate().length == 2 ? true : null);

    // An invitation. Where the window is narrow, the list is a step back.
    final anna = (app.phase as Unlocked).content
        .read(accountProvider)
        .identity!
        .userId;
    final group = await ben.inviteToGroup('$marker group', anna);
    final accept = find
        .descendant(
          of: find.byType(AppRequest),
          matching: find.byWidgetPredicate(
            (w) => w is AppPressable && w.label == 'Accept',
          ),
        )
        .hitTestable();
    if (find.byType(ChatList).evaluate().isEmpty) {
      await app.tap(find.byType(BackCorner));
    }
    await app.tap(accept);
    while (!await ben.isJoined(group, anna)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // The request becomes a chat of the list, and a press opens it.
    await app.waitFor(find.byType(AppRequest), isGone: true);
    await app.tap(
      find.widgetWithText(AppConversationTile, '$marker group').hitTestable(),
    );
    await app.waitForValue(
      () => (app.phase as Unlocked).content.read(openChatProvider) == group
          ? true
          : null,
    );
    await app.waitFor(find.byType(AppComposer));
    // Back to the other chat, which is below it.
    await app.step(LogicalKeyboardKey.arrowDown);
    await app.waitFor(find.text('$marker.txt'));

    // Both compare who they are.
    await app.tap(find.byType(AppTitlePill));
    await app.tap(find.widgetWithText(AppRow, 'Not compared yet'));
    await app.press('Compare with pictures');
    await app.waitFor(find.byType(AppComparedPictures));
    await app.press('They are the same');
    await app.waitFor(find.textContaining('You are really writing with'));
    await app.press('Done');
    await app.waitFor(find.textContaining('You have compared'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.widgetWithText(AppRow, 'Compared'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppDialog), isGone: true);

    // This chat stays at the top of the list, and the group too. Which of them
    // is the first says the newest message.
    await app.keepAtTop();
    await app.step(LogicalKeyboardKey.arrowDown);
    await app.keepAtTop();
    final pinned = app.pinned;
    expect(pinned, hasLength(2));
    expect(pinned, contains('$marker group'));
    await app.step(
      pinned.first == '$marker group'
          ? LogicalKeyboardKey.arrowDown
          : LogicalKeyboardKey.arrowUp,
    );
    await app.waitFor(find.text('$marker.txt'));
    await tester.enterText(find.byType(EditableText).last, '$marker draft');

    // Locked, nothing is on the screen or readable on the disk.
    await app.shortcut(LogicalKeyboardKey.keyL, shift: true);
    expect(app.phase, isA<Locked>());
    expect(find.textContaining(marker), findsNothing);
    await app.closed();
    _expectNothingReadable([...names, ...keys, passphrase]);

    await app.unlock();
    await app.waitFor(find.text('$marker.txt'));
    await app.scrollTo(find.text('$marker two'), -60);
    await app.scrollTo(find.text('$marker one'), -60);
    expect(app.pinned, unorderedEquals(pinned));
    expect(find.text('$marker draft'), findsOneWidget);
    // Also while it is open.
    _expectNothingReadable([...names, ...keys, passphrase]);

    await app.scrollTo(find.text('$marker.txt'), 60);

    // From the group, which is above or below it, to a message in this chat.
    await app.step(LogicalKeyboardKey.arrowUp);
    final isHere = find.byWidgetPredicate(
      (w) => w is AppFileRow && w.name == '$marker.txt',
    );
    if (isHere.evaluate().isNotEmpty) {
      await app.step(LogicalKeyboardKey.arrowDown);
    }
    await app.waitFor(isHere, isGone: true);
    await app.shortcut(LogicalKeyboardKey.keyF, shift: true);
    await app.type(find.byType(AppSearchField), '$marker tw');
    await app.tap(find.byType(AppSearchHit));
    await app.waitFor(
      find.descendant(
        of: find.byType(AppBubble),
        matching: find.text('$marker two'),
      ),
    );
    // And from one to the next in it.
    await app.shortcut(LogicalKeyboardKey.keyF);
    await app.type(find.byType(AppFindBar), marker);
    Future<void> isAt(int place) => app.waitForValue(
      () =>
          tester
              .widget<AppFindBar>(find.byType(AppFindBar))
              .count
              .startsWith('$place of ')
          ? true
          : null,
    );
    await isAt(1);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await isAt(2);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppFindBar), isGone: true);
    expect(find.text('$marker draft'), findsOneWidget);
    _expectNothingReadable([...names, ...keys, passphrase]);

    // Other keys for the palette, for the second run as well.
    await app.shortcut(LogicalKeyboardKey.keyK);
    await app.type(_palette, 'keyboard shortcuts');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.tap(find.byType(AppKeyRecorder));
    await app.shortcut(LogicalKeyboardKey.keyJ, shift: true);
    await app.waitFor(find.textContaining('is now on'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(AppDialog), isGone: true);

    final mail = await app.beginMail();
    _expectNothingReadable([...names, ...keys, passphrase, ?mail]);

    await ben.close();
    await app.end();
    _expectNothingReadable([...names, ...keys, passphrase, ?mail]);
    note.writeAsStringSync('done');
  });

  _testApp('second run', skip: !isSecondRun, (tester) async {
    final app = _App(tester);
    await app.start();
    expect(app.phase, isA<Locked>());
    await tester.enterText(find.byType(EditableText), 'wrong');
    await app.press('Unlock');
    await app.waitFor(find.text('That passphrase is not right.'));
    await app.unlock();
    await app.waitFor(find.text('$marker.txt'));
    await app.scrollTo(find.text('$marker two'), -60);
    await app.scrollTo(find.text('$marker one'), -60);
    expect(find.text('$marker draft'), findsOneWidget);
    // As the first run has left them.
    expect(app.pinned, hasLength(2));
    expect(app.pinned, contains('$marker group'));
    final timeline = await app.openChat();
    for (final (name, words) in [('', 'there'), (' back', 'back')]) {
      expect(
        await app.waitForFile(
          () => TestPerson.loadFrom(timeline, '$marker$name.txt'),
        ),
        _file(words),
      );
    }
    await timeline.close();
    await app.findMail();
    // Long enough for tool/check_accessibility.swift to read this screen.
    await tester.pump(const Duration(seconds: 2));
    await app.send('$marker three');
    await app.waitFor(_onItsWay, isGone: true);
    expect(find.text('Not sent'), findsNothing);

    // What the first run has scheduled waits here, and goes out now.
    await app.waitFor(_strip);
    await app.shortcut(LogicalKeyboardKey.keyD, shift: true);
    await app.waitFor(find.byType(ScheduledDialog));
    await app.tabTo<AppPersonRow>((row) => row.text!.contains('later'));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.tabTo<AppRow>((row) => row.title == 'Send now');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.waitFor(find.text('It is sent now.'));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(ScheduledDialog), isGone: true);
    await app.waitFor(
      find.descendant(
        of: find.byType(AppBubble),
        matching: find.text('$marker later'),
      ),
    );
    await app.waitFor(_strip, isGone: true);
    await app.waitFor(_onItsWay, isGone: true);
    expect(find.text('Not sent'), findsNothing);

    // The keys that were changed in the first run.
    await app.shortcut(LogicalKeyboardKey.keyJ, shift: true);
    await app.waitFor(_palette);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(_palette, isGone: true);

    // The backup has every key, so nothing is lost and nothing asked.
    await app.shortcut(LogicalKeyboardKey.keyA, shift: true);
    await app.press('Sign out');
    await app.press('Sign out');
    final lose = find.widgetWithText(AppButton, 'Sign out and lose them');
    await app.waitForValue(
      () =>
          lose.evaluate().isNotEmpty ||
              find.text('Your account').evaluate().isNotEmpty
          ? true
          : null,
    );
    if (lose.evaluate().isNotEmpty) await app.tap(lose);
    await app.waitFor(find.text('Your account'));
    _expectNothingReadable([passphrase]);
    await app.end();
    folder.deleteSync(recursive: true);
  });

  _testApp('workplace run', skip: isSecondRun, (tester) async {
    final since = DateTime.now().subtract(const Duration(seconds: 2));
    final names = [
      for (final n in ['anna', 'ben']) await _register(n),
    ];
    // The app does this when it starts, and the others are here before it.
    await loadEncryptionLibrary();
    final [anna, ben] = [for (final name in names) await _sideDoor(name)];
    // Like most people Ben has a name, so the list says who wrote its last line.
    final benToken = await _tokenOf(names.last);
    final benId = (await _call('GET', '/account/whoami', benToken))['user_id']!;
    await _call(
      'PUT',
      '/profile/${Uri.encodeComponent('$benId')}/displayname',
      benToken,
      {'displayname': 'Ben'},
    );
    // Anna is in three chats, of which one is never chosen here.
    final token = await _tokenOf(names.first);
    final me = (await _call('GET', '/account/whoami', token))['user_id']!;
    final chats = {
      for (final name in ['kept', 'out', 'never'])
        name: await ben.inviteToGroup('$marker $name', '$me'),
    };
    for (final MapEntry(key: name, value: chat) in chats.entries) {
      await _call('POST', '/join/${Uri.encodeComponent(chat)}', token);
      await ben.sendTo(chat, '$marker $name before');
    }

    // The control: the search for files knows where the app can write.
    for (final place in [folder, Directory.systemTemp]) {
      final file = File('${place.path}/control-$run');
      file.writeAsStringSync(
        '$marker ${base64Encode(utf8.encode(marker))} '
        '${utf8.encode(marker).map((b) => b.toRadixString(16)).join()}',
      );
      expect(
        findWritten([Mark('it', marker)], since)['it'],
        containsAll([
          for (final spelling in ['utf8', 'base64', 'hex'])
            '${file.path} $spelling',
        ]),
      );
      file.deleteSync();
    }

    final app = _App(tester);
    await app.start();
    expect(app.phase, isA<FirstStart>());
    await app.press('Somebody else manages this device');
    await app.press('Continue');
    await app.choosePassphrase();
    final key = tester.widget<AppKeySheet>(find.byType(AppKeySheet)).text;
    await app.press('I have kept it');
    await tester.enterText(find.byType(EditableText), key);
    await app.press('Finish');
    await app.useProvider(homeserver);
    await app.press('I have one');
    await app.waitFor(find.text('User name'));
    await tester.enterText(find.byType(EditableText).first, names.first);
    await tester.enterText(find.byType(EditableText).last, password);
    await app.press('Sign in');
    // Nobody writes to a device that is not confirmed. Anna's other one agrees.
    await app.press('Compare with another device');
    await app.press('They are the same');
    await app.waitFor(find.textContaining('nobody is between them'));
    await app.tap(find.widgetWithText(AppButton, 'Done').last);
    await app.press('Done');

    final marks = [
      Mark('marker', marker),
      for (final name in names) Mark(name, name),
      Mark('passphrase', passphrase),
      Mark('key', key),
      for (final MapEntry(key: name, value: id) in chats.entries)
        Mark('chat $name', id),
    ];
    void expectNothingReadable(String when) {
      expect(findWritten(marks, since), isEmpty, reason: when);
      final left = [
        for (final entry in vaultFolder.parent.listSync(recursive: true))
          if (entry is File && !entry.path.contains('/other-'))
            entry.path.substring(folder.path.length + 1),
      ];
      expect(left, contains('vault/${VaultSession.mainDatabase}'));
      for (final file in left) {
        expect(
          keptFiles.keys.any((name) => fitsKept(name, file)),
          isTrue,
          reason: '$howToList $file',
        );
        if (app.phase is Locked) {
          expect(file, isNot(matches(RegExp(r'-(wal|shm)$'))), reason: when);
        }
      }
    }

    /// Which chats the vault knows, opened as the app does it.
    Future<Set<String>> inVault() async {
      final text = await _rowsOf(app);
      return {
        for (final MapEntry(key: name, value: id) in chats.entries)
          if (text.contains(id) || text.contains('$marker $name')) name,
      };
    }

    // Nothing is here until it is chosen.
    await app.waitFor(find.text('Nothing is stored here yet'));
    expect(find.textContaining(marker), findsNothing);
    await app.lock();
    expect(await inVault(), isEmpty);
    expectNothingReadable('with no chat');
    await app.unlock();
    await app.waitFor(find.text('Nothing is stored here yet'));
    await app.press('Choose chats');
    Finder row(String name) => find.descendant(
      of: find.byType(KeptChatsDialog),
      matching: find.widgetWithText(AppPersonRow, '$marker $name'),
    );
    bool isChosen(String name) =>
        tester.widget<AppPersonRow>(row(name)).isChosen ?? false;
    await app.waitFor(row('never'));
    for (final name in ['kept', 'out']) {
      await app.tap(row(name));
      await app.waitForValue(() => isChosen(name) ? true : null);
    }
    expect(isChosen('never'), isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(KeptChatsDialog), isGone: true);

    // A little work with both, while the third one goes on elsewhere.
    for (final name in ['out', 'kept']) {
      final content = (app.phase as Unlocked).content;
      content.read(openChatProvider.notifier).open(chats[name]);
      await app.waitFor(find.byType(AppComposer));
      for (final MapEntry(key: other, value: chat) in chats.entries) {
        await ben.sendTo(chat, '$marker $other while $name');
      }
      await app.waitFor(find.text('$marker $name while $name'));
      await app.send('$marker $name from here');
      await app.waitFor(_onItsWay, isGone: true);
      expect(find.text('Not sent'), findsNothing);
      await tester.enterText(
        find.byType(EditableText).last,
        '$marker $name draft',
      );
    }
    // A lane that is hidden is read by nobody: not on the server, not on the
    // other device, and nobody else learns that it is hidden.
    final kept = chats['kept']!;
    final root = '$marker about the hut';
    await ben.sendTo(kept, root);
    for (final i in [1, 2]) {
      await ben.sendTo(kept, '$marker hut $i', inThreadOf: root);
    }
    LanesView lanes() =>
        (app.phase as Unlocked).content.read(lanesProvider(kept));
    LaneTab? hut() => lanes().tabs.elementAtOrNull(1);
    await app.waitFor(find.text('$marker hut 2'));
    await app.waitForValue(() => hut()?.unread == 0 ? true : null);
    Future<void> isUnread({required int main, required int thread}) async {
      Object? here, there;
      await app
          .waitForLater(() async {
            here = await anna.unreadIn(kept, root);
            there = await _unreadOn(token, kept);
            final wanted = (main: main, thread: thread);
            return here == wanted && there == wanted;
          })
          .onError<TimeoutException>(
            (_, _) => fail(
              'wanted main: $main, thread: $thread; '
              'the other device: $here, the server: $there',
            ),
          );
    }

    await isUnread(main: 0, thread: 0);
    await app.act(LogicalKeyboardKey.digit2);
    await app.waitFor(find.byType(AppLaneBar));
    expect(find.text('$marker hut 2'), findsNothing);
    for (final i in [3, 4]) {
      await ben.sendTo(kept, '$marker hut $i', inThreadOf: root);
    }
    await ben.sendTo(kept, '$marker beside it');
    await app.waitFor(find.text('$marker beside it'));
    await app.waitForValue(() => hut()?.unread == 2 ? true : null);
    await isUnread(main: 0, thread: 2);
    await app.send('$marker written meanwhile');
    await app.waitFor(_onItsWay, isGone: true);
    await app.scrollTo(find.text(root), -60);
    // More than fits into the window.
    final sending = Stopwatch()..start();
    for (var i = 0; i < 30; i++) {
      await ben.sendTo(kept, '$marker much later $i');
      // Somebody is there: without a key such a device locks after a minute.
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
    }
    debugPrint('sent in ${sending.elapsed.inSeconds} s');
    await app.waitFor(find.byType(AppLaneBar));
    await app.scrollTo(find.text('$marker much later 29'), 600);
    await isUnread(main: 0, thread: 2);
    // Back, but nobody has seen it yet.
    await app.act(LogicalKeyboardKey.digit0);
    await app.waitFor(find.byType(AppLaneBar), isGone: true);
    await ben.sendTo(kept, '$marker at the very end');
    await app.waitFor(find.text('$marker at the very end'));
    await isUnread(main: 0, thread: 2);
    expect(hut()!.unread, 2);
    expect(await ben.readersOf(kept, '$marker hut 4'), isEmpty);
    expect(await ben.readersOf(kept, '$marker much later 29'), isEmpty);
    await app.scrollTo(find.text('$marker hut 3'), -600);
    // Behind the title, which depends on the window, nobody has seen it.
    await app.toMiddle(find.text('$marker hut 3'));
    await app.toNewest();
    expect(find.text('$marker at the very end'), findsOneWidget);
    await isUnread(main: 0, thread: 0);
    await tester.enterText(
      find.byType(EditableText).last,
      '$marker kept draft',
    );

    expectNothingReadable('while it is used');
    await app.lock();
    expect(await inVault(), {'kept', 'out'});
    expectNothingReadable('locked');

    // One is taken out.
    await app.unlock();
    await app.waitFor(find.textContaining('$marker kept'));
    await _runAction(app, AppAction.openWorkplaceChats);
    await app.waitFor(row('out'));
    await app.tap(row('out'));
    // It has a draft, so the question says what is lost.
    await app.press('Remove anyway');
    // Its name went as well. The row comes back once the server has told it.
    await app.waitForValue(
      () => row('out').evaluate().isEmpty || isChosen('out') ? null : true,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.waitFor(find.byType(KeptChatsDialog), isGone: true);
    await ben.sendTo(chats['out']!, '$marker out too late');
    await ben.sendTo(chats['kept']!, '$marker kept at last');
    await app.waitFor(find.text('$marker kept at last'));
    expect(find.textContaining('$marker out'), findsNothing);
    await app.lock();
    expect(await inVault(), {'kept'});
    expectNothingReadable('after a chat was taken out');

    // The user ends every session from elsewhere.
    await app.unlock();
    await app.waitFor(find.textContaining('$marker kept'));
    await _call('POST', '/logout/all', token);
    await app.waitFor(find.textContaining('$marker kept'), isGone: true);
    await app.waitForValue(
      () => switch (app.phase) {
        Unlocked(:final content)
            when const {
              AccountState.ended,
              AccountState.signedOut,
            }.contains(content.read(accountProvider).state) =>
          true,
        _ => null,
      },
    );
    await app.lock();
    expect(await inVault(), isEmpty);
    final text = await _rowsOf(app);
    for (final name in names) {
      expect(text, isNot(contains(name)));
    }
    expectNothingReadable('signed out from elsewhere');

    await ben.close();
    await anna.close();
    await app.end();
    folder.deleteSync(recursive: true);
  });
}

/// Without a tree for screen readers from the start, as in the app itself.
/// [testWidgets] keeps one by default. Somebody who switches it on later then
/// gets from Flutter only what changes from there, and the desktop never shows
/// it or crashes.
void _testApp(String name, WidgetTesterCallback run, {required bool skip}) =>
    testWidgets(name, run, skip: skip, semanticsEnabled: false);

final _isRecording = find.byWidgetPredicate(
  (w) => w is AppVoiceRecorder && w.state == AppRecorderState.recording,
);

/// What stands in every recording, also where it is written as text.
final _recorded = [
  'OpusHead',
  'OpusTags',
  for (var i = 0; i < 3; i++)
    base64Encode(utf8.encode('${' ' * i}OpusHead')).substring(4, 10),
];

/// A message with the clock behind its time.
final _onItsWay = find.byWidgetPredicate(
  (w) => w is AppBubble && w.corner.sign == AppBubbleSign.waiting,
  description: 'a message on its way',
);

/// The line above the field about what waits.
final _strip = find.descendant(
  of: find.byType(AppNoticeLine),
  matching: find.textContaining('Scheduled for'),
);

final _palette = find.byWidgetPredicate((w) => w is AppPalette);

/// More than one piece of the store, with the marker all over it.
Uint8List _file(String words) => utf8.encode('$marker $words ' * 100000);

Future<Uint8List> _drawing() async {
  final recorder = PictureRecorder();
  Canvas(recorder).drawCircle(const Offset(300, 200), 150, Paint());
  final picture = recorder.endRecording();
  final image = await picture.toImage(600, 400);
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

final _primary = Platform.isMacOS
    ? LogicalKeyboardKey.metaLeft
    : LogicalKeyboardKey.controlLeft;

Future<String> _register(String prefix) async {
  final name = '$prefix-${DateTime.now().microsecondsSinceEpoch}';
  final response = await http.post(
    Uri.parse('$homeserver/_matrix/client/v3/register'),
    body: jsonEncode({
      'username': name,
      'password': password,
      'inhibit_login': true,
      'auth': {'type': 'm.login.dummy'},
    }),
  );
  expect(response.statusCode, 200);
  return name;
}

var _sideDoors = 0;

/// The same app without a screen, for somebody else or on another device.
Future<TestPerson> _sideDoor(String name) async {
  final key = await testKey();
  // Without the name, which one run searches for in the names of files too.
  final number = _sideDoors++;
  return TestPerson.signIn(
    server: Uri.parse(homeserver),
    user: name,
    password: password,
    openDatabase: (file) =>
        EncryptedDatabase.open('${folder.path}/other-$number-$file.db', key),
    loadLibrary: loadEncryptionLibrary,
  );
}

Future<Map<String, Object?>> _call(
  String method,
  String path, [
  String? token,
  Object? body,
]) async {
  final request =
      http.Request(method, Uri.parse('$homeserver/_matrix/client/v3$path'))
        ..headers.addAll({if (token != null) 'authorization': 'Bearer $token'})
        ..body = method == 'GET' ? '' : jsonEncode(body ?? {});
  final response = await http.Response.fromStream(await request.send());
  expect(response.statusCode, 200);
  return jsonDecode(response.body) as Map<String, Object?>;
}

/// Of another session, which has nothing but this.
Future<String> _tokenOf(String name) async =>
    (await _call('POST', '/login', null, {
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': name},
          'password': password,
        }))['access_token']!
        as String;

/// What the server counts as unread in a chat with one thread.
Future<({int main, int thread})> _unreadOn(String token, String chat) async {
  final filter = jsonEncode({
    'room': {
      'rooms': [chat],
      // It gives its old answer to the same question for minutes.
      'timeline': {
        'limit': 1 + _questions++ % 100,
        'unread_thread_notifications': true,
      },
    },
  });
  final sync = await _call(
    'GET',
    '/sync?filter=${Uri.encodeQueryComponent(filter)}',
    token,
  );
  final counts = ((sync['rooms']! as Map)['join'] as Map)[chat] as Map;
  int of(Object? counts) =>
      (counts as Map?)?['notification_count'] as int? ?? 0;
  final threads = counts['unread_thread_notifications'] as Map? ?? const {};
  return (
    main: of(counts['unread_notifications']),
    thread: threads.values.fold<int>(0, (sum, n) => sum + of(n)),
  );
}

var _questions = 0;

/// Every value in every database of the locked vault, opened as the app does.
Future<String> _rowsOf(_App app) async {
  final session = await app.vault.unlockWithPassphrase(passphrase);
  final text = StringBuffer();
  for (final key in keptTables.keys) {
    final name = key == 'app' ? VaultSession.mainDatabase : key;
    // Opening it would create one that is not there.
    expect(File('${vaultFolder.path}/$name').existsSync(), isTrue);
    final database = await session.openDatabase(name);
    for (final table in await database.query(
      'sqlite_master',
      where: "type = 'table' AND sql NOT LIKE 'CREATE VIRTUAL%'",
    )) {
      for (final row in await database.query('${table['name']}')) {
        text.writeln(
          '$name.${table['name']} '
          '${row.values.map((v) => v is Uint8List ? latin1.decode(v) : v)}',
        );
      }
    }
  }
  await session.lock();
  return '$text';
}

Future<void> _runAction(_App app, AppAction action) async {
  final context = app.tester.element(find.byType(AppSplit).first);
  ActionScope.registryOf(context).run(action);
  await app.tester.pump(const Duration(milliseconds: 600));
}

/// Searches every file of the vault, in both encodings a database can use.
void _expectNothingReadable(List<String> secrets) {
  // Also what lies beside the vault about the last start. A fault that nobody
  // catches can carry a message.
  onFault!(StateError('$marker fault'), StackTrace.fromString(marker));
  final record = File('${folder.path}/running');
  expect(record.readAsStringSync(), contains('StateError'));
  final files = [
    record,
    ...vaultFolder.listSync(recursive: true).whereType<File>(),
  ];
  expect(files.length, greaterThan(3));
  for (final file in files) {
    final String content;
    try {
      content = latin1.decode(file.readAsBytesSync());
    } on PathNotFoundException {
      // A busy computer can take longer to close a database than the lock
      // waits. Its helper files go only then.
      continue;
    }
    for (final secret in [marker, homeserver, password, ...secrets]) {
      final wide = String.fromCharCodes([
        for (final unit in secret.codeUnits) ...[unit, 0],
      ]);
      expect(content.contains(secret), isFalse, reason: file.path);
      expect(content.contains(wide), isFalse, reason: file.path);
    }
  }
}

/// Why players failed, for a message about a failure. Codes, no content.
final _failedPlayers = <String>[];

String _load() {
  try {
    return '${Process.runSync('uptime', []).stdout}'.trim();
  } on ProcessException {
    return 'unknown';
  }
}

final class _App {
  _App(this.tester) {
    MediaPlayer.onFailed = _failedPlayers.add;
  }

  final WidgetTester tester;
  final container = ProviderContainer(
    overrides: [
      environmentProvider.overrideWithValue(
        AppEnvironment(
          openPlayer: () =>
              AppPlayer(microphone: GeneratedVoice.new, isSilent: true),
          openVault: (prompt) => platformVault(
            vaultFolder,
            prompt,
            known: knownSchema,
            copied: copiedBefore,
            marks: markedFiles,
          ),
          startRecord: () async => StartRecord(folder),
          openMail: mailServers.isEmpty
              ? const AppEnvironment().openMail
              : RealMail(mailServers).open,
          openAccount: (profile, openDatabase, openSearchIndex) =>
              MatrixAccount.open(
                profile: profile,
                openDatabase: openDatabase,
                openSearchIndex: openSearchIndex,
                preparePicture: redrawnPicture,
                loadLibrary: loadEncryptionLibrary,
                // Only the throwaway server on this computer has no certificate.
                allowLoopbackHttp: true,
              ),
        ),
      ),
    ],
  );

  AppPhase get phase => container.read(appControllerProvider);
  AppController get _controller =>
      container.read(appControllerProvider.notifier);

  Future<void> start() async {
    // Otherwise the keyboard of the system answers as well and can put back
    // what was in a field before.
    tester.testTextInput.register();
    addTearDown(tester.testTextInput.unregister);
    // Somebody may work in other windows meanwhile. When this one is left, the
    // field loses the keyboard, and what the test types next is lost.
    SystemChannels.lifecycle.setMessageHandler((_) async => null);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const App(locale: Locale('en')),
      ),
    );
    await waitForValue(() => phase is Starting ? null : true);
  }

  /// Somebody sits here. Without it a workplace device locks after a minute,
  /// as it should, and on a busy computer some steps take longer.
  void moves() {
    if (phase is Unlocked) _controller.used();
  }

  Future<T> waitForValue<T extends Object>(T? Function() probe) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (true) {
      final value = probe();
      if (value != null) return value;
      moves();
      if (DateTime.now().isAfter(end)) {
        fail(
          'waited too long, on the screen: ${[for (final text in tester.widgetList<Text>(find.byType(Text))) text.data]}\n'
          'players that failed: $_failedPlayers\nload: ${_load()}',
        );
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  /// The same for what others say, such as the server.
  Future<void> waitForLater(Future<bool> Function() probe) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (!await probe()) {
      if (DateTime.now().isAfter(end)) {
        throw TimeoutException('waited too long');
      }
      moves();
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// The chat of the two, beside the one on the screen.
  Future<ChatTimeline> openChat() {
    final account = (phase as Unlocked).content.read(accountProvider);
    final chat = account.chats.firstWhere((c) => c.name != '$marker group');
    return account.openTimeline(chat.id);
  }

  Future<Uint8List> waitForFile(Future<Uint8List?> Function() load) async {
    final end = DateTime.now().add(const Duration(seconds: 60));
    while (DateTime.now().isBefore(end)) {
      if (await load() case final file?) return file;
      moves();
      await tester.pump(const Duration(milliseconds: 100));
    }
    fail('the message with the file did not come');
  }

  /// Turns the wheel until a message of the open chat is there.
  Future<void> scrollTo(Finder message, double by) => waitForValue(() {
    if (message.evaluate().isNotEmpty) return true;
    _turnWheel(by);
    return null;
  });

  /// Turns the wheel until a message that is there stands in the middle.
  Future<void> toMiddle(Finder message) => waitForValue(() {
    final middle = tester.getCenter(find.byType(AppTimelineView)).dy;
    final way = tester.getCenter(message).dy - middle;
    if (way.abs() < 60) return true;
    _turnWheel(way);
    return null;
  });

  /// Turns the wheel to the end of the chat, where it counts as read.
  Future<void> toNewest() => waitForValue(() {
    final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
    if (view.controller!.isAtNewest) return true;
    _turnWheel(600);
    return null;
  });

  void _turnWheel(double by) {
    final center = tester.getCenter(find.byType(AppTimelineView));
    // Without the source it counts as a mouse of the system, which a test does
    // not let through.
    tester.binding.handlePointerEventForSource(
      PointerScrollEvent(position: center, scrollDelta: Offset(0, by)),
      source: TestBindingEventSource.test,
    );
  }

  Future<void> waitFor(Finder finder, {bool isGone = false}) =>
      waitForValue(() => finder.evaluate().isEmpty == isGone ? true : null);

  /// The button of a sheet lies above its text. Where that has to be read
  /// first, the button is at its end, below a small window.
  Future<void> _reach(Finder finder) async {
    final target = finder.evaluate().single;
    final sheet = target.findAncestorWidgetOfExactType<AppSheet>();
    if (sheet == null ||
        !sheet.pages.last.isReadFirst ||
        Scrollable.maybeOf(target) != null) {
      return;
    }
    for (final part in tester.stateList<ScrollableState>(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Scrollable),
      ),
    )) {
      if (part.widget.axis == Axis.vertical &&
          part.context.findAncestorWidgetOfExactType<EditableText>() == null) {
        part.position.jumpTo(part.position.maxScrollExtent);
      }
    }
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// On the first page about the account.
  Future<void> useProvider(String address) async {
    await tap(
      find.descendant(
        of: find.byType(AppCornerSetting),
        matching: find.byType(AppPressable),
      ),
    );
    await waitFor(find.text('Another provider'));
    await tester.enterText(find.byType(EditableText), address);
    await press('Use this one');
    await waitFor(find.text('Your account'));
  }

  /// Both pages of a new passphrase.
  Future<void> choosePassphrase() async {
    for (final page in ['Choose a passphrase', 'Once more, to be safe']) {
      await waitFor(find.text(page));
      await tester.enterText(find.byType(EditableText).last, passphrase);
      await press('Continue');
    }
  }

  Future<void> tap(Finder finder) async {
    await waitFor(finder);
    // Until moving things have come to rest.
    await tester.pump(const Duration(milliseconds: 600));
    await _reach(finder.first);
    await tester.ensureVisible(finder.first);
    await tester.tap(finder.first);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> shortcut(LogicalKeyboardKey key, {bool shift = false}) async {
    await tester.sendKeyDownEvent(_primary);
    if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(key);
    if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(_primary);
    await tester.pump();
  }

  bool? canRun(AppAction action) =>
      ActionScope.registryOf(tester.element(find.byType(AppSplit).first))
          .canRun(action)
      ? true
      : null;

  /// The first words of what has the keyboard.
  String? get focusedText {
    final at = FocusManager.instance.primaryFocus?.context;
    if (at == null) return null;
    final texts = find.descendant(
      of: find.byElementPredicate((e) => e == at),
      matching: find.byType(Text),
    );
    return tester.widgetList<Text>(texts).firstOrNull?.data;
  }

  /// Presses Tab until the keyboard is at a [T] that [fits].
  Future<void> tabTo<T extends Widget>(bool Function(T widget) fits) async {
    for (var i = 0; i < 60; i++) {
      final at = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<T>();
      if (at != null && fits(at)) return;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump(const Duration(milliseconds: 50));
    }
    fail('the keyboard does not get there');
  }

  /// A key for an action with messages: Option writes characters on a Mac.
  Future<void> act(LogicalKeyboardKey key) => _hold([
    LogicalKeyboardKey.altLeft,
    if (Platform.isMacOS) LogicalKeyboardKey.metaLeft,
  ], key);

  /// Keeps the open chat at the top.
  Future<void> keepAtTop() => _hold([
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.shiftLeft,
    if (Platform.isMacOS) LogicalKeyboardKey.metaLeft,
  ], LogicalKeyboardKey.keyU);

  /// The names of the chats at the top, in their order.
  List<String?> get pinned => [
    for (final chat in (phase as Unlocked).content.read(pinnedChatsProvider))
      chat.name,
  ];

  Future<void> step(LogicalKeyboardKey key) =>
      _hold([LogicalKeyboardKey.altLeft], key);

  Future<void> _hold(
    List<LogicalKeyboardKey> held,
    LogicalKeyboardKey key,
  ) async {
    for (final k in held) {
      await tester.sendKeyDownEvent(k);
    }
    await tester.sendKeyEvent(key);
    for (final k in held.reversed) {
      await tester.sendKeyUpEvent(k);
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));

  /// Into the field of [place], once it is there.
  Future<void> type(Finder place, String text) async {
    final field = find.descendant(
      of: place,
      matching: find.byType(EditableText),
    );
    await waitFor(field);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> send(String text) async {
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await waitFor(find.text(text));
    await tester.pump(const Duration(milliseconds: 200));
  }

  Future<void> unlock() async {
    await tester.enterText(find.byType(EditableText), passphrase);
    await press('Unlock');
    await waitForValue(() => phase is Unlocked ? true : null);
  }

  Vault get vault => _controller.vault;

  Future<void> lock() async {
    unawaited(_controller.lock());
    await closed();
    await waitFor(find.text('Unlock'));
  }

  // Mail

  Finder _mailField(String label) => find.descendant(
    of: find.byWidgetPredicate((w) => w is AppTextField && w.label == label),
    matching: find.byType(EditableText),
  );

  /// Opens the one conversation by mail, and the chat that was open once [look]
  /// is done.
  Future<void> _inMail(Future<void> Function() look) async {
    final open = (phase as Unlocked).content.read(openChatProvider.notifier);
    final before = (phase as Unlocked).content.read(openChatProvider);
    // Where the window is narrow, the list is a step back.
    if (find.byType(ChatList).evaluate().isEmpty) {
      await tap(find.byType(BackCorner));
    }
    // What was searched for before stands there still, and no mail has it.
    final search = find.descendant(
      of: find.byType(AppSearchField),
      matching: find.byType(EditableText),
    );
    if (tester.widget<EditableText>(search).controller.text.isNotEmpty) {
      await tester.enterText(search, '');
    }
    await tap(find.byType(MailTile).hitTestable());
    await look();
    open.open(before);
    await waitFor(find.text('$marker draft'));
  }

  Finder _onCard(String text) => find.descendant(
    of: find.byType(AppMailCard),
    matching: find.textContaining(text, findRichText: true),
  );

  /// Adds an account with the servers of the test, reads the mail that waits
  /// there and answers it. Returns the address, which nobody may find in a file.
  /// Null without servers.
  Future<String?> beginMail() async {
    if (mailServers.isEmpty) return null;
    final mail = RealMail(mailServers);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final (me, other) = ('anna$stamp@example.org', 'ben$stamp@example.org');
    await tester.runAsync(() => mail.deliver(me, other, marker));
    await _runAction(this, AppAction.openAccount);
    await tap(find.byType(MailRow));
    await waitFor(_mailField('Email address'));
    await tester.enterText(_mailField('Email address'), me);
    await tester.enterText(_mailField('Password'), mail.password);
    await press('Sign in');
    await press('Enter the servers');
    await waitFor(_mailField('Server for receiving (IMAP)'));
    await tester.enterText(
      _mailField('Server for receiving (IMAP)'),
      mail.incoming,
    );
    await tester.enterText(
      _mailField('Server for sending (SMTP)'),
      mail.outgoing,
    );
    await tap(find.widgetWithText(AppButton, 'Sign in').last);
    await waitFor(
      find.descendant(
        of: find.byType(MailAccountsDialog),
        matching: find.text('Connected'),
      ),
    );
    // One page lies behind the other.
    for (var i = 0; find.byType(AppDialog).evaluate().isNotEmpty; i++) {
      if (i == 200) fail('the dialog stays open');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _inMail(() async {
      await waitFor(_onCard('$marker by mail'));
      await press('Answer');
      await waitFor(find.byType(AppMailBar));
      await tester.enterText(
        find.descendant(
          of: find.byType(AppComposer),
          matching: find.byType(EditableText),
        ),
        '$marker answered',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitFor(_onCard('$marker answered'));
      await waitForValue(
        () =>
            tester
                .widgetList<AppMailCard>(find.byType(AppMailCard))
                .every((card) => !card.isPending)
            ? true
            : null,
      );
      expect(find.text('Not sent'), findsNothing);
      await waitForLater(() => mail.hasOne(other, '$marker answered'));
    });
    return me;
  }

  /// What [beginMail] has left is there after the restart.
  Future<void> findMail() async {
    if (mailServers.isEmpty) return;
    await _inMail(() async {
      await waitFor(_onCard('$marker by mail'));
      await waitFor(_onCard('$marker answered'));
    });
  }

  Future<void> closed() async {
    var isClosed = false;
    unawaited(_controller.closed.whenComplete(() => isClosed = true));
    await waitForValue(() => isClosed ? true : null);
  }

  Future<void> end() async {
    unawaited(_controller.lock());
    await closed();
    await _stopReading();
    await _controller.vault.release();
    container.dispose();
  }

  /// A test may not leave the tree for screen readers on, and only
  /// tool/check_accessibility.swift, which reads it, can switch it off. Until
  /// then something must be in it: Flutter 3.50.2 crashes if somebody reads a
  /// tree that has become empty (flutter/flutter#195399). The app always has
  /// something in it, but an empty widget has not.
  Future<void> _stopReading() async {
    final controller = TextEditingController();
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.window,
        builder: (_, _) => AppTheme(
          settings: const AppearanceSettings(),
          child: Overlay.wrap(
            child: AppTextField(label: readUntil, controller: controller),
          ),
        ),
      ),
    );
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (tester.platformDispatcher.semanticsEnabled) {
      if (DateTime.now().isAfter(end)) {
        // Somebody else reads, or the screen is locked and shows no window.
        tester.platformDispatcher.semanticsEnabledTestValue = false;
        addTearDown(tester.platformDispatcher.clearSemanticsEnabledTestValue);
        break;
      }
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  }
}
