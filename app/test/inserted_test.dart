// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/media/chosen_files.dart';
import 'package:app/src/media/recording.dart';
import 'package:app/src/media/send_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_sound.dart';
import 'support/media_chat.dart';
import 'support/sample_pictures.dart';

extension on AppTester {
  ProviderContainer get content => (phase as Unlocked).content;
}

/// Counts who wants to ask the network.
final class _NoNetwork extends HttpOverrides {
  var asked = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    asked++;
    throw StateError('Nothing may be asked');
  }
}

const _address = 'https://example.org/cat.gif';

Uint8List _bytes(List<Object> parts) => Uint8List.fromList([
  for (final part in parts)
    ...switch (part) {
      final String text => text.codeUnits,
      final int byte => [byte],
      _ => part as List<int>,
    },
]);

/// The PNG [still] as one that moves: two frames, both the same.
Uint8List _movingPng(Uint8List still) {
  List<int> four(int n) => [
    n >> 24 & 255,
    n >> 16 & 255,
    n >> 8 & 255,
    n & 255,
  ];
  int check(List<int> bytes) {
    var c = 0xFFFFFFFF;
    for (final byte in bytes) {
      c ^= byte;
      for (var i = 0; i < 8; i++) {
        c = c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
    }
    return c ^ 0xFFFFFFFF;
  }

  List<int> chunk(String type, List<int> data) {
    final body = [...type.codeUnits, ...data];
    return [...four(data.length), ...body, ...four(check(body))];
  }

  final chunks = <(String, List<int>)>[];
  for (var at = 8; at < still.length;) {
    final length = ByteData.sublistView(still, at, at + 4).getUint32(0);
    chunks.add((
      ascii.decode(still.sublist(at + 4, at + 8)),
      still.sublist(at + 8, at + 8 + length),
    ));
    at += length + 12;
  }
  final head = chunks.firstWhere((c) => c.$1 == 'IHDR').$2;
  final size = head.sublist(0, 8);
  final data = [
    for (final (type, bytes) in chunks)
      if (type == 'IDAT') ...bytes,
  ];
  List<int> frame(int number) => chunk('fcTL', [
    ...four(number),
    ...size,
    ...four(0),
    ...four(0),
    0, 10, 0, 100, 0, 0, //
  ]);
  return Uint8List.fromList([
    ...still.sublist(0, 8),
    ...chunk('IHDR', head),
    ...chunk('acTL', [...four(2), ...four(0)]),
    ...frame(0),
    ...chunk('IDAT', data),
    ...frame(1),
    ...chunk('fdAT', [...four(2), ...data]),
    ...chunk('IEND', const []),
  ]);
}

void main() {
  late MediaChat chat;
  late _NoNetwork network;

  Future<AppTester> open(
    WidgetTester tester, {
    void Function(FakeTimeline timeline)? prepare,
  }) async {
    final before = HttpOverrides.current;
    HttpOverrides.global = network = _NoNetwork();
    addTearDown(() => HttpOverrides.global = before);
    final app = await AppTester.create(tester);
    await app.createVault();
    chat = MediaChat.of([
      (
        message: message('Hello', sender: anna),
        files: const {},
        states: const {},
      ),
    ]);
    prepare?.call(chat.timeline);
    app
      ..account = chat.account
      ..sound = FakeSound(tester);
    await app.start(size: phone);
    await app.unlock();
    await app.tap(find.text('Harz in January').first);
    return app;
  }

  final fields = find.byType(EditableText);

  /// As the engine of Android tells it, to the field that has the keyboard.
  Future<void> insert(
    AppTester app,
    List<int>? data, {
    String type = 'image/gif',
    String uri = 'content://keyboard/1',
  }) async {
    await app.tester.showKeyboard(fields.last);
    await app.tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.textInput.name,
      SystemChannels.textInput.codec.encodeMethodCall(
        MethodCall('TextInputClient.performAction', [
          -1,
          'TextInputAction.commitContent',
          {'mimeType': type, 'data': data, 'uri': uri},
        ]),
      ),
      (_) {},
    );
    await app.pictures();
  }

  void test(String name, WidgetTesterCallback body) => testWidgets(
    name,
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      await body(tester);
      expect(network.asked, 0, reason: 'no address is ever followed');
      expect(chat.files.sent, isEmpty, reason: 'nothing goes out by itself');
    },
  );

  List<ChosenFile> waiting(AppTester app) => [
    ...?app.content.read(waitingFilesProvider).value?.files,
  ];

  test('all four kinds go to the preview, by their content', (tester) async {
    final app = await open(tester);
    final kinds = {
      // Whatever the keyboard calls it.
      'Picture.gif': movingGif(),
      'Picture.jpg': _bytes([0xFF, 0xD8, 0xFF, List.filled(20, 0)]),
      'Picture.webp': _bytes(['RIFF', 1, 2, 3, 4, 'WEBP', List.filled(9, 0)]),
      'Picture.png': _bytes([0x89, 'PNG\r\n', 0x1A, 0x0A, List.filled(9, 0)]),
    };
    for (final (i, MapEntry(:key, :value)) in kinds.entries.indexed) {
      await insert(app, value, type: 'image/png', uri: _address);
      expect(find.byType(SendDialog), findsOneWidget);
      expect(waiting(app), hasLength(i + 1));
      expect(waiting(app).last.name, key);
    }
  });

  test('anything else is not taken, whatever it is called', (tester) async {
    final app = await open(tester);
    for (final data in [
      null,
      <int>[],
      utf8.encode(_address),
      utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'),
      _bytes([0, 0, 0, 24, 'ftypheic', List.filled(20, 0)]),
      _bytes([0, 0, 0, 24, 'ftypmp42', List.filled(20, 0)]),
      _bytes(['%PDF-1.7', List.filled(20, 0)]),
    ]) {
      await insert(app, data, uri: _address);
      expect(find.byType(SendDialog), findsNothing);
      expect(
        find.textContaining('The keyboard gave no picture'),
        findsOneWidget,
      );
    }
    expect(tester.widget<EditableText>(fields.last).controller.text, isEmpty);
  });

  test('in the preview it is added, or said there', (tester) async {
    final app = await open(tester);
    await insert(app, movingGif());
    await insert(app, utf8.encode(_address), uri: _address);
    expect(find.byType(SendDialog), findsOneWidget);
    expect(find.text('A file could not be read.'), findsOneWidget);
    expect(waiting(app), hasLength(1));
  });

  testWidgets('a broken one goes only as a marked file, at most thirty', (
    tester,
  ) async {
    final app = await open(tester);
    for (var i = 0; i < 32; i++) {
      // It says that it has 65,535 pixels on each side, and ends there.
      await insert(
        app,
        _bytes(['GIF89a', List.filled(4, 255), List.filled(20, 0)]),
      );
      expect(find.byType(SendDialog), findsOneWidget);
    }
    expect(waiting(app), hasLength(30));
    expect(chat.files.sent, isEmpty);
    expect(find.textContaining('Sent unchanged'), findsOneWidget);
    await app.press('Send');
    await app.pictures(until: () => chat.files.sent.isNotEmpty);
    expect(chat.files.sent.map((f) => f.kind).toSet(), {AttachmentKind.file});
    expect(network.asked, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('not into a message that is changed', (tester) async {
    final app = await open(tester);
    await app.run(AppAction.editLastMessage);
    expect(find.text('Hello'), findsWidgets);
    await insert(app, movingGif());
    expect(find.byType(SendDialog), findsNothing);
    expect(find.textContaining('Finish the change first'), findsOneWidget);
  });

  test('not beside a recording', (tester) async {
    final app = await open(tester);
    await tester.showKeyboard(fields.last);
    final field = tester.widget<EditableText>(fields.last);
    unawaited(
      app.content.read(recordingProvider.notifier).start('g', isHeld: false),
    );
    await app.until(() => app.content.read(recordingProvider).live != null);
    // The keyboard was faster than the screen.
    field.contentInsertionConfiguration!.onContentInserted(
      KeyboardInsertedContent(
        mimeType: 'image/gif',
        uri: _address,
        data: movingGif(),
      ),
    );
    await app.pictures();
    expect(find.byType(SendDialog), findsNothing);
    expect(app.content.read(recordingProvider).live, isNotNull);
    expect(app.content.read(waitingFilesProvider).value, isNull);
  });

  testWidgets('a PNG that moves goes only as a marked file', (tester) async {
    final app = await open(tester);
    final still = (await tester.runAsync(
      () => paintedPng(Scene.lake, 20, 20),
    ))!;
    await insert(app, _movingPng(still), type: 'image/png');
    expect(find.textContaining('Sent unchanged'), findsNothing);
    await app.press('Send');
    await app.pictures(
      until: () => find.textContaining('Sent unchanged').evaluate().isNotEmpty,
    );
    // Never by itself as it is: somebody presses once more.
    expect(chat.files.sent, isEmpty);
    await app.press('Send');
    await app.pictures(until: () => chat.files.sent.isNotEmpty);
    expect(chat.files.sent.single.kind, AttachmentKind.file);
    expect(chat.files.sent.single.isCleaned, isFalse);
    expect(network.asked, 0);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('not where nobody may write any more', (tester) async {
    final app = await open(tester);
    await tester.showKeyboard(fields.last);
    final field = tester.widget<EditableText>(fields.last);
    chat.timeline.rights = const ChatRights();
    await app.settle();
    expect(find.text('You are not allowed to write here.'), findsOneWidget);
    // The keyboard was still there.
    field.contentInsertionConfiguration!.onContentInserted(
      KeyboardInsertedContent(
        mimeType: 'image/gif',
        uri: _address,
        data: movingGif(),
      ),
    );
    await app.pictures();
    expect(find.byType(SendDialog), findsNothing);
    expect(app.content.read(waitingFilesProvider).value, isNull);
  });

  test('what the service does not take is said in the preview', (tester) async {
    final app = await open(
      tester,
      prepare: (timeline) => timeline.abilities = const ChatAbilities(
        source: AbilitySource.bridge,
        service: 'Invented',
        files: {},
      ),
    );
    await insert(app, movingGif());
    expect(find.byType(SendDialog), findsOneWidget);
    expect(find.textContaining('Invented'), findsWidgets);
    final send = tester.widget<AppButton>(
      find.widgetWithText(AppButton, 'Send'),
    );
    expect(send.onPressed, isNull);
  });

  test('the menu pastes a picture also where there is no text', (tester) async {
    final app = await open(tester);
    app.files.copied = PickedFiles([
      ChosenFile.ofBytes('Picture.png', movingGif()),
    ]);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.hasStrings' ? {'value': false} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.showKeyboard(fields.last);
    tester.state<EditableTextState>(fields.last).showToolbar();
    await app.settle();
    await app.tap(find.text('Paste'));
    await app.pictures();
    expect(find.byType(SendDialog), findsOneWidget);
  });
}
