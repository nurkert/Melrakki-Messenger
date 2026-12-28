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
import '../shared/failure_text.dart' show foreignName;
import 'composer_bars.dart';
import 'unreaders_dialog.dart';

/// Some of those who get the messages cannot read along.
ComposerBar? issueBar(WidgetRef ref, String chatId) {
  final view = ref.watch(timelineProvider(chatId));
  final isClosed = view.state.unreached == Unreached.everybody;
  // Where nobody can read along, that is said already.
  if (isClosed && !(view.state.bridge?.isDeaf ?? false)) return null;
  final issues = [
    for (final issue in unreadersOf(view))
      if (!isClosed || issue.problem != RecipientProblem.noKeys) issue,
  ];
  if (issues.isEmpty) return null;
  return (
    rank: BarRank.people,
    bar: AppComposerBar(
      id: 'issues ${IssueNote.about(issues)}',
      name: issueTitle(AppLocalizations.of(ref.context), issues),
      build: (context, {required isTight}) =>
          IssueNote(chatId: chatId, issues: issues, isTight: isTight),
    ),
  );
}

/// Those who read along on one of their devices do not count as unable to.
String issueTitle(AppLocalizations texts, List<RecipientIssue> issues) =>
    issues.isNotEmpty &&
        issues.every((i) => i.problem == RecipientProblem.someDevices)
    ? texts.issueTitleSome
    : texts.issueTitle;

/// How many people cannot read along, and the first of them by name.
({String title, String names}) issueWords(
  AppLocalizations texts,
  List<RecipientIssue> issues,
) {
  final closed = [
    for (final issue in issues)
      if (issue.problem != RecipientProblem.someDevices) issue,
  ];
  final meant = closed.isEmpty ? issues : closed;
  final names = [
    for (final issue in meant)
      if (Person(issue.userId, issue.name ?? '').shownName case final name
          when name.isNotEmpty)
        foreignName(name),
  ];
  final first = names.take(IssueNote.named).join(', ');
  final more = meant.length - names.take(IssueNote.named).length;
  return (
    title: closed.isEmpty
        ? texts.issueCountSome(meant.length)
        // True also of people at another service, whom a bridge writes to.
        : closed.every((i) => i.problem == RecipientProblem.noKeys)
        ? texts.issueCountNoDevice(meant.length)
        : texts.issueCount(meant.length),
    names: first.isEmpty || more == 0
        ? first
        : texts.issueNamesMore(more, first),
  );
}

/// Says how many cannot read along: in full the first time, afterwards on one
/// line. Both lead to who they are.
class IssueNote extends ConsumerStatefulWidget {
  const IssueNote({
    super.key,
    required this.chatId,
    required this.issues,
    required this.isTight,
  });

  final String chatId;
  final List<RecipientIssue> issues;
  final bool isTight;

  /// The others are a number.
  static const named = 2;

  static String about(List<RecipientIssue> issues) =>
      [for (final issue in issues) '${issue.userId} ${issue.problem.name}']
          .join(' ');

  @override
  ConsumerState<IssueNote> createState() => _IssueNoteState();
}

class _IssueNoteState extends ConsumerState<IssueNote> {
  late final _store = ref.read(localStoreProvider);
  // That people have no device is the same in every chat, so it is explained in
  // full only once.
  late final _name =
      widget.issues.every((i) => i.problem == RecipientProblem.noKeys)
      ? 'issues_no_device'
      : 'issues:${widget.chatId}';
  late final _about = _name == 'issues_no_device'
      ? '1'
      : IssueNote.about(widget.issues);
  late bool _isFull = _store[_name] != _about;

  /// Once it was there in full, a line is enough the next time.
  void _keep() => _store[_name] = _about;

  void _open(AppLocalizations texts) {
    _keep();
    setState(() => _isFull = false);
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (_) => UnreadersDialog(chatId: widget.chatId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final (:title, :names) = issueWords(texts, widget.issues);
    if (!_isFull || widget.isTight) {
      return AppNoticeLine(
        icon: AppIcon(AppIcons.info),
        isTight: widget.isTight,
        isWide: ref.watch(
          lanesProvider(widget.chatId).select((lanes) => lanes.tabs.isNotEmpty),
        ),
        text: title,
        onPressed: () => _open(texts),
      );
    }
    // The area may still find out that there is no room for it.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isFull && !widget.isTight) _keep();
        });
      })
      ..scheduleFrame();
    return AppNotice(
      icon: AppIcon(AppIcons.info),
      title: names.isEmpty ? null : title,
      text: names.isEmpty ? title : names,
      textLines: 1,
      actions: [
        AppButton(
          label: texts.issueSeen,
          onPressed: () => setState(() => _isFull = false),
        ),
        AppButton(label: texts.issueShow, onPressed: () => _open(texts)),
      ],
    );
  }
}
