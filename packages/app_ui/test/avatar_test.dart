// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> picture(WidgetTester tester, int width, int height) async {
  final image = (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF4080C0));
    return recorder.endRecording().toImage(width, height);
  }))!;
  addTearDown(image.dispose);
  return image;
}

Widget around(
  Widget child, {
  bool highContrast = false,
  bool reduceMotion = false,
  TextDirection direction = TextDirection.ltr,
}) => Directionality(
  textDirection: direction,
  child: MediaQuery(
    data: MediaQueryData(
      size: const Size(400, 600),
      highContrast: highContrast,
      disableAnimations: reduceMotion,
      textScaler: const TextScaler.linear(2),
    ),
    child: AppTheme(child: Center(child: child)),
  ),
);

void main() {
  group('a picture of somebody', () {
    testWidgets('fades in over the letters, and then they are gone', (
      tester,
    ) async {
      final image = await picture(tester, 40, 40);
      await tester.pumpWidget(around(const AppAvatar(id: 'a', name: 'A B')));
      expect(find.text('AB'), findsOneWidget);
      await tester.pumpWidget(
        around(AppAvatar(id: 'a', name: 'A B', picture: image, fadesIn: true)),
      );
      expect(find.text('AB'), findsOneWidget);
      double opacity() => tester
          .widget<FadeTransition>(find.byType(FadeTransition))
          .opacity
          .value;
      expect(opacity(), 0);
      await tester.pump(AppDurations.fast ~/ 2);
      expect(opacity(), inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(find.text('AB'), findsNothing);
      expect(find.byType(FadeTransition), findsNothing);
      // The place never changes its size.
      expect(tester.getSize(find.byType(AppAvatar)), const Size.square(40));
    });

    testWidgets('is there at once if it was stored, or with less motion', (
      tester,
    ) async {
      final image = await picture(tester, 40, 40);
      for (final (fades, reduces) in [(false, false), (true, true)]) {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          around(
            AppAvatar(id: 'a', name: 'A B', picture: image, fadesIn: fades),
            reduceMotion: reduces,
          ),
        );
        expect(find.text('AB'), findsNothing);
        expect(find.byType(FadeTransition), findsNothing);
        expect(tester.hasRunningAnimations, isFalse);
      }
    });

    testWidgets('shows no letters while it is on its way from the device', (
      tester,
    ) async {
      await tester.pumpWidget(
        around(const AppAvatar(id: 'a', name: 'A B', isComing: true)),
      );
      expect(find.text('AB'), findsNothing);
    });

    testWidgets('is decoration beside a name, and has one where it is alone', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final image = await picture(tester, 40, 40);
      await tester.pumpWidget(
        around(AppAvatar(id: 'a', name: 'A B', picture: image)),
      );
      expect(find.semantics.byLabel(RegExp('.')), findsNothing);
      await tester.pumpWidget(
        around(
          AppAvatar(
            id: 'a',
            name: 'A B',
            picture: image,
            label: 'Picture of A',
          ),
        ),
      );
      expect(
        tester.getSemantics(find.byType(AppAvatar)),
        matchesSemantics(label: 'Picture of A', isImage: true),
      );
      semantics.dispose();
    });

    testWidgets('has an edge with high contrast', (tester) async {
      bool hasEdge() => tester
          .widgetList<DecoratedBox>(find.byType(DecoratedBox))
          .any((box) => (box.decoration as BoxDecoration).border != null);
      await tester.pumpWidget(around(const AppAvatar(id: 'a', name: 'A')));
      expect(hasEdge(), isFalse);
      await tester.pumpWidget(
        around(const AppAvatar(id: 'a', name: 'A'), highContrast: true),
      );
      expect(hasEdge(), isTrue);
    });
  });

  group('somebody who is reached in several ways', () {
    const several = [ServiceLook.signal, ServiceLook.mail];
    final badge = find.byType(AppServiceBadge);
    final ring = find.byType(AppServiceRing);
    Widget avatar(
      ServiceLook service,
      List<ServiceLook> others, {
      bool isEnd = false,
    }) => AppAvatar(
      id: 'a',
      name: 'A B',
      service: service,
      others: others,
      size: 48,
      isEnd: isEnd,
    );

    testWidgets('has a ring with a part for each, and no sign on the face', (
      tester,
    ) async {
      for (final isEnd in [false, true]) {
        await tester.pumpWidget(
          around(avatar(ServiceLook.whatsapp, several, isEnd: isEnd)),
        );
        expect(badge, findsNothing);
        final colors = AppTheme.of(tester.element(ring)).colors;
        // Clockwise, and the first one begins at the top. Nothing reaches out,
        // so no row and no pill changes for it.
        final place = (Offset.zero & const Size.square(48)).deflate(
          isEnd ? 3.75 : 0.75,
        );
        final gap = 3 / (place.width / 2);
        const third = math.pi * 2 / 3;
        PaintPattern part(PaintPattern before, int i, Color color) =>
            before..arc(
              rect: place,
              startAngle: -math.pi / 2 + third * i + gap / 2,
              sweepAngle: third - gap,
              color: color,
              strokeWidth: 1.5,
            );
        expect(
          find.descendant(of: ring, matching: find.byType(CustomPaint)).first,
          part(
            part(part(paints, 0, colors.whatsapp), 1, colors.signal),
            2,
            colors.mail,
          ),
        );
        expect(tester.getSize(find.byType(AppAvatar)), const Size.square(48));
        // The picture has its place inside.
        expect(tester.getSize(find.text('AB')).width, lessThan(41));
      }
    });

    testWidgets('has the one sign if all ways are of one service', (
      tester,
    ) async {
      await tester.pumpWidget(
        around(avatar(ServiceLook.whatsapp, const [ServiceLook.whatsapp])),
      );
      expect(ring, findsNothing);
      expect(badge, findsOneWidget);
      await tester.pumpWidget(
        around(
          avatar(ServiceLook.whatsapp, const [
            ServiceLook.mail, ServiceLook.whatsapp, ServiceLook.mail, //
          ]),
        ),
      );
      expect(badge, findsNothing);
      expect(tester.widget<AppServiceRing>(ring).services, [
        ServiceLook.whatsapp, ServiceLook.mail, //
      ]);
    });
  });

  group('choosing the part of a picture', () {
    testWidgets('never leaves the picture', (tester) async {
      const wide = Size(300, 100);
      expect(
        const AppCut().sectionOf(wide),
        rectMoreOrLessEquals(
          const Rect.fromLTRB(1 / 3, 0, 2 / 3, 1),
          epsilon: 1e-9,
        ),
      );
      for (final cut in const [
        AppCut(centre: Offset(-1, 9)),
        AppCut(centre: Offset(2, -3), zoom: 3),
        AppCut(centre: Offset(1, 1), zoom: 99),
        AppCut(zoom: 0.1),
      ]) {
        for (final size in [wide, const Size(100, 100), const Size(7, 900)]) {
          final rect = cut.within(size).sectionOf(size);
          expect(rect.left, greaterThanOrEqualTo(-1e-9));
          expect(rect.top, greaterThanOrEqualTo(-1e-9));
          expect(rect.right, lessThanOrEqualTo(1 + 1e-9));
          expect(rect.bottom, lessThanOrEqualTo(1 + 1e-9));
          // A square of pixels, whatever the picture is like.
          expect(
            rect.width * size.width,
            moreOrLessEquals(rect.height * size.height, epsilon: 1e-6),
          );
        }
      }
    });

    Future<AppCut Function()> open(
      WidgetTester tester, {
      TextDirection direction = TextDirection.ltr,
    }) async {
      final image = await picture(tester, 520, 260);
      var cut = const AppCut();
      await tester.pumpWidget(
        around(
          StatefulBuilder(
            builder: (context, setState) => AppPictureCut(
              picture: image,
              cut: cut,
              texts: (
                label: 'Part',
                zoom: (zoom) => '${(zoom * 100).round()} percent',
                left: 'Left',
                right: 'Right',
                up: 'Up',
                down: 'Down',
              ),
              onChanged: (next) => setState(() => cut = next),
            ),
          ),
          direction: direction,
        ),
      );
      return () => cut;
    }

    testWidgets('a finger drags the picture along', (tester) async {
      final cut = await open(tester);
      // 260 wide, so a pixel of the picture is one of the screen.
      final finger = await tester.startGesture(
        tester.getCenter(find.byType(AppPictureCut)),
      );
      // It follows from the first pixel on, and one of these begins it.
      for (var i = 0; i < 53; i++) {
        await finger.moveBy(const Offset(1, 0));
      }
      await finger.up();
      expect(cut().centre.dx, moreOrLessEquals(0.4, epsilon: 0.003));
      await tester.drag(find.byType(AppPictureCut), const Offset(900, 300));
      expect(cut().centre, const Offset(0.25, 0.5));
    });

    testWidgets('two fingers and the wheel zoom', (tester) async {
      final cut = await open(tester);
      final middle = tester.getCenter(find.byType(AppPictureCut));
      final one = await tester.startGesture(middle - const Offset(20, 0));
      final two = await tester.startGesture(middle + const Offset(20, 0));
      await one.moveBy(const Offset(-20, 0));
      await two.moveBy(const Offset(20, 0));
      await one.up();
      await two.up();
      expect(cut().zoom, moreOrLessEquals(2, epsilon: 0.01));
      expect(cut().centre.dx, moreOrLessEquals(0.5, epsilon: 0.02));
      final mouse = TestPointer(9, PointerDeviceKind.mouse)..hover(middle);
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 9000)));
      await tester.pump();
      expect(cut().zoom, 1);
    });

    testWidgets('keys move and zoom, the same from right to left', (
      tester,
    ) async {
      for (final direction in TextDirection.values) {
        final cut = await open(tester, direction: direction);
        Focus.of(tester.element(find.byType(CustomPaint).last)).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(cut().centre.dx, greaterThan(0.5));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.equal, character: '+');
        await tester.pump();
        expect(cut().zoom, moreOrLessEquals(1.2));
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pump();
        expect(cut().centre.dy, lessThan(0.5));
        await tester.sendKeyEvent(LogicalKeyboardKey.minus, character: '-');
        await tester.pump();
        expect(cut().zoom, 1);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a screen reader can do all of it', (tester) async {
      final semantics = tester.ensureSemantics();
      final cut = await open(tester);
      final node = find.semantics.byLabel('Part');
      expect(node.evaluate().single.value, '100 percent');
      expect(node.evaluate().single.increasedValue, '120 percent');
      tester.semantics.increase(node);
      await tester.pump();
      expect(cut().zoom, moreOrLessEquals(1.2));
      final data = node.evaluate().single.getSemanticsData();
      expect(data.customSemanticsActionIds, hasLength(4));
      semantics.dispose();
    });
  });
}
