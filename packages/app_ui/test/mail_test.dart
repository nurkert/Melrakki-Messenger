// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The reading view for mails: what the sender wrote stays within its frame, and
// nothing in it looks like the app.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

final _texts = AppMailTexts(
  content: 'content',
  hidden: 'may hide',
  mayHide: 'what may hide means',
  source: 'source',
  formatted: 'formatted',
  plain: 'plain',
  twoVersions: 'two versions',
  versions: 'versions',
  waiting: (count) => '$count waiting',
  pictures: 'pictures',
  loadPictures: (count) => 'load $count',
  picture: 'picture',
  pictureFailed: 'failed',
  retry: 'retry',
  showQuote: 'show quote',
  hideQuote: 'hide quote',
  isCut: 'cut',
  leadsTo: (place) => 'leads to $place',
  imitates: (place) => 'imitates $place',
  close: 'close',
);

ShownPiece _words(String text, {int quotes = 0, ShownLink? link}) =>
    ShownPiece(ShownText([ShownSpan(text, link: link)]), quotes: quotes);

Future<ui.Image> _image(int width, int height) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawPaint(Paint()..color = const Color(0xFF336699));
  return recorder.endRecording().toImage(width, height);
}

typedef _Shown = ({List<ShownLink> pressed, List<int> sources});

Future<_Shown> _pump(
  WidgetTester tester,
  List<ShownPiece> pieces, {
  List<ShownPiece>? plain,
  AppMailPictures? pictures,
  bool mayHide = false,
  bool isCut = false,
  Size size = const Size(360, 740),
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
  Brightness brightness = Brightness.light,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final shown = (pressed: <ShownLink>[], sources: <int>[]);
  final own = pictures ?? AppMailPictures((_, _) => throw StateError('asked'));
  if (pictures == null) addTearDown(own.dispose);
  await tester.pumpWidget(
    WidgetsApp(
      key: UniqueKey(),
      color: AppColors.light.accent,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          platformBrightness: brightness,
        ),
        child: Directionality(
          textDirection: direction,
          child: AppTheme(child: child!),
        ),
      ),
      onGenerateRoute: (_) => PageRouteBuilder<void>(
        pageBuilder: (context, _, _) => AppMailView(
          pieces: pieces,
          plain: plain,
          mayHideText: mayHide,
          isCut: isCut,
          texts: _texts,
          pictures: own,
          onLink: shown.pressed.add,
          onSource: () => shown.sources.add(1),
          padding: const EdgeInsets.all(16),
        ),
      ),
    ),
  );
  await tester.pump();
  return shown;
}

Finder _text(String text) => find.textContaining(text, findRichText: true);

void main() {
  testWidgets('every kind of piece fits everywhere', (tester) async {
    final link = ShownLink(
      Uri.parse('https://evil.example/'),
      place: 'a-very-long-name-of-a-place.evil.example',
      doubts: const {LinkDoubt.otherPlace},
    );
    ShownCell cell(String text, {bool isHeader = false}) => ShownCell([
      ShownText([ShownSpan(text)]),
    ], isHeader: isHeader);
    final pieces = [
      const ShownPiece(
        ShownText([ShownSpan('A long heading of a mail')], heading: 1),
      ),
      const ShownPiece(ShownText([ShownSpan('Smaller')], heading: 4)),
      _words('Donaudampfschifffahrtsgesellschaftskapitänsmütze ' * 5),
      _words('a word' * 90),
      _words('www.bank.example', link: link),
      const ShownPiece(ShownLine()),
      for (var i = 0; i < 6; i++)
        ShownPiece(
          ShownText([ShownSpan('item $i')]),
          indent: i,
          quotes: i,
          marker: i.isEven ? '•' : '1234567.',
        ),
      for (final row in [
        [cell('What', isHeader: true), cell('How much', isHeader: true)],
        [cell('Lamp'), cell('23 €')],
        [cell('Only one')],
      ])
        ShownPiece(ShownTable([row], columns: const [20, 6])),
      ShownPiece(
        ShownTable([
          [for (var i = 0; i < 12; i++) cell('column $i')],
        ], columns: List.filled(12, 8)),
      ),
      const ShownPiece(ShownPicture(alt: 'Only words')),
      ShownPiece(
        ShownPicture(
          remote: Uri.parse('https://img.example/a.png'),
          alt: 'A picture with many words that say what it shows',
          width: 4000,
          height: 3,
        ),
      ),
      _words('the end', quotes: 1),
    ];
    for (final size in const [Size(360, 740), Size(1280, 800)]) {
      for (final scale in [1.0, 2.0]) {
        for (final direction in TextDirection.values) {
          for (final brightness in Brightness.values) {
            await tester.pumpWidget(const SizedBox());
            await _pump(
              tester,
              pieces,
              plain: [_words('plain')],
              mayHide: true,
              isCut: true,
              size: size,
              scale: scale,
              direction: direction,
              brightness: brightness,
            );
            for (var i = 0; i < 40; i++) {
              await tester.drag(
                find.byType(CustomScrollView),
                const Offset(0, -300),
              );
              await tester.pump();
              expect(tester.takeException(), isNull);
            }
            expect(find.text('cut'), findsOneWidget);
          }
        }
      }
    }
  });

  testWidgets('the mark behind a link grows with the text, once', (
    tester,
  ) async {
    final link = ShownLink(
      Uri.parse('https://b.example/'),
      place: 'b.example',
      doubts: const {LinkDoubt.otherPlace},
    );
    final heights = <double>[];
    for (final scale in [1.0, 2.0]) {
      await _pump(
        tester,
        [_words('x', link: link)],
        scale: scale,
        size: const Size(1280, 800),
      );
      heights.add(tester.getRect(find.text('leads to b.example')).height);
    }
    expect(heights.last / heights.first, closeTo(2, 0.1));
  });

  testWidgets('a mail has no look of its own', (tester) async {
    // A mail that writes the words of the app.
    await _pump(tester, [
      const ShownPiece(ShownText([ShownSpan('may hide')], heading: 1)),
      _words('source'),
      _words('leads to bank.example'),
    ]);
    // Neither a note, a button nor a mark comes of it.
    expect(find.byType(AppNotice), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AppMailFacts),
        matching: find.byType(AppIcon),
      ),
      findsNothing,
    );
    for (final piece in find.byType(AppMailPiece).evaluate()) {
      final inside = find.descendant(
        of: find.byElementPredicate((element) => element == piece),
        matching: find.byWidgetPredicate(
          (widget) => widget is AppPressable || widget is AppIcon,
        ),
      );
      expect(inside, findsNothing);
    }
    final spans = tester.widgetList<RichText>(
      find.descendant(
        of: find.byType(AppMailPiece),
        matching: find.byType(RichText),
      ),
    );
    final colors = AppTheme.of(tester.element(find.byType(AppMailPiece).first))
        .colors;
    for (final text in spans) {
      text.text.visitChildren((span) {
        final color = span.style?.color;
        expect(color == null || color == colors.text, isTrue);
        return true;
      });
    }
  });

  testWidgets('one line says what there is to know, and opens for more', (
    tester,
  ) async {
    final remote = ShownPiece(
      ShownPicture(remote: Uri.parse('https://img.example/a.png'), alt: 'cat'),
    );
    final plain = [_words('simple')];
    // The letters of a test are far wider than those of the app.
    await _pump(
      tester,
      [_words('Hi'), remote],
      mayHide: true,
      plain: plain,
      size: const Size(460, 740),
    );
    expect(tester.getSize(find.byType(AppMailFacts)).height, lessThan(52));
    final line = tester.getRect(find.text('may hide')).center.dy;
    for (final word in ['1 waiting', 'source']) {
      expect(tester.getRect(find.text(word)).center.dy, closeTo(line, 1));
    }
    expect(find.text('two versions'), findsNothing);
    for (final more in ['what may hide means', 'pictures', 'load 1', 'plain']) {
      expect(find.text(more), findsNothing);
    }
    final handle = tester.ensureSemantics();
    SemanticsNode button() => tester.getSemantics(find.text('may hide'));
    expect(button(), isSemantics(isButton: true, isExpanded: false));
    await tester.tap(find.text('may hide'));
    await tester.pump();
    expect(button(), isSemantics(isButton: true, isExpanded: true));
    handle.dispose();
    for (final more in ['what may hide means', 'pictures', 'load 1', 'plain']) {
      expect(find.text(more), findsOneWidget);
    }
    // Nothing within the mail offers to load as well.
    expect(find.textContaining('load'), findsOneWidget);
    await tester.tap(find.text('1 waiting'));
    await tester.pump();
    expect(find.text('pictures'), findsNothing);
  });

  testWidgets('the source is above every mail, in the same place', (
    tester,
  ) async {
    final places = <Offset>[];
    for (final mayHide in [true, false]) {
      final shown = await _pump(tester, [
        for (var i = 0; i < 90; i++) _words('Hi'),
      ], mayHide: mayHide);
      expect(find.text('may hide'), mayHide ? findsOneWidget : findsNothing);
      places.add(tester.getTopLeft(find.text('source')));
      await tester.tap(find.text('source'));
      expect(shown.sources, hasLength(1));
    }
    expect(places.first, places.last);
  });

  testWidgets('what the app says begins and ends where the mail does', (
    tester,
  ) async {
    for (final size in const [Size(360, 740), Size(1280, 800)]) {
      for (final direction in TextDirection.values) {
        await _pump(
          tester,
          [_words('Hello there'), _words('old', quotes: 1)],
          mayHide: true,
          size: size,
          direction: direction,
        );
        final isRtl = direction == TextDirection.rtl;
        double start(Finder finder) =>
            isRtl ? tester.getRect(finder).right : tester.getRect(finder).left;
        double end(Finder finder) =>
            isRtl ? tester.getRect(finder).left : tester.getRect(finder).right;
        final piece = find.byType(AppMailPiece).first;
        final sign = find.descendant(
          of: find.byType(AppMailFacts),
          matching: find.byType(AppIcon),
        );
        // One point is the border of the frame, which is painted over.
        expect(start(sign.first), closeTo(start(piece), 1.1));
        expect(start(find.text('show quote')), closeTo(start(piece), 1.1));
        expect(end(find.text('source')), closeTo(end(piece), 1.1));
      }
    }
  });

  testWidgets('no letter of a mail reaches into what the app says', (
    tester,
  ) async {
    // Signs that tower above a letter, and one that is wider than the screen.
    final tower = 'a${'\u0300' * 300}';
    await _pump(tester, [
      _words(tower),
      _words('\u{12219}\uFDFD' * 3),
    ], mayHide: true);
    for (final element in find.byType(AppMailPiece).evaluate()) {
      final clip = find.descendant(
        of: find.byElementPredicate((one) => one == element),
        matching: find.byType(ClipRect),
      );
      final box = tester.renderObject<RenderClipRect>(clip.first);
      final cut = box.clipper!.getClip(box.size);
      final place = box.localToGlobal(cut.topLeft) & cut.size;
      final facts = tester.getRect(find.byType(AppMailFacts));
      expect(place.overlaps(facts), isFalse);
      expect(place.left, greaterThan(0));
      expect(place.right, lessThan(360));
    }
  });

  testWidgets('a quote at the end is folded, one between words is not', (
    tester,
  ) async {
    await _pump(tester, [
      _words('one', quotes: 1),
      _words('answer'),
      _words('two', quotes: 1),
      _words('three', quotes: 2),
    ]);
    expect(_text('one'), findsOneWidget);
    expect(_text('two'), findsNothing);
    await tester.tap(find.text('show quote'));
    await tester.pump();
    expect(_text('three'), findsOneWidget);
    await tester.tap(find.text('hide quote'));
    await tester.pump();
    expect(_text('three'), findsNothing);
    // A mail that is nothing else is no reason to show nothing.
    await _pump(tester, [_words('all', quotes: 1)]);
    expect(_text('all'), findsOneWidget);
    expect(find.text('show quote'), findsNothing);
  });

  testWidgets('two versions to choose from', (tester) async {
    await _pump(tester, [_words('rich')], plain: [_words('simple')]);
    expect(_text('simple'), findsNothing);
    await tester.tap(find.text('two versions'));
    await tester.pump();
    await tester.tap(find.text('plain'));
    await tester.pump();
    expect(_text('simple'), findsOneWidget);
    expect(_text('rich'), findsNothing);
  });

  group('links', () {
    final safe = ShownLink(
      Uri.parse('https://lantern.example/'),
      place: 'lantern.example',
    );
    final other = ShownLink(
      Uri.parse('https://b.example/'),
      place: 'b.example',
      doubts: const {LinkDoubt.imitation},
    );

    testWidgets('are pressed, and a doubtful one says where it leads', (
      tester,
    ) async {
      final shown = await _pump(tester, [
        ShownPiece(
          ShownText([
            const ShownSpan('Go '),
            ShownSpan('first', link: safe),
            const ShownSpan(' or '),
            ShownSpan('the', link: other),
            ShownSpan('re', link: other, isBold: true),
          ]),
        ),
      ]);
      expect(find.text('imitates b.example'), findsOneWidget);
      expect(find.textContaining('leads to'), findsNothing);
      await tester.tapOnText(find.textRange.ofSubstring('first'));
      expect(shown.pressed, [safe]);

      // With the keyboard: a list of both.
      for (var i = 0; i < 8; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final context = primaryFocus?.context;
        if (context?.findAncestorWidgetOfExactType<AppMailPiece>() != null) {
          break;
        }
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('there'), findsOneWidget);
      await tester.tap(find.text('there'));
      await tester.pumpAndSettle();
      expect(shown.pressed, [safe, other]);
    });

    testWidgets('a screen reader finds each of them', (tester) async {
      final handle = tester.ensureSemantics();
      await _pump(tester, [
        ShownPiece(
          ShownText([const ShownSpan('Go '), ShownSpan('here', link: safe)]),
        ),
      ]);
      expect(find.semantics.byLabel('content'), findsOne);
      expect(find.semantics.byLabel('here'), findsOne);
      handle.dispose();
    });
  });

  group('pictures', () {
    testWidgets('from the web wait for a press', (tester) async {
      final asked = <ShownPicture>[];
      final pictures = AppMailPictures((picture, _) {
        asked.add(picture);
        return _image(30, 20);
      });
      addTearDown(pictures.dispose);
      ShownPiece remote(String name) => ShownPiece(
        ShownPicture(remote: Uri.parse('https://img.example/$name'), alt: name),
      );
      await _pump(tester, [
        remote('a'),
        remote('b'),
        remote('b'),
      ], pictures: pictures);
      expect(asked, isEmpty);
      // Not even by a press on the place of one.
      await tester.tap(find.text('a'));
      await tester.pump();
      expect(asked, isEmpty);
      await tester.tap(find.text('2 waiting'));
      await tester.pump();
      await tester.tap(find.text('load 2'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(asked.map((picture) => picture.alt), ['a', 'b', 'b']);
      expect(find.byType(RawImage), findsNWidgets(3));
      expect(find.text('pictures'), findsNothing);
      expect(find.textContaining('waiting'), findsNothing);
    });

    testWidgets('are opened no larger than their place', (tester) async {
      final sides = <int>[];
      final pictures = AppMailPictures((_, side) {
        sides.add(side);
        return _image(3, 3);
      });
      addTearDown(pictures.dispose);
      // Hundreds of them can lie on one screen, each with millions of points.
      await _pump(tester, [
        for (final (width, height) in [(3, 3), (40, 20), (20, 40), (4000, 40)])
          ShownPiece(ShownPicture(path: '2', width: width, height: height)),
        ShownPiece(
          ShownTable(
            [
              [
                for (var i = 0; i < 4; i++)
                  const ShownCell([ShownPicture(path: '3')]),
              ],
            ],
            columns: const [3, 3, 3, 3],
          ),
        ),
        const ShownPiece(ShownPicture(path: '4')),
      ], pictures: pictures);
      expect(sides.take(4), [3, 40, 40, lessThanOrEqualTo(328)]);
      expect(sides.skip(4).take(4), everyElement(lessThan(250)));
      expect(sides.last, 560);
    });

    testWidgets('that came along are opened, and can fail', (tester) async {
      var fails = true;
      final pictures = AppMailPictures(
        (_, _) async =>
            fails ? throw StateError('broken') : await _image(30, 20),
      );
      addTearDown(pictures.dispose);
      await _pump(tester, [
        const ShownPiece(ShownPicture(path: '2', alt: 'cat')),
      ], pictures: pictures);
      await tester.pump();
      expect(find.text('failed'), findsOneWidget);
      fails = false;
      await tester.tap(find.text('retry'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(find.byType(RawImage), findsOneWidget);
    });
  });

  testWidgets('nothing connects while a mail is shown', (tester) async {
    // Only the pictures that somebody asked for could, and those of nobody.
    final tries = <String>[];
    await HttpOverrides.runZoned(
      () => _pump(tester, [
        ShownPiece(
          ShownPicture(remote: Uri.parse('https://img.example/a.png')),
        ),
        _words('x', link: ShownLink(Uri.parse('https://b.example/'))),
      ]),
      createHttpClient: (_) {
        tries.add('client');
        throw const SocketException('no');
      },
    );
    expect(tries, isEmpty);
    // The control: a picture that a widget loads by itself is noticed.
    await HttpOverrides.runZoned(
      () async {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Image.network(
              'https://img.example/a.png',
              errorBuilder: (_, _, _) => const SizedBox(),
            ),
          ),
        );
        await tester.pump();
      },
      createHttpClient: (_) {
        tries.add('client');
        throw const SocketException('no');
      },
    );
    expect(tries, isNotEmpty);
    tester.takeException();
  });

  testWidgets('words can be marked and copied, ours are left out', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await _pump(
      tester,
      [_words('First words'), _words('second words')],
      mayHide: true,
      size: const Size(1280, 800),
    );
    await tester.tapAt(tester.getCenter(_text('First words')));
    await tester.pump(const Duration(seconds: 1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
    await tester.pump();
    expect(copied, contains('First words'));
    expect(copied, contains('second words'));
    expect(copied, isNot(contains('may hide')));
    expect(copied, isNot(contains('source')));
  }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));

  testWidgets('a large mail builds only what is on the screen', (tester) async {
    await _pump(tester, [for (var i = 0; i < 20000; i++) _words('line $i')]);
    expect(find.byType(AppMailPiece).evaluate().length, lessThan(100));
  });

  group('the source', () {
    Future<void> pump(WidgetTester tester, List<String> pages) =>
        tester.pumpWidget(
          WidgetsApp(
            color: AppColors.light.accent,
            debugShowCheckedModeBanner: false,
            onGenerateRoute: (_) => PageRouteBuilder<void>(
              pageBuilder: (_, _, _) => AppTheme(
                child: AppMailSource(
                  pageCount: pages.length,
                  textOf: (page) => pages[page],
                  label: 'source',
                  above: const [Text('back')],
                ),
              ),
            ),
          ),
        );

    testWidgets('shows every letter, page by page', (tester) async {
      final pages = [
        'a\n\nb\n${'x' * 5000}\n',
        'c\n${'😀' * 1000}\n${'line\n' * 100}the end',
      ];
      await pump(tester, pages);
      final seen = <String>{};
      for (var i = 0; i < 100; i++) {
        for (final text in tester.widgetList<Text>(find.byType(Text))) {
          seen.add(text.data!);
        }
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      expect(seen.remove('back'), isTrue);
      expect(seen.any((text) => text.endsWith('the end')), isTrue);
      final letters = seen.join().replaceAll('\n', '');
      expect('x'.allMatches(letters).length, greaterThanOrEqualTo(200));
      for (final text in seen) {
        expect(text.codeUnits.last & 0xFC00, isNot(0xD800));
      }
    });
  });
}
