// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/l10n/action_labels.dart';
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/shared/chat_texts.dart';
import 'package:app/src/shared/failure_text.dart';
import 'package:app/src/sign_in/sign_in_controller.dart';
import 'package:app/src/start/data_directory.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/quiet.dart';
import 'package:app/src/start/system_links.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_account.dart';

void main() {
  test('reads servers and IDs, but no email addresses', () {
    expect(parseAddress(' example.org '), ('example.org', ''));
    expect(parseAddress('https://matrix.example.org:8448'), (
      'https://matrix.example.org:8448',
      '',
    ));
    expect(parseAddress('@anna:example.org'), ('example.org', anna));
    expect(parseAddress('@anna:localhost:8008'), (
      'localhost:8008',
      '@anna:localhost:8008',
    ));
    for (final wrong in [
      '',
      '  ',
      'anna@example.org',
      '@anna',
      '@:example.org',
      '@anna:',
      '@anna:a@b',
      '@anna:example.org/path',
      'two words',
    ]) {
      expect(parseAddress(wrong), isNull, reason: wrong);
    }
  });

  group('rows', () {
    final start = DateTime(2030, 3, 4, 23, 58);
    Message at(int minutes, {String sender = ben, Delivery? delivery}) =>
        message(
          '$minutes',
          sender: sender,
          delivery: delivery,
          time: start.add(Duration(minutes: minutes)),
        );
    List<String> marks(List<Message> newestFirst) => [
      for (final row in timelineRows(newestFirst))
        '${row.startsDay ? 'D' : ''}'
            '${row.isFirst ? 'F' : ''}${row.isLast ? 'L' : ''}',
    ];

    test('group one person within a few minutes', () {
      expect(marks([at(1), at(0)]), ['L', 'DF']);
      expect(marks([at(1, sender: mira), at(0)]), ['FL', 'DFL']);
      // The other side of midnight.
      expect(marks([at(3), at(1)]), ['DFL', 'DFL']);
      expect(marks([at(-2), at(-10)]), ['FL', 'DFL']);
      expect(marks([]), isEmpty);
    });

    test('end where something has to be explained', () {
      final failed = at(0, sender: anna, delivery: Delivery.failed);
      expect(marks([at(1, sender: anna), failed]), ['FL', 'DFL']);
      final refused = at(1, sender: anna, delivery: Delivery.failed);
      expect(marks([refused, at(0, sender: anna)]), ['FL', 'DFL']);
      // What is on its way belongs to the others at once, so that nothing moves
      // when it has arrived.
      final waiting = at(1, sender: anna, delivery: Delivery.sending);
      expect(marks([waiting, at(0, sender: anna)]), ['L', 'DF']);
    });

    test('say once where the backup begins', () {
      Message by(int minutes, Protection protection, {String sender = ben}) =>
          message(
            '$minutes',
            sender: sender,
            protection: protection,
            time: DateTime(2030, 3, 4, 9).add(Duration(minutes: minutes)),
          );
      const known = Protection.confirmed, kept = Protection.restored;
      List<String> oldest(List<Message> talk) => [
        for (final row in timelineRows([...talk.reversed]).reversed)
          '${row.startsBackup ? 'B' : ''}${row.isLoneBackup ? 'A' : ''}'
              '${row.isFirst ? 'F' : ''}${row.isLast ? 'L' : ''}',
      ];
      expect(oldest([by(0, known), by(1, kept), by(2, kept), by(3, known)]), [
        'FL',
        'BF',
        '',
        'L',
      ]);
      // Nobody knows yet what came before.
      expect(oldest([by(0, kept), by(1, kept)]), ['F', 'L']);
      // Where people change over one after the other, one line is enough, and the
      // message says it itself.
      expect(
        oldest([
          by(0, known),
          by(9, kept, sender: mira),
          by(18, known),
          by(27, kept, sender: mira),
        ]),
        ['FL', 'BFL', 'FL', 'AFL'],
      );
      // Also beside another one of the same person.
      expect(
        oldest([
          by(0, known),
          by(1, kept),
          by(2, known),
          by(3, kept),
          by(4, kept),
          by(5, known),
        ]),
        ['FL', 'BF', 'L', 'AF', 'AL', 'FL'],
      );
      // After more than a day without any it is said again.
      expect(oldest([by(0, kept), by(9, known), by(1500, kept)]), [
        'FL',
        'FL',
        'BFL',
      ]);
      // A doubt about the sender still ends a block.
      expect(oldest([by(0, known), by(1, Protection.unconfirmed)]), [
        'FL',
        'FL',
      ]);
    });
  });

  test('finds the folder from the permanent ID alone', () {
    const id = PermanentIds.dataDirectory;
    expect(
      vaultPath('linux', {'HOME': '/some/one'}),
      '/some/one/.local/share/$id/vault',
    );
    expect(
      vaultPath('linux', {'HOME': '/some/one', 'XDG_DATA_HOME': '/data'}),
      '/data/$id/vault',
    );
    expect(
      vaultPath('linux', {'HOME': '/some/one', 'XDG_DATA_HOME': 'relative'}),
      '/some/one/.local/share/$id/vault',
    );
    expect(
      vaultPath('windows', {'LOCALAPPDATA': r'C:\some\one'}),
      '${r'C:\some\one'}\\$id\\vault',
    );
    expect(
      vaultPath('macos', {}, systemFolder: '/Library/x'),
      '/Library/x/$id/vault',
    );
    expect(() => vaultPath('macos', {}), throwsStateError);
  });

  test('names the session without details of the computer', () {
    expect(deviceName('macos'), endsWith(', macOS'));
    expect(deviceName('linux'), endsWith(', Linux'));
  });

  test('keeps foreign names from turning the words around them', () {
    expect(foreignName('Ben'), '\u2068Ben\u2069');
    expect(foreignName('a\u202Eb\nc\u2069d'), '\u2068ab cd\u2069');
    final long = '@${'a' * 200}:example.org';
    expect(foreignId(long), '\u2068$long\u2069', reason: 'the end counts');
  });

  test('cleans each name before it joins them', () {
    final texts = lookupAppLocalizations(const Locale('en'));
    // An override that stays open would turn the second name around.
    expect(
      texts.chatName(chat('a', people: ['\u202Eevil', '\u200B\u2800', 'Ben'])),
      '\u2068evil\u2069, \u2068Ben\u2069',
    );
    expect(texts.chatName(chat('a', name: '\u2800', people: ['Ben'])), 'Ben');
    expect(
      texts.chatName(chat('a', name: '\u200B', people: [''])),
      texts.chatNameless,
    );
  });

  test('says that a chat is empty only once that is known', () {
    Chat empty({required bool isLastUnknown}) => Chat(
      id: 'a',
      name: null,
      people: const ['Ben'],
      isDirect: true,
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
      isLastUnknown: isLastUnknown,
    );
    for (final (locale, none, unknown) in [
      ('en', 'No messages yet.', 'The last message is not loaded yet.'),
      (
        'de',
        'Noch keine Nachrichten.',
        'Die letzte Nachricht ist noch nicht geladen.',
      ),
    ]) {
      final texts = lookupAppLocalizations(Locale(locale));
      expect(texts.preview(empty(isLastUnknown: false)), none);
      expect(texts.preview(empty(isLastUnknown: true)), unknown);
    }
  });

  test('says of a closed message that it did not arrive', () {
    Chat of(Message last) => chat('ben', name: 'Ben', last: last);
    Message closed({ServiceReport? report}) => message(
      'closed',
      sender: anna,
      content: const UndecryptableContent(),
      report: report,
    );
    final texts = lookupAppLocalizations(const Locale('en'));
    expect(texts.preview(of(closed())), 'Cannot be read here');
    expect(
      texts.preview(
        of(closed(report: const ServiceReport(ServiceAnswer.refused))),
      ),
      'Did not arrive: Cannot be read here',
    );
  });

  test('tells people with the same name apart', () {
    final texts = lookupAppLocalizations(const Locale('en'));
    expect(texts.sender(message('x')), '\u2068Ben\u2069');
    expect(
      texts.sender(message('x', isNameShared: true)),
      '\u2068Ben\u2069 (\u2068$ben\u2069)',
    );
    expect(texts.sender(message('x', name: '\u200B')), '\u2068$ben\u2069');
    final group = chat('a', isDirect: false);
    expect(texts.nameInBubble(group, message('x')).id, isNull);
    // Whoever calls themselves "You" is not the user.
    for (final name in ['You', 'y\u200Bou', 'YOU ']) {
      final sender = message('x', name: name);
      expect(texts.sender(sender), contains(ben));
      expect(texts.nameInBubble(group, sender).id, contains(ben));
    }
    // Nothing that a name can hold makes a second line, a time or a sign of it.
    final shown = texts.nameInBubble(
      group,
      message('x', name: 'Ben\n5:45 PM\u2028\u202E✓\u0000'),
    );
    expect(shown.name, '\u2068Ben 5:45 PM ✓\u2069');
    // An ID in the name of somebody else is no name, and only the own one is
    // left. Both of its ends stay, however long it is.
    for (final name in ['@anna:example.org', '', '\u2800\u200B']) {
      final nameless = texts.nameInBubble(group, message('x', name: name));
      expect((nameless.name, nameless.id), ('', '\u2068$ben\u2069'));
    }
    final long = '@ben${'n' * 180}:evil.example.net';
    expect(
      texts
          .nameInBubble(
            group,
            Message(
              id: 'x',
              senderId: long,
              senderName: 'Ben',
              isNameShared: true,
              time: DateTime(2026),
              content: const TextContent('x'),
              protection: Protection.confirmed,
            ),
          )
          .id,
      allOf(
        startsWith('\u2068@…nnnn'),
        contains(':evil.example.net'),
        hasLength(lessThan(60)),
      ),
    );
  });

  group('links', () {
    List<String> found(String text) => [
      for (final link in linksIn(text)) text.substring(link.start, link.end),
    ];

    test('end before the punctuation around them', () {
      expect(found('See https://example.org/a_(b), or (http://b.example/).'), [
        'https://example.org/a_(b)',
        'http://b.example/',
      ]);
      expect(found('„https://example.org/ä?q=1“'), hasLength(1));
      expect(found('https://a.example\nhttps://b.example!'), [
        'https://a.example',
        'https://b.example',
      ]);
    });

    test('are only complete addresses of the web', () {
      expect(found('example.org file:///etc javascript:alert(1)'), isEmpty);
      expect(found('https:// xhttps://example.org'), isEmpty);
      expect(found('https://a.example\u202Egro.elgoog'), ['https://a.example']);
    });

    test('are also Matrix links, but nothing else of that kind', () {
      expect(
        found('Come to matrix:r/garden:example.org, or matrix:u/ben:b.org!'),
        ['matrix:r/garden:example.org', 'matrix:u/ben:b.org'],
      );
      expect(found('the matrix: it matrix:x/y matrix://a/u/b'), isEmpty);
    });

    test('name the server that is really asked', () {
      final link = linksIn('https://bank.example@evil.example/login').single;
      expect(link.address.host, 'evil.example');
    });
  });

  test('formats a recovery key while it is typed', () {
    TextEditingValue typed(String text, [int? at]) =>
        AppKeyFormatter().formatEditUpdate(
          TextEditingValue.empty,
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: at ?? text.length),
          ),
        );
    expect(typed('abcd').text, 'ABCD');
    expect(typed('abcde').text, 'ABCD-E');
    expect(typed('abcde').selection.baseOffset, 6);
    expect(typed('ab cd-ef', 2).selection.baseOffset, 2);
    expect(typed('').text, '');
    final tooLong = 'a' * 53;
    expect(typed(tooLong).text, tooLong);
  });

  group('links from other apps', () {
    const channel = MethodChannel('app/links');
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('one that waited and one that comes later', () async {
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'take' ? 'matrix:u/ben:b.org' : null,
      );
      final links = SystemLinks();
      await pumpEventQueue();
      expect(links.take(), 'matrix:u/ben:b.org');
      expect(links.take(), isNull);
      Future<void> send(Object? link) => messenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(MethodCall('open', link)),
        (_) {},
      );
      await send('matrix:u/mira:b.org');
      expect(links.take(), 'matrix:u/mira:b.org');
      await send('matrix:u/${'a' * 3000}:b.org');
      await send(7);
      expect(links.take(), isNull);
    });

    test('a system without them', () async {
      final links = SystemLinks();
      await pumpEventQueue();
      expect(links.value, isNull);
    });
  });

  group('local store', () {
    late Database database;
    setUp(
      () async => database = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false),
      ),
    );
    tearDown(() => database.close());

    test('remembers values and removes empty ones', () async {
      final store = await LocalStore.open(database);
      store['draft:a'] = 'hello';
      store['draft:b'] = 'other';
      store['open_chat'] = 'a';
      await store.flush();
      store['draft:a'] = '';
      await store.close();
      expect(store['open_chat'], isNull, reason: 'forgotten after closing');
      store['open_chat'] = 'late';
      await store.flush();

      final again = await LocalStore.open(database);
      expect(again['draft:a'], isNull);
      expect(again['draft:b'], 'other');
      expect(again['open_chat'], 'a');
      expect(again.all('draft:'), ['other']);
      await again.close();
    });

    test('ends with the account it belongs to', () async {
      final store = await LocalStore.open(database);
      store.belongTo(anna);
      store['draft:a'] = 'hello';
      store.belongTo(anna);
      expect(store['draft:a'], 'hello');
      await store.close();

      final again = await LocalStore.open(database);
      again.belongTo(anna);
      expect(again['draft:a'], 'hello');
      again.belongTo(ben);
      expect(again['draft:a'], isNull);
      again['draft:a'] = 'of Ben';
      again.belongTo(null);
      await again.close();
      expect((await LocalStore.open(database))['draft:a'], isNull);
    });

    test('tries again after a failure', () async {
      final store = await LocalStore.open(database);
      await database.execute('ALTER TABLE local RENAME TO away');
      store['voice_speed'] = '1';
      await store.flush();
      await database.execute('ALTER TABLE away RENAME TO local');
      await store.flush();
      expect((await LocalStore.open(database))['voice_speed'], '1');
    });
  });

  test('prints codes and nothing else', () async {
    final printed = <String>[];
    final (oldError, oldBuilder, oldPrint) = (
      FlutterError.onError,
      ErrorWidget.builder,
      debugPrint,
    );
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    final oldPlatform = binding.platformDispatcher.onError;
    await runZoned(
      () async {
        silenceErrors();
        debugPrint('a secret');
        FlutterError.reportError(
          const FlutterErrorDetails(exception: 'a secret'),
        );
        expect(
          PlatformDispatcher.instance.onError!('a secret', StackTrace.empty),
          isTrue,
        );
        expect(
          ErrorWidget.builder(const FlutterErrorDetails(exception: 'a secret')),
          isA<SizedBox>(),
        );
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    FlutterError.onError = oldError;
    ErrorWidget.builder = oldBuilder;
    debugPrint = oldPrint;
    PlatformDispatcher.instance.onError = oldPlatform;
    // The codes go to the root zone, past every other one.
    expect(printed, isEmpty);
  });

  test('a language that nobody has translated falls back to English', () {
    Locale chosen(List<Locale> wanted) =>
        basicLocaleListResolution(wanted, AppLocalizations.supportedLocales);
    expect(chosen(const [Locale('fr')]), const Locale('en'));
    expect(
      chosen(const [Locale('fr'), Locale('de', 'AT')]),
      const Locale('de'),
    );
  });

  for (final locale in AppLocalizations.supportedLocales) {
    test('has words for everything in $locale', () {
      final texts = lookupAppLocalizations(locale);
      final failures = {
        for (final failure in AccountFailure.values)
          if (failure != AccountFailure.wrongState) texts.failure(failure),
      };
      expect(failures, hasLength(AccountFailure.values.length - 1));
      expect(texts.chatName(null), texts.chatNameless);
      expect(
        texts.chatName(chat('a', name: ' ', people: ['A', 'B'])),
        '\u2068A\u2069, \u2068B\u2069',
      );
      for (final onApple in [true, false]) {
        for (final action in AppAction.values) {
          expect(
            texts
                .keys(action.defaultCombo(isApple: onApple), onApple: onApple)
                .join(),
            isNot(contains('primary')),
          );
        }
      }
      expect(texts.keys(null, onApple: true), isEmpty);
    });

    test('names days in $locale', () async {
      await AppLocalizations.localizationsDelegates[1].load(locale);
      final texts = lookupAppLocalizations(locale);
      final now = DateTime(2030, 3, 4, 0, 5);
      String day(int days) => texts.day(DateTime(2030, 3, 4 - days, 23), now);
      expect(day(0), texts.today);
      expect(day(1), texts.yesterday);
      expect(day(3), locale.languageCode == 'de' ? 'Freitag' : 'Friday');
      expect(day(20), isNot(contains('2030')));
      expect(day(90), contains('2029'));

      final isGerman = locale.languageCode == 'de';
      final (last, before) = (DateTime(2029, 10, 30), DateTime(2028, 10, 30));
      expect(texts.listDate(last, now), isGerman ? '30. Okt.' : 'Oct 30');
      expect(texts.listDate(before, now), isGerman ? '10/2028' : '10/2028');
      expect(texts.listTimeSpoken(last, now), contains('2029'));
      expect(texts.listTimeSpoken(DateTime(2030, 3, 4), now), isNull);
    });
  }
}
