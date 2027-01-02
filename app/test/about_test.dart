// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/src/about/about_dialog.dart';
import 'package:app/src/about/newer_version.dart';
import 'package:app/src/about/terms_list.dart';
import 'package:app/src/about/this_build.dart';
import 'package:app/src/brand.g.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/about.dart';
import 'support/app_tester.dart';
import 'support/fake_account.dart';

void main() {
  Future<AppTester> begin(WidgetTester tester, {Size size = desktop}) async {
    final app = await AppTester.create(tester);
    app.account = FakeAccount();
    await app.createVault();
    await app.start(size: size);
    await app.unlock();
    return app;
  }

  testWidgets('is the last line in the account and says the version', (
    tester,
  ) async {
    final app = await begin(tester);
    await app.run(AppAction.openAccount);
    final rows = tester.widgetList<AppRow>(find.byType(AppRow));
    expect(rows.last.title, 'About this app');
    await app.tap(find.text('About this app'));
    expect(find.text(Brand.name), findsOneWidget);
    expect(
      find.text('Version ${Brand.version}, build ${Brand.build}'),
      findsOneWidget,
    );
    expect(find.textContaining('AGPL-3.0-or-later'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(AppAboutDialog), findsNothing);
  });

  testWidgets('copies the version and the system, and nothing else', (
    tester,
  ) async {
    final app = await begin(tester);
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    await app.run(AppAction.openAbout);
    await app.press('Copy the details');
    final text = (copied.single! as Map)['text'] as String;
    // What can be read above the button is what is copied.
    expect(tester.widget<AppDetails>(find.byType(AppDetails)).text, text);
    expect(text.split('\n'), [
      '${Brand.name} ${Brand.version}+${Brand.build}',
      if (ThisBuild.commit.isNotEmpty) 'Commit: ${ThisBuild.commit}',
      'System: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
      startsWith('Processor: '),
    ]);
    expect(text, isNot(contains(app.account.identity!.userId)));
    expect(text, isNot(contains(Platform.localHostname)));
  });

  testWidgets('names the licence and the exception with all their words', (
    tester,
  ) async {
    final app = await begin(tester);
    await app.run(AppAction.openAbout);
    await app.tap(find.text('Licence'));
    await app.tap(find.text('The whole licence'));
    await app.until(
      () => find
          .textContaining('GNU AFFERO GENERAL PUBLIC LICENSE')
          .evaluate()
          .isNotEmpty,
    );
    // Nothing on this page can take the keyboard, and it is long.
    double top() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byType(TermsList),
            matching: find.byType(Scrollable),
          ),
        )
        .position
        .pixels;
    expect(top(), 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await app.settle();
    expect(top(), isPositive);
    await app.tap(find.bySemanticsLabel('Back').last);
    await app.tap(find.text('The exception'));
    await app.until(
      () => find.textContaining('Apple App Store').evaluate().isNotEmpty,
    );
    await app.tap(find.bySemanticsLabel('Back').last);
    await app.tap(find.bySemanticsLabel('Back').last);
    expect(find.text('Privacy'), findsOneWidget);
  });

  testWidgets('leads to the source after saying where it is', (tester) async {
    final app = await begin(tester);
    await app.run(AppAction.openAbout);
    await app.tap(find.text('Source'));
    expect(app.opened, isEmpty);
    expect(find.text('${ThisBuild.source()}'), findsOneWidget);
    await app.press('Open');
    expect(app.opened, [ThisBuild.source()]);
    expect(
      '${ThisBuild.source(commit: 'abc123')}',
      '${Brand.repository}/tree/abc123',
    );
  });

  testWidgets('finds what is inside by its name and by its terms', (
    tester,
  ) async {
    addParts();
    final app = await begin(tester);
    await app.run(AppAction.openAbout);
    await app.tap(find.text('Licences of what is inside'));
    await app.until(() => find.text('invented-ropes').evaluate().isNotEmpty);
    final field = find.descendant(
      of: find.byType(AppAboutDialog),
      matching: find.byType(EditableText),
    );
    List<String> names() => [
      for (final row in tester.widgetList<AppRow>(
        find.descendant(
          of: find.byType(ListView),
          matching: find.byType(AppRow),
        ),
      ))
        row.title,
    ];
    // In the order of the alphabet, and without a name that is none.
    expect(names(), ['Aurora', 'invented-knots', 'invented-ropes']);
    await tester.enterText(field, 'INVENTED kno');
    await app.settle();
    expect(names(), ['invented-knots']);
    await tester.enterText(field, 'harbour');
    await app.settle();
    expect(names(), ['invented-knots', 'invented-ropes']);
    expect(find.text('In the text of the licence'), findsOneWidget);
    await tester.enterText(field, 'nowhere');
    await app.settle();
    expect(names(), isEmpty);
    expect(find.text('Nothing in here fits that.'), findsOneWidget);
    await tester.enterText(field, 'ropes');
    await app.settle();
    await app.tap(find.text('invented-ropes'));
    expect(find.text('Take what the harbour gives.'), findsOneWidget);
    expect(find.text('And give the rope back.'), findsOneWidget);
    // Back to the same search.
    await app.tap(find.bySemanticsLabel('Back').last);
    expect(names(), ['invented-ropes']);
  });

  test('the list that Flutter packs names the native libraries', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final packed = await rootBundle.load('NOTICES.Z');
    final lines = utf8
        .decode(gzip.decode(Uint8List.sublistView(packed)))
        .split('\n')
        .toSet();
    for (final name in [
      'SQLCipher', 'OpenSSL', 'libsodium', 'vodozemac', 'aws-lc-sys', //
      'mail-parser', 'opus', 'Unicode CLDR', 'flutter', 'matrix',
    ]) {
      expect(lines, contains(name));
    }
  });

  testWidgets('shows the notes of this version', (tester) async {
    final app = await AppTester.create(tester);
    app
      ..account = FakeAccount()
      ..assets = NotedAssets(inventedNotes);
    await app.createVault();
    await app.start();
    await app.unlock();
    await app.run(AppAction.openAbout);
    await app.tap(find.text('What is in this version'));
    expect(find.text('What works'), findsOneWidget);
    expect(find.text('Knots that hold'), findsOneWidget);
    expect(find.text('Was geht'), findsNothing);
  });

  testWidgets('has no line for notes that nobody wrote', (tester) async {
    final app = await AppTester.create(tester);
    app
      ..account = FakeAccount()
      ..assets = NotedAssets('{}');
    await app.createVault();
    await app.start();
    await app.unlock();
    await app.run(AppAction.openAbout);
    expect(find.text('Licence'), findsOneWidget);
    expect(find.text('What is in this version'), findsNothing);
  });

  group('a newer version', () {
    Future<AppTester> look(WidgetTester tester) async {
      final app = await begin(tester);
      await app.run(AppAction.openAbout);
      await app.tap(find.text('Look for a newer version'));
      return app;
    }

    testWidgets('is asked for only after saying whom, and once', (
      tester,
    ) async {
      var asked = 0;
      final answer = Completer<String?>();
      final app = await look(tester);
      app.newestVersion = () {
        asked++;
        return answer.future;
      };
      expect(find.textContaining('This asks github.com'), findsOneWidget);
      expect(find.textContaining('your internet address'), findsOneWidget);
      expect(asked, 0);
      await app.press('Ask github.com');
      await tester.tap(find.byType(AppSpinner));
      await app.settle();
      expect(asked, 1);
      answer.complete('99.0.0');
      await app.settle();
      expect(find.text('Version 99.0.0 is there'), findsOneWidget);
      expect(find.textContaining('This asks'), findsNothing);
      await app.press('Open the page');
      expect(app.opened, isEmpty);
      await app.press('Open');
      expect(app.opened, [
        Uri.parse('${Brand.repository}/releases/tag/v99.0.0'),
      ]);
    });

    testWidgets('that is none says so', (tester) async {
      final app = await look(tester);
      for (final answer in [Brand.version, '0.0.1', null]) {
        app.newestVersion = () async => answer;
        await app.press('Ask github.com');
        expect(
          find.text('There is no newer version than yours, ${Brand.version}.'),
          findsOneWidget,
        );
        expect(find.text('Ask github.com'), findsNothing);
        expect(find.text('Open the page'), findsNothing);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        await app.tap(find.text('Look for a newer version'));
      }
    });

    testWidgets('can be asked for again when nobody answered', (tester) async {
      final app = await look(tester);
      app.newestVersion = () async => throw const NotLooked();
      await app.press('Ask github.com');
      expect(find.textContaining('has not answered'), findsOneWidget);
      expect(find.text('Open the page'), findsOneWidget);
      app.newestVersion = () async => '99.0.0';
      await app.press('Try again');
      expect(find.textContaining('has not answered'), findsNothing);
      expect(find.text('Version 99.0.0 is there'), findsOneWidget);
    });

    testWidgets(
      'is nothing to look for where a store brings it',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        final app = await begin(tester, size: phone);
        await app.run(AppAction.openAbout);
        expect(find.text('Licence'), findsOneWidget);
        expect(find.text('Look for a newer version'), findsNothing);
      },
    );
  });

  testWidgets(
    'stands at the top of the menu of a Mac',
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    (tester) async {
      final app = await AppTester.create(tester);
      app.account = FakeAccount();
      await app.createVault();
      await app.start();
      PlatformMenuItem first() {
        final bar = tester.widget<PlatformMenuBar>(
          find.byType(PlatformMenuBar),
        );
        return (bar.menus.first as PlatformMenu).menus.first.members.first;
      }

      // Locked, the system says the version.
      expect(
        first(),
        isA<PlatformProvidedMenuItem>().having(
          (item) => item.type,
          'type',
          PlatformProvidedMenuItemType.about,
        ),
      );
      await app.unlock();
      expect(first().label, 'About ${Brand.name}');
      first().onSelected!();
      await app.settle();
      expect(find.byType(AppAboutDialog), findsOneWidget);
      await app.lock();
      expect(app.phase, isA<Locked>());
      expect(first(), isA<PlatformProvidedMenuItem>());
    },
  );
}
