// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';
import 'request_rows.dart';

/// One of the rows between the chats: who wants to write, what the user waits
/// for, and what others have ended. Nothing from a stranger is loaded for it.
class WaitingTile extends ConsumerWidget {
  const WaitingTile(this.row, {super.key, required this.avatarSize});

  final WaitingRow row;
  final double avatarSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = row.entry;
    if (entry != null) {
      return EntryTile(entry, avatarSize: avatarSize, isIn: row.isIn);
    }
    final texts = AppLocalizations.of(context);
    return AppRequest(
      avatarBuilder: (context, quiet) => AppAvatar(
        id: '',
        name: '',
        icon: AppIcons.person,
        size: avatarSize,
        quiet: quiet,
      ),
      avatarSize: avatarSize,
      title: texts.requestsFolded(row.folded),
      text: texts.requestsFoldedText,
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const RequestsDialog(),
        ),
      ),
    );
  }
}

/// The row for a [ChatEnding], a [JoinRequest] or an [Invitation].
class EntryTile extends ConsumerWidget {
  const EntryTile(
    this.entry, {
    super.key,
    this.avatarSize = 40,
    this.isIn = false,
  });

  final Object entry;
  final double avatarSize;

  /// See [Joining.isIn].
  final bool isIn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final controller = ref.read(answersProvider.notifier);
    final id = entryId(entry);
    final answer = ref.watch(answersProvider.select((a) => a[id]));
    final isBusy = answer?.isBusy ?? false;
    final warning = switch (answer?.problem) {
      final problem? => texts.problem(problem),
      null => null,
    };
    Widget sign(AppIconData icon, double quiet) =>
        AppAvatar(id: id, name: '', icon: icon, size: avatarSize, quiet: quiet);
    void open(Widget dialog) => unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (_) => dialog,
      ),
    );
    switch (entry) {
      case final Invitation invitation:
        final isAccepting = ref.watch(
          joiningProvider.select((j) => j[id]?.isIn == false),
        );
        final isArriving = ref.watch(
          arrivalsProvider.select((a) => a.arriving == id),
        );
        final isStranger = ref.watch(
          strangersProvider.select((s) => s.contains(invitation)),
        );
        return AppRequest(
          avatarBuilder: (context, quiet) =>
              InvitationAvatar(invitation, size: avatarSize, quiet: quiet),
          avatarSize: avatarSize,
          title: texts.invitationTitle(invitation),
          text: isIn
              ? texts.requestIn
              : texts.invitationText(invitation, isStranger: isStranger),
          address: _addressOf(texts, invitation.inviter),
          look: isIn
              ? AppRequestLook.accepted
              : isArriving
              ? AppRequestLook.arriving
              : AppRequestLook.waiting,
          warning: warning,
          slowText: texts.requestSlow,
          onArrived: () => ref.read(arrivalsProvider.notifier).settle(id),
          onPressed: isIn
              ? null
              : () => open(InvitationDialog(invitation: invitation)),
          answers: [
            if (!isIn) ...[
              AppRequestAnswer(
                label: texts.requestDecline,
                icon: AppIcons.close,
                isBusy: isBusy && !isAccepting,
                onPressed: () => unawaited(controller.decline(invitation)),
              ),
              AppRequestAnswer(
                label: texts.requestAccept,
                icon: AppIcons.check,
                isYes: true,
                isBusy: isAccepting,
                onPressed: () => unawaited(
                  ref.read(joiningProvider.notifier).accept(invitation),
                ),
              ),
            ],
          ],
        );
      case JoinRequest(:final name):
        return AppRequest(
          avatarBuilder: (_, quiet) => sign(AppIcons.clock, quiet),
          avatarSize: avatarSize,
          title: texts.groupTitle(name),
          text: texts.requestWaits,
          warning: warning,
          slowText: texts.requestSlow,
          answers: [
            AppRequestAnswer(
              label: texts.requestWithdraw,
              icon: AppIcons.close,
              isBusy: isBusy,
              onPressed: () => unawaited(controller.withdraw(id)),
            ),
          ],
        );
      case final ChatEnding ending:
        return AppRequest(
          avatarBuilder: (_, quiet) => sign(AppIcons.leave, quiet),
          avatarSize: avatarSize,
          isRinged: false,
          title: texts.endedName(ending),
          text: texts.ending(ending),
          address: _addressOf(texts, ending.by),
          warning: warning,
          slowText: texts.requestSlow,
          onPressed: () => open(EndingDialog(ending: ending)),
          answers: [
            AppRequestAnswer(
              label: texts.issueSeen,
              icon: AppIcons.check,
              isBusy: isBusy,
              onPressed: () => unawaited(controller.dismiss(id)),
            ),
          ],
        );
    }
    return const SizedBox();
  }
}

/// Everything that waits between the chats, and one answer for all strangers.
class RequestsDialog extends ConsumerStatefulWidget {
  const RequestsDialog({super.key});

  @override
  ConsumerState<RequestsDialog> createState() => _RequestsDialogState();
}

class _RequestsDialogState extends ConsumerState<RequestsDialog> {
  /// There can be a thousand of them. They are drawn step by step.
  static const _step = 20;
  int _shown = _step;

  /// Who is asked about, so that nobody is added below the finger.
  List<Invitation>? _asked;
  bool _isBusy = false;

  Future<void> _declineAll() async {
    setState(() => _isBusy = true);
    await ref.read(answersProvider.notifier).declineAll(_asked!);
    if (mounted) {
      setState(() {
        _isBusy = false;
        _asked = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final entries = ref.watch(waitingEntriesProvider);
    final strangers = ref.watch(strangersProvider);
    final asked = _asked;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : () => setState(() => _asked = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('requests'),
          title: texts.requestsTitle,
          actions: [
            if (strangers.length > 1)
              AppButton(
                label: texts.requestsDecline(strangers.length),
                onPressed: () => setState(() => _asked = strangers),
              ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (entries.isEmpty)
                Text(
                  texts.requestsNone,
                  style: theme.text(
                    AppTextSizes.body,
                    color: theme.colors.textMuted,
                  ),
                ),
              for (final entry in entries.take(_shown))
                EntryTile(entry, key: ValueKey(entry)),
              if (entries.length > _shown)
                Center(
                  child: AppButton(
                    label: texts.requestsMore(entries.length - _shown),
                    kind: AppButtonKind.quiet,
                    onPressed: () => setState(() => _shown += _step),
                  ),
                ),
            ],
          ),
        ),
        if (asked != null)
          AppDialogPage(
            key: const ValueKey('decline'),
            title: texts.requestsDeclineTitle,
            actions: [
              AppButton(
                label: texts.cancel,
                autofocus: true,
                onPressed: _isBusy ? null : () => setState(() => _asked = null),
              ),
              AppButton(
                label: texts.requestDecline,
                kind: AppButtonKind.danger,
                busy: _isBusy,
                onPressed: () => unawaited(_declineAll()),
              ),
            ],
            child: Text(
              texts.requestsDeclineText(asked.length),
              style: theme.text(AppTextSizes.body),
            ),
          ),
      ],
    );
  }
}

/// All that is known about a chat that others have ended: the row in the list
/// has no room for a long reason.
class EndingDialog extends StatelessWidget {
  const EndingDialog({super.key, required this.ending});

  final ChatEnding ending;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.endedName(ending),
      closeLabel: texts.close,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            texts.ending(ending),
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
          const SizedBox(height: 14),
          AppFact(label: texts.accountId, value: foreignId(ending.by.id)),
        ],
      ),
    );
  }
}

class InvitationAvatar extends StatelessWidget {
  const InvitationAvatar(
    this.invitation, {
    super.key,
    this.size = 40,
    this.quiet = 0,
  });

  final Invitation invitation;
  final double size;
  final double quiet;

  @override
  Widget build(BuildContext context) {
    final Invitation(:isDirect, :inviter, :chatId, :name) = invitation;
    return PictureAvatar(
      id: isDirect ? inviter.id : chatId,
      name: isDirect ? inviter.shownName : name ?? '',
      // Of somebody the user knows. No picture of an invitation is loaded.
      pictureId: isDirect ? inviter.pictureId : null,
      chatId: null,
      icon: isDirect ? null : AppIcons.group,
      size: size,
      quiet: quiet,
    );
  }
}

/// Everything an invitation says, and all ways to answer it.
class InvitationDialog extends ConsumerWidget {
  const InvitationDialog({super.key, required this.invitation});

  final Invitation invitation;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final id = invitation.chatId;
    final isThere = ref.watch(
      entriesProvider.select((e) => e.invitations.any((i) => i.chatId == id)),
    );
    final answer = ref.watch(answersProvider)[id];
    final isBusy = answer?.isBusy ?? false;
    final controller = ref.read(answersProvider.notifier);
    final inviter = invitation.inviter;
    Future<void> close(Future<bool> Function() action) async {
      if (await action() && context.mounted) Navigator.pop(context);
    }

    final topic = invitation.topic;
    return AppDialog(
      title: texts.invitationTitle(invitation),
      closeLabel: texts.close,
      actions: !isThere
          ? const []
          : [
              AppButton(
                label: texts.requestDecline,
                onPressed: isBusy
                    ? null
                    : () => unawaited(
                        close(() => controller.decline(invitation)),
                      ),
              ),
              AppButton(
                label: texts.requestAccept,
                kind: AppButtonKind.primary,
                busy: isBusy,
                autofocus: true,
                onPressed: () =>
                    unawaited(close(() => controller.accept(invitation))),
              ),
            ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPersonRow(
            avatar: PersonAvatar(inviter, chatId: null),
            title: texts.personHeading(inviter),
            text: texts.personAddress(inviter),
            isWhole: true,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Text(
              isThere ? texts.invitationExplained : texts.invitationGone,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
          if (topic != null) ...[
            const SizedBox(height: 14),
            AppFact(label: texts.groupTopic, value: topic),
          ],
          const SizedBox(height: 10),
          AppRow(
            icon: invitation.isEncrypted ? AppIcons.lock : AppIcons.unlocked,
            title: invitation.isEncrypted
                ? texts.encrypted
                : texts.chatUnencrypted,
            text: invitation.isEncrypted
                ? texts.invitationEncryptedText
                : texts.unencryptedText,
            warns: !invitation.isEncrypted,
          ),
          // Whoever answers a stranger can read all of it.
          if (inviter.mark != null) ...[
            const SizedBox(height: 10),
            AppFact(label: texts.accountId, value: foreignId(inviter.id)),
          ],
          if (isThere)
            AppRow(
              icon: AppIcons.eyeOff,
              title: texts.requestIgnore,
              leads: false,
              onPressed: isBusy
                  ? null
                  : () => unawaited(
                      close(
                        () => controller.decline(
                          invitation,
                          ignoresInviter: true,
                        ),
                      ),
                    ),
            ),
          if (answer?.problem case final problem?) ...[
            const SizedBox(height: 10),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.problem(problem),
            ),
          ],
        ],
      ),
    );
  }
}

/// On one line, with the server in sight.
String _addressOf(AppLocalizations texts, Person person) =>
    person.mark == null ? shortId(person.id) : texts.personAddress(person);
