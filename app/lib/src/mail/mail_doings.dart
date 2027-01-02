// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import 'mail_forward.dart';
import 'mail_item_view.dart';
import 'mail_origin.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_unsubscribe.dart';

/// What the menu of a mail offers.
typedef MailWayOut = (String label, AppIconData icon, VoidCallback go);

/// What can be done with one mail of [talk], in its own conversation and beside
/// the chats of the same person.
final class MailDoings {
  const MailDoings(
    this.context,
    this.ref, {
    required this.talk,
    required this.open,
    required this.read,
  });

  /// Of the screen around the mails, which may go while something is done.
  final BuildContext context;
  final WidgetRef ref;
  final MailTalk talk;
  final OpenMailTalk open;
  final MailsRead read;

  /// Says what went wrong, if anybody is still there.
  Future<void> _try(Future<void> Function() action) async {
    try {
      await action();
    } on MailException catch (e) {
      if (context.mounted) {
        ref.read(mailToastProvider.notifier).failed(e.failure);
      }
    }
  }

  void check(MailItem mail) => unawaited(_try(() => open.checkSender(mail.id)));

  void openPage(MailItem mail) =>
      openMailPage(context, mail, read, () => check(mail));

  void explain(MailItem mail) =>
      explainSender(context, mail, () => check(mail));

  void forward(MailItem mail) =>
      unawaited(forwardMail(context, ref, talk, mail, read));

  void copy(MailItem mail) => unawaited(
    _try(() async {
      final now = await read.of(mail.id);
      await Clipboard.setData(
        ClipboardData(text: now.viewed.view?.text ?? mail.subject),
      );
    }),
  );

  void sendAgain(MailItem mail, {bool mayRepeat = false}) => unawaited(
    _try(
      () => ref
          .read(mailDeskProvider)!
          .sendAgain(talk.accountId, mail.id, mayRepeat: mayRepeat),
    ),
  );

  void putAway(MailItem mail, MailShelf shelf) => unawaited(
    ref.read(mailToastProvider.notifier).putAway(talk, shelf, mailId: mail.id),
  );

  /// [onUnread] is told first: whoever still looks at it would read it again.
  List<MailWayOut> waysOf(
    AppLocalizations texts,
    MailItem mail, {
    required VoidCallback onAnswer,
    required VoidCallback onUnread,
    bool? isUnread,
  }) {
    final isOut = mail.sending == MailSendState.sent;
    return [
      if (isOut && mail.answersTo != null)
        (texts.mailAnswerThis, AppIcons.reply, onAnswer),
      if (isOut) (texts.mailForward, AppIcons.forward, () => forward(mail)),
      (texts.mailOpen, AppIcons.open, () => openPage(mail)),
      (texts.mailCopy, AppIcons.copy, () => copy(mail)),
      if (!mail.isOwn && !(isUnread ?? mail.isUnread))
        (
          texts.menuMarkUnread,
          AppIcons.unread,
          () {
            onUnread();
            unawaited(_try(() => open.markUnread(mailId: mail.id)));
          },
        ),
      if (unsubscribeEntry(texts, ref, talk, mail.subscription)
          case final entry?)
        (entry.label, entry.icon, entry.onPressed),
      if (isOut) ...[
        (
          texts.mailArchive,
          AppIcons.archive,
          () => putAway(mail, MailShelf.archive),
        ),
        (texts.mailTrash, AppIcons.trash, () => putAway(mail, MailShelf.trash)),
        if (!mail.isOwn)
          (texts.mailSpam, AppIcons.spam, () => putAway(mail, MailShelf.spam)),
      ],
    ];
  }

  void openMenu(String label, List<MailWayOut> ways, Rect place) => unawaited(
    showAppContextMenu(
      context,
      place: place,
      label: label,
      closeLabel: AppLocalizations.of(context).close,
      entries: [
        for (final (label, icon, go) in ways)
          AppContextMenuEntry(label, icon, go),
      ],
    ),
  );
}

/// What a screen reader says of [mail]. [lane] is the one that it stands in, and
/// with [namesOrigin] the address is said too.
String mailSpoken(
  BuildContext context,
  MailItem mail, {
  String? lane,
  bool namesOrigin = false,
}) {
  final texts = AppLocalizations.of(context);
  return [
    if (mail.isOwn)
      texts.mailOwn
    else if (mail.from case final from?)
      texts.mailFrom(texts.mailPerson(from))
    else
      texts.mailUnclear,
    ?lane,
    if (namesOrigin)
      if (MailOrigin.of(mail) case final origin?) texts.mailOrigin(origin),
    texts.mailSubject(mail.subject),
    texts.moment(context, mail.time, clockTime()),
    ?texts.mailMark(mail.mark),
  ].join(', ');
}

/// The line above a block of mails that says from where they came. With
/// [isBrief] only a sign says that nobody has looked at the sender yet.
Widget mailOriginLine(
  BuildContext context,
  MailItem mail,
  MailOrigin origin, {
  required Color color,
  required bool isBrief,
  required VoidCallback onDoubt,
}) {
  final texts = AppLocalizations.of(context);
  final doubt = texts.mailMark(origin.mark);
  final isFalse = origin.mark == SenderMark.isFalse;
  return AppMailOrigin(
    local: origin.local,
    domain: origin.domain,
    color: color,
    way: switch (origin.via) {
      null => null,
      final via => texts.mailVia(via),
    },
    doubt: doubt,
    icon: isFalse ? AppIcons.warning : AppIcons.info,
    warns: isFalse,
    isBrief: isBrief,
    onDoubt: doubt == null ? null : onDoubt,
  );
}

final _answer = RegExp(r'^((re|aw|fwd?|wg)\s*:\s*)+', caseSensitive: false);

/// Whether the subject of [mail] has to be said below [older], the one before it
/// in the same conversation. "Re: Hut" below "Hut" is no news.
bool startsSubject(MailItem mail, MailItem? older) {
  String topic(String subject) => subject.trim().replaceFirst(_answer, '');
  return older == null ||
      older.laneId != mail.laneId ||
      older.subject != mail.subject &&
          topic(older.subject) != topic(mail.subject);
}
