// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lanes_controller.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';

/// The threads of a chat, open and ended ones, the newest answer first. Each
/// opens whole, however far back it is.
class ThreadsDialog extends ConsumerStatefulWidget {
  const ThreadsDialog({super.key, required this.chatId, required this.onShow});

  final String chatId;
  final ValueChanged<String> onShow;

  @override
  ConsumerState<ThreadsDialog> createState() => _ThreadsDialogState();
}

class _ThreadsDialogState extends ConsumerState<ThreadsDialog> {
  final _threads = <ThreadSummary>[];
  String? _next;
  bool _isStored = false;
  bool _isLoading = true;
  AccountFailure? _failure;

  /// The button below the list goes while it loads. Whoever pressed it by the
  /// keyboard goes on at the first thread that came.
  final _moreFocus = FocusNode();
  final _nextFocus = FocusNode();
  int? _firstNew;

  @override
  void initState() {
    super.initState();
    unawaited(Future(_load));
  }

  @override
  void dispose() {
    _moreFocus.dispose();
    _nextFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    final goesOn = _moreFocus.hasFocus;
    final count = _threads.length;
    setState(() {
      _isLoading = true;
      _failure = null;
    });
    final after = _next;
    ThreadPage? page;
    final failure = await failureIn(
      () async => page = await ref
          .read(timelineProvider(widget.chatId).notifier)
          .threads(after: after),
    );
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _failure = failure ?? page?.failure;
      if (page case ThreadPage(:final threads, :final next, :final isStored)) {
        if (after == null) _threads.clear();
        // Somebody may have answered meanwhile, so one comes twice.
        final known = {for (final thread in _threads) thread.rootId};
        _threads.addAll(threads.where((t) => !known.contains(t.rootId)));
        _isStored = isStored;
        _next = next;
      }
      _firstNew = goesOn && _threads.length > count ? count : null;
    });
    if (_firstNew != null) _nextFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    ref.watch(lanesProvider(widget.chatId));
    final lanes = ref.read(lanesProvider(widget.chatId).notifier);
    final now = clockTime();
    final muted = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    return AppDialog(
      title: texts.actionOpenThreads,
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_failure case final failure?)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: [
                  texts.failure(failure),
                  if (_isStored) texts.threadsStored,
                ].join('\n'),
                actions: [
                  AppButton(
                    label: texts.tryAgain,
                    onPressed: _isLoading ? null : () => unawaited(_load()),
                  ),
                ],
              ),
            ),
          for (final (i, thread) in _threads.indexed)
            _row(
              context,
              texts,
              view,
              lanes,
              thread,
              now,
              focusNode: i == _firstNew ? _nextFocus : null,
            ),
          if (_isLoading)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Semantics(
                  label: texts.threadLoading,
                  child: const AppLateSpinner(),
                ),
              ),
            )
          else if (_threads.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
              child: Text(texts.threadsEmpty, style: muted),
            )
          else if (_next != null && _failure == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: AppButton(
                  label: texts.threadsMore,
                  focusNode: _moreFocus,
                  kind: AppButtonKind.quiet,
                  onPressed: () => unawaited(_load()),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    AppLocalizations texts,
    TimelineView view,
    LanesController lanes,
    ThreadSummary thread,
    DateTime now, {
    FocusNode? focusNode,
  }) {
    final ownId = ref.read(userIdProvider);
    final names = [
      for (final person in thread.people)
        person.id == ownId
            ? texts.you
            : texts.personName(person, shared: view.sharedNames),
    ].join(', ');
    final root = thread.root;
    // The first words, cut like a name: they are somebody else's.
    final words = root == null
        ? ''
        : cleanName(texts.content(root.content), longest: 80);
    final unread = view.state.unreadOf[thread.rootId] ?? 0;
    return AppPersonRow(
      focusNode: focusNode,
      avatar: root == null
          ? null
          : PersonAvatar(root.sender, chatId: widget.chatId, size: 32),
      title: words.isEmpty ? texts.laneThread : words,
      // Large text cuts the end, so the names come last.
      text: [
        if (unread > 0) texts.laneUnread(unread),
        // Only what the server says: nobody here counts in its place.
        if (thread.answers case final count?) texts.threadsAnswers(count),
        if (lanes.isEnded(thread)) texts.threadEnded,
        if (names.isNotEmpty)
          thread.hasMorePeople ? texts.threadPeopleMore(names) : names,
      ].join(' · '),
      note: thread.last == null
          ? null
          : texts.moment(context, thread.last!.time, now),
      onPressed: () {
        Navigator.pop(context);
        widget.onShow(thread.rootId);
      },
    );
  }
}
