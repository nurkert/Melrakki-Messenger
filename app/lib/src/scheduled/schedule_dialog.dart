// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import '../shared/moment_field.dart';
import 'schedule_texts.dart';
import 'schedule_times.dart';
import 'scheduled_providers.dart';

/// Asks when a message goes out. One press chooses a time and another one
/// confirms it, so that a slip schedules nothing.
class ScheduleDialog extends ConsumerStatefulWidget {
  const ScheduleDialog({
    super.key,
    required this.chatId,
    required this.to,
    required this.onTime,
    this.before,
  });

  final String chatId;

  /// Where the message goes, in words. Asked again with every change, because a
  /// thread can get its name while this is open.
  final String Function(BuildContext context, WidgetRef ref) to;

  /// Stores it. Null once that is done, otherwise why it is not.
  final Future<AccountException?> Function(DateTime time) onTime;

  /// The time of a message that is scheduled already and gets another one.
  final DateTime? before;

  @override
  ConsumerState<ScheduleDialog> createState() => _ScheduleDialogState();
}

enum _Page { other, about }

class _ScheduleDialogState extends ConsumerState<ScheduleDialog> {
  _Page? _page;

  /// One of the moments that are offered.
  DateTime? _offered;

  /// What stands in the field for another one. Null while that is no time.
  late DateTime? _typed = switch (widget.before) {
    final before? when before.isAfter(_now()) => before,
    _ => null,
  };
  bool _isStoring = false;
  AccountException? _problem;
  late final Timer _timer;
  late (int, Duration) _drawn;

  ScheduledMessages get _scheduled => ref.read(accountProvider).scheduled;

  /// The clock of the server counts, as far as it is known.
  DateTime _now() =>
      ref.read(clockProvider)().add(_scheduled.clockError ?? Duration.zero);

  (int, Duration) get _minute {
    final now = _now();
    return (
      now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute,
      now.toLocal().timeZoneOffset,
    );
  }

  @override
  void initState() {
    super.initState();
    _drawn = _minute;
    // Time goes on while somebody thinks, and then a moment is over, or today
    // is another day.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_minute != _drawn) setState(() => _drawn = _minute);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  DateTime _free(DateTime wish) => _scheduled.freeTimes(wish).single;

  Future<void> _confirm(DateTime time, Duration longest) async {
    if (_isStoring) return;
    if (!isAhead(time, _now(), longest)) {
      return setState(
        () =>
            _problem = const AccountException.refused(RefusalReason.timePassed),
      );
    }
    setState(() {
      _isStoring = true;
      _problem = null;
    });
    final problem = await widget.onTime(time);
    if (!mounted) return;
    if (problem == null) {
      // The dialog can have been taken away meanwhile.
      if (ModalRoute.of(context)?.isActive ?? false) Navigator.pop(context);
      return;
    }
    setState(() {
      _isStoring = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final now = _now();
    // Others can take the room in a minute.
    ref.watch(scheduledProvider);
    // Support can end while this is open. The account says so then.
    final longest =
        (ref.watch(scheduleLimitsProvider) ?? _last)?.longest ??
        const Duration(days: 1);
    final offered = proposalsAt(now, longest: longest, free: _free);
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isStoring
          ? null
          : () => setState(() {
              _page = null;
              _problem = null;
            }),
      pages: [
        _first(texts, now, offered, longest),
        if (_page == _Page.other) _other(texts, now, longest),
        if (_page == _Page.about) _about(texts),
      ],
    );
  }

  /// What the server allowed when this was opened.
  late final ScheduleLimits? _last = ref.read(scheduleLimitsProvider);

  Widget? _failure(AppLocalizations texts) => switch (_problem) {
    null => null,
    final problem => Semantics(
      liveRegion: true,
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: switch (problem) {
          // Of a new message these say nothing, and of a changed one that it
          // was too late.
          AccountException(failure: AccountFailure.wrongState)
              when widget.before != null =>
            texts.scheduledTooLate,
          _ => texts.problem(problem),
        },
      ),
    ),
  };

  AppButton _button(
    AppLocalizations texts,
    DateTime now,
    DateTime? time,
    Duration longest,
  ) => AppButton(
    label: time == null
        ? (widget.before == null
              ? texts.actionScheduleMessage
              : texts.scheduledNewTime)
        : texts.scheduleFor(texts.ahead(context, time, now)),
    kind: AppButtonKind.primary,
    busy: _isStoring,
    onPressed: time == null ? null : () => unawaited(_confirm(time, longest)),
  );

  AppDialogPage _first(
    AppLocalizations texts,
    DateTime now,
    List<ScheduleProposal> offered,
    Duration longest,
  ) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final isPlain = ref.watch(
      chatsProvider.select(
        (chats) =>
            chats.any((chat) => chat.id == widget.chatId && !chat.isEncrypted),
      ),
    );
    final isOffline = ref.watch(accountStateProvider) == AccountState.offline;
    final off = (_scheduled.clockError ?? Duration.zero).inMinutes.abs();
    // One that is over is chosen no longer.
    final chosen = offered.any((moment) => moment.time == _offered)
        ? _offered
        : null;
    return AppDialogPage(
      key: const ValueKey('times'),
      title: widget.before == null
          ? texts.scheduleTitle
          : texts.scheduledNewTime,
      foot: _page == null ? _failure(texts) : null,
      actions: [_button(texts, now, chosen, longest)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
            child: Text(widget.to(context, ref), style: quiet),
          ),
          if (isPlain) ...[
            AppNotice(
              icon: AppIcon(AppIcons.unlocked),
              tone: AppNoticeTone.warning,
              text: texts.scheduleAboutPlain,
            ),
            const SizedBox(height: 14),
          ],
          if (off > 0) ...[
            AppNotice(
              icon: AppIcon(AppIcons.clock),
              text: texts.scheduleClock(off),
            ),
            const SizedBox(height: 14),
          ],
          if (offered.isNotEmpty)
            AppChoices<DateTime>(
              label: texts.scheduleWhen,
              value: chosen,
              autofocus: true,
              onChanged: _isStoring
                  ? null
                  : (time) => setState(() {
                      _offered = time;
                      _problem = null;
                    }),
              choices: [
                for (final (:hint, :time) in offered)
                  (
                    value: time,
                    title: texts.proposal(hint),
                    text: texts.dated(context, time),
                  ),
              ],
            ),
          AppRow(
            icon: AppIcons.clock,
            title: texts.scheduleOther,
            onPressed: _isStoring
                ? null
                : () => setState(() {
                    _page = _Page.other;
                    _problem = null;
                  }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
            child: Text(
              isOffline ? texts.scheduleOffline : texts.scheduleHow,
              style: quiet,
            ),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppTextLink(
              label: texts.scheduleAbout,
              onPressed: () => setState(() => _page = _Page.about),
            ),
          ),
        ],
      ),
    );
  }

  AppDialogPage _other(AppLocalizations texts, DateTime now, Duration longest) {
    final time = _typed;
    final free = time == null ? null : freeMinute(time, _free);
    final isFull = free != time;
    return AppDialogPage(
      key: const ValueKey('other'),
      title: texts.scheduleOther,
      foot:
          _failure(texts) ??
          (isFull
              ? AppNotice(
                  icon: AppIcon(AppIcons.info),
                  text: texts.scheduleBusy(texts.ahead(context, free!, now)),
                  actions: [
                    AppButton(
                      label: texts.scheduleTake,
                      onPressed: () => setState(() => _typed = free),
                    ),
                  ],
                )
              : null),
      actions: [
        _button(
          texts,
          now,
          isFull || time == widget.before ? null : time,
          longest,
        ),
      ],
      child: MomentField(
        value: _typed,
        onChanged: (time) => setState(() {
          _typed = time;
          _problem = null;
        }),
        now: _now,
        least: leastAhead,
        most: longest,
        limit: longest < const Duration(days: 1)
            ? null
            : texts.scheduleLimit(longest.inDays),
        // Enter leads on and never schedules.
        onSubmitted: (_) => FocusManager.instance.primaryFocus?.nextFocus(),
      ),
    );
  }

  AppDialogPage _about(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final isEncrypted = ref
        .read(chatsProvider)
        .any((chat) => chat.id == widget.chatId && chat.isEncrypted);
    return AppDialogPage(
      key: const ValueKey('about'),
      title: texts.scheduleAbout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final text in [
            if (isEncrypted) ...[
              texts.scheduleAboutEncrypted,
              texts.scheduleAboutLater,
            ] else
              texts.scheduleAboutPlain,
            if (!(ref.watch(scheduleLimitsProvider)?.isListed ?? true))
              texts.scheduleOnlyHere,
            texts.scheduleAboutFails,
            texts.scheduleAboutFiles,
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(text, style: theme.text(AppTextSizes.body)),
            ),
        ],
      ),
    );
  }
}
