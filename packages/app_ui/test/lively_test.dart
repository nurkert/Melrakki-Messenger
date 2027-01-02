// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/people/app_unread_mark.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double contrast(Color a, Color b) {
  final l = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (l[1] + 0.05) / (l[0] + 0.05);
}

Widget around(
  Widget child, {
  AppearanceSettings settings = const AppearanceSettings(),
  double textScale = 1,
  Size size = const Size(390, 800),
}) => Directionality(
  textDirection: TextDirection.ltr,
  child: MediaQuery(
    data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
    child: AppTheme(settings: settings, child: child),
  ),
);

/// What is really drawn, one pixel for each point.
Future<Color Function(int x, int y)> drawn(WidgetTester tester, Key key) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
  final (bytes, width) = (await tester.runAsync(() async {
    final image = await boundary.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width;
    image.dispose();
    return (data!.buffer.asUint8List(), width);
  }))!;
  return (int x, int y) {
    final i = (y * width + x) * 4;
    return Color.fromARGB(255, bytes[i], bytes[i + 1], bytes[i + 2]);
  };
}

void main() {
  group('northern lights', () {
    for (final isDark in [false, true]) {
      test('every word on them can be read, dark: $isDark', () {
        final lights = NorthernLights.of(isDark: isDark);
        final plain = isDark ? AppColors.dark : AppColors.light;
        final over = isDark ? AppColors.darkOver : AppColors.lightOver;
        const columns = 30;
        const rows = 60;
        for (final ground in [plain.window, plain.pane]) {
          // The one that is hardest to read on: nothing else has to be tried.
          var worst = ground;
          // Longer than the slowest fold needs to come back.
          for (var t = 0.0; t < 640; t += 2) {
            for (var c = 0; c <= columns; c++) {
              final at = [
                for (var i = 0; i < lights.curtains; i++)
                  lights.at(i, c / columns, t),
              ];
              for (var r = 0; r <= rows; r++) {
                var seen = ground;
                for (final (i, curtain) in at.indexed) {
                  final way = 1 - (curtain.foot - r / rows) / curtain.height;
                  if (way < 0 || way > 1.08) continue;
                  seen = Color.alphaBlend(
                    lights.colorAt(i, way, curtain.light),
                    seen,
                  );
                }
                final light = seen.computeLuminance();
                final most = worst.computeLuminance();
                if (isDark ? light > most : light < most) worst = seen;
              }
            }
          }
          expect(worst, isNot(ground));
          // A pointer on a row is seen, also where no light is.
          for (final below in [ground, worst]) {
            expect(
              contrast(Color.alphaBlend(over.hover, below), below),
              greaterThan(1.07),
            );
          }
          for (final under in [worst, Color.alphaBlend(over.hover, worst)]) {
            for (final (name, word) in [
              ('text', over.text),
              ('quiet', over.textMuted),
              ('new', over.newsText),
              ('warning', over.warning),
            ]) {
              expect(
                contrast(word, under),
                greaterThanOrEqualTo(4.5),
                reason: '$name on $under over $ground',
              );
            }
          }
          // The green disc itself only has to be seen: it has words beside it.
          expect(contrast(over.news, worst), greaterThan(isDark ? 4.5 : 2.4));
        }
        expect(contrast(plain.onNews, plain.news), greaterThan(4.5));
        for (final ground in [plain.window, plain.pane]) {
          expect(contrast(plain.newsText, ground), greaterThan(4.5));
        }
      });
    }

    AppNorthernLightsState state(WidgetTester tester) =>
        tester.state(find.byType(AppNorthernLights));

    testWidgets('wander, settle, and wake with a touch', (tester) async {
      await tester.pumpWidget(around(const AppNorthernLights()));
      expect(state(tester).isMoving, isTrue);
      final first = state(tester).moment;
      await tester.pump(const Duration(seconds: 2));
      expect(state(tester).moment, closeTo(first + 2, 0.15));
      await tester.pump(AppDurations.rest);
      expect(state(tester).isMoving, isFalse);
      final rest = state(tester).moment;
      await tester.pump(const Duration(minutes: 5));
      expect(state(tester).moment, rest);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.tapAt(const Offset(50, 50));
      await tester.pump(const Duration(seconds: 1));
      expect(state(tester).moment, greaterThan(rest));
    });

    testWidgets('stand still where nobody looks or nobody wants it', (
      tester,
    ) async {
      final key = GlobalKey();
      Future<bool> moves({
        AppearanceSettings settings = const AppearanceSettings(),
        bool mayMove = true,
        bool isSeen = true,
      }) async {
        await tester.pumpWidget(
          around(
            TickerMode(
              enabled: isSeen,
              child: AppNorthernLights(key: key, mayMove: mayMove),
            ),
            settings: settings,
          ),
        );
        final before = state(tester).moment;
        await tester.pump(const Duration(seconds: 1));
        expect(state(tester).isMoving, state(tester).moment != before);
        return state(tester).isMoving;
      }

      expect(await moves(), isTrue);
      expect(await moves(mayMove: false), isFalse);
      expect(await moves(isSeen: false), isFalse);
      expect(
        await moves(settings: const AppearanceSettings(reduceMotion: true)),
        isFalse,
      );
      expect(find.byType(CustomPaint), findsOneWidget);
      expect(
        await moves(
          settings: const AppearanceSettings(reduceTransparency: true),
        ),
        isFalse,
      );
      expect(find.byType(CustomPaint), findsNothing);
      expect(await moves(), isTrue);
      for (final away in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(away);
        expect(state(tester).isMoving, isFalse, reason: '$away');
      }
      for (final back in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(back);
      }
      expect(state(tester).isMoving, isTrue);
    });
  });

  group('the layer behind the fixed elements', () {
    const covered = 100.0;
    const height = 44.0;

    /// The strongest things that can pass: pictures from edge to edge.
    const stripes = [
      Color(0xFFFFFFFF),
      Color(0xFF000000),
      Color(0xFFFF2200),
      Color(0xFF00FF66),
      Color(0xFF1030FF),
      Color(0xFFFFE000),
    ];

    for (final (brightness, isOverBubbles) in [
      for (final brightness in Brightness.values) ...[
        (brightness, false),
        (brightness, true),
      ],
    ]) {
      testWidgets('name and signs can be read above everything, $brightness '
          '${isOverBubbles ? 'in a chat' : 'in the list'}', (tester) async {
        const key = ValueKey('all');
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final isDark = brightness == Brightness.dark;
        final colors = isDark ? AppColors.dark : AppColors.light;
        final over = isDark ? AppColors.darkOver : AppColors.lightOver;
        await tester.binding.setSurfaceSize(const Size(200, 400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          around(
            RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: colors.window,
                child: Stack(
                  children: [
                    ListView.builder(
                      controller: scroll,
                      itemCount: 60,
                      itemBuilder: (_, i) => Container(
                        height: 70,
                        margin: const EdgeInsets.only(bottom: 5),
                        color: stripes[i % stripes.length],
                      ),
                    ),
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: AppTopEdge(
                        covered: covered,
                        isOverBubbles: isOverBubbles,
                      ),
                    ),
                    const Positioned(
                      top: covered - height,
                      left: 100,
                      width: 90,
                      height: height,
                      child: AppGlass(isOnEdge: true, child: SizedBox.expand()),
                    ),
                    const Positioned(
                      top: 300,
                      left: 20,
                      width: 160,
                      height: height,
                      child: AppGlass(child: SizedBox.expand()),
                    ),
                  ],
                ),
              ),
            ),
            settings: AppearanceSettings(brightness: brightness),
          ),
        );
        for (var offset = 0.0; offset < 75.0 * stripes.length; offset += 19) {
          scroll.jumpTo(offset);
          await tester.pump();
          final at = await drawn(tester, key);
          double least(Iterable<(int, int)> places, Color word) => places
              .map((p) => contrast(at(p.$1, p.$2), word))
              .reduce(math.min);
          final free = [
            for (var y = 2; y < covered; y += 3)
              for (final x in [4, 50, 95]) (x, y),
          ];
          expect(least(free, colors.text), greaterThan(7), reason: '$offset');
          // Such as "Connecting", which stands there without glass.
          expect(
            least(free, over.textMuted),
            greaterThan(4.5),
            reason: '$offset',
          );
          for (final top in [covered.toInt() - 44, 300]) {
            final glass = [
              for (var y = top + 4; y < top + 40; y += 4)
                for (final x in [125, 145, 165]) (x, y),
            ];
            expect(least(glass, colors.text), greaterThan(7));
            expect(
              least(glass, colors.textMuted),
              greaterThan(4.5),
              reason: 'glass at $top, $offset',
            );
          }
        }
        // Far below it nothing is covered.
        final at = await drawn(tester, key);
        expect([
          for (var y = 150; y < 290; y++) at(10, y),
        ], contains(isIn(stripes)));
      });
    }

    for (final brightness in Brightness.values) {
      testWidgets('an own bubble goes away behind a hard edge, $brightness', (
        tester,
      ) async {
        const key = ValueKey('all');
        const top = 200.0, long = 220.0, short = 40.0;
        final scroll = ScrollController();
        addTearDown(scroll.dispose);
        final colors = brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light;
        await tester.binding.setSurfaceSize(const Size(200, 400));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          around(
            RepaintBoundary(
              key: key,
              child: ColoredBox(
                color: colors.window,
                child: Stack(
                  children: [
                    ListView(
                      controller: scroll,
                      padding: const EdgeInsets.only(top: top),
                      children: [
                        for (final height in [long, short])
                          Container(
                            height: height,
                            margin: const EdgeInsets.only(left: 60, bottom: 90),
                            color: colors.accent,
                          ),
                        const SizedBox(height: 600),
                      ],
                    ),
                    const Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: AppTopEdge(covered: covered, isOverBubbles: true),
                    ),
                  ],
                ),
              ),
            ),
            settings: AppearanceSettings(brightness: brightness),
          ),
        );
        // How much of a bubble is there, from 0 to 1.
        final ground = colors.window.computeLuminance();
        final whole = colors.accent.computeLuminance();
        // As the eye sees it, not as the light is.
        double part(Color color) =>
            (math.sqrt(color.computeLuminance()) - math.sqrt(ground)) /
            (math.sqrt(whole) - math.sqrt(ground));
        for (var offset = 40.0; offset < 420; offset += 7) {
          scroll.jumpTo(offset);
          await tester.pump();
          final at = await drawn(tester, key);
          final from = top - offset;
          final next = from + long + 90;
          bool isBubble(int y) =>
              y >= from && y < from + long || y >= next && y < next + short;
          for (var y = 4; y < 180; y++) {
            final here = part(at(130, y));
            if (y < covered) {
              expect(here, lessThan(0.1), reason: 'left at $y, $offset');
            }
            // A bar or a glow where no bubble is.
            if (y > covered + AppEdge.below &&
                [for (var i = -1; i <= 1; i++) y + i]
                    .every((y) => !isBubble(y))) {
              expect(here, lessThan(0.02), reason: 'beside it at $y, $offset');
            }
            // Whole right below the edge, and nearly nothing above it.
            if (y > covered + AppEdge.below + 1 && isBubble(y - 1)) {
              if (isBubble(y) && isBubble(y + 1)) {
                expect(here, greaterThan(0.95), reason: 'at $y, $offset');
              }
            }
          }
          // Where messages rest nothing lies on them.
          if (from < 140 && from + long > 145) {
            expect(part(at(130, 142)), greaterThan(0.95), reason: '$offset');
          }
        }
      });
    }

    testWidgets('is solid without transparency', (tester) async {
      await tester.pumpWidget(
        around(
          const Align(
            alignment: Alignment.topCenter,
            child: AppTopEdge(covered: covered),
          ),
          settings: const AppearanceSettings(reduceTransparency: true),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        tester.getSize(find.byType(AppTopEdge)).height,
        greaterThan(covered),
      );
    });

    testWidgets('a row that gets the keyboard comes out from behind it', (
      tester,
    ) async {
      final nodes = List.generate(40, (_) => FocusNode());
      final scroll = ScrollController();
      addTearDown(() {
        for (final node in nodes) {
          node.dispose();
        }
        scroll.dispose();
      });
      EdgeInsets? told;
      await tester.pumpWidget(
        around(
          AppFloating(
            top: const SizedBox(height: 90),
            bottom: const SizedBox(height: 60),
            builder: (context, covered) {
              told = covered;
              return AppCoveredScroll(
                controller: scroll,
                covered: covered,
                slivers: [
                  SliverToBoxAdapter(child: SizedBox(height: covered.top)),
                  SliverList.builder(
                    itemCount: nodes.length,
                    itemBuilder: (_, i) => Focus(
                      focusNode: nodes[i],
                      child: SizedBox(height: 50, key: ValueKey(i)),
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: covered.bottom)),
                ],
              );
            },
          ),
        ),
      );
      expect(told, const EdgeInsets.only(top: 90, bottom: 60));
      final window = tester.getSize(find.byType(AppFloating));
      Future<Rect> reveal(int i, ScrollPositionAlignmentPolicy policy) async {
        await Scrollable.ensureVisible(
          nodes[i].context!,
          alignmentPolicy: policy,
        );
        await tester.pump();
        return tester.getRect(find.byKey(ValueKey(i)));
      }

      scroll.jumpTo(300);
      await tester.pump();
      expect(tester.getRect(find.byKey(const ValueKey(6))).top, 90);
      expect(tester.getRect(find.byKey(const ValueKey(5))).top, 40);
      final up = await reveal(
        5,
        ScrollPositionAlignmentPolicy.keepVisibleAtStart,
      );
      expect(up.top, 90);
      final last = ((window.height - 60 - 90 + scroll.offset) / 50).ceil();
      final down = await reveal(
        last,
        ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
      expect(down.bottom, window.height - 60);
      // A screen reader goes the same way.
      tester.renderObject(find.byKey(const ValueKey(4))).showOnScreen();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const ValueKey(4))).top, 90);
    });
  });

  testWidgets('a sign grows with its circle', (tester) async {
    for (final (size, sign) in [(null, 20.0), (44.0, 20.0), (66.0, 30.0)]) {
      await tester.pumpWidget(
        around(
          Center(
            child: AppIconButton(
              icon: AppIcon(AppIcons.lock),
              label: 'Lock',
              size: size,
              onPressed: () {},
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(AppIcon)).width, sign);
    }
  });

  testWidgets('what floats at the top has one height', (tester) async {
    for (final scale in [1.0, 1.3, 1.6, 2.0]) {
      final heights = <double>{};
      late double height;
      for (final (title, subtitle) in [
        ('Harz', null),
        ('Harz', 'Mira, Ben'),
        ('A long name of a chat that goes on and on', 'not encrypted'),
      ]) {
        await tester.pumpWidget(
          around(
            Center(
              child: Builder(
                builder: (context) {
                  height = AppFloat.heightOf(context);
                  return Row(
                    children: [
                      AppGlass(
                        isOnEdge: true,
                        child: AppIconButton(
                          icon: AppIcon(AppIcons.back),
                          label: 'Back',
                          size: height,
                          onPressed: () {},
                        ),
                      ),
                      Flexible(
                        child: AppTitlePill(
                          avatar: (size) => SizedBox.square(dimension: size),
                          title: title,
                          subtitle: subtitle,
                          warns: subtitle == 'not encrypted',
                          onPressed: () {},
                        ),
                      ),
                      AppCountButton(
                        icon: AppIcons.pin,
                        count: 2,
                        label: 'P',
                        onPressed: () {},
                      ),
                    ],
                  );
                },
              ),
            ),
            textScale: scale,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final glass in find.byType(AppGlass).evaluate()) {
          heights.add(glass.size!.height);
        }
        // The two lines fit into it.
        final words = find.descendant(
          of: find.byType(AppTitlePill),
          matching: find.byType(Column),
        );
        expect(tester.getSize(words).height, lessThanOrEqualTo(height));
      }
      expect(heights, {height}, reason: 'text at $scale');
      expect(height, greaterThanOrEqualTo(44));
    }
  });

  testWidgets('the picture is the round end of the title', (tester) async {
    for (final direction in TextDirection.values) {
      for (final (scale, warns, hasPicture) in [
        (1.0, false, true),
        (1.0, true, true),
        (1.3, false, true),
        (2.0, false, true),
        // The name and a warning need the room more.
        (2.0, true, false),
        (3.0, false, false),
      ]) {
        await tester.pumpWidget(
          around(
            Directionality(
              textDirection: direction,
              child: Center(
                child: SizedBox(
                  width: 332,
                  child: Builder(
                    builder: (context) => Row(
                      children: [
                        AppGlass(
                          key: const ValueKey('back'),
                          isOnEdge: true,
                          child: SizedBox.square(
                            dimension: AppFloat.heightOf(context),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: AppTitlePill(
                            avatar: (size) => AppAvatar(
                              id: 'a',
                              name: 'Mum',
                              size: size,
                              isEnd: true,
                              service: ServiceLook.named('whatsapp'),
                            ),
                            title: 'Somebody with a rather long name',
                            subtitle: 'WhatsApp',
                            warns: warns,
                            onPressed: () {},
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            textScale: scale,
          ),
        );
        expect(tester.takeException(), isNull);
        final avatar = find.byType(AppAvatar);
        expect(avatar, hasPicture ? findsOneWidget : findsNothing);
        if (!hasPicture) continue;
        final pill = tester.getRect(find.byType(AppTitlePill));
        final back = tester.getRect(find.byKey(const ValueKey('back')));
        final picture = tester.getRect(avatar);
        // A whole circle, as large as the one beside it and on one line with it.
        expect(picture.size, back.size);
        expect(picture.width, picture.height);
        expect(picture.center.dy, back.center.dy);
        expect(picture.height, pill.height);
        expect(picture.width, picture.width.roundToDouble());
        final isLeft = direction == TextDirection.ltr;
        expect(
          isLeft ? picture.left : picture.right,
          isLeft ? pill.left : pill.right,
        );
        // The mark with its ring stays in the pill and off the words.
        final mark = tester.getRect(find.byType(AppServiceBadge)).inflate(2.5);
        expect(mark.bottom, lessThanOrEqualTo(pill.bottom + 0.1));
        expect(mark.overlaps(tester.getRect(find.text('WhatsApp'))), isFalse);
      }
    }
  });

  testWidgets('a mark by hand is as large as a number, and no row grows', (
    tester,
  ) async {
    Widget tile({int unread = 0, bool isMarked = false, bool muted = false}) =>
        AppConversationTile(
          avatar: const SizedBox.square(dimension: 20),
          name: 'Mira',
          preview: 'Words',
          time: '12:00',
          unread: unread,
          unreadLabel: 'new',
          isMarked: isMarked,
          markedLabel: 'marked',
          muted: muted,
          mutedLabel: 'silent',
          onPressed: () {},
        );
    for (final scale in [1.0, 1.3, 1.6, 2.0]) {
      final rows = <double>{};
      final marks = <double>{};
      for (final child in [
        tile(),
        tile(unread: 2),
        tile(isMarked: true),
        tile(unread: 2, muted: true),
      ]) {
        await tester.pumpWidget(around(Center(child: child), textScale: scale));
        rows.add(tester.getSize(find.byType(AppConversationTile)).height);
        final mark = find.byType(AppUnreadMark);
        if (mark.evaluate().isNotEmpty) marks.add(tester.getSize(mark).height);
      }
      expect(marks, hasLength(1), reason: '$scale');
      expect(rows, hasLength(1), reason: '$scale');
    }
    TextStyle style(WidgetTester tester, String text) =>
        tester.widget<Text>(find.text(text)).style!;
    await tester.pumpWidget(around(Center(child: tile(isMarked: true))));
    const colors = AppColors.light;
    expect(style(tester, '12:00').color, colors.newsText);
    expect(style(tester, 'Words').color, colors.text);
    expect(style(tester, 'Mira').fontWeight, FontWeight.w800);
    await tester.pumpWidget(
      around(Center(child: tile(unread: 2, muted: true))),
    );
    expect(style(tester, '12:00').color, colors.textMuted);
    await tester.pumpWidget(around(Center(child: tile())));
    expect(style(tester, 'Mira').fontWeight, FontWeight.w600);
    expect(style(tester, 'Words').color, colors.textMuted);
  });

  testWidgets('the weight of an arrow is in the middle of its circle', (
    tester,
  ) async {
    const key = ValueKey('icon');

    /// The middle of what is drawn, from the middle of the square.
    Future<double> middle(Widget icon, TextDirection direction) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: direction,
          child: Center(
            child: RepaintBoundary(key: key, child: icon),
          ),
        ),
      );
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(key),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData();
        final Uint8List bytes = data!.buffer.asUint8List();
        var least = image.width, most = 0;
        for (var i = 0; i < bytes.length ~/ 4; i++) {
          if (bytes[i * 4 + 3] < 128) continue;
          least = math.min(least, i % image.width);
          most = math.max(most, i % image.width);
        }
        final found = (least + most + 1) / 2 - image.width / 2;
        image.dispose();
        return found;
      }))!;
    }

    AppIcon back({required bool inCircle}) =>
        AppIcon(AppIcons.back, size: 240, mirrored: true, inCircle: inCircle);
    const ltr = TextDirection.ltr;
    final plain = await middle(back(inCircle: false), ltr);
    final round = await middle(back(inCircle: true), ltr);
    expect(round - plain, closeTo(-9, 1));
    final mirrored = await middle(back(inCircle: true), TextDirection.rtl);
    expect(mirrored, closeTo(-round, 1));
  });
}
