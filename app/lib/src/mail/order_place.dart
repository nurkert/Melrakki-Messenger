// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show SourceOnly, SourceReason;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import 'mail_doings.dart' show MailWayOut;
import 'mail_parts.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'order_providers.dart';
import 'order_rules_dialog.dart';
import 'order_texts.dart';

/// The place of [mail] in its conversation. Where it is the newest one of an
/// order that is shown, the card stands there; an older one is a quiet line,
/// because the card says what it said. All others are as they were, with a suggestion below the
/// one that it is about.
class OrderPlace extends StatelessWidget {
  const OrderPlace({
    super.key,
    required this.orders,
    required this.shown,
    required this.mail,
    required this.isFocused,
    required this.isWanted,
    required this.label,
    required this.ways,
    required this.onMenu,
    required this.onOpen,
    required this.child,
  });

  final OrdersHere orders;

  /// The mails around [mail], with it.
  final List<MailItem> shown;
  final MailItem mail;
  final bool isFocused;

  /// Somebody was led to this very mail, such as by a search. Then it is there
  /// itself, because a card or a line does not say what was found.
  final bool isWanted;
  final String label;
  final List<MailWayOut> ways;
  final ValueChanged<Rect> onMenu;

  /// Opens a mail of this conversation, also one that is not loaded yet.
  final ValueChanged<String> onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (isWanted) return child;
    final cards = orders.at(mail.id, shown);
    final texts = AppLocalizations.of(context);
    if (cards.isNotEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, card) in cards.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: _Card(
                card,
                key: ValueKey(card.id),
                place: this,
                isFocused: isFocused && i == 0,
              ),
            ),
        ],
      );
    }
    final older = orders.of(mail.id);
    if (older.isNotEmpty) {
      final title = older.map(texts.orderName).join(', ');
      return AppOrderLine(
        title: title,
        subject: texts.mailSubject(mail.subject),
        time: texts.clock(context, mail.time),
        isFocused: isFocused,
        label: '$title, $label',
        onOpen: () => onOpen(mail.id),
        onMenu: onMenu,
        spokenActions: {for (final (label, _, go) in ways) label: go},
      );
    }
    final suggestion = orders.suggestion;
    if (suggestion?.newestMailId != mail.id) return child;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [child, _Suggested(suggestion!)],
    );
  }
}

class _Suggested extends ConsumerWidget {
  const _Suggested(this.suggestion);

  final OrderSuggestion suggestion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppMailCard.widest),
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: AppNotice(
            icon: AppIcon(AppIcons.box),
            text: texts.orderSuggest(
              suggestion.mailCount,
              foreignName(suggestion.rule.domain),
            ),
            actions: [
              AppButton(
                label: texts.orderSuggestLook,
                onPressed: () =>
                    unawaited(openOrderSuggestion(context, suggestion)),
              ),
              AppButton(
                label: texts.orderSuggestNever,
                kind: AppButtonKind.quiet,
                onPressed: () => unawaited(
                  ref
                      .read(mailToastProvider.notifier)
                      .order(
                        (orders) => orders.decline(suggestion),
                        (texts) => texts.orderDoneDeclined(
                          foreignName(suggestion.rule.domain),
                        ),
                      ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Card extends ConsumerStatefulWidget {
  const _Card(
    this.card, {
    super.key,
    required this.place,
    required this.isFocused,
  });

  final OrderCard card;
  final OrderPlace place;
  final bool isFocused;

  @override
  ConsumerState<_Card> createState() => _CardState();
}

class _CardState extends ConsumerState<_Card> {
  bool _isOpen = false;

  /// Loads what the shop names in the web, and only after a press.
  late final _source = MailPictureSource(
    const SourceOnly(SourceReason.failed),
    Uint8List(0),
    ref.read(loadMailPictureProvider),
  );

  @override
  void dispose() {
    _source.pictures.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final OrderPlace(:mail, :label, :ways, :onMenu, :onOpen) = widget.place;
    final card = widget.card;
    final pictures = _source.pictures;
    final now = clockTime();
    final remote = card.items.map((item) => item.picture).nonNulls.firstOrNull;
    final picture = remote == null ? null : ShownPicture(remote: remote);
    final facts = texts.orderFacts(card);
    return AppOrderCard(
      facts: facts,
      picture: picture,
      pictures: pictures,
      texts: mailTextsOf(texts),
      mailsLabel: texts.orderMails(card.mails.length),
      mails: [
        for (final one in card.mails)
          (
            subject: texts.mailSubject(one.subject),
            time: texts.moment(context, one.time, now),
            doubt: texts.mailMark(one.mark),
            says: texts.orderSaysOf(one),
            onOpen: () => onOpen(one.id),
          ),
      ],
      isOpen: _isOpen,
      onToggle: () => setState(() => _isOpen = !_isOpen),
      time: texts.clock(context, mail.time),
      below: [
        if (picture != null && !pictures.mayOpen(picture))
          AppMessageNote(
            text: texts.mailPicturesWaiting(1),
            icon: AppIcons.picture,
            actions: [
              AppTextLink(
                label: texts.mailPicturesLoad,
                onPressed: () => setState(() => pictures.ask([picture])),
              ),
            ],
          ),
      ],
      isFocused: widget.isFocused,
      label: '${texts.orderCardOf(foreignName(card.number))}, $label',
      onMenu: onMenu,
      menuHint: texts.messageMenu,
      spokenActions: {for (final (label, _, go) in ways) label: go},
    );
  }
}

/// What the menu of [mail] offers about orders, behind everything else.
List<MailWayOut> orderWaysOut(
  BuildContext context,
  WidgetRef ref,
  OrdersHere orders,
  MailItem mail,
) {
  final texts = AppLocalizations.of(context);
  final toasts = ref.read(mailToastProvider.notifier);
  final own = orders.of(mail.id);
  final added = orders.of(mail.id, isByHand: true);
  final here = [...own, ...added];
  void go(
    Future<OrderUndo> Function(OrderDesk orders) work,
    String Function(AppLocalizations texts) said,
  ) => unawaited(toasts.order(work, said));
  // A longer menu helps nobody. The newest orders come first.
  const most = 4;
  return [
    if (!mail.isOwn && mail.mark != SenderMark.isFalse && own.isEmpty)
      for (final card
          in orders.cards.where((card) => !here.contains(card)).take(most))
        (
          texts.orderPut(foreignName(card.number)),
          AppIcons.box,
          () => go(
            (orders) => orders.put(mail.id, card),
            (texts) => texts.orderDonePut(foreignName(card.number)),
          ),
        ),
    for (final card in orders.apartOf(mail.id).take(most))
      (
        texts.orderTogether(foreignName(card.number)),
        AppIcons.box,
        () => go(
          (orders) => orders.putTogether(card),
          (texts) => texts.orderDoneTogether(foreignName(card.number)),
        ),
      ),
    for (final card in here.take(most))
      (
        texts.orderTakeOut(foreignName(card.number)),
        AppIcons.leave,
        () => go(
          (orders) => orders.takeOut(mail.id, card),
          (texts) => texts.orderDoneOut(foreignName(card.number)),
        ),
      ),
    if (own case [final card, ...]) ...[
      if (own.length == 1)
        (
          texts.orderTakeApart,
          AppIcons.close,
          () => go(
            (orders) => orders.takeApart(card),
            (texts) => texts.orderDoneApart(foreignName(card.number)),
          ),
        ),
      (
        texts.orderRule,
        AppIcons.rules,
        () => unawaited(openOrderRuleOf(context, ref, card)),
      ),
    ],
  ];
}
