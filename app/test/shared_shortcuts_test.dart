// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/commands/shortcuts.dart';
import 'package:app/src/commands/shortcuts_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show ProfileStore;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// The server was asked, so what is new here may be told.
final _asked = SharingStatus(
  state: SharingState.active,
  lastDone: DateTime(2027),
);

KeyCombo _combo(String text) => KeyCombo.tryParse(text)!;

FakeAccount _account(FakeSharing? sharing) => FakeAccount(
  chats: [chat('a', name: 'Ben')],
  messages: {
    'a': [message('Hello')],
  },
)..sharing = sharing;

Future<(AppTester, FakeSharing)> _open(
  WidgetTester tester, {
  FakeSharing? sharing,
  Size size = desktop,
  double textScale = 1,
  Locale locale = const Locale('en'),
  DeviceProfile? profile,
}) async {
  final app = await AppTester.create(tester);
  await (profile == null
      ? app.createVault()
      : app.createVault(fill: (db) => ProfileStore.write(db, profile)));
  final shared = sharing ?? (FakeSharing()..status = _asked);
  app.account = _account(shared);
  await app.start(size: size, textScale: textScale, locale: locale);
  await app.unlock();
  return (app, shared);
}

AppShortcuts _shortcuts(AppTester app) =>
    app.container!.read(shortcutsProvider);

KeyCombo? _keysOf(AppTester app, AppAction action) =>
    _shortcuts(app).keymap.comboFor(action);

Map<String, Map<String, Object?>> _told(FakeSharing sharing) =>
    sharing.valuesOf(SharedKind.shortcuts);

void main() {
  void choose(AppTester app, AppAction action, String keys) {
    final shortcuts = _shortcuts(app);
    shortcuts.change(
      shortcuts.keymap
          .assign(action, _combo(keys), system: KeySystem.linux)
          .keymap,
    );
  }

  Future<void> openEditor(AppTester app) async {
    final tester = app.tester;
    ActionScope.registryOf(tester.element(find.byType(AppStage)))
        .run(AppAction.openShortcuts);
    await app.settle();
    expect(find.byType(ShortcutsDialog), findsOneWidget);
  }

  testApp('a choice goes to the other devices, a default as a deletion', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await app.settle();
    expect(_told(sharing), {
      'linux/muteChat': {'combo': 'F6'},
    });
    _shortcuts(app).change(Keymap.defaults);
    await app.settle();
    expect(_told(sharing), isEmpty);
    final record = sharing.recordsOf(SharedKind.shortcuts)['linux/muteChat'];
    expect(record!.isDeleted, isTrue);
  });

  testApp('nothing is told before it is known what the server has', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester, sharing: FakeSharing());
    choose(app, AppAction.muteChat, 'F6');
    await app.settle();
    expect(_told(sharing), isEmpty);
    for (final status in [
      SharingStatus(
        state: SharingState.active,
        lastDone: DateTime(2027),
        newer: const {SharedKind.shortcuts},
      ),
      SharingStatus(state: SharingState.off, lastDone: DateTime(2027)),
    ]) {
      sharing.status = status;
      await app.settle();
      expect(_told(sharing), isEmpty);
    }
    sharing.status = _asked;
    await app.settle();
    expect(_told(sharing), hasLength(1));
  });

  testApp('what another device changed holds, is said and can be undone', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    final first = _keysOf(app, AppAction.muteChat);
    sharing.receive(SharedKind.shortcuts, 'linux/muteChat', {'combo': 'F6'});
    await app.settle();
    expect(_keysOf(app, AppAction.muteChat), _combo('F6'));

    // It is still said after a lock.
    app.newAccount = () => _account(sharing);
    await app.lock();
    expect(_keysOf(app, AppAction.muteChat), first);
    await app.unlock();
    expect(_keysOf(app, AppAction.muteChat), _combo('F6'));
    await openEditor(app);
    expect(find.textContaining('A shortcut was changed on'), findsOneWidget);
    final row = find.descendant(
      of: find.byKey(const ValueKey(AppAction.muteChat)),
      matching: find.textContaining('From another device. Before: '),
    );
    expect(row, findsOneWidget);

    await app.press('Bring back');
    expect(_keysOf(app, AppAction.muteChat), first);
    expect(row, findsNothing);
    final record = sharing.recordsOf(SharedKind.shortcuts)['linux/muteChat'];
    expect(record!.stamp.device, sharing.device, reason: 'others hear of it');
    await app.press('Undo');
    expect(_keysOf(app, AppAction.muteChat), _combo('F6'));
  });

  testApp('keeping it ends the notice, and it does not come back', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    await openEditor(app);
    sharing.receive(SharedKind.shortcuts, 'linux/muteChat', {'combo': 'F6'});
    await app.settle();
    await app.press('Keep');
    expect(find.textContaining('was changed on'), findsNothing);
    app.newAccount = () => _account(sharing);
    await app.lock();
    await app.unlock();
    expect(_shortcuts(app).before, isEmpty);
    expect(_keysOf(app, AppAction.muteChat), _combo('F6'));
  });

  testApp('undoing a reset ends when another device changes something', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await openEditor(app);
    await app.press('Reset all');
    expect(find.text('Undo'), findsOneWidget);
    sharing.receive(SharedKind.shortcuts, 'linux/reply', {'combo': 'F7'});
    await app.settle();
    expect(find.text('Undo'), findsNothing);
    expect(_keysOf(app, AppAction.reply), _combo('F7'));
  });

  testApp('undoing a reset does not end when the server has it', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await openEditor(app);
    await app.press('Reset all');
    sharing.status = SharingStatus(
      state: SharingState.active,
      lastDone: DateTime(2028),
    );
    await app.settle();
    await app.press('Undo');
    expect(_keysOf(app, AppAction.muteChat), _combo('F6'));
  });

  testApp('what was chosen here and has gone meanwhile is said', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await app.settle();
    final made = sharing.recordsOf(SharedKind.shortcuts)['linux/muteChat']!;
    sharing.receive(
      SharedKind.shortcuts,
      'linux/muteChat',
      null,
      time: made.stamp.time,
      device: made.stamp.device,
    );
    await app.settle();
    expect(_keysOf(app, AppAction.muteChat), isNot(_combo('F6')));
    expect(_shortcuts(app).before, {AppAction.muteChat: _combo('F6')});
  });

  testApp('the keys of a Mac and what is unknown change nothing here', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    final before = {for (final a in AppAction.values) a: _keysOf(app, a)};
    final foreign = {
      'apple/muteChat': {'combo': 'F6'},
      'linux/fromTheFuture': {'combo': 'F7', 'later': 1},
      'linux/reply': {
        'chord': ['alt+X'],
      },
      'linux/react': {'combo': 'primary+V'},
    };
    foreign.forEach(
      (key, value) => sharing.receive(SharedKind.shortcuts, key, value),
    );
    await app.settle();
    expect({for (final a in AppAction.values) a: _keysOf(app, a)}, before);
    expect(_shortcuts(app).before, isEmpty);
    choose(app, AppAction.lock, 'F8');
    await app.settle();
    expect(_told(sharing), {
      ...foreign,
      'linux/lock': {'combo': 'F8'},
    });
  });

  testApp('two commands with the same keys: the later one, also here', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await app.settle();
    sharing.receive(SharedKind.shortcuts, 'linux/reply', {
      'combo': 'F6',
    }, time: DateTime(2100).millisecondsSinceEpoch);
    await app.settle();
    expect(_shortcuts(app).keymap.actionFor(_combo('F6')), AppAction.reply);
    // A clock that is wrong keeps nobody from changing it.
    choose(app, AppAction.reply, 'F7');
    await app.settle();
    expect(_told(sharing)['linux/reply'], {'combo': 'F7'});
  });

  testApp('they belong to the person: the next account gets them', (
    tester,
  ) async {
    final (app, _) = await _open(tester);
    choose(app, AppAction.muteChat, 'F6');
    await app.settle();
    final next = FakeSharing()..status = _asked;
    app.newAccount = () => _account(next);
    await app.lock();
    await app.unlock();
    await app.settle();
    expect(_told(next), {
      'linux/muteChat': {'combo': 'F6'},
    });
  });

  testApp('without sharing nothing is said and nothing is missing', (
    tester,
  ) async {
    final (app, sharing) = await _open(tester);
    app.account.sharing = null;
    app.account.state = AccountState.signedOut;
    await app.settle();
    choose(app, AppAction.muteChat, 'F6');
    sharing.receive(SharedKind.shortcuts, 'linux/reply', {'combo': 'F7'});
    await app.settle();
    expect(_told(sharing).keys, ['linux/reply']);
    expect(_keysOf(app, AppAction.reply), _combo('alt+A'));
  });

  testApp('a workplace device takes no part', (tester) async {
    final (app, sharing) = await _open(
      tester,
      profile: const WorkplaceProfile(KeptDays.seven),
    );
    choose(app, AppAction.muteChat, 'F6');
    sharing.receive(SharedKind.shortcuts, 'linux/reply', {'combo': 'F7'});
    await app.settle();
    expect(_told(sharing).keys, ['linux/reply']);
    expect(_keysOf(app, AppAction.reply), _combo('alt+A'));
  });

  testApp('large text and many keys fit on a computer', (tester) async {
    final (app, sharing) = await _open(
      tester,
      textScale: 2,
      locale: const Locale('de'),
    );
    choose(app, AppAction.muteChat, 'primary+alt+shift+PageDown');
    sharing.receive(SharedKind.shortcuts, 'linux/nextLane', {
      'combo': 'primary+alt+shift+PageUp',
    });
    await app.settle();
    await openEditor(app);
    for (final action in [AppAction.nextLane, AppAction.muteChat]) {
      final name = find.byKey(ValueKey(action));
      await tester.scrollUntilVisible(
        name,
        200,
        scrollable: find
            .descendant(
              of: find.byType(ShortcutsDialog),
              matching: find.byType(Scrollable),
            )
            .last,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testApp('from right to left it fits too, and is read with its name', (
    tester,
  ) async {
    final (app, sharing) = await _open(
      tester,
      size: const Size(360, 640),
      textScale: 2,
    );
    sharing.receive(SharedKind.shortcuts, 'linux/goBack', {'combo': 'F6'});
    await app.settle();
    await openEditor(app);
    final said = find.bySemanticsLabel(
      RegExp(r'^.+\. From another device\. Before: .+$'),
    );
    expect(said, findsOneWidget);
    await app.showMirrored(
      UncontrolledProviderScope(
        container: (app.phase as Unlocked).content,
        child: ActionScope(
          registry: ActionRegistry(),
          keymap: Keymap.defaults,
          child: const ShortcutsDialog(),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final row = find.byKey(const ValueKey(AppAction.goBack));
    final name = find.descendant(of: row, matching: find.byType(Text)).first;
    expect(tester.getTopRight(name).dx, greaterThan(tester.getCenter(row).dx));
    expect(
      tester.getTopLeft(find.byType(AppKeyRecorder).first).dx,
      lessThan(180),
    );
  });

  testApp('the notice fits on a small screen with large text', (tester) async {
    final (app, sharing) = await _open(
      tester,
      size: const Size(360, 640),
      textScale: 2,
      locale: const Locale('de'),
    );
    for (final (action, keys) in [('reply', 'F6'), ('react', 'F7')]) {
      sharing.receive(SharedKind.shortcuts, 'linux/$action', {'combo': keys});
    }
    await app.settle();
    await openEditor(app);
    expect(
      find.textContaining('2 Tastenkürzel wurden auf einem anderen'),
      findsOneWidget,
    );
    expect(find.widgetWithText(AppButton, 'Zurückholen'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
