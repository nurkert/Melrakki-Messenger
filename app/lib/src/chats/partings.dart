// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'chat_actions.dart';
import 'session_providers.dart';

/// Whether somebody else can manage a chat once the user is gone.
enum Successor {
  /// Also where nothing has to be managed, as with one person.
  exists,
  asking,
  none,

  /// The server did not say.
  unknown,
}

/// A chat that the user leaves. It is out of the list already, and can still
/// come back until [isSent].
@immutable
final class Parting {
  const Parting(
    this.chat, {
    this.successor = Successor.exists,
    this.canComeBack = true,
    this.isSent = false,
    this.wasOpen = false,
  });

  final Chat chat;
  final Successor successor;

  /// Whether the door stays open. Known before the toast is shown.
  final bool canComeBack;

  /// The server is asked now. Nobody can take it back any more.
  final bool isSent;

  /// Taken back, the chat is opened again.
  final bool wasOpen;

  Parting copyWith({Successor? successor, bool? canComeBack, bool? isSent}) =>
      Parting(
        chat,
        successor: successor ?? this.successor,
        canComeBack: canComeBack ?? this.canComeBack,
        isSent: isSent ?? this.isSent,
        wasOpen: wasOpen,
      );
}

/// The chats that are being left, by their ID.
///
/// The server hears nothing before the time to undo is over, and that time only
/// runs while the app is in front. Whoever leaves, locks or ends the app before
/// finds the chat gone and the toast there again, with all of its time: neither
/// is a chat lost that nobody could bring back, nor is it there again as if
/// nothing had been said. Without an answer of the server the chat is there
/// again, and it is said why.
final partingsProvider = NotifierProvider<Partings, Map<String, Parting>>(
  Partings.new,
);

final class Partings extends Notifier<Map<String, Parting>> {
  static const _name = 'leaving:';

  Timer? _timer;
  bool _isAway = false;
  AppLifecycleListener? _lifecycle;

  @override
  Map<String, Parting> build() {
    ref.watch(userIdProvider);
    _lifecycle?.dispose();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    _isAway = _isOutOfSight(WidgetsBinding.instance.lifecycleState);
    ref
      ..onDispose(() {
        _timer?.cancel();
        _lifecycle?.dispose();
        _lifecycle = null;
      })
      ..listen(accountStateProvider, (_, account) {
        // Nothing of it goes over into the next session.
        if (account == AccountState.ended ||
            account == AccountState.signedOut) {
          scheduleMicrotask(takeAllBack);
        }
      })
      // A provider may not change while another one does.
      ..listen(chatsProvider, (_, _) => scheduleMicrotask(_onChats));
    // Whoever locked or ended the app before the time was over.
    final store = ref.read(localStoreProvider);
    final left = {
      for (final chat in ref.read(chatsProvider))
        if (store['$_name${chat.id}'] != null)
          chat.id: Parting(chat, successor: Successor.asking),
    };
    if (left.isNotEmpty) scheduleMicrotask(() => _askAll(left.values));
    return left;
  }

  ChatAccount get _account => ref.read(accountProvider);
  ChatActions get _toasts => ref.read(chatToastProvider.notifier);

  static bool _isOutOfSight(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    _ => false,
  };

  void _onLifecycle(AppLifecycleState lifecycle) {
    final isAway = _isOutOfSight(lifecycle);
    if (isAway == _isAway) return;
    _isAway = isAway;
    // Nobody can see the toast. All of its time comes back with the user.
    isAway ? _timer?.cancel() : _wait();
  }

  Iterable<Parting> get _waiting => state.values.where((p) => !p.isSent);

  /// Takes [chat] out of the list, and leaves it once the time to undo is over.
  /// One that came through a bridge is only hidden: whether leaving it would
  /// also leave the group at the other service, nobody can know here.
  Future<void> leave(Chat chat) async {
    final id = chat.id;
    if (state.containsKey(id)) return;
    _timer?.cancel();
    final wasOpen = ref.read(openChatProvider) == id;
    final parting = Parting(
      chat,
      successor: Successor.asking,
      wasOpen: wasOpen,
    );
    state = {...state, id: parting};
    if (wasOpen) ref.read(openChatProvider.notifier).open(null);
    final store = ref.read(localStoreProvider);
    store['$_name$id'] = 'waiting';
    // The next moment can be the last one of the app.
    unawaited(store.flush());
    await _askAll([parting]);
  }

  /// Finds out what leaving these would mean, and only then lets time run.
  Future<void> _askAll(Iterable<Parting> partings) async {
    await Future.wait([for (final parting in partings) _ask(parting.chat)]);
    if (ref.mounted) _wait();
  }

  Future<void> _ask(Chat chat) async {
    final id = chat.id;
    var isFromBridge = chat.bridge != null || chat.isWithBot;
    if (!isFromBridge) {
      try {
        isFromBridge = await _account.isFromBridge(id);
      } on AccountException {
        // Nobody can tell, so nothing is done that cannot be undone.
        isFromBridge = true;
      }
    }
    if (!_isStillWaiting(id)) return;
    if (isFromBridge) {
      final wasOpen = state[id]!.wasOpen;
      _forget(id);
      ref.read(hiddenChatsProvider.notifier).hide(chat);
      return _toasts.show(
        ChatToast(
          ChatNote.hidden,
          chat: chat,
          onAction: () async {
            ref.read(hiddenChatsProvider.notifier).show(id);
            if (wasOpen) ref.read(openChatProvider.notifier).open(id);
          },
        ),
      );
    }
    if (chat.isDirect) return _learn(id, Successor.exists, canComeBack: true);
    ChatSettings? settings;
    try {
      settings = await _account.openSettings(id);
      if (!_isStillWaiting(id)) return;
      final now = settings.state;
      final canComeBack = now.access == ChatAccess.everybody;
      final manages = now.role.index <= ChatRole.admin.index;
      if (!manages || now.hasAllMembers) {
        return _learn(
          id,
          manages && now.isOnlyAdmin ? Successor.none : Successor.exists,
          canComeBack: canComeBack,
        );
      }
      // This one asks the server, which can take a while. It is said meanwhile.
      _learn(id, Successor.asking, canComeBack: canComeBack);
      _showToast();
      await settings.loadMembers();
      if (!_isStillWaiting(id)) return;
      _learn(
        id,
        settings.state.isOnlyAdmin ? Successor.none : Successor.exists,
        canComeBack: canComeBack,
      );
    } on AccountException {
      if (_isStillWaiting(id)) {
        _learn(
          id,
          Successor.unknown,
          canComeBack: settings?.state.access == ChatAccess.everybody,
        );
      }
    } finally {
      unawaited(settings?.close());
    }
  }

  bool _isStillWaiting(String id) =>
      ref.mounted && state[id] != null && !state[id]!.isSent;

  void _learn(String id, Successor successor, {required bool canComeBack}) =>
      state = {
        ...state,
        id: state[id]!.copyWith(successor: successor, canComeBack: canComeBack),
      };

  /// All of them have the same time from now on, and one press brings all of
  /// them back.
  void _wait() {
    _timer?.cancel();
    if (_waiting.isEmpty) return;
    _showToast();
    if (_isAway || _waiting.any((p) => p.successor == Successor.asking)) return;
    _timer = Timer(AppDurations.undo, () => unawaited(_finish()));
  }

  void _showToast() => _toasts.show(
    ChatToast(ChatNote.leaving, onAction: () async => takeAllBack()),
    // It goes with the last of them.
    lasts: true,
  );

  /// The toast can have made room for another one.
  void _endToast() {
    if (ref.read(chatToastProvider)?.note == ChatNote.leaving) {
      _toasts.show(null);
    }
  }

  void takeAllBack() {
    if (!ref.mounted) return;
    _timer?.cancel();
    final back = [..._waiting];
    for (final parting in back) {
      _forget(parting.chat.id);
    }
    _endToast();
    final open = back.where((p) => p.wasOpen).lastOrNull;
    if (open != null && ref.read(openChatProvider) == null) {
      ref.read(openChatProvider.notifier).open(open.chat.id);
    }
  }

  /// Whoever opens the chat, by a notice or from the search, wants it.
  void takeBack(String id) {
    if (!_isStillWaiting(id)) return;
    _forget(id);
    if (_waiting.isEmpty) {
      _timer?.cancel();
      _endToast();
    }
  }

  void _forget(String id) {
    state = {...state}..remove(id);
    final store = ref.read(localStoreProvider);
    store['$_name$id'] = null;
    unawaited(store.flush());
  }

  Future<void> _finish() async {
    final now = [..._waiting];
    state = {
      ...state,
      for (final parting in now)
        parting.chat.id: parting.copyWith(isSent: true),
    };
    _endToast();
    for (final Parting(:chat) in now) {
      final problem = await problemIn(() => _account.leave(chat.id));
      if (!ref.mounted) return;
      if (problem == null || !_isThere(chat.id)) {
        ref.read(localStoreProvider)['$_name${chat.id}'] = null;
        // Otherwise it goes with the next news of the list, and is not seen
        // again until then.
        if (!_isThere(chat.id)) _forget(chat.id);
        continue;
      }
      // The app is locking. It is asked again after that.
      if (problem.failure == AccountFailure.wrongState) return;
      _forget(chat.id);
      _toasts.show(ChatToast(ChatNote.notLeft, chat: chat, problem: problem));
    }
  }

  bool _isThere(String id) => ref.read(chatsProvider).any((c) => c.id == id);

  void _onChats() {
    if (!ref.mounted) return;
    // Left on another device, or put out by others.
    final gone = [
      for (final id in state.keys)
        if (!_isThere(id)) id,
    ];
    gone.forEach(_forget);
    if (gone.isNotEmpty && _waiting.isEmpty) {
      _timer?.cancel();
      _endToast();
    }
    // After a start some chats come late.
    final store = ref.read(localStoreProvider);
    final late = [
      for (final chat in ref.read(chatsProvider))
        if (store['$_name${chat.id}'] != null && !state.containsKey(chat.id))
          Parting(chat, successor: Successor.asking),
    ];
    if (late.isEmpty) return;
    state = {...state, for (final parting in late) parting.chat.id: parting};
    unawaited(_askAll(late));
  }
}

/// Chats of bridges that the user has put out of the list, by their ID, and
/// how far they had come then. Only here: neither the server nor the other
/// service hears of it. The next message brings one back, and so does opening
/// it from the search.
final hiddenChatsProvider =
    NotifierProvider<HiddenChats, Map<String, DateTime>>(HiddenChats.new);

final class HiddenChats extends Notifier<Map<String, DateTime>> {
  static const _name = 'hidden:';
  static final _start = DateTime.utc(1970);

  @override
  Map<String, DateTime> build() {
    ref
      ..watch(userIdProvider)
      ..listen(chatsProvider, (_, _) => scheduleMicrotask(_onChats));
    final store = ref.read(localStoreProvider);
    return {
      for (final name in store.namesWith(_name))
        name.substring(_name.length): DateTime.tryParse(store[name]!) ?? _start,
    };
  }

  static bool _isOver(Chat chat, DateTime until) =>
      chat.lastMessage?.time.isAfter(until) ?? false;

  void hide(Chat chat) {
    final until = chat.lastMessage?.time ?? _start;
    state = {...state, chat.id: until};
    ref.read(localStoreProvider)['$_name${chat.id}'] = until
        .toUtc()
        .toIso8601String();
  }

  void show(String id) {
    if (!ref.mounted || !state.containsKey(id)) return;
    state = {...state}..remove(id);
    ref.read(localStoreProvider)['$_name$id'] = null;
  }

  /// What came back stays, also if its newest message is deleted.
  void _onChats() {
    if (!ref.mounted) return;
    for (final chat in ref.read(chatsProvider)) {
      if (state[chat.id] case final until? when _isOver(chat, until)) {
        show(chat.id);
      }
    }
  }
}

/// The IDs of the chats that the list leaves out.
final awayChatsProvider = Provider<Set<String>>((ref) {
  final leaving = ref.watch(partingsProvider).keys;
  final hidden = ref.watch(hiddenChatsProvider);
  return {
    ...leaving,
    if (hidden.isNotEmpty)
      for (final chat in ref.watch(chatsProvider))
        if (hidden[chat.id] case final until?
            when !HiddenChats._isOver(chat, until))
          chat.id,
  };
});
