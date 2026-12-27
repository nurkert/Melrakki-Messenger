// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _onPhone = TargetPlatformVariant({TargetPlatform.iOS});

void main() {
  /// What the system was asked for.
  late List<MethodCall> asked;
  String? clipboard;

  void useClipboard(WidgetTester tester, String? text) {
    clipboard = text;
    asked = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        asked.add(call);
        return switch (call.method) {
          'Clipboard.hasStrings' => {'value': clipboard != null},
          'Clipboard.getData' => {'text': clipboard},
          _ => null,
        };
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
  }

  Iterable<String> readings() =>
      asked.map((c) => c.method).where((m) => m == 'Clipboard.getData');

  Widget app(Widget child, {bool hasSystemMenu = false}) => WidgetsApp(
    color: const Color(0xFFFFFFFF),
    localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
    builder: (context, _) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(supportsShowingSystemContextMenu: hasSystemMenu),
      child: AppTheme(
        settings: const AppearanceSettings(),
        child: Overlay.wrap(
          child: Center(child: SizedBox(width: 400, child: child)),
        ),
      ),
    ),
  );

  Widget secret(
    TextEditingController controller, {
    List<String>? hints = const [AutofillHints.password],
    FocusNode? focus,
  }) => AppTextField(
    label: 'Passphrase',
    controller: controller,
    focusNode: focus,
    revealLabel: 'Show',
    concealLabel: 'Hide',
    autofillHints: hints,
  );

  TextEditingController text([String value = '']) {
    final controller = TextEditingController(text: value);
    addTearDown(controller.dispose);
    return controller;
  }

  testWidgets('a manager gets a name that nobody sees', (tester) async {
    useClipboard(tester, null);
    final controller = text();
    await tester.pumpWidget(
      app(AppSecretGroup(account: 'App, here', child: secret(controller))),
    );
    await tester.showKeyboard(find.byType(EditableText));
    final fields = tester.testTextInput.setClientArgs!['fields'] as List;
    final sent = [
      for (final field in fields.cast<Map<String, Object?>>())
        field['autofill']! as Map<String, Object?>,
    ];
    expect([
      for (final field in sent) (field['hints']! as List).single,
    ], unorderedEquals(['username', 'password']));
    final name = sent.firstWhere(
      (f) => (f['hints']! as List).single == 'username',
    );
    expect((name['editingValue']! as Map)['text'], 'App, here');
    expect(find.text('App, here'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('App, here')), findsNothing);

    // Both come at once, and the name changes nothing.
    final group = tester.state<AutofillGroupState>(find.byType(AutofillGroup));
    for (final client in group.autofillClients.toList()) {
      client.autofill(const TextEditingValue(text: 'filled in'));
    }
    await tester.pump();
    expect(controller.text, 'filled in');

    // Without hints it keeps managers out.
    await tester.pumpWidget(app(secret(controller, hints: null)));
    await tester.showKeyboard(find.byType(EditableText));
    expect(tester.testTextInput.setClientArgs!['autofill'], isNull);
  });

  testWidgets('what did not work is not offered for keeping', (tester) async {
    useClipboard(tester, null);
    await tester.pumpWidget(app(AppSecretGroup(child: secret(text()))));
    await tester.showKeyboard(find.byType(EditableText));
    tester.testTextInput.log.clear();
    await tester.pumpWidget(app(const SizedBox()));
    expect(
      tester.testTextInput.log
          .where((c) => c.method == 'TextInput.finishAutofillContext')
          .single
          .arguments,
      isFalse,
    );
  });

  testWidgets('pastes in one press, and reads nothing before', (tester) async {
    useClipboard(tester, null);
    final controller = text();
    await tester.pumpWidget(app(secret(controller)));
    await tester.pump();
    expect(find.bySemanticsLabel('Paste'), findsNothing);
    expect(find.bySemanticsLabel('Show'), findsOneWidget);

    // Somebody copies it in another app and comes back.
    clipboard = 'one from a manager\n';
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
    expect(readings(), isEmpty);
    await tester.tap(find.bySemanticsLabel('Paste'));
    await tester.pumpAndSettle();
    expect(readings(), hasLength(1));
    expect(controller.text, 'one from a manager');
    // It gives way to the eye, and is back when the field is empty.
    expect(find.bySemanticsLabel('Paste'), findsNothing);
    expect(find.bySemanticsLabel('Show'), findsOneWidget);
    controller.clear();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Paste'), findsOneWidget);
  });

  testWidgets('a key in one piece fills all groups, in every spelling', (
    tester,
  ) async {
    final groups = [for (var i = 0; i < 13; i++) 'AB${i % 10}Z'];
    for (final spelling in [
      groups.join('-'),
      groups.join(' '),
      groups.join().toLowerCase(),
      ' ${groups.join('\n')}\n',
    ]) {
      useClipboard(tester, spelling);
      final controller = text();
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await tester.pumpWidget(
        app(
          AppKeyField(
            key: UniqueKey(),
            controller: controller,
            focusNode: focus,
            label: 'Key',
            autofillHints: const [AutofillHints.password],
            describe: (n, l, s) => '$n',
            onSubmitted: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final height = tester.getSize(find.byType(AppKeyField)).height;
      await tester.tap(find.bySemanticsLabel('Paste'));
      await tester.pumpAndSettle();
      expect(controller.text, groups.join('-'), reason: spelling);
      expect(find.semantics.byLabel('Paste'), findsNothing);
      expect(tester.getSize(find.byType(AppKeyField)).height, height);

      // The same from a manager that fills the field.
      controller.clear();
      tester
          .state<EditableTextState>(find.byType(EditableText))
          .autofill(TextEditingValue(text: spelling));
      await tester.pump();
      expect(controller.text, groups.join('-'), reason: spelling);
    }
  });

  testWidgets('no letter is lost when a program types', (tester) async {
    useClipboard(tester, null);
    final controller = text();
    await tester.pumpWidget(app(secret(controller)));
    await tester.showKeyboard(find.byType(EditableText));
    const words = 'kiesel laterne moos dachs';
    for (var i = 1; i <= words.length; i++) {
      tester.testTextInput.enterText(words.substring(0, i));
      await tester.pump(const Duration(milliseconds: 2));
    }
    expect(controller.text, words);
  });

  testWidgets('an iPhone shows its own menu where a password can come in', (
    tester,
  ) async {
    useClipboard(tester, 'something');
    Iterable<MethodCall> menus() =>
        asked.where((c) => c.method == 'ContextMenu.showSystemContextMenu');
    final controller = text();
    await tester.pumpWidget(app(secret(controller), hasSystemMenu: true));
    await tester.pumpAndSettle();
    await tester.showKeyboard(find.byType(EditableText));
    final field = tester.state<EditableTextState>(find.byType(EditableText));
    field.showToolbar();
    await tester.pump();
    // Without a list, or the entry for passwords would be missing.
    expect((menus().single.arguments as Map).keys, ['targetRect']);
    expect(find.byType(AppTextMenu), findsNothing);
    field.hideToolbar();
    await tester.pump();

    // What is selected is not for the services of the system.
    controller
      ..text = 'typed'
      ..selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    await tester.pump();
    field.showToolbar();
    await tester.pump();
    expect(find.byType(AppTextMenu), findsOneWidget);
    expect(menus(), hasLength(1));
    field.hideToolbar();

    // Nor is any other field.
    await tester.pumpWidget(
      app(secret(controller, hints: null), hasSystemMenu: true),
    );
    controller.clear();
    await tester.showKeyboard(find.byType(EditableText));
    tester.state<EditableTextState>(find.byType(EditableText)).showToolbar();
    await tester.pump();
    expect(menus(), hasLength(1));
    expect(defaultTargetPlatform, TargetPlatform.iOS);
  }, variant: _onPhone);

  testWidgets('something to agree to says so', (tester) async {
    var value = false;
    await tester.pumpWidget(
      app(
        StatefulBuilder(
          builder: (context, setState) => AppCheckRow(
            label: 'I agree',
            value: value,
            onChanged: (isOn) => setState(() => value = isOn),
          ),
        ),
      ),
    );
    final row = find.bySemanticsLabel('I agree');
    expect(tester.getSemantics(row), isSemantics(isChecked: false));
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(value, isTrue);
    expect(tester.getSemantics(row), isSemantics(isChecked: true));
  });
}
