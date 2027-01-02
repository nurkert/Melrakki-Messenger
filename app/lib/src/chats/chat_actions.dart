// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../mail/mail_providers.dart';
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

  /// At [ChatToast.kept], or not there any more.
  pinned,
  unpinned,

  /// Of [ChatToast.chat].
  quiet,
  notQuiet,

  /// To [ChatToast.place].
  pinMoved,

  /// There are [mostPins] at [ChatToast.kept] already.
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

  /// [ChatToast.chat] has the name that the user gave it, or none any more.
  named,
  unnamed,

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
    this.kept = KeptPlace.top,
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

  /// Which place of the list it is about, with [ChatNote.pinned],
  /// [ChatNote.unpinned] and [ChatNote.pinsFull].
  final KeptPlace kept;

  /// With [ChatNote.failed] and [ChatNote.notLeft].
  final AccountException? problem;

  /// With [ChatNote.hidden]: whether something goes out there later.
  final bool hasScheduled;

  /// Takes it back. After [ChatNote.declined] it ignores the person instead.
  /// Null only closes the toast.
  final Future<void> Function()? onAction;
}

/// A place in the order of the user: which conversation, and those before it.
typedef _Spot = ({String id, KeptPlace place, List<String> before});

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
  ///
  /// [turn] is when the action began that it is about, see [ToastTurns].
  void show(ChatToast? toast, {bool lasts = false, int? turn}) {
    if (!ref.mounted) return;
    if (toast != null) ref.read(toastTurnsProvider).said(turn);
    _timer?.cancel();
    state = toast;
    // What was said about mails before would hide it.
    if (toast != null) ref.read(mailToastProvider.notifier).close();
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
    final turns = ref.read(toastTurnsProvider);
    final turn = turns.begin();
    final AccountException? problem;
    try {
      problem = await problemIn(action);
    } on MailException catch (e) {
      show(null);
      if (ref.mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
      return;
    }
    if (problem != null) {
      show(ChatToast(ChatNote.failed, problem: problem));
    } else if (done != null && ref.mounted) {
      final isSaid = state != null || ref.read(mailToastProvider) != null;
      if (!isSaid || turns.isNewest(turn)) show(done, turn: turn);
    }
  }

  /// Whether the list shows [chat] as unread now.
  bool isUnread(Chat chat) =>
      chat.all.any(_isUnread) || chat.mails.any((talk) => talk.unread > 0);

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
    final talks = [
      for (final talk in chat.mails)
        if (talk.unread > 0) talk,
    ];
    if (unread.isEmpty && talks.isEmpty) return markUnread(chat);
    final mail = ref.read(mailToastProvider.notifier);
    return _try(
      () async {
        await _each(unread, _read);
        await mail.markAll(talks, isRead: true);
      },
      ChatToast(
        ChatNote.read,
        onAction: () async {
          await _each(unread, _unread);
          await mail.markAll(talks, isRead: false);
        },
      ),
    );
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
  /// nothing. It cannot be kept at a place and be quiet at once.
  Future<void> toggleQuiet(Chat chat) {
    final isQuiet = chat.isAtEnd || !chat.isQuiet;
    final before = isQuiet ? _spotOf(chat.id) : null;
    final kept = [
      for (final one in chat.all)
        if (one.kept != null) one.id,
      for (final talk in chat.mails)
        if (talk.kept != null) talk.id,
    ];
    final all = [
      for (final one in chat.all)
        if (one.isQuiet != isQuiet) one,
    ];
    return _try(
      () async {
        await _each(all, (one) => _account.setQuiet(one.id, isQuiet: isQuiet));
        if (before != null) await _letGo(kept);
      },
      ChatToast(
        isQuiet ? ChatNote.quiet : ChatNote.notQuiet,
        chat: chat,
        onAction: () async {
          await _each(
            all,
            (one) => _account.setQuiet(one.id, isQuiet: !isQuiet),
          );
          if (before != null) await _putBack(before);
        },
      ),
    );
  }

  List<KeptRow> _rowsAt(KeptPlace place) => ref.read(keptRowsProvider(place));

  /// Where the line of [id] is kept, and what stands before it there. Null if it
  /// is in the ordinary list. Of a person with several chats one is enough.
  _Spot? _spotOf(String id) {
    for (final place in KeptPlace.values) {
      final rows = _rowsAt(place);
      final at = rows.indexWhere((row) => row.holds(id));
      if (at < 0) continue;
      return (
        id: rows[at].keptAs,
        place: place,
        before: [for (final row in rows.take(at)) row.keptAs],
      );
    }
    return null;
  }

  /// Everything by which the line of [id] is kept.
  List<String> _keptWays(String id) => [
    for (final place in KeptPlace.values)
      for (final kept in _rowsAt(place))
        if (kept.holds(id))
          ...switch (kept.row) {
            final Chat line => [
              for (final chat in line.all)
                if (chat.kept != null) chat.id,
              for (final talk in line.mails)
                if (talk.kept != null) talk.id,
            ],
            _ => [kept.keptAs],
          },
  ];

  MailDesk get _desk =>
      ref.read(mailDeskProvider) ??
      (throw const MailException(MailFailure.closed));

  Future<void> _letGo(Iterable<String> ids) async {
    for (final id in ids) {
      await (MailTalk.isIdOf(id) ? _desk.letGo(id) : _account.letGo(id));
    }
  }

  /// Keeps [id] at [place], directly behind [after] or before all others. Chats
  /// and mail have one order there, but each number goes only to where its
  /// conversation is from: those of mail stay in the vault.
  Future<void> _put(String id, KeptPlace place, {required String? after}) {
    final order = PinOrder.of({
      ..._account.orderAt(place).numbers,
      for (final row in _rowsAt(place))
        if (MailTalk.isIdOf(row.keptAs)) row.keptAs: row.number,
    }, place: place);
    // Another device has let it go meanwhile.
    if (after != null && !order.numbers.containsKey(after)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    final numbers = order.place(id, after: after);
    final mails = {
      for (final MapEntry(:key, :value) in numbers.entries)
        if (MailTalk.isIdOf(key)) key: value,
    };
    final chats = {
      for (final MapEntry(:key, :value) in numbers.entries)
        if (!mails.containsKey(key)) key: value,
    };
    // Both hold at once, so nothing is seen of the way between.
    return Future.wait([
      if (chats.isNotEmpty) _account.keep(place, chats),
      if (mails.isNotEmpty) _desk.keep(place, mails),
    ]);
  }

  /// Behind the last one of those before it that is still there.
  Future<void> _putBack(_Spot spot) {
    final there = {
      for (final row in _rowsAt(spot.place))
        if (row.keptAs != spot.id) row.keptAs,
    };
    return _put(
      spot.id,
      spot.place,
      after: spot.before.where(there.contains).lastOrNull,
    );
  }

  /// Where the list keeps the conversation [id], which can be one by mail.
  KeptPlace? placeOf(String id) => _spotOf(id)?.place;

  /// Keeps it at [place], or no longer if it is there.
  Future<void> toggleKept(String id, KeptPlace place) =>
      setKept(id, placeOf(id) == place ? null : place);

  /// Keeps a conversation at [place] and nowhere else, or with null in the
  /// ordinary list. At the end a new one comes last: nothing that was put in
  /// order moves.
  /// Does nothing if it is so already, such as through another device.
  Future<void> setKept(String id, KeptPlace? place) async {
    final before = _spotOf(id);
    if (before?.place == place) return;
    final ways = _keptWays(id);
    if (place == null) {
      return _try(
        () => _letGo(ways),
        ChatToast(
          ChatNote.unpinned,
          kept: before!.place,
          onAction: () => _putBack(before),
        ),
      );
    }
    final rows = _rowsAt(place);
    if (rows.length >= mostPins) {
      return show(ChatToast(ChatNote.pinsFull, kept: place));
    }
    return _try(
      () async {
        await _put(id, place, after: rows.lastOrNull?.keptAs);
        await _letGo(ways.where((way) => way != id));
      },
      ChatToast(
        ChatNote.pinned,
        kept: place,
        onAction: () async {
          if (before == null) return _letGo([id]);
          await _putBack(before);
          if (before.id != id) await _letGo([id]);
        },
      ),
    );
  }

  /// Where a conversation was before it was moved, perhaps in several steps.
  _Spot? _moved;

  /// At the top the newest message decides.
  bool canMovePin(String id, int by) {
    final spot = _spotOf(id);
    if (spot == null || spot.place == KeptPlace.top) return false;
    final to = spot.before.length + by;
    return to >= 0 && to < _rowsAt(spot.place).length;
  }

  /// Moves a kept conversation [by] places back, or forward if that is negative.
  Future<void> movePin(String id, int by) async {
    if (!canMovePin(id, by)) return;
    final spot = _spotOf(id)!;
    final others = [
      for (final row in _rowsAt(spot.place))
        if (!row.holds(id)) row.keptAs,
    ];
    final to = spot.before.length + by;
    return placePin(id, after: to == 0 ? null : others[to - 1]);
  }

  /// Moves a kept conversation directly behind [after], which is at the same
  /// place, or before all others.
  Future<void> placePin(String id, {required String? after}) async {
    final spot = _spotOf(id);
    if (spot == null) return show(const ChatToast(ChatNote.notPossible));
    final rows = _rowsAt(spot.place);
    final behind = after == null
        ? null
        : rows.where((row) => row.holds(after)).firstOrNull?.keptAs ?? after;
    final others = [
      for (final row in rows)
        if (!row.holds(id)) row.keptAs,
    ];
    final last = state?.note == ChatNote.pinMoved ? _moved : null;
    final before = last?.id == spot.id && last?.place == spot.place
        ? last!
        : spot;
    _moved = before;
    return _try(
      () async => _put(spot.id, spot.place, after: behind),
      ChatToast(
        ChatNote.pinMoved,
        place: (
          place: behind == null ? 1 : others.indexOf(behind) + 2,
          count: others.length + 1,
        ),
        onAction: () async => placeOf(id) == spot.place
            ? await _putBack(before)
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
