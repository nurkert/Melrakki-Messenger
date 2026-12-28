// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'issue_note.dart' show issueTitle;

/// Everybody of whom it can be said that they cannot read along. A changed
/// identity is something else: it stops sending and never stands in a number.
List<RecipientIssue> unreadersOf(TimelineView view) => [
  for (final issue in view.issues)
    if (issue.problem != RecipientProblem.identityChanged) issue,
];

/// Who cannot read along in a chat, by reason, and what helps.
class UnreadersDialog extends ConsumerStatefulWidget {
  const UnreadersDialog({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<UnreadersDialog> createState() => _UnreadersDialogState();
}

class _UnreadersDialogState extends ConsumerState<UnreadersDialog> {
  RecipientIssue? _about;
  String? _copied;

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) setState(() => _copied = text);
  }

  BridgeCheck? get _bridge =>
      ref.read(timelineProvider(widget.chatId)).state.bridge;

  String _title(AppLocalizations texts, RecipientProblem problem, int count) =>
      switch (problem) {
        RecipientProblem.noKeys => texts.issueNoDevice,
        RecipientProblem.someDevices => texts.issueSome(count),
        _ => texts.issueNotConfirmed,
      };

  /// True of each of the [count] people.
  String _why(AppLocalizations texts, RecipientProblem problem, int count) =>
      switch (problem) {
        RecipientProblem.noKeys => [
          texts.issueNoDeviceText(count),
          // People at another service cannot sign in, and who is one is known
          // only of a bridge that the user has confirmed.
          if (_bridge case final bridge?) ...[
            if (!bridge.isDeaf) texts.issueNoDeviceBridge(count),
          ] else
            texts.issueNoDeviceWay(count),
        ].join(' '),
        RecipientProblem.someDevices => texts.issueSomeText(count),
        _ => texts.issueNotConfirmedText(count),
      };

  /// The private chat with somebody who can read there what they are asked.
  /// Nobody else could: it would be as closed for them as this one.
  Chat? _askIn(RecipientIssue issue) =>
      issue.problem != RecipientProblem.someDevices
      ? null
      : ref
            .watch(chatsProvider)
            .where(
              (chat) =>
                  chat.contactId == issue.userId && chat.id != widget.chatId,
            )
            .firstOrNull;

  /// Puts the question into the field there, if that is empty. The user sends
  /// it, or not.
  void _ask(AppLocalizations texts, Chat chat) {
    final drafts = ref.read(draftsProvider);
    if (drafts.of(chat.id).isEmpty) {
      drafts.keep(chat.id, texts.issueNotConfirmedHint);
    }
    Navigator.pop(context);
    ref.read(openChatProvider.notifier).open(chat.id);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(timelineProvider(widget.chatId));
    final issues = unreadersOf(view);
    final about = _about;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: () => setState(() => _about = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('unreaders'),
          title: issueTitle(texts, issues),
          child: _groups(texts, issues, view.sharedNames),
        ),
        if (about != null)
          AppDialogPage(
            key: const ValueKey('person'),
            title: _nameOf(texts, about),
            child: _person(texts, about),
          ),
      ],
    );
  }

  String _nameOf(AppLocalizations texts, RecipientIssue issue) =>
      texts.personHeading(Person(issue.userId, issue.name ?? ''));

  Widget _groups(
    AppLocalizations texts,
    List<RecipientIssue> issues,
    Set<String> shared,
  ) {
    final theme = AppTheme.of(context);
    final names = <String, int>{};
    for (final issue in issues) {
      final name = comparableName(issue.name ?? '');
      names[name] = (names[name] ?? 0) + 1;
    }
    // Told apart as in the list of members.
    bool isNamesake(RecipientIssue issue) {
      final name = comparableName(issue.name ?? '');
      return name.isNotEmpty && (names[name]! > 1 || shared.contains(name));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (issues.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              texts.issueMeaning,
              style: theme.text(AppTextSizes.body),
            ),
          ),
        for (final problem in [
          RecipientProblem.unconfirmedDevices,
          RecipientProblem.noKeys,
          RecipientProblem.someDevices,
        ])
          if (issues.where((i) => i.problem == problem).toList() case final some
              when some.isNotEmpty)
            AppPersonGroup(
              key: ValueKey(problem),
              title: _title(texts, problem, some.length),
              text: _why(texts, problem, some.length),
              moreLabel: texts.membersMore,
              action: switch (problem) {
                RecipientProblem.unconfirmedDevices => _hint(
                  texts,
                  texts.issueNotConfirmedHint,
                ),
                RecipientProblem.noKeys when _bridge == null => _hint(
                  texts,
                  texts.issueNoDeviceHint,
                ),
                _ => null,
              },
              rows: [
                for (final issue in some)
                  AppPersonRow(
                    key: ValueKey(issue.userId),
                    avatar: PersonAvatar(
                      Person(
                        issue.userId,
                        issue.name ?? '',
                        pictureId: issue.pictureId,
                      ),
                      chatId: widget.chatId,
                      size: 32,
                    ),
                    title: _nameOf(texts, issue),
                    text: isNamesake(issue) ? foreignId(issue.userId) : null,
                    isWhole: true,
                    onPressed: () => setState(() => _about = issue),
                    end: switch (_askIn(issue)) {
                      final chat? => AppTextLink(
                        label: texts.issueAsk,
                        onPressed: () => _ask(texts, chat),
                      ),
                      null => null,
                    },
                  ),
              ],
            ),
        if (issues.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              texts.unreachedDone,
              style: theme.text(AppTextSizes.body),
            ),
          ),
      ],
    );
  }

  Widget _hint(AppLocalizations texts, String hint) => AppTextLink(
    label: _copied == hint ? texts.copied : texts.issueCopyHint,
    onPressed: () => unawaited(_copy(hint)),
  );

  Widget _person(AppLocalizations texts, RecipientIssue issue) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      AppSectionLabel(_title(texts, issue.problem, 1)),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Text(
          _why(texts, issue.problem, 1),
          style: AppTheme.of(context).text(AppTextSizes.body),
        ),
      ),
      AppSectionLabel(texts.technical),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: AppFact(label: texts.accountId, value: foreignId(issue.userId)),
      ),
    ],
  );
}
