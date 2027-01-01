// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'partings.dart';
import 'session_providers.dart';

/// What has just been done from the list.
enum ChatNote {
  read,
  unread,
  muted,
  unmuted,

  /// Not muted any more, but only for mentions, as before.
  onlyMentions,
  pinned,
  unpinned,

  /// Of [ChatToast.chat].
  quiet,
  notQuiet,

  /// To [ChatToast.place].
  pinMoved,

  /// There are [mostPins] already.
  pinsFull,
  declined,
  ignored,
  notDeleted,

  /// What is said depends on [partingsProvider], and it stands as long as that
  /// can be taken back.
  leaving,

  /// [ChatToast.chat] is there again. With [ChatToast.problem].
  notLeft,

  /// [ChatToast.chat] stays, because the other person wrote meanwhile.
  wanted,

  /// Of a bridge: only out of the list, until somebody writes.
  hidden,

  /// The person of [ChatToast.chat] is one with somebody else now, or is not.
  joined,
  separated,

  /// A command that was chosen cannot run any more.
  notPossible,
  failed,
}

@immutable
final class ChatToast {
  const ChatToast(
    this.note, {
    this.person,
    this.chat,
    this.place,
    this.problem,
    this.hasScheduled = false,
    this.onAction,
  });

  final ChatNote note;

  /// Whom it is about, with [ChatNote.declined] and [ChatNote.ignored].
  final Person? person;

  /// With [ChatNote.quiet], [ChatNote.notQuiet], [ChatNote.notLeft],
  /// [ChatNote.wanted], [ChatNote.hidden], [ChatNote.joined] and
  /// [ChatNote.separated].
  final Chat? chat;

  /// With [ChatNote.pinMoved]: the first is 1.
  final ({int place, int count})? place;

  /// With [ChatNote.failed] and [ChatNote.notLeft].
  final AccountException? problem;

  /// With [ChatNote.hidden]: whether something goes out there later.
  final bool hasScheduled;

  /// Takes it back. After [ChatNote.declined] it ignores the person instead.
  /// Null only closes the toast.
  final Future<void> Function()? onAction;
}

/// Quick actions for a chat, and what is said about them for a moment.
final chatToastProvider = NotifierProvider<ChatActions, ChatToast?>(
  ChatActions.new,
);

final class ChatActions extends Notifier<ChatToast?> {
  Timer? _timer;

  @override
  ChatToast? build() {
    ref
      ..watch(userIdProvider)
      ..onDispose(() => _timer?.cancel());
    return null;
  }

  ChatAccount get _account => ref.read(accountProvider);

  /// One that [lasts] stays until somebody takes it away.
  void show(ChatToast? toast, {bool lasts = false}) {
    if (!ref.mounted) return;
    _timer?.cancel();
    state = toast;
    ref.read(partingsProvider.notifier).onToast(toast);
    if (toast == null || lasts) return;
    _timer = Timer(AppDurations.undo, () => show(null));
  }

  /// Runs what the toast offers, and closes it.
  Future<void> act() async {
    final action = state?.onAction;
    show(null);
    if (action != null) await _try(action, null);
  }

  Future<void> _try(Future<void> Function() action, ChatToast? done) async {
    final problem = await problemIn(action);
    if (problem != null) {
      show(ChatToast(ChatNote.failed, problem: problem));
    } else if (done != null) {
      show(done);
    }
  }

  /// Whether the list shows [chat] as unread now.
  bool isUnread(Chat chat) => chat.all.any(_isUnread);

  bool _isUnread(Chat chat) => switch (ref.read(watchedChatProvider)) {
    (:final id, :final unread) when id == chat.id => unread > 0,
    _ => chat.unread > 0 || chat.mentions > 0 || chat.isMarkedUnread,
  };

  /// Does the same with every chat for which a line stands.
  static Future<void> _each(
    Iterable<Chat> chats,
    Future<void> Function(Chat chat) action,
  ) async {
    for (final chat in chats) {
      await action(chat);
    }
  }

  // Nobody is told before there is a setting for it.
  Future<void> _read(Chat chat) {
    ref.read(heldUnreadProvider.notifier).release(chat.id);
    return _account.markRead(chat.id, tellOthers: false);
  }

  Future<void> _unread(Chat chat) async {
    final held = ref.read(heldUnreadProvider.notifier);
    // Whoever still looks at it would read it again at once.
    if (ref.read(openChatProvider) == chat.id) held.hold(chat.id);
    try {
      await _account.markUnread(chat.id);
    } on AccountException {
      held.release(chat.id);
      rethrow;
    }
  }

  Future<void> toggleRead(Chat chat) {
    final unread = [...chat.all.where(_isUnread)];
    return unread.isNotEmpty
        ? _try(
            () => _each(unread, _read),
            ChatToast(ChatNote.read, onAction: () => _each(unread, _unread)),
          )
        : markUnread(chat);
  }

  Future<void> markUnread(Chat chat) => _try(
    () => _unread(chat),
    ChatToast(ChatNote.unread, onAction: () => _read(chat)),
  );

  /// What a muted chat goes back to is remembered here, because the server
  /// knows only what holds now.
  Future<void> setNotices(
    String chatId,
    ChatNotices now,
    ChatNotices next,
  ) async {
    final store = ref.read(localStoreProvider);
    await _account.setNotices(chatId, next);
    if (next != ChatNotices.none) {
      store['$_noticesBefore$chatId'] = null;
    } else if (now != ChatNotices.none) {
      store['$_noticesBefore$chatId'] = now.name;
    }
  }

  static const _noticesBefore = 'notices_before:';

  Future<void> toggleMute(Chat chat) {
    final store = ref.read(localStoreProvider);
    final isMuted = chat.notices == ChatNotices.none;
    final all = [
      for (final one in chat.all)
        if ((one.notices == ChatNotices.none) == isMuted) one,
    ];
    final before = {
      for (final one in all) one.id: store['$_noticesBefore${one.id}'],
    };
    ChatNotices nextOf(Chat chat) => !isMuted
        ? ChatNotices.none
        : before[chat.id] == ChatNotices.mentions.name
        ? ChatNotices.mentions
        : ChatNotices.all;
    return _try(
      () => _each(all, (one) => setNotices(one.id, one.notices, nextOf(one))),
      ChatToast(
        switch (nextOf(all.first)) {
          ChatNotices.none => ChatNote.muted,
          ChatNotices.mentions => ChatNote.onlyMentions,
          ChatNotices.all => ChatNote.unmuted,
        },
        onAction: () => _each(all, (one) async {
          await setNotices(one.id, nextOf(one), one.notices);
          if (isMuted) store['$_noticesBefore${one.id}'] = before[one.id];
        }),
      ),
    );
  }

  /// Puts [chat] aside, or back into the list. Only here: its service is told
  /// nothing. It cannot be at the top and at the end at once.
  Future<void> toggleQuiet(Chat chat) {
    final isQuiet = !chat.isQuiet;
    final before = isQuiet && _isPinned(chat.id) ? _before(chat.id) : null;
    final pinned = [
      for (final one in chat.all)
        if (one.isPinned) one.id,
    ];
    final all = [
      for (final one in chat.all)
        if (one.isQuiet != isQuiet) one,
    ];
    return _try(
      () async {
        await _each(all, (one) => _account.setQuiet(one.id, isQuiet: isQuiet));
        if (before == null) return;
        for (final id in pinned) {
          await _account.unpin(id);
        }
      },
      ChatToast(
        isQuiet ? ChatNote.quiet : ChatNote.notQuiet,
        chat: chat,
        onAction: () async {
          await _each(
            all,
            (one) => _account.setQuiet(one.id, isQuiet: !isQuiet),
          );
          if (before != null) await _putBack(pinned.first, before);
        },
      ),
    );
  }

  List<Chat> get _pinned => ref.read(pinnedChatsProvider);

  /// The chat of a line by which that is pinned: the one that stands first.
  static String _pinOf(Chat line) => line.all
      .where((chat) => chat.isPinned)
      .reduce((a, b) => a.pinOrder! <= b.pinOrder! ? a : b)
      .id;
  List<String> get _pinnedIds => [for (final line in _pinned) _pinOf(line)];

  /// The same for the line of [chatId], which is that one if it is not pinned.
  String _pinnedAs(String chatId) =>
      switch (_pinned.where((line) => line.holds(chatId)).firstOrNull) {
        null => chatId,
        final line => _pinOf(line),
      };

  /// The pinned chats before [chatId].
  List<String> _before(String chatId) => [
    for (final line in _pinned.takeWhile((line) => !line.holds(chatId)))
      _pinOf(line),
  ];

  /// Behind the last one of [before] that is still pinned.
  Future<void> _putBack(String chatId, List<String> before) {
    final pinned = {..._pinnedIds}..remove(chatId);
    return _account.pin(
      chatId,
      after: before.where(pinned.contains).lastOrNull,
    );
  }

  bool _isPinned(String chatId) => _pinned.any((line) => line.holds(chatId));

  Future<void> togglePin(String chatId) =>
      setPinned(chatId, isPinned: !_isPinned(chatId));

  /// A new one comes last: nothing that was put in order moves. Does nothing if
  /// it is so already, such as through another device.
  Future<void> setPinned(String chatId, {required bool isPinned}) async {
    if (_isPinned(chatId) == isPinned) return;
    final pinned = _pinned;
    if (!isPinned) {
      final before = _before(chatId);
      final line = pinned.firstWhere((line) => line.holds(chatId));
      final first = _pinOf(line);
      return _try(
        () => _each(
          line.all.where((chat) => chat.isPinned),
          (chat) => _account.unpin(chat.id),
        ),
        ChatToast(ChatNote.unpinned, onAction: () => _putBack(first, before)),
      );
    }
    if (pinned.length >= mostPins) {
      return show(const ChatToast(ChatNote.pinsFull));
    }
    return _try(
      () => _account.pin(chatId, after: _pinnedIds.lastOrNull),
      ChatToast(ChatNote.pinned, onAction: () => _account.unpin(chatId)),
    );
  }

  /// Where a chat was before it was moved, perhaps in several steps.
  ({String chatId, List<String> before})? _moved;

  bool canMovePin(String chatId, int by) {
    final pinned = _pinned;
    final at = pinned.indexWhere((line) => line.holds(chatId));
    return at >= 0 && at + by >= 0 && at + by < pinned.length;
  }

  /// Moves a pinned chat [by] places back, or forward if that is negative.
  Future<void> movePin(String chatId, int by) async {
    if (!canMovePin(chatId, by)) return;
    final others = [
      for (final line in _pinned)
        if (!line.holds(chatId)) _pinOf(line),
    ];
    final to = _before(chatId).length + by;
    return placePin(chatId, after: to == 0 ? null : others[to - 1]);
  }

  /// Moves a pinned chat directly behind [after], or before all others.
  Future<void> placePin(String chatId, {required String? after}) {
    chatId = _pinnedAs(chatId);
    after = after == null ? null : _pinnedAs(after);
    final others = [
      for (final line in _pinned)
        if (!line.holds(chatId)) _pinOf(line),
    ];
    final last = state?.note == ChatNote.pinMoved ? _moved : null;
    final before = last?.chatId == chatId ? last!.before : _before(chatId);
    _moved = (chatId: chatId, before: before);
    return _try(
      () => _account.pin(chatId, after: after),
      ChatToast(
        ChatNote.pinMoved,
        place: (
          place: after == null ? 1 : others.indexOf(after) + 2,
          count: others.length + 1,
        ),
        onAction: () async => _isPinned(chatId)
            ? await _putBack(chatId, before)
            // Another device has let it go meanwhile.
            : show(const ChatToast(ChatNote.notPossible)),
      ),
    );
  }

  /// A message that was deleted is there again, and nobody is looking at it.
  void sayNotDeleted(AccountFailure? failure) {
    if (failure != null && failure != AccountFailure.wrongState) {
      show(const ChatToast(ChatNote.notDeleted));
    }
  }

  Future<void> ignore(Person person) => _try(
    () => _account.ignore(person.id),
    ChatToast(
      ChatNote.ignored,
      person: person,
      onAction: () => _account.stopIgnoring(person.id),
    ),
  );

  void declined(Person person) => show(
    ChatToast(
      ChatNote.declined,
      person: person,
      onAction: () => ignore(person),
    ),
  );
}

/// How the answer to an invitation or a request is going.
typedef Answer = ({bool isBusy, AccountException? problem});

const _open = (isBusy: false, problem: null);

/// By the ID of the chat.
final answersProvider = NotifierProvider<Answers, Map<String, Answer>>(
  Answers.new,
);

final class Answers extends Notifier<Map<String, Answer>> {
  @override
  Map<String, Answer> build() {
    ref.watch(userIdProvider);
    return const {};
  }

  ChatDirectory get _directory => ref.read(accountProvider).directory;

  Answer of(String chatId) => state[chatId] ?? _open;

  /// True if it worked.
  Future<bool> _run(String chatId, Future<void> Function() action) async {
    if (of(chatId).isBusy) return false;
    state = {...state, chatId: (isBusy: true, problem: null)};
    final problem = await problemIn(action);
    if (!ref.mounted) return false;
    state = {...state}..remove(chatId);
    if (problem != null) {
      state = {...state, chatId: (isBusy: false, problem: problem)};
    }
    return problem == null;
  }

  /// Goes to the chat too, if it [opens] it.
  Future<bool> accept(Invitation invitation, {bool opens = true}) =>
      _run(invitation.chatId, () async {
        final id = await _directory.accept(invitation.chatId);
        if (opens && ref.mounted) ref.read(openChatProvider.notifier).open(id);
      });

  Future<bool> decline(
    Invitation invitation, {
    bool ignoresInviter = false,
  }) async {
    final isDone = await _run(
      invitation.chatId,
      () =>
          _directory.decline(invitation.chatId, ignoreInviter: ignoresInviter),
    );
    if (isDone && ref.mounted) {
      final toasts = ref.read(chatToastProvider.notifier);
      final account = ref.read(accountProvider);
      final inviter = invitation.inviter;
      ignoresInviter
          ? toasts.show(
              ChatToast(
                ChatNote.ignored,
                person: inviter,
                onAction: () => account.stopIgnoring(inviter.id),
              ),
            )
          : toasts.declined(inviter);
    }
    return isDone;
  }

  /// One after the other. Ends if the server does not answer; what is left
  /// stays as it is.
  Future<void> declineAll(List<Invitation> invitations) async {
    for (final invitation in invitations) {
      final id = invitation.chatId;
      if (!ref.mounted) return;
      final isDone = await _run(id, () => _directory.decline(id));
      if (!ref.mounted) return;
      if (!isDone && of(id).problem?.failure == AccountFailure.unreachable) {
        return;
      }
    }
  }

  Future<bool> withdraw(String chatId) =>
      _run(chatId, () => _directory.withdraw(chatId));

  Future<bool> dismiss(String chatId) =>
      _run(chatId, () => _directory.dismissEnding(chatId));
}
