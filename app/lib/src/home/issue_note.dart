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
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart' show foreignName;
import 'composer_bars.dart';

/// Some of those who get the messages cannot read along.
ComposerBar? issueBar(WidgetRef ref, String chatId) {
  final view = ref.watch(timelineProvider(chatId));
  // Where nobody can read along, that is said already, and by whom not.
  if (view.state.unreached == Unreached.everybody &&
      !(view.state.bridge?.isDeaf ?? false)) {
    return null;
  }
  final issues = [
    for (final issue in view.issues)
      if (issue.problem == RecipientProblem.unconfirmedDevices ||
          issue.problem == RecipientProblem.noKeys &&
              view.state.unreached != Unreached.everybody)
        issue,
  ];
  if (issues.isEmpty) return null;
  return (
    rank: BarRank.people,
    bar: AppComposerBar(
      id: 'issues ${IssueNote.about(issues)}',
      name: AppLocalizations.of(ref.context).issueTitle,
      room: 120 + 54.0 * issues.take(IssueNote.named).length,
      build: (context, {required isTight}) =>
          IssueNote(chatId: chatId, issues: issues, isTight: isTight),
    ),
  );
}

/// Who cannot read along. Those without any device can be many, so they are
/// one sentence.
String issueText(AppLocalizations texts, Iterable<RecipientIssue> issues) {
  final without = [
    for (final issue in issues)
      if (issue.problem == RecipientProblem.noKeys) issue,
  ];
  return [
    for (final issue in issues)
      if (issue.problem == RecipientProblem.unconfirmedDevices)
        texts.issueUnconfirmed(texts.person(issue.name, issue.userId)),
    if (without case [final one]
        when cleanPersonName(one.name ?? '', one.userId).isNotEmpty)
      texts.issueNoKeys(
        foreignName(cleanPersonName(one.name ?? '', one.userId)),
      )
    else if (without.isNotEmpty)
      texts.issueNoKeysMany(without.length),
  ].join('\n');
}

/// Says who cannot read along: in full the first time, afterwards on one line
/// that opens the explanation.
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

  /// More would push the messages off the screen.
  static const named = 3;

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

  static bool _isUnconfirmed(RecipientIssue issue) =>
      issue.problem == RecipientProblem.unconfirmedDevices;

  /// Once it was there in full, a line is enough the next time.
  void _keep() => _store[_name] = _about;

  Future<void> _explain(AppLocalizations texts) {
    _keep();
    setState(() => _isFull = false);
    return showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: texts.issueTitle,
        closeLabel: texts.close,
        child: Text(
          issueText(texts, widget.issues),
          style: AppTheme.of(context).text(AppTextSizes.body),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    if (!_isFull || widget.isTight) {
      return AppNoticeLine(
        icon: AppIcon(AppIcons.info),
        isTight: widget.isTight,
        isWide: ref.watch(
          lanesProvider(widget.chatId).select((lanes) => lanes.tabs.isNotEmpty),
        ),
        text: texts.issueTitle,
        onPressed: () => unawaited(_explain(texts)),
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
      title: texts.issueTitle,
      text: issueText(texts, [
        ...widget.issues.where(_isUnconfirmed).take(IssueNote.named),
        ...widget.issues.where((issue) => !_isUnconfirmed(issue)),
      ]),
      actions: [
        AppButton(
          label: texts.issueSeen,
          onPressed: () => setState(() => _isFull = false),
        ),
      ],
    );
  }
}
