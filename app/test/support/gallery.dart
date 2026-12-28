// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The pictures of the app in docs/screenshots, see tool/screenshots.sh.
import 'dart:convert';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_tester.dart';
import 'fake_sound.dart';
import 'story.dart';

/// The headings of the gallery, in their order.
enum Topic {
  chats('Chats'),
  conversation('A conversation'),
  threads('Threads as lanes'),
  finding('Finding things'),
  people('People and groups'),
  safety('Private by default'),
  settings('Your way');

  const Topic(this.title);
  final String title;
}

/// Where a picture is taken.
final class Place {
  const Place._(
    this.device, {
    required this.size,
    required this.ratio,
    required this.platform,
    this.safe = EdgeInsets.zero,
    this.isDark = false,
    this.isGerman = false,
  });

  final String device;
  final Size size;
  final double ratio;
  final TargetPlatform platform;
  final EdgeInsets safe;
  final bool isDark;
  final bool isGerman;

  Place _with({bool? isDark, bool? isGerman}) => Place._(
    device,
    size: size,
    ratio: ratio,
    platform: platform,
    safe: safe,
    isDark: isDark ?? this.isDark,
    isGerman: isGerman ?? this.isGerman,
  );

  Place get dark => _with(isDark: true);
  Place get german => _with(isGerman: true);
  bool get isPhone => device == 'phone';

  /// The end of the file name.
  String get name =>
      [device, if (isDark) 'dark', if (isGerman) 'german'].join('-');
}

const onPhone = Place._(
  'phone',
  size: Size(393, 852),
  ratio: 3,
  platform: TargetPlatform.iOS,
  safe: EdgeInsets.only(top: 59, bottom: 34),
);
const onTablet = Place._(
  'tablet',
  size: Size(1194, 834),
  ratio: 2,
  platform: TargetPlatform.iOS,
  safe: EdgeInsets.only(top: 24, bottom: 20),
);
const onComputer = Place._(
  'computer',
  size: Size(1280, 800),
  ratio: 2,
  platform: TargetPlatform.macOS,
);

/// The app in the middle of the story.
final class Gallery {
  Gallery._(this.app, this.story, this.place)
    : texts = lookupAppLocalizations(Locale(place.isGerman ? 'de' : 'en'));

  final AppTester app;
  final Story story;
  final Place place;
  final AppLocalizations texts;
  WidgetTester get tester => app.tester;
  FakeSound get sound => app.sound!;

  ProviderContainer get content => (app.phase as Unlocked).content;

  /// Shows the chat with [id], one of the names in [Story].
  Future<void> open(String id) async {
    content.read(openChatProvider.notifier).open(id);
    await settle();
  }

  /// As with its shortcut.
  Future<void> run(AppAction action) async {
    ActionScope.registryOf(tester.element(find.byType(AppSplit))).run(action);
    await settle();
  }

  Future<void> tap(Finder finder) async {
    await app.tap(finder);
    await settle();
  }

  /// With a long press, or the other button of the mouse.
  Future<void> openMenu(Finder finder) async {
    place.platform == TargetPlatform.macOS
        ? await tester.tap(finder, buttons: 2)
        : await tester.longPress(finder);
    await settle();
  }

  Future<void> type(Finder field, String text) async {
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)).last,
      text,
    );
    await settle();
  }

  /// Scrolls the conversation back until [message] stands at [height] of the
  /// screen, from 0 at the top to 1.
  Future<void> scrollTo(Finder message, {double height = 0.5}) async {
    final list = find.byType(AppTimelineView);
    for (var i = 0; message.evaluate().isEmpty; i++) {
      if (i > 60) fail('$message is not in this chat');
      await tester.drag(list, const Offset(0, 160));
      await tester.pump();
    }
    for (var i = 0; i < 9; i++) {
      final way =
          place.size.height * height - tester.getCenter(message.first).dy;
      if (way.abs() < 1) break;
      // Without a swing at the end. The first pixels only begin the drag.
      final finger = await tester.startGesture(tester.getCenter(list));
      await finger.moveBy(Offset(0, 20 * way.sign));
      await finger.moveBy(Offset(0, way.clamp(-300, 300)));
      await tester.pump(const Duration(milliseconds: 300));
      await finger.up();
      await tester.pump(const Duration(milliseconds: 300));
    }
    await settle();
  }

  /// Lets pictures come and every motion end. They are opened outside the time
  /// of a test.
  Future<void> settle() async {
    bool isComing() => find
        .byType(AppAvatar)
        .evaluate()
        .any((avatar) => (avatar.widget as AppAvatar).isComing);
    for (var i = 0; i < 12 || i < 400 && isComing(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await app.settle();
  }
}

/// The emoji that the font of the gallery has.
final Set<int> _emoji = () {
  final font = ByteData.sublistView(
    File('../tool/fonts/Emoji.ttf').readAsBytesSync(),
  );
  // The table "cmap", as tool/generate_emoji_font.py writes it.
  for (var row = 12; ; row += 16) {
    if (font.getUint32(row) != 0x636D6170) continue;
    final at = font.getUint32(row + 8) + 12;
    return {
      for (var i = 0; i < font.getUint32(at + 12); i++)
        font.getUint32(at + 16 + 12 * i),
    };
  }
}();
final _symbol = RegExp(
  '[\u{1F300}-\u{1FAFF}\u2600-\u26FF]|.\uFE0F',
  unicode: true,
);

/// Without this, a box would stand in the picture.
void _expectEmoji() {
  final missing = {
    for (final text in find.byType(RichText).evaluate())
      for (final match in _symbol.allMatches(
        (text.widget as RichText).text.toPlainText(),
      ))
        if (!_emoji.contains(match[0]!.runes.first)) match[0],
  };
  expect(missing, isEmpty, reason: 'add them to tool/generate_emoji_font.py');
}

var _count = 0;

/// Takes a picture named [name] in every one of [places], after [act] has
/// brought the app there. [says] is one plain sentence for the gallery.
///
/// [prepare] changes what is there before the app starts, and with [isLocked]
/// it stays closed. With [hasFaceId] the device knows its owner and did not
/// see them yet.
void picture(
  String name,
  Topic topic,
  String says, {
  required List<Place> places,
  Future<void> Function(Gallery at)? act,
  void Function(AppTester app, Story story)? prepare,
  bool isLocked = false,
  bool hasVault = true,
  bool hasFaceId = false,
}) {
  final order = _count++;
  final folder = Platform.environment['GALLERY'];
  // Without the script, once is enough to see that everything is still there.
  for (final (i, place) in (folder == null ? places.take(1) : places).indexed) {
    testWidgets(
      '$name ${place.name}',
      variant: TargetPlatformVariant.only(place.platform),
      (tester) async {
        otherClock = () => storyNow;
        addTearDown(() => otherClock = null);
        final app = await AppTester.create(tester);
        // As on a real one, which closes the vault when the app is left.
        app.suspendsInBackground = place.isPhone;
        if (hasFaceId) {
          app.deviceKeys = TestDeviceKeys();
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('app/biometry'),
            (_) async => 'face',
          );
        }
        if (hasVault) await app.createVault(deviceSlot: hasFaceId);
        app.deviceKeys?.refuses = true;
        final story = (await tester.runAsync(
          () => Story.tell(isGerman: place.isGerman),
        ))!;
        app
          ..account = story.account
          ..clock = (() => storyNow)
          ..sound = FakeSound(tester);
        prepare?.call(app, story);
        await app.start(
          locale: Locale(place.isGerman ? 'de' : 'en'),
          size: place.size,
          pixelRatio: place.ratio,
          safe: place.safe,
          brightness: place.isDark ? Brightness.dark : Brightness.light,
        );
        if (!isLocked) await app.unlock();
        final gallery = Gallery._(app, story, place);
        await gallery.settle();
        await act?.call(gallery);
        await gallery.settle();
        expect(tester.takeException(), isNull);
        _expectEmoji();
        // A cursor stands on the first letter of an empty field.
        FocusManager.instance.primaryFocus?.unfocus();
        await gallery.settle();
        if (folder == null) return;
        final file = '$name-${place.name}';
        await app.picture(file, into: folder, isCut: true);
        File('$folder/$file.json').writeAsStringSync(
          jsonEncode({
            'order': order,
            'placeOrder': i,
            'topicOrder': topic.index,
            'topic': topic.title,
            'name': name,
            'says': says,
            'place': [
              place.device,
              if (place.isDark) 'dark',
              if (place.isGerman) 'German',
            ].join(', '),
          }),
        );
      },
    );
  }
}
