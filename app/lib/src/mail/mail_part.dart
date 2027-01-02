// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mail_answer.dart';
import 'mail_providers.dart';

/// The mails of one conversation, beside the chats with the same person.
@immutable
final class MailPartView {
  const MailPartView({
    this.talk,
    this.mails = const [],
    this.hasOlder = true,
    this.open,
    this.read,
    this.failure,
    this.isLate = false,
    this.isLoadingOlder = false,
    this.loadFailure,
  });

  /// As the newest state has it. Null before it is open.
  final MailTalk? talk;

  /// The newest first.
  final List<MailItem> mails;
  final bool hasOlder;
  final OpenMailTalk? open;
  final MailsRead? read;

  /// Why it could not be opened.
  final MailFailure? failure;

  /// It takes so long that nobody has to wait for it any more.
  final bool isLate;
  final bool isLoadingOlder;
  final MailFailure? loadFailure;

  bool get isOpen => open != null;

  /// Whether the rest of the conversation should wait for it.
  bool get isAwaited => !isOpen && failure == null && !isLate;

  /// Not here, without a word why.
  bool get isMissing => !isOpen && failure == null && isLate;
  bool get canLoadOlder =>
      isOpen && hasOlder && !isLoadingOlder && loadFailure == null;

  /// All of its mails were put away, or its account is gone.
  bool get isOver =>
      failure == MailFailure.gone || isOpen && mails.isEmpty && !hasOlder;

  MailPartView _with({
    bool? isLate,
    bool? isLoadingOlder,
    MailFailure? loadFailure,
    bool keepsFailure = true,
  }) => MailPartView(
    talk: talk,
    mails: mails,
    hasOlder: hasOlder,
    open: open,
    read: read,
    failure: failure,
    isLate: isLate ?? this.isLate,
    isLoadingOlder: isLoadingOlder ?? this.isLoadingOlder,
    loadFailure: loadFailure ?? (keepsFailure ? this.loadFailure : null),
  );
}

/// By the ID of the conversation, for as long as somebody looks at it. It is
/// open once, whichever way to the person is chosen.
final mailPartProvider = NotifierProvider.autoDispose
    .family<MailPart, MailPartView, String>(MailPart.new);

final class MailPart extends Notifier<MailPartView> {
  MailPart(this.talkId);

  final String talkId;
  OpenMailTalk? _open;
  StreamSubscription<void>? _updates;
  Timer? _late;

  /// The user has marked something as unread, and is still looking at it.
  bool staysUnread = false;

  bool _isReading = false;

  /// What the user answers here, also while the field writes to another way.
  final answer = MailAnswer();

  @override
  MailPartView build() {
    // Another vault, or none yet.
    ref.watch(mailDeskProvider);
    ref.onDispose(_end);
    staysUnread = _isReading = false;
    _waitAWhile();
    scheduleMicrotask(_begin);
    return const MailPartView();
  }

  void _waitAWhile() {
    _late?.cancel();
    _late = Timer(AppDurations.moment, () {
      if (ref.mounted && state.isAwaited) state = state._with(isLate: true);
    });
  }

  void _end() {
    _late?.cancel();
    unawaited(_updates?.cancel());
    unawaited(_open?.close());
    _updates = null;
    _open = null;
  }

  Future<void> _begin() async {
    if (!ref.mounted) return;
    final desk = ref.read(mailDeskProvider);
    OpenMailTalk? open;
    MailFailure? failure;
    try {
      // Without a desk there is nothing that could be read: it can still come.
      open = await desk?.openTalk(talkId);
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!ref.mounted ||
        _open != null ||
        !identical(ref.read(mailDeskProvider), desk)) {
      return unawaited(open?.close());
    }
    if (open == null) {
      if (failure != null) {
        state = MailPartView(hasOlder: false, failure: failure);
      }
      return;
    }
    _open = open;
    final read = MailsRead(
      open,
      ref.read(readsMailProvider),
      () => desk!.knownDomains,
    );
    // Those that are read first, each once and never for long, so that they
    // stand there whole from the first frame on.
    final asked = <String>{}, waiting = <String>{};
    void show() {
      if (!ref.mounted || !identical(_open, open)) return;
      // The store files these elsewhere. If one is still here while it does, or
      // a verdict has just changed, nobody sees it beside messages.
      final mails = [
        for (final mail in open!.mails)
          if (mail.mayStandWithPerson) mail,
      ];
      final shown = {for (final mail in state.mails) mail.id};
      final awaited = read.awaited([
        for (final mail in mails.takeWhile((mail) => !shown.contains(mail.id)))
          // What the user has just sent is there at once.
          if (!state.isOpen || !mail.isOwn) mail,
      ])..removeWhere((id) => !asked.add(id));
      if (awaited.isNotEmpty) {
        waiting.addAll(awaited);
        unawaited(
          read.prepare(awaited).then((_) {
            waiting.removeAll(awaited);
            show();
          }),
        );
      }
      if (waiting.isNotEmpty) {
        mails.removeWhere((mail) => waiting.contains(mail.id));
        if (!state.isOpen || mails.isEmpty) return;
      }
      state = MailPartView(
        talk: open.talk ?? state.talk,
        mails: mails,
        hasOlder: open.hasOlder,
        open: open,
        read: read,
        isLate: state.isLate,
        isLoadingOlder: state.isLoadingOlder,
        loadFailure: state.loadFailure,
      );
    }

    _updates = open.updates.listen((_) => show());
    show();
  }

  /// After it could not be opened, or beside a try that does not end.
  void again() {
    if (state.isMissing) {
      state = const MailPartView();
      _waitAWhile();
    } else if (state.failure != null) {
      state = const MailPartView(isLate: true);
    } else {
      return;
    }
    unawaited(_begin());
  }

  Future<void> loadOlder() async {
    final open = _open;
    if (open == null || state.isLoadingOlder) return;
    state = state._with(isLoadingOlder: true, keepsFailure: false);
    MailFailure? failure;
    try {
      await open.loadOlder();
      // The answer and the new mails come side by side.
      await Future<void>.delayed(Duration.zero);
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!ref.mounted || !identical(open, _open)) return;
    state = state._with(isLoadingOlder: false, loadFailure: failure);
  }

  /// Somebody has seen all of it.
  Future<void> markRead() async {
    final open = _open;
    if (open == null || _isReading || staysUnread) return;
    if (!state.mails.any((mail) => mail.isUnread)) return;
    _isReading = true;
    try {
      await open.markRead();
    } on MailException {
      // Tried again with the next look.
    } finally {
      _isReading = false;
    }
  }
}
