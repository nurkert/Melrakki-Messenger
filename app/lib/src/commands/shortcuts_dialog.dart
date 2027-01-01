// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/action_labels.dart';
import '../../l10n/generated/app_localizations.dart';
import '../protection/protection.dart';
import '../scheduled/scheduled_providers.dart';
import '../shared/action_button.dart';
import '../workplace/kept_chats.dart';
import 'shortcuts.dart';

/// Every command with its keys, to look them up and to change them. Any key
/// can be free here, and two commands never share one: they swap.
class ShortcutsDialog extends ConsumerStatefulWidget {
  const ShortcutsDialog({super.key});

  @override
  ConsumerState<ShortcutsDialog> createState() => _ShortcutsDialogState();
}

class _ShortcutsDialogState extends ConsumerState<ShortcutsDialog> {
  /// Windows lower than this have no room for a second field.
  static const _roomForFilter = 700.0;

  late final AppShortcuts _shortcuts = ref.read(shortcutsProvider);
  final _filter = TextEditingController();
  AppAction? _recording;

  /// What was just done, or why it was not.
  String? _said;

  /// What held before everything was reset, as long as that can be undone.
  Keymap? _before;

  /// What held right after that. Once another device has changed something, it
  /// cannot be undone any more: that would take its change back too.
  Keymap? _after;
  Timer? _undoing;

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _undoing?.cancel();
    _filter.dispose();
    if (_recording != null) {
      final shortcuts = _shortcuts;
      // Nothing may change while widgets go.
      scheduleMicrotask(() => shortcuts.isRecording = false);
    }
    super.dispose();
  }

  void _say(String? text) => setState(() => _said = text);

  void _record(AppAction? action) {
    if (!mounted) return;
    _recording = action;
    _shortcuts.isRecording = action != null;
    _say(
      action == null ? null : _texts.shortcutRecording(_texts.action(action)),
    );
  }

  void _change(Keymap next, String said) {
    _undoing?.cancel();
    _before = null;
    _record(null);
    _shortcuts.change(next);
    _say(said);
  }

  AppLocalizations get _texts => AppLocalizations.of(context);

  String _keys(KeyCombo? combo) =>
      // In one piece, wherever the line breaks.
      _texts.keys(combo, onApple: isApplePlatform).join('\u00a0');

  String _modifier(KeyModifier modifier) =>
      _texts.modifiers({modifier}, onApple: isApplePlatform).single;

  void _onCombo(AppAction action, KeyCombo combo) {
    final texts = _texts;
    final problem = problemOf(action, combo, keySystem);
    if (problem != null) return _say(_refusal(problem, combo.modifiers));
    final change = _shortcuts.keymap.assign(action, combo, system: keySystem);
    if (change.keymap == _shortcuts.keymap) {
      _record(null);
      return _say(texts.shortcutUnchanged);
    }
    _change(
      change.keymap,
      _done(change, texts.shortcutSet(texts.action(action), _keys(combo))),
    );
  }

  /// What else a change did. Commands that nobody can see yet give their keys
  /// away without a word.
  String _done(KeymapChange change, String said) {
    final other = change.swappedWith;
    if (other == null || !_isOffered(other)) return said;
    final name = _texts.action(other);
    final keys = _keys(change.keymap.comboFor(other));
    return keys.isEmpty
        ? '$said ${_texts.shortcutLost(name)}'
        : _texts.shortcutSwapped(name, keys);
  }

  /// Whether this command can be found here. One that its device or its server
  /// does not have would only raise questions.
  bool _isOffered(AppAction action) =>
      action.isOffered &&
      !(action.isForWindow && isTouchPlatform) &&
      action.isOn(isApple: isApplePlatform) &&
      !(action.isForWorkplace && ref.read(keptChatsProvider) == null) &&
      switch (action) {
        AppAction.lock => ref.read(protectionProvider).isProtected,
        AppAction.protect => !ref.read(protectionProvider).isProtected,
        // Elsewhere it is on the lock screen.
        AppAction.eraseDevice =>
          ref.read(keptChatsProvider) != null ||
              !ref.read(protectionProvider).isProtected,
        _ => true,
      } &&
      !(action.isForScheduling && !ref.read(hasScheduledProvider));

  void _restore(AppAction action) {
    final change = _shortcuts.keymap.restore(action, system: keySystem);
    _change(
      change.keymap,
      _done(change, switch (change.keymap.comboFor(action)) {
        null => _texts.shortcutLost(_texts.action(action)),
        final combo => _texts.shortcutSet(_texts.action(action), _keys(combo)),
      }),
    );
  }

  void _reset() {
    final before = _shortcuts.keymap;
    _change(
      isApplePlatform ? Keymap.appleDefaults : Keymap.defaults,
      _texts.shortcutsResetDone,
    );
    _undoUntil(before);
  }

  void _undoUntil(Keymap before) {
    _before = before;
    _after = _shortcuts.keymap;
    _undoing = Timer(AppDurations.undo, () => setState(() => _before = null));
  }

  /// What another device has changed is as it was before.
  void _bringBack() {
    final before = _shortcuts.keymap;
    _undoing?.cancel();
    _record(null);
    _shortcuts.bringBack();
    _say(_texts.shortcutsBroughtBack);
    _undoUntil(before);
  }

  void _undo() {
    _change(_before!, '');
    _say(null);
  }

  String _refusal(ComboProblem? problem, Set<KeyModifier> held) {
    final texts = _texts;
    final strong = _modifier(KeyModifier.primary);
    final other = _texts.modifiers({
      if (isApplePlatform) KeyModifier.primary,
      KeyModifier.alt,
    }, onApple: isApplePlatform).join();
    return switch (problem) {
      null => texts.shortcutUnknown,
      ComboProblem.collidesWithTyping => texts.shortcutTyping(strong, other),
      ComboProblem.typesCharacter when isApplePlatform =>
        texts.shortcutTypesApple(
          texts.modifiers(held, onApple: true).join(' '),
          strong,
        ),
      ComboProblem.typesCharacter => texts.shortcutTypes('$strong + $other'),
      ComboProblem.editsText => texts.shortcutEdits,
      ComboProblem.ownedBySystem => texts.shortcutOwned,
    };
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _shortcuts,
    builder: (context, _) => _dialog(context),
  );

  Widget _dialog(BuildContext context) {
    final texts = _texts;
    final theme = AppTheme.of(context);
    final keymap = _shortcuts.keymap;
    final hasFilter = MediaQuery.sizeOf(context).height >= _roomForFilter;
    // The server can begin or stop to offer them.
    ref.watch(hasScheduledProvider);
    final wanted = hasFilter ? SearchText.fold(_filter.text.trim()) : '';
    final shown = [
      for (final action in AppAction.values)
        if (_isOffered(action) &&
            SearchText.fold(texts.action(action)).contains(wanted))
          action,
    ];
    final isChanged = AppAction.values.any(keymap.isChanged);
    final undo = _before == null || _after != keymap ? null : _undo;
    final changed = _shortcuts.before.keys.where(_isOffered).length;
    final said =
        _said ??
        (_shortcuts.isKept
            ? texts.shortcutsHint
            : ref.read(protectionProvider).isProtected
            ? texts.shortcutsNotKept
            : texts.shortcutsNotKeptOpen);
    return AppActions(
      handlers: {
        // The same keys close it again.
        AppAction.openShortcuts: () => Navigator.pop(context),
        AppAction.undo: undo,
      },
      child: AppDialog.pages(
        width: _width,
        isHigh: true,
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: null,
        pages: [
          AppDialogPage(
            key: const ValueKey('shortcuts'),
            title: texts.actionOpenShortcuts,
            head: Padding(
              padding: const EdgeInsets.fromLTRB(26, 8, 26, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Two lines, so that nothing moves below another sentence.
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: MediaQuery.textScalerOf(context)
                          .scale(AppTextSizes.small * 3),
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        said,
                        style: theme.text(
                          AppTextSizes.small,
                          color: _said == null ? theme.colors.textMuted : null,
                        ),
                      ),
                    ),
                  ),
                  if (hasFilter) ...[
                    const SizedBox(height: 8),
                    AppSearchField(
                      controller: _filter,
                      label: texts.shortcutsSearch,
                      clearLabel: texts.searchClear,
                      touch: isTouchPlatform,
                      // The keyboard of a phone would cover the commands.
                      autofocus: !isTouchPlatform,
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              if (undo != null)
                AppButton(label: texts.undo, onPressed: undo)
              else
                AppButton(
                  label: texts.shortcutsReset,
                  onPressed: isChanged ? _reset : null,
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (changed > 0)
                  Semantics(
                    liveRegion: true,
                    child: AppNotice(
                      icon: AppIcon(AppIcons.info),
                      text: texts.shortcutsChangedThere(changed),
                      actions: [
                        AppButton(
                          label: texts.shortcutsBringBack,
                          onPressed: _bringBack,
                        ),
                        AppButton(
                          label: texts.shortcutsKeep,
                          onPressed: _shortcuts.keepChanged,
                        ),
                      ],
                    ),
                  ),
                if (shown.isEmpty)
                  Text(
                    texts.searchNothing,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.textMuted,
                    ),
                  ),
                for (final group in ActionGroup.values)
                  if (shown.any((a) => a.group == group)) ...[
                    AppSectionLabel(texts.actionGroup(group)),
                    for (final action in shown)
                      if (action.group == group) _row(action, keymap),
                  ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(AppAction action, Keymap keymap) {
    final texts = _texts;
    final theme = AppTheme.of(context);
    final name = texts.action(action);
    final keys = shortcutOf(context, action);
    final first = action.defaultCombo(isApple: isApplePlatform);
    final before = _shortcuts.before.containsKey(action)
        ? texts.shortcutChangedThere(switch (_keys(_shortcuts.before[action])) {
            '' => texts.shortcutNone,
            final keys => keys,
          })
        : null;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(
          child: Text(name, style: theme.text(AppTextSizes.body)),
        ),
        if (before != null)
          Text(
            before,
            // The name above is only to be seen.
            semanticsLabel: '$name. $before',
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
      ],
    );
    final controls = [
      if (keymap.isChanged(action))
        AppIconButton(
          icon: AppIcon(AppIcons.retry, size: AppTextSizes.title),
          label: texts.shortcutRestore(
            name,
            first == null ? texts.shortcutNone : _keys(first),
          ),
          touch: isTouchPlatform,
          onPressed: () => _restore(action),
        ),
      AppKeyRecorder(
        label: _recording == action
            ? '$name, ${texts.shortcutPress}'
            : keys.isEmpty
            ? texts.shortcutChangeNone(name)
            : texts.shortcutChange(name, keys.join(' ')),
        keys: keys,
        noneLabel: texts.shortcutNone,
        recordingLabel: texts.shortcutPress,
        keysOf: (held) => texts.modifiers(held, onApple: isApplePlatform),
        isRecording: _recording == action,
        onRecording: (isOn) {
          if (isOn) return _record(action);
          // Another one may record already.
          if (_recording != action) return;
          _record(null);
          _say(texts.shortcutUnchanged);
        },
        onCombo: (combo) => _onCombo(action, combo),
        onClear: () => _change(keymap.clear(action), texts.shortcutLost(name)),
        onUnusable: (problem) => _say(_refusal(problem, const {})),
        onWaiting: () => _say(texts.shortcutWaiting),
      ),
    ];
    return Container(
      key: ValueKey(action),
      constraints: const BoxConstraints(minHeight: 44),
      padding: const EdgeInsetsDirectional.only(start: 8),
      child: _isNarrow(context)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                words,
                Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: controls,
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: words),
                const SizedBox(width: 10),
                ...controls,
              ],
            ),
    );
  }

  static const _width = 520.0;

  /// Large letters leave no room for keys beside a name, also in a large window.
  static bool _isNarrow(BuildContext context) =>
      math.min(MediaQuery.sizeOf(context).width, _width) <
      MediaQuery.textScalerOf(context).scale(300);
}
