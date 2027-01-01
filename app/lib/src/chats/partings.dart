// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/signed_out_chats.dart';
import '../shared/clock.dart';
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
    this.losesUnsent = false,
    this.lastMessage,
  });

  final Chat chat;
  final Successor successor;

  /// Whether the door stays open. Known before the toast is shown.
  final bool canComeBack;

  /// The server is asked now. Nobody can take it back any more.
  final bool isSent;

  /// Taken back, the chat is opened again.
  final bool wasOpen;

  /// Something that the user wrote there has not been sent, and goes too.
  final bool losesUnsent;

  /// The ID of the newest message when the user let go of the chat.
  final String? lastMessage;

  Parting copyWith({Successor? successor, bool? canComeBack, bool? isSent}) =>
      Parting(
        chat,
        successor: successor ?? this.successor,
        canComeBack: canComeBack ?? this.canComeBack,
        isSent: isSent ?? this.isSent,
        wasOpen: wasOpen,
        losesUnsent: losesUnsent,
        lastMessage: lastMessage,
      );
}

/// Whether a bridge, or somebody who says to be one, has marked a chat, by its
/// ID. True as well if nobody can tell: then nothing final is done.
final isFromBridgeProvider = FutureProvider.family<bool, String>((
  ref,
  chatId,
) async {
  // Nobody asks an account that is over.
  if (ref.watch(userIdProvider) == null) return false;
  try {
    return await ref.watch(accountProvider).isFromBridge(chatId);
  } on AccountException {
    return true;
  }
});

/// Whether something that the user wrote in [chat] has not been sent.
bool hasUnsent(ChatAccount account, Chat chat) =>
    (account.draftOf(chat.id)?.text.trim().isNotEmpty ?? false) ||
    switch (chat.lastMessage?.delivery) {
      Delivery.sending || Delivery.failed => true,
      _ => false,
    };

/// Whether putting [chat] out of the list only hides it, as far as this is
/// known by now. Its button, its menu and what happens go by the same.
bool onlyHides(Chat chat, AsyncValue<bool> isFromBridge) =>
    chat.bridge != null || chat.isWithBot || (isFromBridge.value ?? false);

/// The chats that are being left, by their ID.
///
/// The server hears nothing before the time to undo is over, and that time only
/// runs while the app is in front and the toast with the way back is there. Whoever leaves, locks or ends the app before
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

  /// So many are looked at, and may only be hidden. Nothing is said before.
  int _unsorted = 0;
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
          scheduleMicrotask(_endAll);
        } else {
          scheduleMicrotask(_onChats);
        }
      })
      // A provider may not change while another one does.
      ..listen(chatsProvider, (_, _) => scheduleMicrotask(_onChats));
    // Whoever locked or ended the app before the time was over.
    final store = ref.read(localStoreProvider);
    final left = {
      for (final chat in ref.read(chatsProvider))
        if (store['$_name${chat.id}'] case final last?)
          chat.id: _partingOf(chat, last),
    };
    if (left.isNotEmpty) scheduleMicrotask(() => _askAll(left.values));
    scheduleMicrotask(_onChats);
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

  static const _noMessage = 'none';

  Parting _partingOf(Chat chat, String last, {bool wasOpen = false}) => Parting(
    chat,
    successor: Successor.asking,
    wasOpen: wasOpen,
    lastMessage: last == _noMessage ? null : last,
    losesUnsent: hasUnsent(_account, chat),
  );

  /// Whether the other person has written since. Nobody has read that, and it
  /// would be gone. In a group somebody always writes: there it does not count.
  bool _isWanted(Parting parting, Chat now) {
    final last = now.lastMessage;
    return now.isDirect &&
        last != null &&
        last.senderId != ref.read(userIdProvider) &&
        last.id != parting.lastMessage &&
        // Not an older one, because the newest was deleted.
        !last.time.isBefore(parting.chat.lastMessage?.time ?? last.time);
  }

  /// Without the way back no time runs. It comes again after another toast.
  void onToast(ChatToast? toast) {
    if (_waiting.isEmpty || toast?.note == ChatNote.leaving) return;
    _timer?.cancel();
    if (toast == null) scheduleMicrotask(_wait);
  }

  Iterable<Parting> get _waiting => state.values.where((p) => !p.isSent);

  bool _hasScheduled(String id) =>
      _account.scheduled.all.any((message) => message.chatId == id);

  /// The chat stays, and it is asked in full what is to happen: what waits
  /// there could go out before the time to undo is over, or while the app is
  /// covered.
  void _askInFull(Chat chat) {
    if (state.containsKey(chat.id)) _forget(chat.id);
    if (_waiting.isEmpty) {
      _timer?.cancel();
      _endToast();
    }
    ref.read(leavingQuestionProvider.notifier).ask(chat);
  }

  /// Takes [chat] out of the list, and leaves it once the time to undo is over.
  /// One that came through a bridge is only hidden: whether leaving it would
  /// also leave the group at the other service, nobody can know here. Where
  /// something is scheduled, the user is asked first and in full.
  Future<void> leave(Chat chat) async {
    final id = chat.id;
    if (state.containsKey(id)) return;
    if (_hasScheduled(id) && !await _isFromBridge(chat)) {
      if (ref.mounted && !state.containsKey(id)) _askInFull(chat);
      return;
    }
    if (!ref.mounted || state.containsKey(id)) return;
    _timer?.cancel();
    final wasOpen = ref.read(openChatProvider) == id;
    final last = chat.lastMessage?.id ?? _noMessage;
    final parting = _partingOf(chat, last, wasOpen: wasOpen);
    state = {...state, id: parting};
    if (wasOpen) ref.read(openChatProvider.notifier).open(null);
    final store = ref.read(localStoreProvider);
    store['$_name$id'] = last;
    // The next moment can be the last one of the app.
    unawaited(store.flush());
    // What was said before makes room, now that there is something newer.
    if (ref.read(chatToastProvider)?.note != ChatNote.leaving) {
      _toasts.show(null);
    }
    await _askAll([parting]);
  }

  /// Finds out what leaving these would mean, and only then lets time run.
  Future<void> _askAll(Iterable<Parting> partings) async {
    await Future.wait([for (final parting in partings) _ask(parting.chat)]);
    if (ref.mounted) _wait();
  }

  Future<bool> _isFromBridge(Chat chat) async {
    if (chat.bridge != null || chat.isWithBot) return true;
    try {
      // Asked anew: a mark can have come since the row was drawn.
      return await _account.isFromBridge(chat.id);
    } on AccountException {
      // Nobody can tell, so nothing is done that cannot be undone.
      return true;
    }
  }

  Future<void> _ask(Chat chat) async {
    final id = chat.id;
    _unsorted++;
    final isFromBridge = await _isFromBridge(chat);
    _unsorted--;
    if (!_isStillWaiting(id)) return;
    // Since the user let go of it, as after a restart.
    if (!isFromBridge && _hasScheduled(id)) return _askInFull(chat);
    if (isFromBridge) {
      final wasOpen = state[id]!.wasOpen;
      _forget(id);
      ref.read(hiddenChatsProvider.notifier).hide(chat);
      return _toasts.show(
        ChatToast(
          ChatNote.hidden,
          chat: chat,
          hasScheduled: _hasScheduled(id),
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
      _wait();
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
    if (!ref.mounted || _unsorted > 0 || _waiting.isEmpty) return;
    // Another toast is read first. This one comes after it.
    final toast = ref.read(chatToastProvider);
    if (toast != null && toast.note != ChatNote.leaving) return;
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

  void _endAll() {
    if (!ref.mounted) return;
    takeAllBack();
    [...state.keys].forEach(_forget);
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
      // Another device has scheduled something there.
      if (problem.failure == AccountFailure.unsentMessages) {
        _askInFull(chat);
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
    final chats = {for (final chat in ref.read(chatsProvider)) chat.id: chat};
    // Left on another device, or put out by others.
    final gone = [
      for (final id in state.keys)
        if (!chats.containsKey(id)) id,
    ];
    final wanted = [
      for (final parting in _waiting)
        if (chats[parting.chat.id] case final now? when _isWanted(parting, now))
          now,
    ];
    gone.forEach(_forget);
    for (final Chat(:id) in wanted) {
      _forget(id);
    }
    if ((gone.isNotEmpty || wanted.isNotEmpty) && _waiting.isEmpty) {
      _timer?.cancel();
      _endToast();
    }
    if (wanted.lastOrNull case final chat?) {
      _toasts.show(ChatToast(ChatNote.wanted, chat: chat));
    }
    final store = ref.read(localStoreProvider);
    // Whoever comes back into a chat one day does not leave it by an old note.
    // Not right after a start, when the account does not know all of them yet.
    if (ref.read(accountStateProvider) == AccountState.online) {
      for (final name in store.namesWith(_name)) {
        if (!chats.containsKey(name.substring(_name.length))) {
          store[name] = null;
        }
      }
    }
    // After a start some chats come late.
    final late = [
      for (final chat in ref.read(chatsProvider))
        if (store['$_name${chat.id}'] case final last?
            when !state.containsKey(chat.id))
          _partingOf(chat, last),
    ];
    if (late.isEmpty) return;
    state = {...state, for (final parting in late) parting.chat.id: parting};
    unawaited(_askAll(late));
  }
}

/// A chat that the user wants to leave although something is scheduled there.
/// Whoever shows the question takes it.
final leavingQuestionProvider = NotifierProvider<LeavingQuestion, Chat?>(
  LeavingQuestion.new,
);

final class LeavingQuestion extends Notifier<Chat?> {
  @override
  Chat? build() {
    ref.watch(userIdProvider);
    return null;
  }

  void ask(Chat chat) => state = chat;

  void take() => state = null;
}

/// Up to where the user knew a chat that was put out of the list.
typedef HiddenSince = ({DateTime time, String? message});

/// Chats of bridges that the user has put out of the list, by their ID. Only
/// here: neither the server nor the other service hears of it. The next message
/// brings one back, and so does opening it from the search.
final hiddenChatsProvider =
    NotifierProvider<HiddenChats, Map<String, HiddenSince>>(HiddenChats.new);

final class HiddenChats extends Notifier<Map<String, HiddenSince>> {
  static const _name = 'hidden:';

  @override
  Map<String, HiddenSince> build() {
    ref
      ..watch(userIdProvider)
      ..listen(accountStateProvider, (_, _) => scheduleMicrotask(_onChats))
      ..listen(chatsProvider, (_, _) => scheduleMicrotask(_onChats));
    scheduleMicrotask(_onChats);
    final store = ref.read(localStoreProvider);
    return {
      for (final name in store.namesWith(_name))
        name.substring(_name.length): _read(store[name]!),
    };
  }

  static HiddenSince _read(String value) {
    final [time, ...message] = value.split(' ');
    return (
      time: DateTime.tryParse(time) ?? DateTime.utc(1970),
      message: message.firstOrNull,
    );
  }

  /// A bridge gives a message the time of the other service, which can lie
  /// before the last one. So an unread one counts too, whatever its time is.
  static bool isOver(Chat chat, HiddenSince since) {
    final last = chat.lastMessage;
    return last != null &&
        last.id != since.message &&
        last.key != since.message &&
        (last.time.isAfter(since.time) || chat.unread > 0 || chat.mentions > 0);
  }

  void hide(Chat chat) {
    final now = clockTime();
    final last = chat.lastMessage;
    // A clock that is wrong elsewhere must not hide it for years.
    final since = (
      time: last == null || last.time.isAfter(now) ? now : last.time,
      message: last?.key,
    );
    state = {...state, chat.id: since};
    ref.read(localStoreProvider)['$_name${chat.id}'] = [
      since.time.toUtc().toIso8601String(),
      ?since.message,
    ].join(' ');
  }

  void show(String id) {
    if (!ref.mounted || !state.containsKey(id)) return;
    state = {...state}..remove(id);
    ref.read(localStoreProvider)['$_name$id'] = null;
  }

  /// What came back stays, also if its newest message is deleted.
  void _onChats() {
    if (!ref.mounted || state.isEmpty) return;
    final chats = {for (final chat in ref.read(chatsProvider)) chat.id: chat};
    final isOnline = ref.read(accountStateProvider) == AccountState.online;
    for (final MapEntry(key: id, value: since) in {...state}.entries) {
      final chat = chats[id];
      // Whoever comes back into one that was left sees it.
      if (chat == null ? isOnline : isOver(chat, since)) show(id);
    }
  }
}

/// The IDs of the chats that the list leaves out.
final awayChatsProvider = Provider<Set<String>>((ref) {
  final leaving = ref.watch(partingsProvider).keys;
  final hidden = ref.watch(hiddenChatsProvider);
  final aside = ref.watch(asideChatsProvider);
  final open = aside.isEmpty ? null : ref.watch(openChatProvider);
  return {
    ...leaving,
    // Whoever has found one of them sees it in the list as long as it is open.
    for (final id in aside)
      if (id != open) id,
    if (hidden.isNotEmpty)
      for (final chat in ref.watch(chatsProvider))
        if (hidden[chat.id] case final until?
            when !HiddenChats.isOver(chat, until))
          chat.id,
  };
});
