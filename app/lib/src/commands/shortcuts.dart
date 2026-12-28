// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../start/shortcut_store.dart';

/// The shortcuts as they hold now, for the whole app. What a person changed is
/// in the vault, so while it is locked the first ones hold.
///
/// Everything reads them from here through `ActionScope`: tooltips, the menu
/// bar, the palette and the keys themselves. So a change holds at once.
final shortcutsProvider = Provider((ref) {
  final shortcuts = AppShortcuts();
  ref.onDispose(shortcuts.dispose);
  return shortcuts;
});

final class AppShortcuts extends ChangeNotifier {
  AppShortcuts({this._now = DateTime.now});

  final DateTime Function() _now;
  KeyChoices _choices = KeyChoices(keySystem);
  Map<AppAction, KeyCombo?> _before = const {};
  final _chosen = StreamController<void>.broadcast(sync: true);
  ShortcutStore? _store;
  Future<void> _writing = Future.value();
  bool _isKept = true;
  bool _isRecording = false;
  bool _hasKeyboard = false;

  Keymap get keymap => _choices.keymap;
  KeyChoices get choices => _choices;

  /// What another device has changed here, with the keys from before, until
  /// somebody has looked at it: [bringBack] or [keepChanged].
  Map<AppAction, KeyCombo?> get before => _before;

  /// Whether the vault is open and the choices of the user are here.
  bool get isOpen => _store != null;

  /// Something was chosen on this device.
  Stream<void> get chosen => _chosen.stream;

  /// Whether the last change could be written. Otherwise it holds until the
  /// app is locked.
  bool get isKept => _isKept;

  /// While somebody presses new keys, no command may run.
  bool get isRecording => _isRecording;
  set isRecording(bool value) {
    if (_isRecording == value) return;
    _isRecording = value;
    notifyListeners();
  }

  /// Whether there is a keyboard with modifiers. On a phone nobody knows
  /// before one of its keys was pressed.
  bool get hasKeyboard => _hasKeyboard || !isTouchPlatform;

  void onKey(KeyEvent event) {
    if (_hasKeyboard || !_onlyReal(event.logicalKey)) return;
    _hasKeyboard = true;
    notifyListeners();
  }

  /// The keyboard on the screen has none of these.
  static bool _onlyReal(LogicalKeyboardKey key) =>
      isModifierKey(key) ||
      key == LogicalKeyboardKey.tab ||
      key == LogicalKeyboardKey.escape ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowUp;

  /// Reads what was changed. Never fails: without it the first ones hold.
  Future<void> open(Database database) async {
    try {
      final store = await ShortcutStore.open(database, keySystem);
      final choices = await store.read();
      final before = await store.readBefore();
      _choices = choices;
      _before = _known(before);
      _store = store;
      _isKept = true;
    } on Object {
      _store = null;
      _isKept = false;
    }
    notifyListeners();
  }

  static Map<AppAction, KeyCombo?> _known(Map<String, String?> before) => {
    for (final action in AppAction.values)
      if (before.containsKey(action.name))
        action: switch (before[action.name]) {
          final text? => KeyCombo.tryParse(text),
          null => null,
        },
  };

  /// The vault locks.
  void close() {
    _store = null;
    _choices = KeyChoices(keySystem);
    _before = const {};
    _isRecording = false;
    _isKept = true;
    notifyListeners();
  }

  /// Completes when everything is written.
  Future<void> get written => _writing;

  /// Somebody has chosen on this device.
  void change(Keymap next) {
    final old = keymap;
    if (identical(old, next)) return;
    final news = _choices.toward(next, _now());
    _choices = _choices.and(news);
    _before = {
      for (final MapEntry(key: action, value: combo) in _before.entries)
        // Whoever changes it now has seen it.
        if (keymap.comboFor(action) == old.comboFor(action)) action: combo,
    };
    _keep(news);
    _chosen.add(null);
  }

  /// Takes over what the devices share. If it [isForeign], the keys that change
  /// here are noted, and the ones from before are offered.
  void receive(List<KeyChoice> news, {required bool isForeign}) {
    if (news.isEmpty) return;
    final old = keymap;
    _choices = _choices.and(news);
    final now = keymap;
    _before = {
      for (final action in AppAction.values)
        if (_before.containsKey(action) ||
            isForeign && old.comboFor(action) != now.comboFor(action))
          if ((_before.containsKey(action)
                  ? _before[action]
                  : old.comboFor(action))
              case final combo when combo != now.comboFor(action))
            action: combo,
    };
    _keep(news);
  }

  /// Takes the keys from before for everything that another device has changed.
  void bringBack() {
    change(keymap.withAll(_before, keySystem));
    keepChanged();
  }

  void keepChanged() {
    if (_before.isEmpty) return;
    _before = const {};
    _keep(const []);
  }

  void _keep(List<KeyChoice> news) {
    notifyListeners();
    final store = _store;
    final before = {
      for (final MapEntry(key: action, value: combo) in _before.entries)
        action.name: combo?.toString(),
    };
    // One after the other, in the order they were made.
    _writing = _writing.then((_) async {
      var isKept = false;
      if (store != null) {
        try {
          await store.write(news, before);
          isKept = true;
        } on Object {
          // It is said in the dialog.
        }
      }
      if (_store != store || _isKept == isKept) return;
      _isKept = isKept;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    unawaited(_chosen.close());
    super.dispose();
  }
}
