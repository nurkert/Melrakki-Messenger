// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// All codewords of a code of 21 squares, as a scanner takes them off the
/// picture. By ISO/IEC 18004: the mask from the format, then in pairs of columns
/// up and down from the right, past everything that is fixed.
List<int> _codewords(bool Function(int row, int column) isDark) {
  var mask = 0;
  for (final column in [2, 3, 4]) {
    mask = mask << 1 | (isDark(8, column) ? 1 : 0);
  }
  mask ^= 5; // The format has a mask of its own.
  bool isMasked(int i, int j) =>
      [
        (i + j) % 2,
        i % 2,
        j % 3,
        (i + j) % 3,
        (i ~/ 2 + j ~/ 3) % 2,
        i * j % 2 + i * j % 3,
        (i * j % 2 + i * j % 3) % 2,
        ((i + j) % 2 + i * j % 3) % 2,
      ][mask] ==
      0;
  bool isFixed(int i, int j) =>
      i == 6 || j == 6 || i < 9 && j < 9 || i < 9 && j > 12 || i > 12 && j < 9;
  final bits = <int>[];
  var isUp = true;
  for (var right = 20; right > 0; right -= 2) {
    if (right == 6) right--;
    for (var step = 0; step < 21; step++) {
      final i = isUp ? 20 - step : step;
      for (final j in [right, right - 1]) {
        if (!isFixed(i, j)) bits.add(isDark(i, j) != isMasked(i, j) ? 1 : 0);
      }
    }
    isUp = !isUp;
  }
  return [
    for (var at = 0; at < bits.length; at += 8)
      bits.sublist(at, at + 8).fold(0, (sum, bit) => sum << 1 | bit),
  ];
}

void main() {
  // Invented, and as long as that of a messenger.
  final long = 'example://link?${'uuid=invented&key=Zm9vYmFy' * 8}';

  /// Whether each square of the drawn code is dark, in its middle, and all
  /// colours in the picture.
  Future<(List<List<bool>>, Set<int>)> drawn(
    WidgetTester tester,
    ScanSquares squares, {
    required double pixelRatio,
    Brightness brightness = Brightness.light,
  }) async {
    final key = GlobalKey();
    tester.view.devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          devicePixelRatio: pixelRatio,
          platformBrightness: brightness,
        ),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: AppTheme(
            child: Center(
              child: SizedBox(
                width: 301,
                child: RepaintBoundary(
                  key: key,
                  child: AppScanCode(squares: squares, label: 'To scan'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    late int side;
    late ByteData bytes;
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      side = (301 * pixelRatio).floor();
      bytes = (await image.toByteData())!;
      expect(image.width, (301 * pixelRatio).ceil());
      image.dispose();
    });
    final width = (301 * pixelRatio).ceil();
    int shade(int x, int y) => bytes.getUint8((y * width + x) * 4);
    final square = side ~/ (squares.count + 8);
    final start = (side - square * squares.count) ~/ 2;
    // The quiet zone is light on every side.
    for (var i = start - 4 * square; i < side - start; i += square) {
      expect(shade(start - 1, i.clamp(start, side)), 255);
      expect(shade(i.clamp(start, side), start - 4 * square), 255);
    }
    return (
      [
        for (var row = 0; row < squares.count; row++)
          [
            for (var column = 0; column < squares.count; column++)
              shade(
                    start + column * square + square ~/ 2,
                    start + row * square + square ~/ 2,
                  ) <
                  128,
          ],
      ],
      {
        for (var y = start; y < side - start; y++)
          for (var x = start; x < side - start; x++) shade(x, y),
      },
    );
  }

  test('the example of the standard', () {
    final squares = ScanSquares.of('01234567')!;
    expect(squares.count, 21);
    expect(_codewords(squares.isDark), [
      // The content and what fills it up, then the correction of level M.
      ...[0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11],
      ...[0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11],
      ...[0xA5, 0x24, 0xD4, 0xC1, 0xED, 0x36, 0xC7, 0x87, 0x2C, 0x55],
    ]);
  });

  for (final pixelRatio in [1.0, 1.5, 2.0, 3.0]) {
    testWidgets('what is drawn is the code, sharp at $pixelRatio', (
      tester,
    ) async {
      for (final brightness in Brightness.values) {
        final small = ScanSquares.of('01234567')!;
        final (squares, shades) = await drawn(
          tester,
          small,
          pixelRatio: pixelRatio,
          brightness: brightness,
        );
        // Read from the picture alone.
        expect(_codewords((row, column) => squares[row][column]).take(6), [
          0x10,
          0x20,
          0x0C,
          0x56,
          0x61,
          0x80,
        ]);
        expect(shades, {0, 255}, reason: 'no edge between the pixels');
      }
      final code = ScanSquares.of(long)!;
      final (squares, shades) = await drawn(
        tester,
        code,
        pixelRatio: pixelRatio,
      );
      expect(squares, [
        for (var row = 0; row < code.count; row++)
          [for (var c = 0; c < code.count; c++) code.isDark(row, c)],
      ]);
      expect(shades, {0, 255});
    });
  }

  testWidgets('between two pixels of the screen it stays sharp', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: AppTheme(
          child: Center(
            child: RepaintBoundary(
              key: key,
              child: SizedBox(
                width: 301,
                height: 301,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0.4, 0.4, 0.6, 0.6),
                  child: AppScanCode(
                    squares: ScanSquares.of('01234567')!,
                    label: 'To scan',
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final bytes = (await image.toByteData())!;
      image.dispose();
      expect(
        {
          for (var y = 40; y < 260; y++)
            for (var x = 40; x < 260; x++) bytes.getUint8((y * 301 + x) * 4),
        },
        {0, 255},
      );
    });
  });

  test('empty and far too long is none, and long has less correction', () {
    expect(ScanSquares.of(''), isNull);
    expect(ScanSquares.of('x' * 1300), isNull);
    expect(ScanSquares.of('x' * 5000), isNull);
    expect(ScanSquares.of('x' * 412)!.count, 15 * 4 + 17);
    expect(ScanSquares.of('x' * 1273)!.count, 25 * 4 + 17);
  });

  testWidgets('a screen reader hears what it is for, and nothing prints it', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final squares = ScanSquares.of(long)!;
    await drawn(tester, squares, pixelRatio: 1);
    expect(find.bySemanticsLabel('To scan'), findsOneWidget);
    final tree = tester.binding.rootElement!.toStringDeep();
    final spoken = tester
        .binding
        .renderViews
        .first
        .owner!
        .semanticsOwner!
        .rootSemanticsNode!
        .toStringDeep();
    for (final text in [tree, spoken, '$squares']) {
      expect(text, isNot(contains('invented')));
    }
    handle.dispose();
  });

  testWidgets('another code takes the same room', (tester) async {
    await drawn(tester, ScanSquares.of('01234567')!, pixelRatio: 2);
    final before = tester.getRect(find.byType(AppScanCode));
    await drawn(tester, ScanSquares.of(long)!, pixelRatio: 2);
    expect(tester.getRect(find.byType(AppScanCode)), before);
  });
}
