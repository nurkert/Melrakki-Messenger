// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show hiddenSender;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/link_dialog.dart';
import '../shared/action_button.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Gets the user off a list, or says since when they are off it. Null where no
/// mail names a way.
AppContextMenuEntry? unsubscribeEntry(
  AppLocalizations texts,
  WidgetRef ref,
  MailTalk talk,
  MailSubscription? subscription,
) => subscription == null
    ? null
    : AppContextMenuEntry(
        switch (subscription.ended) {
          final ended? => texts.mailUnsubscribed(ended.toLocal()),
          null => texts.mailUnsubscribe,
        },
        AppIcons.leave,
        () =>
            openUnsubscribe(ref, (talkId: talk.id, subscription: subscription)),
      );

typedef UnsubscribeTarget = ({String talkId, MailSubscription subscription});

/// What the key is about: the conversation that the keyboard is at in the list,
/// otherwise the open one. Null where it names no way.
final unsubscribeTargetProvider = Provider<UnsubscribeTarget?>((ref) {
  final id = ref.watch(focusedChatProvider) ?? ref.watch(openChatProvider);
  final subscription = ref
      .watch(mailTalksProvider)
      .where((talk) => talk.id == id)
      .firstOrNull
      ?.subscription;
  return subscription == null
      ? null
      : (talkId: id!, subscription: subscription);
});

void openUnsubscribe(WidgetRef ref, UnsubscribeTarget target) {
  final context = ref.context;
  if (!context.mounted) return;
  final talk = ref
      .read(mailTalksProvider)
      .where((talk) => talk.id == target.talkId)
      .firstOrNull;
  if (talk == null) return;
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => UnsubscribeDialog(talk, target.subscription),
    ),
  );
}

extension on AppLocalizations {
  /// Somebody else has chosen it, and the rest has to be seen too.
  String shortTalkName(MailTalk talk) =>
      cleanName(mailTalkName(talk), longest: 40);
}

/// Asks once, with what will happen and who learns what.
class UnsubscribeDialog extends ConsumerStatefulWidget {
  const UnsubscribeDialog(this.talk, this.subscription, {super.key});

  final MailTalk talk;
  final MailSubscription subscription;

  @override
  ConsumerState<UnsubscribeDialog> createState() => _UnsubscribeDialogState();
}

class _UnsubscribeDialogState extends ConsumerState<UnsubscribeDialog> {
  OpenMailTalk? _open;
  UnsubscribeOffer? _offer;
  MailFailure? _failure;

  /// Which of the ways it is at. The next one comes after one that failed.
  int _at = 0;

  /// What became of the way before.
  String? _said;
  bool _isGoing = false;

  /// Nothing is looked at again before the user wants it.
  late bool _isEnded = widget.subscription.ended != null;

  @override
  void initState() {
    super.initState();
    if (!_isEnded) unawaited(_look());
  }

  @override
  void dispose() {
    unawaited(_open?.close());
    super.dispose();
  }

  Future<void> _look() async {
    setState(() {
      _isEnded = false;
      _failure = null;
    });
    UnsubscribeOffer? offer;
    MailFailure? failure;
    try {
      final open = _open ??= await ref
          .read(mailDeskProvider)
          ?.openTalk(widget.talk.id);
      if (!mounted) return unawaited(open?.close());
      offer = await open?.unsubscribeWays(widget.subscription.mailId);
      if (offer == null) failure = MailFailure.gone;
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return;
    setState(() {
      _offer = offer;
      _failure = failure;
    });
  }

  Future<void> _go(UnsubscribeWay way) async {
    final texts = AppLocalizations.of(context);
    final toasts = ref.read(mailToastProvider.notifier);
    setState(() {
      _isGoing = true;
      _said = null;
    });
    try {
      final step = await _open!.unsubscribe(widget.subscription.mailId, way);
      toasts.unsubscribed(widget.talk, step);
      if (mounted) Navigator.pop(context);
    } on MailException catch (e) {
      if (!mounted) return;
      setState(() {
        _isGoing = false;
        switch (way) {
          case UnsubscribeByClick(:final address):
            _at++;
            _said = e.failure == MailFailure.noConnection
                ? texts.mailUnsubscribeSilent(address.host)
                : texts.mailUnsubscribeRefused(address.host);
          case UnsubscribeByMail() || UnsubscribeOnPage():
            _said = texts.mailFailure(e.failure);
        }
      });
    }
  }

  /// One sentence: what happens, and who learns what.
  String _sentence(AppLocalizations texts, UnsubscribeWay way) => switch (way) {
    UnsubscribeByClick(:final address) => texts.mailUnsubscribeClick(
      address.host,
    ),
    UnsubscribeByMail(:final address) when hiddenSender(address) != null =>
      texts.mailUnsubscribeRelay(readableAddress(address)),
    UnsubscribeByMail(:final address) => texts.mailUnsubscribeMail(
      _ownAddress,
      shownAddress(address),
    ),
    UnsubscribeOnPage() => texts.mailUnsubscribePage,
  };

  String get _ownAddress => shownAddress(
    ref
            .read(mailNowProvider)
            .accounts
            .where((one) => one.id == widget.talk.accountId)
            .firstOrNull
            ?.address ??
        '',
  );

  static String _doubt(AppLocalizations texts, UnsubscribeDoubt? doubt) =>
      switch (doubt) {
        UnsubscribeDoubt.spam => texts.mailUnsubscribeSpam,
        UnsubscribeDoubt.falseSender => texts.mailUnsubscribeFalse,
        UnsubscribeDoubt.notConfirmed => texts.mailUnsubscribeDoubt,
        UnsubscribeDoubt.notNow => texts.mailUnsubscribeLater,
        // Ways were named, and the only one was left out.
        null => texts.mailUnsubscribeHidden,
      };

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final offer = _offer;
    final way = offer?.ways.elementAtOrNull(_at);
    final title = texts.mailUnsubscribeTitle(texts.shortTalkName(widget.talk));
    if (way is UnsubscribeOnPage) {
      return LinkDialog(
        address: way.page,
        title: title,
        text: [
          ?_said,
          if (offer!.doubt case final doubt?) _doubt(texts, doubt),
          _sentence(texts, way),
        ].join(' '),
      );
    }
    void close() => Navigator.pop(context);
    Widget words(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Text(text, style: theme.text(AppTextSizes.body)),
    );
    Widget warning(String text) => AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: text,
    );
    final AppButton? go;
    final Widget content;
    if (_isEnded) {
      content = words(
        texts.mailUnsubscribeEnded(widget.subscription.ended!.toLocal()),
      );
      go = AppButton(
        label: texts.mailUnsubscribeAgain,
        onPressed: () => unawaited(_look()),
      );
    } else if (_failure case final failure?) {
      content = warning(texts.mailFailure(failure));
      go = AppButton(
        label: texts.tryAgain,
        onPressed: () => unawaited(_look()),
      );
    } else if (offer == null) {
      content = Semantics(
        label: texts.mailUnsubscribeLooks,
        liveRegion: true,
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(child: AppLateSpinner()),
        ),
      );
      go = null;
    } else if (way == null) {
      content = warning(_said ?? _doubt(texts, offer.doubt));
      go = null;
    } else {
      final text = way is UnsubscribeByMail ? way.text : '';
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_said case final said?) ...[
            warning(said),
            const SizedBox(height: 14),
          ],
          words(_sentence(texts, way)),
          // Words of the sender that go out in the name of the user.
          if (text.isNotEmpty) ...[
            const SizedBox(height: 10),
            AppFact(label: texts.mailUnsubscribeWords, value: text),
          ],
        ],
      );
      go = AppButton(
        label: texts.mailUnsubscribeNow,
        kind: AppButtonKind.primary,
        autofocus: true,
        busy: _isGoing,
        onPressed: () => unawaited(_go(way)),
      );
    }
    return AppDialog(
      title: title,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: way == null ? texts.close : texts.cancel,
          autofocus: way == null,
          onPressed: close,
        ),
        ?go,
      ],
      child: content,
    );
  }
}

/// Says that it is done. What lies here of the list can go too; a mail that
/// waits can be taken back instead.
class UnsubscribedToast extends ConsumerWidget {
  const UnsubscribedToast(this.talk, this.step, {super.key});

  final MailTalk talk;
  final MailStep? step;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final toasts = ref.read(mailToastProvider.notifier);
    void undo() => unawaited(toasts.undo());
    final isWaiting = step != null;
    return AppActions(
      handlers: {if (isWaiting) AppAction.undo: undo},
      child: AppToast(
        text: isWaiting
            ? texts.mailUnsubscribeGoes
            : texts.mailUnsubscribeDone(texts.shortTalkName(talk)),
        actionLabel: isWaiting ? texts.mailTakeBack : texts.mailTrashAll,
        shortcut: isTouchPlatform || !isWaiting
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: isWaiting
            ? undo
            : () => unawaited(toasts.putAway(talk, MailShelf.trash)),
      ),
    );
  }
}
