// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _around(
  Widget child, {
  TextDirection direction = TextDirection.ltr,
  double scale = 1,
  double width = 360,
  AppearanceSettings settings = const AppearanceSettings(),
}) => MediaQuery(
  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
  child: Directionality(
    textDirection: direction,
    child: AppTheme(
      settings: settings,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          child: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ),
  ),
);

RenderParagraph _paragraph(WidgetTester tester) => tester
    .renderObjectList<RenderParagraph>(
      find.descendant(
        of: find.byType(AppTextWithCorner),
        matching: find.byType(RichText),
      ),
    )
    .first;

const _texts = {
  'empty': '',
  'one letter': 'a',
  'one line': 'See you there',
  'several lines': 'The big blanket and something to drink for all of us',
  'a word without end': 'abcdefghijklmnopqrstuvwxyzabcdefghijklmnopqrstuvwxyz',
  'emoji': 'Look 🎉🎉👩‍👩‍👧',
  'only emoji': '🎉',
  'code': 'final x = {\n  "a": [1, 2],\n};',
  'a link': 'https://example.org/a/very/long/way/to/the/lake?with=things',
  'an empty line at the end': 'one\n',
  'empty lines': '\n\n',
  'Hebrew': 'שלום לכולם, ניפגש ליד האגם בשעה עשר',
  'Arabic and English': 'مرحبا hello 12:30 مرحبا بكم جميعا في البحيرة',
  'English and Arabic': 'We say مرحبا بكم',
  'spaces at the end': 'word      ',
};

void main() {
  setUpAll(() async {
    final bytes = File('../../tool/fonts/Inter.ttf').readAsBytesSync();
    await (FontLoader(
      'Inter',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  });

  Widget made(String text, {String time = '12:30 PM', String? mark}) =>
      AppTextWithCorner(
        text: Text(text, style: const TextStyle(fontSize: 15, height: 1.4)),
        corner: AppCornerText(
          AppBubbleCorner(mark: mark, time: time, sign: AppBubbleSign.sent),
          color: const Color(0xFF000000),
        ),
      );

  for (final direction in TextDirection.values) {
    for (final MapEntry(key: name, value: text) in _texts.entries) {
      testWidgets('never lies on the words: $name, ${direction.name}', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1500, 9000);
        addTearDown(tester.view.reset);
        for (final scale in [1.0, 1.3, 2.0]) {
          for (var width = 90.0; width < 420; width += 23) {
            final reason = '$width at $scale';
            await tester.pumpWidget(
              _around(
                Text(text, style: const TextStyle(fontSize: 15, height: 1.4)),
                direction: direction,
                scale: scale,
                width: width,
              ),
            );
            final alone = tester.getSize(find.byType(RichText));
            await tester.pumpWidget(
              _around(
                made(text),
                direction: direction,
                scale: scale,
                width: width,
              ),
            );
            expect(tester.takeException(), isNull, reason: reason);
            final all = tester.getRect(find.byType(AppTextWithCorner));
            final corner = tester.getRect(find.byType(AppCornerText));
            final words = _paragraph(tester);
            // The words keep their lines, whatever stands behind them.
            expect(words.size, alone, reason: reason);
            expect(all.width, lessThanOrEqualTo(width));
            expect(corner.left, greaterThanOrEqualTo(all.left - 0.01));
            expect(corner.right, lessThanOrEqualTo(all.right + 0.01));
            expect(corner.bottom, lessThanOrEqualTo(all.bottom + 0.01));
            final isRtl = direction == TextDirection.rtl;
            expect(
              isRtl ? corner.left - all.left : all.right - corner.right,
              closeTo(0, 0.01),
              reason: reason,
            );
            final at = words.localToGlobal(Offset.zero);
            final boxes = [
              for (final box in words.getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: text.length),
              ))
                if (box.right > box.left) box.toRect().shift(at),
            ];
            for (final box in boxes) {
              expect(
                box.deflate(0.5).overlaps(corner),
                isFalse,
                reason: '$reason: $box and $corner',
              );
            }
            // A line of its own only if the last one has no room.
            if (all.height > alone.height + 0.5 && boxes.isNotEmpty) {
              final low = boxes.map((b) => b.center.dy).reduce(math.max);
              final last = boxes.where((b) => (b.center.dy - low).abs() < 8);
              final used = isRtl
                  ? at.dx +
                        words.size.width -
                        last.map((b) => b.left).reduce(math.min)
                  : last.map((b) => b.right).reduce(math.max) - at.dx;
              expect(
                used + RenderTextWithCorner.gap + corner.width,
                greaterThan(width),
                reason: reason,
              );
            }
          }
        }
      });
    }
  }

  testWidgets('the sign changes and nothing moves', (tester) async {
    Future<Size> size(AppBubbleSign sign) async {
      await tester.pumpWidget(
        _around(
          AppTextWithCorner(
            text: const Text('See you there'),
            corner: AppCornerText(
              AppBubbleCorner(time: '12:30', sign: sign),
              color: const Color(0xFF000000),
            ),
          ),
        ),
      );
      return tester.getSize(find.byType(AppTextWithCorner));
    }

    final before = await size(AppBubbleSign.waiting);
    for (final sign in AppBubbleSign.values) {
      expect(await size(sign), before);
    }
  });

  testWidgets('the time stands on the line of the last words', (tester) async {
    for (final scale in [1.0, 1.3, 2.0]) {
      for (final text in [
        'See you there',
        'The big blanket and something to',
      ]) {
        await tester.pumpWidget(
          _around(
            scale: scale,
            width: 230 * scale,
            DefaultTextStyle(
              style: const TextStyle(fontFamily: 'Inter'),
              child: AppTextWithCorner(
                text: Text(
                  text,
                  style: const TextStyle(fontSize: 15, height: 1.4),
                ),
                corner: const AppCornerText(
                  AppBubbleCorner(time: '12:30', sign: AppBubbleSign.sent),
                  color: Color(0xFF000000),
                ),
              ),
            ),
          ),
        );
        double line(String text) {
          final words = tester.renderObject<RenderParagraph>(
            find.descendant(
              of: find.text(text),
              matching: find.byType(RichText),
            ),
          );
          // Of the last line, as all are equally high.
          final first = words.getDryBaseline(
            words.constraints,
            TextBaseline.alphabetic,
          )!;
          final lines =
              (words.size.height /
                      words.getFullHeightForCaret(
                        const TextPosition(offset: 0),
                      ))
                  .round();
          final one = words.size.height / math.max(1, lines);
          return words
              .localToGlobal(Offset(0, words.size.height - (one - first)))
              .dy;
        }

        expect(
          line('12:30'),
          closeTo(line(text), 0.34),
          reason: '$text $scale',
        );
      }
    }
  });

  testWidgets('the sign is as large as the time beside it', (tester) async {
    for (final scale in [1.0, 2.0, 3.0]) {
      Future<double> width(AppBubbleSign? sign) async {
        await tester.pumpWidget(
          _around(
            scale: scale,
            AppCornerText(
              AppBubbleCorner(time: '12:30', sign: sign),
              color: const Color(0xFF000000),
            ),
          ),
        );
        return tester.getSize(find.byType(AppCornerText)).width;
      }

      expect(
        await width(AppBubbleSign.sent) - await width(null),
        closeTo(AppTextSizes.caption * scale + 3, 0.01),
      );
    }
  });

  testWidgets('reactions stay clear of the time', (tester) async {
    for (final scale in [1.0, 2.0, 3.0]) {
      await tester.pumpWidget(
        _around(
          scale: scale,
          AppBubble(
            text: 'x',
            isMine: true,
            corner: const AppBubbleCorner(
              time: '12:30',
              sign: AppBubbleSign.sent,
            ),
            reactions: AppReactions(
              reactions: [
                AppReaction(
                  symbol: '+',
                  count: 2,
                  isMine: false,
                  label: 'x',
                  onPressed: () {},
                ),
              ],
              onDetails: () {},
            ),
            semanticLabel: 'x',
          ),
        ),
      );
      final time = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text('12:30'),
          matching: find.byType(RichText),
        ),
      );
      final foot = time
          .localToGlobal(
            Offset(
              0,
              time.getDryBaseline(time.constraints, TextBaseline.alphabetic)!,
            ),
          )
          .dy;
      final chip = tester
          .getRect(
            find
                .descendant(
                  of: find.byType(AppReactions),
                  matching: find.byType(DecoratedBox),
                )
                .first,
          )
          .top;
      // They have a ring of 2 around them.
      expect(chip - 2, greaterThan(foot + 2 * scale), reason: '$scale');
    }
  });

  testWidgets('a press on the mark and one on a link both arrive', (
    tester,
  ) async {
    final pressed = <String>[];
    await tester.pumpWidget(
      _around(
        AppBubble(
          text: 'https://example.org',
          isMine: false,
          links: [AppBubbleLink(0, 19, () => pressed.add('link'))],
          corner: AppBubbleCorner(
            mark: 'edited',
            onMark: () => pressed.add('mark'),
            time: '12:30',
          ),
          semanticLabel: 'x',
        ),
        width: 600,
      ),
    );
    await tester.tap(find.text('edited'));
    await tester.tapAt(
      tester.getTopLeft(find.byType(AppTextWithCorner)) + const Offset(20, 10),
    );
    expect(pressed, ['mark', 'link']);
  });

  testWidgets(
    'readers and the picture never change a bubble',
    (tester) async {
      Widget bubble({Widget? readers, Widget? face, required bool mine}) =>
          _around(
            SizedBox(
              width: 360,
              child: AppBubble(
                text: 'word ' * 12,
                isMine: mine,
                hasFaces: true,
                face: face,
                readers: readers,
                semanticLabel: 'x',
              ),
            ),
          );
      for (final mine in [true, false]) {
        await tester.pumpWidget(bubble(mine: mine));
        final look = find.byType(AppBubbleLook);
        final before = tester.getRect(look);
        final row = tester.getSize(find.byType(AppBubble));
        await tester.pumpWidget(
          bubble(
            mine: mine,
            face: const AppAvatar(id: 'a', name: 'A', size: AppBubble.faceSize),
            readers: AppReaders(
              isBefore: mine,
              people: [for (var i = 0; i < 9; i++) (id: '$i', name: '$i')],
              label: 'read',
              names: 'read',
              onPressed: () {},
            ),
          ),
        );
        expect(tester.getRect(look), before);
        expect(tester.getSize(find.byType(AppBubble)), row);
        final face = tester.getRect(
          find.byWidgetPredicate((w) => w is AppAvatar && w.size == 28),
        );
        expect(face.bottom, closeTo(before.bottom, 0.01));
        if (!mine) expect(face.right, before.left - AppBeside.gap);
        final readers = tester.getRect(
          find.byWidgetPredicate((w) => w is AppAvatar && w.size == 16).first,
        );
        expect(readers.overlaps(before), isFalse);
        expect(readers.bottom, closeTo(before.bottom, 0.01));
      }
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('only the sticker lights up, not its name and time', (
    tester,
  ) async {
    await tester.pumpWidget(
      _around(
        AppLightUp(
          shows: 1,
          child: AppBubble(
            text: '',
            isMine: false,
            sender: const AppBubbleSender('Mira', color: Color(0xFF000000)),
            corner: const AppBubbleCorner(time: '12:30'),
            media: AppBubbleMedia(
              isBare: true,
              width: (widest) => 100,
              builder: (_, width) => const SizedBox.square(dimension: 100),
            ),
            semanticLabel: 'x',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.getSize(find.byType(AppLit)), const Size.square(100));
    await tester.pumpAndSettle();
  });

  for (final (width, scale) in [(393.0, 1.0), (360.0, 2.0), (360.0, 3.0)]) {
    testWidgets('an ID is there as a whole, $width at $scale', (tester) async {
      // A message can be higher than the screen.
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const id = '@somebody.with.a.name:somewhere.example.org';
      for (final direction in TextDirection.values) {
        for (final name in ['Ben', 'Maximilian Alexander of the Hills', '']) {
          for (final media in [false, true]) {
            await tester.pumpWidget(
              _around(
                width: width,
                scale: scale,
                direction: direction,
                AppBubble(
                  text: 'x',
                  isMine: false,
                  sender: AppBubbleSender(
                    name,
                    id: id,
                    color: const Color(0xFF000000),
                  ),
                  corner: const AppBubbleCorner(time: '12:30'),
                  media: !media
                      ? null
                      : AppBubbleMedia(
                          width: (widest) => math.min(widest, 220),
                          builder: (_, width) => const SizedBox(height: 80),
                        ),
                  semanticLabel: 'x',
                ),
              ),
            );
            expect(tester.takeException(), isNull);
            final said = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.text(id),
                matching: find.byType(RichText),
              ),
            );
            expect(said.didExceedMaxLines, isFalse);
            final place = tester.getRect(find.text(id));
            final bubble = tester.getRect(find.byType(AppBubbleLook));
            expect(bubble.intersect(place), place);
            // Nothing lies on the words of the message.
            expect(
              tester.getRect(find.text('x')).top,
              greaterThanOrEqualTo(place.bottom),
            );
          }
        }
      }
    });
  }

  double contrast(Color a, Color b) {
    final (one, other) = (a.computeLuminance(), b.computeLuminance());
    return (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
  }

  for (final brightness in Brightness.values) {
    testWidgets('the time can be read on every bubble and picture, '
        '${brightness.name}', (tester) async {
      final colors = brightness == Brightness.dark
          ? AppColors.dark
          : AppColors.light;
      Color said() => tester.widget<Text>(find.text('12:30')).style!.color!;
      for (final isMine in [true, false]) {
        for (final lane in [null, colors.lane1, colors.lane2, colors.lane3]) {
          await tester.pumpWidget(
            _around(
              settings: AppearanceSettings(brightness: brightness),
              AppBubble(
                text: 'x',
                isMine: isMine,
                tint: lane,
                corner: const AppBubbleCorner(time: '12:30'),
                semanticLabel: 'x',
              ),
            ),
          );
          final box = tester.widget<Container>(
            find
                .descendant(
                  of: find.byType(AppBubbleLook),
                  matching: find.byType(Container),
                )
                .first,
          );
          final ground = (box.decoration! as BoxDecoration).color!;
          expect(
            contrast(Color.alphaBlend(said(), ground), ground),
            greaterThanOrEqualTo(4.5),
            reason: 'mine: $isMine, lane: $lane',
          );
        }
      }
      // Snow is the worst that a picture can be.
      final ground = Color.alphaBlend(
        colors.mediaOverlay,
        const Color(0xFFFFFFFF),
      );
      expect(contrast(colors.onColor, ground), greaterThanOrEqualTo(4.5));
    });
  }

  test('names of people can be read on every bubble', () {
    for (final (colors, isDark) in [
      (AppColors.light, false),
      (AppColors.dark, true),
    ]) {
      for (final pair in AppAvatarColors.pairs) {
        final name = isDark ? pair.light : pair.name;
        for (final lane in [null, colors.lane1, colors.lane2, colors.lane3]) {
          final ground = lane == null
              ? colors.bubbleTheirs
              : Color.alphaBlend(
                  lane.withValues(alpha: isDark ? 0.1 : 0.08),
                  colors.bubbleTheirs,
                );
          expect(contrast(name, ground), greaterThanOrEqualTo(4.5));
          expect(contrast(name, colors.window), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });
}
