// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'order_texts.dart';

Future<void> openOrderSuggestion(
  BuildContext context,
  OrderSuggestion suggestion,
) => _open(context, OrderRulesDialog(suggestion: suggestion));

Future<void> openOrderRules(BuildContext context) =>
    _open(context, const OrderRulesDialog());

/// The rule by which [card] was made.
Future<void> openOrderRuleOf(
  BuildContext context,
  WidgetRef ref,
  OrderCard card,
) async {
  final accountId = ref
      .read(mailTalksProvider)
      .where((talk) => talk.id == card.talkId)
      .firstOrNull
      ?.accountId;
  try {
    final rules = await ref.read(mailDeskProvider)?.orders.rules() ?? const [];
    final rule = rules
        .where(
          (rule) => rule.domain == card.domain && rule.accountId == accountId,
        )
        .firstOrNull;
    if (!context.mounted) return;
    await (rule == null
        ? openOrderRules(context)
        : _open(context, OrderRulesDialog(rule: rule)));
  } on MailException catch (e) {
    if (context.mounted) {
      ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }
}

Future<void> _open(BuildContext context, Widget dialog) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => dialog,
);

/// The rules for orders: what a new one would do, all there are, and one of them
/// to be changed.
class OrderRulesDialog extends ConsumerStatefulWidget {
  const OrderRulesDialog({super.key, this.suggestion, this.rule});

  /// Asks about this one.
  final OrderSuggestion? suggestion;

  /// Changes this one.
  final OrderRule? rule;

  @override
  ConsumerState<OrderRulesDialog> createState() => _OrderRulesDialogState();
}

class _OrderRulesDialogState extends ConsumerState<OrderRulesDialog> {
  List<OrderRule>? _rules;
  List<DeclinedOrders> _declined = const [];

  /// As it was before somebody changed it here.
  OrderRule? _editing;
  bool _isOn = true;
  bool _readsData = false;
  final _words = TextEditingController();
  final _pattern = TextEditingController();
  Timer? _typed;

  OrderPreview? _preview;
  MailFailure? _previewFailure;

  /// What was done on the page with all rules, and the way back.
  ({String text, OrderUndo back})? _done;
  MailFailure? _problem;
  bool _isBusy = false;

  /// Nothing stands below this page.
  bool get _isAlone => widget.suggestion != null || widget.rule != null;

  OrderDesk get _orders => ref.read(mailDeskProvider)!.orders;

  @override
  void initState() {
    super.initState();
    if (widget.rule case final rule?) _begin(rule);
    if (widget.suggestion case final suggestion?) {
      unawaited(_look(suggestion.rule));
    }
    if (!_isAlone) unawaited(_run(_read));
  }

  @override
  void dispose() {
    _typed?.cancel();
    _words.dispose();
    _pattern.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    final orders = ref.read(mailDeskProvider)?.orders;
    _rules = await orders?.rules() ?? const [];
    _declined = await orders?.declined() ?? const [];
  }

  /// One after the other. Says whether it went well.
  Future<bool> _run(Future<void> Function() work) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    try {
      await work();
    } on MailException catch (e) {
      _problem = e.failure;
    }
    _isBusy = false;
    if (mounted) setState(() {});
    return _problem == null;
  }

  // One rule

  void _begin(OrderRule rule) {
    _editing = rule;
    _isOn = rule.isOn;
    _readsData = rule.readsData;
    _words.text = rule.words.join(', ');
    _pattern.text = rule.pattern ?? '';
    _done = null;
    _problem = null;
    unawaited(_look(rule));
  }

  OrderRule get _now => _editing!.copyWith(
    isOn: _isOn,
    readsData: _readsData,
    words: [
      for (final word in _words.text.split(','))
        if (word.trim().isNotEmpty) word.trim(),
    ],
    pattern: () => _pattern.text.trim().isEmpty ? null : _pattern.text.trim(),
  );

  OrderRule? _looked;

  Future<void> _look(OrderRule rule) async {
    _looked = rule;
    OrderPreview? preview;
    MailFailure? failure;
    try {
      if (!rule.isEmpty) preview = await _orders.preview(rule);
    } on MailException catch (e) {
      failure = e.failure;
    }
    // Something else was typed meanwhile.
    if (!mounted || _looked != rule) return;
    setState(() {
      _preview = preview;
      _previewFailure = failure;
    });
  }

  void _changed([VoidCallback? change]) {
    setState(() {
      change?.call();
      _preview = null;
      _previewFailure = null;
      _looked = null;
    });
    _typed?.cancel();
    _typed = Timer(AppDurations.slow, () => unawaited(_look(_now)));
  }

  Future<void> _do(
    Future<OrderUndo> Function() work,
    String Function(AppLocalizations texts) said,
  ) async {
    final texts = AppLocalizations.of(context);
    OrderUndo? back;
    if (!await _run(() async => back = await work()) || !mounted) return;
    if (_isAlone) {
      ref.read(mailToastProvider.notifier).orderDone(said, back!);
      return Navigator.pop(context);
    }
    await _run(_read);
    if (!mounted) return;
    setState(() {
      _editing = null;
      _done = (text: said(texts), back: back!);
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final suggestion = widget.suggestion;
    final editing = _editing;
    final hasPageBelow = widget.rule == null;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: editing == null || !hasPageBelow
            ? null
            : () => setState(() {
                _editing = null;
                _problem = null;
                if (suggestion != null) unawaited(_look(suggestion.rule));
              }),
        pages: [
          if (suggestion != null)
            _ask(texts, suggestion)
          else if (hasPageBelow)
            _list(texts),
          if (editing != null) _edit(texts, editing),
        ],
      ),
    );
  }

  Widget _quiet(String text) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }

  Widget? _problemNotice(AppLocalizations texts) => switch (_problem) {
    null => null,
    final problem => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: texts.mailFailure(problem),
      ),
    ),
  };

  /// What [_preview] has found. The cards do nothing yet.
  List<Widget> _found(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final preview = _preview;
    if (preview == null) return const [];
    return [
      for (final card in preview.cards)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colors.fill,
              borderRadius: theme.radius(AppRadii.l),
            ),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: AppOrderSummary(facts: texts.orderFacts(card)),
            ),
          ),
        ),
      const SizedBox(height: 8),
      Semantics(
        liveRegion: true,
        child: _quiet(texts.orderFound(preview.cardCount, preview.mailCount)),
      ),
    ];
  }

  AppDialogPage _ask(AppLocalizations texts, OrderSuggestion suggestion) {
    final rule = suggestion.rule;
    final domain = foreignName(rule.domain);
    return AppDialogPage(
      key: const ValueKey('ask'),
      title: texts.orderAskTitle,
      actions: [
        AppButton(
          label: texts.orderChange,
          kind: AppButtonKind.quiet,
          onPressed: _isBusy ? null : () => setState(() => _begin(rule)),
        ),
        AppButton(
          label: texts.orderMake,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(
            _do(() => _orders.save(rule), (texts) => texts.orderDoneMade),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_problemNotice(texts),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.orderAskText(domain),
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
          const SizedBox(height: 8),
          for (final way in [
            texts.orderRuleFrom(domain),
            ...texts.orderWays(rule),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: _quiet(way),
            ),
          AppSectionLabel(texts.orderAskPreview, inset: 4),
          ..._found(texts),
        ],
      ),
    );
  }

  AppDialogPage _list(AppLocalizations texts) {
    final rules = _rules;
    final done = _done;
    return AppDialogPage(
      key: const ValueKey('rules'),
      title: texts.orderRulesTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_problemNotice(texts),
          if (done != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: AppNotice(
                icon: AppIcon(AppIcons.check),
                text: done.text,
                isNews: true,
                actions: [
                  AppButton(
                    label: texts.undo,
                    onPressed: _isBusy
                        ? null
                        : () => unawaited(
                            _run(() async {
                              await done.back();
                              _done = null;
                              await _read();
                            }),
                          ),
                  ),
                ],
              ),
            ),
          if (rules != null && rules.isEmpty) _quiet(texts.orderRulesNone),
          for (final rule in rules ?? const <OrderRule>[])
            AppRow(
              icon: AppIcons.box,
              title: foreignName(rule.domain),
              text: rule.isOn
                  ? texts.orderWays(rule).join('\n')
                  : texts.orderRuleOff,
              onPressed: () => setState(() => _begin(rule)),
            ),
          if (_declined.isNotEmpty) ...[
            AppSectionLabel(texts.orderDeclined, inset: 4),
            for (final one in _declined)
              AppRow(
                icon: AppIcons.box,
                title: foreignName(one.domain),
                text: texts.orderAllow,
                leads: false,
                onPressed: _isBusy
                    ? null
                    : () => unawaited(
                        _do(
                          () => _orders.allow(one),
                          (texts) =>
                              texts.orderDoneAllowed(foreignName(one.domain)),
                        ),
                      ),
              ),
          ],
        ],
      ),
    );
  }

  AppDialogPage _edit(AppLocalizations texts, OrderRule before) {
    final domain = foreignName(before.domain);
    final now = _now;
    final isStored = widget.suggestion == null;
    final isWrong = _previewFailure == MailFailure.refused;
    return AppDialogPage(
      key: const ValueKey('rule'),
      title: domain,
      actions: [
        if (isStored)
          AppButton(
            label: texts.orderRuleRemove,
            kind: AppButtonKind.danger,
            onPressed: _isBusy
                ? null
                : () => unawaited(
                    _do(
                      () => _orders.remove(before),
                      (texts) => texts.orderDoneRemoved(domain),
                    ),
                  ),
          ),
        AppButton(
          label: isStored ? texts.save : texts.orderMake,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: now.isEmpty || isWrong
              ? null
              : () => unawaited(
                  _do(
                    () => _orders.save(now),
                    (texts) => isStored
                        ? texts.orderDoneChanged(domain)
                        : texts.orderDoneMade,
                  ),
                ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_problemNotice(texts),
          _quiet(texts.orderRuleFrom(domain)),
          const SizedBox(height: 12),
          if (isStored)
            AppSwitchRow(
              label: texts.orderRuleOn,
              value: _isOn,
              onChanged: (isOn) => setState(() => _isOn = isOn),
            ),
          AppSwitchRow(
            label: texts.orderRuleData,
            hint: texts.orderRuleDataHint,
            value: _readsData,
            onChanged: (reads) => _changed(() => _readsData = reads),
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: texts.orderRuleWords,
            hint: texts.orderRuleWordsHint,
            controller: _words,
            onChanged: (_) => _changed(),
          ),
          const SizedBox(height: 12),
          AppTextField(
            label: texts.orderRulePattern,
            hint: texts.orderRulePatternHint,
            error: isWrong ? texts.orderRulePatternWrong : null,
            controller: _pattern,
            onChanged: (_) => _changed(),
          ),
          const SizedBox(height: 12),
          if (now.isEmpty) _quiet(texts.orderRuleEmpty),
          ..._found(texts),
        ],
      ),
    );
  }
}

/// The way to the rules from the page of the mail accounts.
class OrderRulesRow extends StatelessWidget {
  const OrderRulesRow({super.key});

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.box,
      title: texts.orderRulesTitle,
      text: texts.orderRulesHint,
      onPressed: () => unawaited(openOrderRules(context)),
    );
  }
}
