// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../workplace/kept_chats.dart';
import 'double_press.dart';
import 'every_minute.dart';
import 'new_words.dart';
import 'schedule_dialog.dart';
import 'schedule_texts.dart';
import 'scheduled_providers.dart';
import 'taking_back.dart';

/// Shows what waits, with that of [chatId] first.
Future<void> openScheduled(BuildContext context, {String? chatId}) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => ScheduledDialog(chatId: chatId),
    );

/// Every message that goes out later, and those with which something is wrong.
/// Behind each one stands all of it with what can be done.
class ScheduledDialog extends ConsumerStatefulWidget {
  const ScheduledDialog({super.key, this.chatId});

  /// The chat from which this was opened.
  final String? chatId;

  @override
  ConsumerState<ScheduledDialog> createState() => _ScheduledDialogState();
}

/// What was done, with a way on.
typedef _Done = ({String text, String? wayLabel, VoidCallback? go});

enum _Step { words, loss }

class _ScheduledDialogState extends ConsumerState<ScheduledDialog>
    with DoublePressGuard {
  /// The one whose page is open, as it was last. It can be sent meanwhile.
  ScheduledMessage? _open;
  _Step? _step;
  final _words = TextEditingController();

  /// How often something was said above the list. Each time the list begins anew
  /// at its top, or it would keep what it shows in its place.
  int _news = 0;

  /// Around what is said on the page of a message.
  final _said = GlobalKey();

  /// The message that something is being done to.
  String? _busyWith;
  AccountException? _problem;
  _Done? _done;

  ScheduledMessages get _scheduled => ref.read(accountProvider).scheduled;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final drafts = ref.read(draftsProvider);
    // If it fails, what is known here is shown.
    if (await problemIn(_scheduled.refresh) != null || !mounted) return;
    // From before a lock, and the message has gone since.
    final left = ref.read(newWordsProvider).takeLeft(_scheduled.all);
    for (final (:chatId, :words) in left) {
      drafts.bringBack(chatId, words, SendTarget.main).ignore();
    }
    if (left.isEmpty || _open != null) return;
    final text = AppLocalizations.of(context).scheduledWordsBack;
    setState(() => _done = _say(text));
  }

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  void _back() => setState(() {
    _problem = null;
    _step == null ? _open = null : _step = null;
  });

  void _show(ScheduledMessage message) {
    expectSlip();
    setState(() {
      _open = message;
      _step = null;
      _done = null;
      _problem = null;
    });
  }

  void _onChange(List<ScheduledMessage> all) {
    final open = _open;
    if (open == null) return;
    final now = all.where((m) => m.id == open.id).firstOrNull;
    if (now != null) return setState(() => _open = now);
    // Whoever has just done something to it says what became of it, and words
    // that somebody types are not taken away.
    if (_busyWith != null || _step == _Step.words) return;
    _finish(_say(AppLocalizations.of(context).scheduledOver));
  }

  static _Done _say(String text) => (text: text, wayLabel: null, go: null);

  _Done _sayInChat(String text, ScheduledMessage message) =>
      !_has(message.chatId)
      ? _say(text)
      : (
          text: text,
          wayLabel: AppLocalizations.of(context).scheduledOpenChat,
          go: () => _goTo(message),
        );

  bool _has(String chatId) =>
      ref.read(chatsProvider).any((chat) => chat.id == chatId);

  void _goTo(ScheduledMessage message) {
    final open = ref.read(openChatProvider.notifier);
    // In the open chat its lane can be hidden, and nobody would see it there.
    final lanes = ref.read(hiddenLanesProvider)?.chatId == message.chatId
        ? ref.read(lanesProvider(message.chatId).notifier)
        : null;
    Navigator.of(context).popUntil((route) => route.isFirst);
    open.open(message.chatId);
    lanes?.show(message.target.threadId);
  }

  /// Runs [action] on [message] and returns why it failed.
  Future<AccountException?> _run(
    ScheduledMessage message,
    Future<void> Function() action,
  ) async {
    setState(() {
      _busyWith = message.id;
      _problem = null;
      _done = null;
    });
    final problem = await problemIn(action);
    if (mounted) setState(() => _busyWith = null);
    return problem;
  }

  /// Back to the list, where stands what became of it.
  void _finish(_Done done) {
    setState(() {
      _open = _step = _problem = null;
      _done = done;
      _news++;
    });
  }

  /// Whoever has pressed something further down has to see what became of it.
  void _showSaid() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final said = _said.currentContext;
    if (said == null || !said.mounted) return;
    unawaited(
      Scrollable.ensureVisible(
        said,
        duration: AppTheme.of(said).duration(AppDurations.fast),
      ),
    );
  });

  void _fail(AccountException problem) {
    final now = _scheduled.all.where((m) => m.id == _open?.id).firstOrNull;
    if (now == null && _step != _Step.words) {
      return _finish(_say(AppLocalizations.of(context).scheduledTooLate));
    }
    setState(() {
      if (now != null) _open = now;
      final state = now?.state;
      // The page of the message says what became of it.
      if (problem.failure == AccountFailure.unreachable &&
              (state?.isOnWay ?? false) ||
          problem.failure == AccountFailure.wrongState &&
              state == ScheduleState.gone) {
        _step = null;
      } else {
        _problem = problem;
      }
    });
    _showSaid();
  }

  Future<void> _sendNow(ScheduledMessage message) async {
    final problem = await _run(message, () => _scheduled.sendNow(message.id));
    if (!mounted) return;
    problem == null
        ? _finish(
            _sayInChat(AppLocalizations.of(context).scheduledSentNow, message),
          )
        : _fail(problem);
  }

  /// With neither it is only encrypted again.
  Future<AccountException?> _change(
    ScheduledMessage message, {
    String? text,
    DateTime? time,
  }) async {
    // This dialog can be closed meanwhile.
    final edits = ref.read(newWordsProvider);
    final problem = await _run(
      message,
      () => _scheduled.change(message.id, text: text, time: time),
    );
    if (problem != null) return problem;
    if (text != null) edits.keep(message, null);
    if (!mounted) return null;
    final texts = AppLocalizations.of(context);
    setState(() {
      _step = null;
      _done = _say(
        text == null && time == null
            ? texts.scheduledRenewed
            : texts.scheduledChanged,
      );
    });
    _showSaid();
    return null;
  }

  Future<void> _renew(ScheduledMessage message) async {
    final problem = await _change(message);
    if (problem != null && mounted) _fail(problem);
  }

  void _chooseTime(ScheduledMessage message) {
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: AppLocalizations.of(context).close,
        builder: (_) => ScheduleDialog(
          chatId: message.chatId,
          to: (context, _) => _goal(context, message),
          before: message.time,
          onTime: (time) async {
            final problem = await _change(message, time: time);
            // It goes on by itself, and the page below says so.
            if (problem?.failure == AccountFailure.unreachable && mounted) {
              final now = _scheduled.all
                  .where((m) => m.id == message.id)
                  .firstOrNull;
              if (now?.state.isOnWay ?? false) return null;
            }
            return problem;
          },
        ),
      ),
    );
  }

  void _changeWords(ScheduledMessage message) {
    _words.text =
        ref.read(newWordsProvider).of(message) ?? NewWords.wordsOf(message)!;
    setState(() {
      _step = _Step.words;
      _problem = null;
      _done = null;
    });
  }

  Future<void> _saveWords(ScheduledMessage message) async {
    final problem = await _change(message, text: _words.text.trim());
    if (problem != null && mounted) _fail(problem);
  }

  /// The words that nobody can save any more.
  void _wordsIntoField(ScheduledMessage message) {
    ref.read(newWordsProvider).keep(message, null);
    _intoField(message, _words.text.trim());
  }

  void _intoField(ScheduledMessage message, String text) {
    final drafts = ref.read(draftsProvider);
    drafts.bringBack(message.chatId, text, message.target).ignore();
    _finish(
      _sayInChat(
        AppLocalizations.of(context).inField(drafts, message.chatId),
        message,
      ),
    );
  }

  /// Takes back one that waits. Its text returns to the field, so this needs no
  /// question, except where there is nothing to return.
  Future<void> _cancel(ScheduledMessage message) async {
    final texts = AppLocalizations.of(context);
    final text = _textOf(message);
    if (text == null || !_has(message.chatId)) {
      if (_step != _Step.loss) {
        expectSlip();
        return setState(() => _step = _Step.loss);
      }
      final problem = await _run(message, () => _scheduled.cancel(message.id));
      if (!mounted) return;
      return problem == null
          ? _finish(_say(texts.scheduledCancelled))
          : _fail(problem);
    }
    final drafts = ref.read(draftsProvider);
    final takingBack = ref.read(takingBackProvider);
    late TakenBack end;
    final problem = await _run(message, () async {
      final result = await takeBackScheduled(
        _scheduled,
        drafts,
        message.id,
        takingBack: takingBack,
        chatId: message.chatId,
        text: text,
        target: message.target,
      );
      end = result.end;
      if (result.problem case final problem?) throw problem;
    });
    if (!mounted) return;
    switch (end) {
      case TakenBack.done || TakenBack.unsure:
        _finish(
          _sayInChat(texts.takenBack(end, drafts, message.chatId), message),
        );
      case TakenBack.failed:
        _fail(problem!);
    }
  }

  /// Puts away one that did not go out. Its text can still be had for the field,
  /// but is not put there unasked: most often nobody wants it any more.
  Future<void> _putAway(ScheduledMessage message) async {
    final texts = AppLocalizations.of(context);
    // Its file is perhaps nowhere else.
    if (_isFile(message) &&
        message.state != ScheduleState.sentEarly &&
        _step != _Step.loss) {
      expectSlip();
      return setState(() => _step = _Step.loss);
    }
    final text = _textOf(message);
    final problem = await _run(message, () => _scheduled.cancel(message.id));
    if (!mounted) return;
    if (problem != null) return _fail(problem);
    _finish(
      text == null ||
              message.state == ScheduleState.sentEarly ||
              !_has(message.chatId)
          ? _say(texts.scheduledPutAwayDone)
          : (
              text: texts.scheduledPutAwayDone,
              wayLabel: texts.scheduledIntoField,
              go: () => _intoField(message, text),
            ),
    );
  }

  static bool _isFile(ScheduledMessage message) =>
      message.content is AttachmentContent;

  static String? _textOf(ScheduledMessage message) => switch (message.content) {
    TextContent(:final text) => text,
    _ => null,
  };

  /// The chat, and the thread if it goes into one.
  String _goal(BuildContext context, ScheduledMessage message) {
    final texts = AppLocalizations.of(context);
    final chat = ref
        .read(chatsProvider)
        .where((chat) => chat.id == message.chatId)
        .firstOrNull;
    // Only the open chat knows its threads by name. Asking another one would
    // open it.
    final lanes = lanesProvider(message.chatId);
    return texts.goesTo(
      context,
      foreignName(texts.chatName(chat)),
      ref.exists(lanes) ? ref.read(lanes) : LanesView.none,
      message.target.threadId,
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    ref.listen(scheduledProvider, (_, all) => _onChange(all));
    final open = _open;
    return EveryMinute(
      builder: (context, now) => AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: _busyWith != null ? null : _back,
        pages: [
          _list(context, texts, now),
          if (open != null) ...[
            _page(context, texts, open, now),
            if (_step == _Step.words) _wordsPage(texts, open),
            if (_step == _Step.loss) _lossPage(texts, open),
          ],
        ],
      ),
    );
  }

  Widget _notice(AppLocalizations texts, ScheduledMessage? about) {
    final done = _done;
    final problem = _problem;
    if (done == null && problem == null) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: problem == null
          ? AppNotice(
              icon: AppIcon(AppIcons.check),
              isNews: true,
              text: done!.text,
              actions: [
                if (done.go case final go?)
                  AppButton(label: done.wayLabel!, onPressed: go),
              ],
            )
          : AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: problem.failure != AccountFailure.wrongState
                  ? texts.problem(problem)
                  : _isTooClose(about, ref.read(serverClockProvider)())
                  ? texts.scheduledTooClose
                  : texts.whyNot(about),
            ),
    );
  }

  /// Whether the server has it, and there is no time left to change it.
  bool _isTooClose(ScheduledMessage? message, DateTime now) =>
      message != null &&
      message.state == ScheduleState.scheduled &&
      message.time.difference(now) <= ScheduledMessages.leastToChange;

  AppDialogPage _list(
    BuildContext context,
    AppLocalizations texts,
    DateTime now,
  ) {
    final theme = AppTheme.of(context);
    final all = ref.watch(scheduledProvider);
    final chats = {for (final chat in ref.watch(chatsProvider)) chat.id: chat};
    final names = ref.watch(namesakesProvider);
    final isOffline = ref.watch(accountStateProvider) == AccountState.offline;
    final undecided = [
      for (final m in all)
        if (m.state.needsUser) m,
    ];
    final waiting = [
      for (final m in all)
        if (!m.state.needsUser) m,
    ];
    final here = [
      for (final m in waiting)
        if (m.chatId == widget.chatId) m,
    ];
    final others = [
      for (final m in waiting)
        if (m.chatId != widget.chatId) m,
    ];
    final notes = [
      if (isOffline) texts.scheduledOld,
      if (!(ref.watch(scheduleLimitsProvider)?.isListed ?? true))
        texts.scheduledUnlisted,
      if (ref.watch(keptChatsProvider) != null) texts.scheduledChosenOnly,
    ];
    Widget row(ScheduledMessage message) {
      final chat = chats[message.chatId];
      return AppPersonRow(
        key: ValueKey(message.id),
        avatar: ChatAvatar(chat: chat, id: message.chatId, size: 32),
        title: texts.chatName(chat),
        text: [
          ?names[message.chatId],
          ?texts.scheduledShort(message),
          texts.scheduledContent(message).replaceAll(RegExp(r'\s+'), ' '),
        ].join('\n'),
        note: texts.aheadAlone(context, message.time, now),
        onPressed: () => _show(message),
      );
    }

    // Only what can be seen is built: a server may allow very many.
    final parts = <Widget Function()>[
      () => _open == null ? _notice(texts, null) : const SizedBox(),
      if (all.isEmpty)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
          child: Text(
            texts.scheduledEmpty,
            style: theme.text(AppTextSizes.body, color: theme.colors.textMuted),
          ),
        ),
      for (final (label, messages) in [
        (texts.scheduledUndecided, undecided),
        (texts.scheduledHere, here),
        (
          here.isNotEmpty ? texts.scheduledElsewhere : texts.scheduledWaiting,
          others,
        ),
      ])
        if (messages.isNotEmpty) ...[
          // One part needs no name.
          if (messages.length < all.length || messages == undecided)
            () => AppSectionLabel(label),
          for (final message in messages) () => row(message),
        ],
      for (final note in notes)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
          child: Text(
            note,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
    ];
    return AppDialogPage(
      key: const ValueKey('list'),
      title: texts.actionOpenScheduled,
      isList: true,
      child: ListView.builder(
        key: ValueKey(_news),
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 22),
        itemCount: parts.length,
        itemBuilder: (_, i) => parts[i](),
      ),
    );
  }

  AppDialogPage _page(
    BuildContext context,
    AppLocalizations texts,
    ScheduledMessage message,
    DateTime now,
  ) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final state = message.state;
    final isBusy = _busyWith != null;
    final hasChat = ref.watch(
      chatsProvider.select((c) => c.any((c) => c.id == message.chatId)),
    );
    final text = _textOf(message);
    final said = texts.scheduledState(message);
    final stale = texts.stale(message);
    final isTooClose = _isTooClose(message, now);
    final canChange =
        message.canChange &&
        !isTooClose &&
        hasChat &&
        ref.watch(scheduleLimitsProvider) != null;
    // A frame can pass until a row knows that it is busy.
    VoidCallback? on(VoidCallback action) => isBusy
        ? null
        : () {
            if (_busyWith == null && !isSlip) action();
          };
    Widget notice(String text, {bool warns = false, bool renews = false}) =>
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: AppNotice(
            icon: AppIcon(warns ? AppIcons.warning : AppIcons.info),
            tone: warns ? AppNoticeTone.warning : AppNoticeTone.info,
            text: text,
            actions: [
              if (renews && canChange)
                AppButton(
                  label: texts.scheduledRenew,
                  onPressed: on(() => unawaited(_renew(message))),
                ),
            ],
          ),
        );
    return AppDialogPage(
      key: const ValueKey('message'),
      title: texts.scheduledMessage,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_step == null)
            KeyedSubtree(key: _said, child: _notice(texts, message)),
          if (said != null)
            // That somebody has cancelled it elsewhere is no fault.
            notice(said, warns: state.needsUser && state != ScheduleState.gone),
          if (message.isStillPlain && !state.needsUser)
            notice(texts.scheduledStatePlain, warns: true, renews: true),
          if (stale.isNotEmpty && !state.needsUser)
            notice(stale.join('\n'), renews: !message.isStillPlain),
          if (!message.canChange &&
              !message.isFromHere &&
              state == ScheduleState.scheduled &&
              message.content != null)
            notice(texts.scheduledStateUnowned),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(_goal(context, message), style: quiet),
          ),
          AppFact(
            label: message.time.isAfter(now)
                ? texts.scheduledGoesOut
                : texts.scheduledWasDue,
            value: texts.aheadAlone(context, message.time, now),
          ),
          if (texts.otherZone(context, message) case final zone?)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
              child: Text(zone, style: quiet),
            ),
          const SizedBox(height: 14),
          AppFact(
            label: texts.scheduledWords,
            value: texts.scheduledContent(message),
          ),
          if (!message.isFromHere)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Text(texts.scheduledFromElsewhere, style: quiet),
            ),
          if (isTooClose)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Text(texts.scheduledTooClose, style: quiet),
            ),
          const SizedBox(height: 10),
          if (isBusy)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Center(child: AppLateSpinner()),
            ),
          if (canChange && NewWords.wordsOf(message) != null)
            AppRow(
              icon: AppIcons.edit,
              title: texts.scheduledNewText,
              onPressed: on(() => _changeWords(message)),
            ),
          if (canChange)
            AppRow(
              icon: AppIcons.clock,
              title: texts.scheduledNewTime,
              onPressed: on(() => _chooseTime(message)),
            ),
          if (message.canChange && hasChat)
            AppRow(
              icon: AppIcons.send,
              title: texts.scheduledNow,
              leads: false,
              onPressed: on(() => unawaited(_sendNow(message))),
            ),
          if (hasChat && widget.chatId != message.chatId)
            AppRow(
              icon: AppIcons.chat,
              title: texts.scheduledOpenChat,
              leads: false,
              onPressed: on(() => _goTo(message)),
            ),
          // Where the field cannot take it.
          if (text != null && (!hasChat || state == ScheduleState.cancelling))
            AppRow(
              icon: AppIcons.copy,
              title: texts.copyText,
              leads: false,
              onPressed: () =>
                  unawaited(Clipboard.setData(ClipboardData(text: text))),
            ),
          if (state.needsUser)
            AppRow(
              icon: AppIcons.check,
              title: texts.scheduledPutAway,
              leads: false,
              onPressed: on(() => unawaited(_putAway(message))),
            )
          else if (state.canCancel)
            AppRow(
              icon: AppIcons.close,
              title: texts.scheduledCancel,
              leads: false,
              onPressed: on(() => unawaited(_cancel(message))),
            ),
        ],
      ),
    );
  }

  AppDialogPage _wordsPage(AppLocalizations texts, ScheduledMessage message) {
    final isBusy = _busyWith != null;
    final before = NewWords.wordsOf(message)?.trim();
    // It was sent or cancelled while somebody typed.
    final isGone = !ref.watch(scheduledProvider).any((m) => m.id == message.id);
    final now = _words.text.trim();
    return AppDialogPage(
      key: const ValueKey('words'),
      title: texts.scheduledNewText,
      foot: isGone && !isBusy
          ? AppNotice(
              icon: AppIcon(AppIcons.info),
              text: texts.scheduledOver,
              actions: [
                if (_has(message.chatId) && now.isNotEmpty)
                  AppButton(
                    label: texts.scheduledIntoField,
                    onPressed: () => _wordsIntoField(message),
                  ),
              ],
            )
          : _problem == null
          ? null
          : _notice(texts, message),
      actions: [
        AppButton(
          label: texts.save,
          kind: AppButtonKind.primary,
          busy: isBusy,
          onPressed: isGone || now.isEmpty && !_isFile(message) || now == before
              ? null
              : () {
                  if (_busyWith == null) unawaited(_saveWords(message));
                },
        ),
      ],
      child: AppTextField(
        label: texts.scheduledWords,
        controller: _words,
        autofocus: true,
        enabled: !isBusy,
        maxLines: 6,
        isProse: true,
        capitalization: TextCapitalization.sentences,
        keyboardType: TextInputType.multiline,
        action: TextInputAction.newline,
        onChanged: (text) => setState(() {
          _problem = null;
          ref.read(newWordsProvider).keep(message, text);
        }),
      ),
    );
  }

  static String _lossTitle(AppLocalizations texts, ScheduledMessage message) =>
      message.state.needsUser ? texts.scheduledPutAway : texts.scheduledCancel;

  bool _isEncrypted(String chatId) =>
      ref.read(chatsProvider).any((c) => c.id == chatId && c.isEncrypted);

  AppDialogPage _lossPage(AppLocalizations texts, ScheduledMessage message) =>
      AppDialogPage(
        key: const ValueKey('loss'),
        title: _lossTitle(texts, message),
        actions: [
          AppButton(
            label: texts.scheduledKeep,
            autofocus: true,
            onPressed: _busyWith != null ? null : _back,
          ),
          AppButton(
            label: _lossTitle(texts, message),
            kind: AppButtonKind.danger,
            busy: _busyWith != null,
            onPressed: () {
              if (_busyWith != null || isSlip) return;
              unawaited(
                message.state.needsUser ? _putAway(message) : _cancel(message),
              );
            },
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _notice(texts, message),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                _isFile(message)
                    ? !_has(message.chatId)
                          ? texts.scheduledCancelText
                          : _isEncrypted(message.chatId) &&
                                !message.isStillPlain
                          ? texts.scheduledCancelFile
                          : texts.scheduledCancelFilePlain
                    : _textOf(message) == null
                    ? texts.scheduledCancelText
                    : texts.scheduledCancelNoChat,
                style: AppTheme.of(context).text(AppTextSizes.body),
              ),
            ),
          ],
        ),
      );
}

extension on ScheduleState {
  /// The account goes on with it by itself.
  bool get isOnWay =>
      this == ScheduleState.replacing ||
      this == ScheduleState.sending ||
      this == ScheduleState.cancelling;

  /// Whether taking it back can do something now.
  bool get canCancel => switch (this) {
    ScheduleState.waitingForServer ||
    ScheduleState.scheduled ||
    ScheduleState.replacing => true,
    _ => false,
  };
}
