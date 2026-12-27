// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../shared/action_button.dart';
import '../shared/failure_text.dart';
import '../shared/sheet_parts.dart';
import '../start/start_parts.dart';
import 'approval_dialog.dart';
import 'comparison_session.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';

enum _Step { overview, sheet, type, key, backupKey, reset, compare }

/// The user's Matrix identity: set up, confirmed or, after a clear question,
/// replaced. What it offers follows from the state the account is in.
class IdentityScreen extends ConsumerStatefulWidget {
  const IdentityScreen({super.key, this.isFirstStart = false});

  /// It is the last step of the first start, and not opened later on.
  final bool isFirstStart;

  @override
  ConsumerState<IdentityScreen> createState() => _IdentityScreenState();
}

class _IdentityScreenState extends ConsumerState<IdentityScreen> {
  final _typed = TextEditingController();
  final _typedFocus = FocusNode();
  final _cancelFocus = FocusNode();
  var _step = _Step.overview;
  IdentitySetup? _setup;
  ComparisonSession? _comparison;

  /// On the paper while [_setup] is not over.
  String _shownKey = '';
  bool _isBusy = false;
  AccountFailure? _failure;

  OwnIdentity get _identity => ref.read(accountProvider).ownIdentity;
  IdentityPage get _page => ref.read(identityPageProvider.notifier);

  @override
  void dispose() {
    _setup?.cancel();
    _endComparison();
    _typed
      ..clear()
      ..dispose();
    _typedFocus.dispose();
    _cancelFocus.dispose();
    super.dispose();
  }

  void _endComparison() {
    _comparison
      ?..removeListener(_onComparison)
      ..dispose();
    _comparison = null;
  }

  void _onComparison() => setState(() {});

  void _go(_Step step) => setState(() {
    if (step != _Step.compare) _endComparison();
    if (step == _Step.overview) {
      _setup?.cancel();
      _setup = null;
      _shownKey = '';
    }
    // From the paper to the field and back, what was typed stays.
    if (step != _Step.sheet && step != _Step.type) _typed.clear();
    _step = step;
    _failure = null;
  });

  Future<bool> _run(Future<void> Function() action) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await failureIn(action);
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
    return failure == null;
  }

  Future<void> _begin({bool replace = false}) async {
    IdentitySetup? setup;
    final isReady = await _run(() async {
      setup = await _identity.begin(replace: replace);
    });
    if (!isReady) return setup?.cancel();
    _setup = setup;
    _shownKey = setup!.recoveryKey;
    _go(_Step.sheet);
  }

  Future<void> _finish() async {
    if (_typed.text.trim().isEmpty) return;
    final isDone = await _run(
      () => _setup!.finish(
        // With spaces, as the standard writes it.
        _typed.text.replaceAll('-', ' '),
        approve: approveIn(context),
      ),
    );
    if (!mounted) return;
    if (isDone) return _go(_Step.overview);
    // Otherwise nothing has happened yet, and the key on the paper counts.
    if (!_setup!.isOver) return;
    final failure = _failure;
    _go(_Step.overview);
    setState(() => _failure = failure);
  }

  Future<void> _useKey() async {
    if (_typed.text.trim().isEmpty) return;
    final isDone = await _run(
      () => _step == _Step.key
          ? _identity.confirmWithKey(_typed.text)
          : _identity.renewBackup(_typed.text),
    );
    if (isDone && mounted) _go(_Step.overview);
  }

  Future<void> _compare() async {
    IdentityComparison? comparison;
    await _run(() async => comparison = await _identity.compareDevice());
    if (comparison == null) return;
    if (!mounted) {
      return unawaited(failureIn(comparison!.cancel));
    }
    _comparison = ComparisonSession(comparison!)..addListener(_onComparison);
    _go(_Step.compare);
  }

  Future<void> _setOwner({required bool isMine}) async {
    final session = _comparison!;
    if (await session.setOwner(isMine: isMine) && session == _comparison) {
      _go(_Step.overview);
    }
  }

  void _back() => _go(_step == _Step.type ? _Step.sheet : _Step.overview);

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final status = ref.watch(identityStatusProvider);
    return AppSheet(
      onBack: _isBusy ? null : _back,
      onLeave: _isBusy ? null : _page.close,
      backCorner: (back) => BackCorner(onPressed: back),
      pages: [
        _overview(texts, status),
        ...switch (_step) {
          _Step.overview => const [],
          _Step.sheet => [_sheet(texts)],
          _Step.type => [_sheet(texts), _type(texts)],
          _Step.key || _Step.backupKey => [_key(texts)],
          _Step.reset => [_reset(texts)],
          _Step.compare => [_comparing(texts, status, _comparison!)],
        },
      ],
    );
  }

  AppSheetPage _pageOf(
    Object key, {
    required String title,
    required String? text,
    List<Widget> children = const [],
    AppSheetButton? button,
    List<Widget> below = const [],
    FocusNode? focus,
    bool isDone = false,
    bool isReadFirst = false,
    AppFoxLook look = AppFoxLook.sheet,
    String? news,
  }) => AppSheetPage(
    key: ValueKey(key),
    step:
        news ??
        (widget.isFirstStart
            ? StartPart.identity.say(AppLocalizations.of(context))
            : null),
    scene: startScene({
      StartPart.passphrase,
      StartPart.key,
      StartPart.account,
      if (isDone) StartPart.identity,
    }, look: look),
    title: title,
    text: text,
    focus: focus,
    isReadFirst: isReadFirst,
    button: button,
    below: below,
    children: children,
  );

  AppSheetButton _primary(String label, VoidCallback onPressed) =>
      AppSheetButton(label: label, busy: _isBusy, onPressed: onPressed);

  Widget _way(String label, VoidCallback onPressed) =>
      SheetWay(label, onPressed: _isBusy ? null : onPressed);

  AppSheetPage _overview(AppLocalizations texts, IdentityStatus status) {
    final state = status.state;
    final shownKey = switch (status.shownKey) {
      ShownKey.none => null,
      ShownKey.undecided => texts.identityShownUndecided,
      ShownKey.works => texts.identityShownWorks,
      ShownKey.worthless => texts.identityShownWorthless,
    };
    final lacksRecovery = status.lacksRecovery;
    // Its secrets come the same ways as a confirmation.
    final lacksSecrets = status.lacksSecrets;
    final canConfirm =
        lacksSecrets && !lacksRecovery ||
        state == IdentityState.unconfirmed ||
        state == IdentityState.changed;
    final isReady = state == IdentityState.confirmed && !lacksSecrets;
    final (title, text) = switch (state) {
      IdentityState.unknown => (
        texts.identityUnknownTitle,
        texts.identityUnknownText,
      ),
      IdentityState.missing => (
        status.keepsSecrets
            ? texts.identityMissingTitle
            : texts.identityNoneTitle,
        texts.identityMissingText,
      ),
      IdentityState.incomplete => (
        texts.identityIncompleteTitle,
        texts.identityIncompleteText,
      ),
      IdentityState.unconfirmed => (
        texts.identityUnconfirmedTitle,
        texts.identityUnconfirmedText,
      ),
      IdentityState.changed => (
        texts.identityOwnTitle,
        status.keepsSecrets
            ? texts.identityChangedText
            : texts.identityLimitedChanged,
      ),
      IdentityState.confirmed when lacksRecovery => (
        texts.identityRecoveryTitle,
        texts.identityRecoveryText,
      ),
      IdentityState.confirmed when lacksSecrets => (
        texts.identitySecretsTitle,
        texts.identitySecretsText,
      ),
      IdentityState.confirmed => (
        texts.identityReadyTitle,
        status.keepsSecrets
            ? texts.identityReadyText
            : texts.identityLimitedText,
      ),
    };
    void useKey() => _go(_Step.key);
    void compare() => unawaited(_compare());
    void checkAgain() => unawaited(_run(_identity.refresh));
    final canCompare = canConfirm && status.hasOtherDevices;
    final hasNoBackup = lacksBackup(status);
    final isWithheld = status.backup == BackupState.withheld;
    // One of them is what most people take, the others stand below it.
    final ways = <(String, VoidCallback)>[
      if (isReady)
        (texts.identityDone, _page.close)
      else ...[
        if (state == IdentityState.missing && status.keepsSecrets)
          (texts.identitySetUp, () => unawaited(_begin())),
        if (state == IdentityState.unknown ||
            state == IdentityState.incomplete ||
            state == IdentityState.missing && !status.keepsSecrets ||
            lacksRecovery)
          (texts.identityCheckAgain, checkAgain),
        if (canConfirm && status.takesKey) (texts.identityUseKey, useKey),
        if (canCompare) (texts.identityUseDevice, compare),
        if (state == IdentityState.incomplete && status.keepsSecrets)
          (texts.identityStartAgain, () => _go(_Step.reset)),
      ],
    ];
    final first = ways.firstOrNull ?? (texts.identityLater, _page.close);
    return _pageOf(
      ('overview', state, isReady),
      title: title,
      text: text,
      isDone: isReady,
      look: isReady ? AppFoxLook.ahead : AppFoxLook.sheet,
      button: _primary(first.$1, first.$2),
      below: [
        for (final (label, onPressed) in ways.skip(1)) _way(label, onPressed),
        if (!isReady) ...[
          if (ways.isNotEmpty) _way(texts.identityLater, _page.close),
          if (!lacksSecrets) ...[
            const SizedBox(height: 6),
            SheetNote(
              status.keepsSecrets
                  ? texts.identityLaterText
                  : texts.identityLimitedLater,
            ),
          ],
          // As long as another device has it, nothing is lost.
          if (status.keepsSecrets &&
              (canConfirm || lacksRecovery && !status.hasOtherDevices))
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Center(
                child: AppTextLink(
                  label: texts.identityLost,
                  onPressed: _isBusy ? null : () => _go(_Step.reset),
                ),
              ),
            ),
        ],
      ],
      children: [
        if (_failure case final failure?) SheetNotice(texts.failure(failure)),
        if (shownKey != null)
          SheetNotice(shownKey, warns: status.shownKey == ShownKey.worthless),
        if (!status.keepsSecrets &&
            (state == IdentityState.missing ||
                state == IdentityState.incomplete))
          SheetNotice(texts.identityElsewhere, warns: false)
        else if (state == IdentityState.missing)
          SheetNotice(texts.identityMissingElsewhere, warns: false)
        else if (state == IdentityState.incomplete)
          SheetNotice(texts.identityIncompleteElsewhere),
        if (canConfirm && !status.takesKey && !canCompare)
          SheetNotice(texts.identityNoWay, warns: false),
        // Without the secrets it says nothing about the backup either.
        if (isReady && status.keepsSecrets)
          AppNotice(
            icon: AppIcon(
              hasNoBackup
                  ? AppIcons.warning
                  : status.backup == BackupState.unknown
                  ? AppIcons.shieldOpen
                  : AppIcons.shield,
            ),
            title: texts.backupTitle,
            text: texts.backup(status),
            tone: hasNoBackup ? AppNoticeTone.warning : AppNoticeTone.info,
            actions: [
              if (isWithheld)
                AppButton(
                  label: texts.identityCheckAgain,
                  onPressed: _isBusy ? null : checkAgain,
                ),
              if (hasNoBackup && status.takesKey)
                AppButton(
                  label: texts.backupRenew,
                  onPressed: () => _go(_Step.backupKey),
                ),
            ],
          ),
      ],
    );
  }

  AppSheetPage _comparing(
    AppLocalizations texts,
    IdentityStatus status,
    ComparisonSession session,
  ) {
    void leave() => _go(_Step.overview);
    final state = session.state;
    final asksOwner = session.asksOwner;
    final isComparing = state == ComparisonState.comparing;
    final hasPictures = isComparing && session.comparison.pictures.isNotEmpty;
    final text = session.text(
      texts,
      lacksSecrets: !status.isComplete && status.keepsSecrets,
    );
    return _pageOf(
      ('compare', state, asksOwner),
      title: hasPictures
          ? texts.comparePicturesTitle
          : asksOwner
          ? texts.ownerQuestion
          : texts.compareTitle,
      text: hasPictures
          ? texts.comparePicturesDevice
          : state == ComparisonState.mismatch
          ? null
          : text,
      isDone: state == ComparisonState.confirmed,
      // It comes by itself, and the title does not say it. The notice about a
      // mismatch speaks for itself.
      news: hasPictures || state == ComparisonState.mismatch ? null : text,
      look: isComparing ? AppFoxLook.curious : AppFoxLook.sheet,
      // All of them count.
      isReadFirst: isComparing,
      button: switch (state) {
        ComparisonState.asked ||
        ComparisonState.waiting ||
        ComparisonState.checking => AppSheetButton(
          label: texts.cancel,
          kind: AppButtonKind.secondary,
          onPressed: leave,
        ),
        ComparisonState.comparing => AppSheetButton(
          label: texts.compareSame,
          busy: session.isBusy,
          onPressed: () => session.answer(isSame: true),
        ),
        _ when asksOwner => AppSheetButton(
          label: texts.identityDone,
          busy: session.isBusy,
          onPressed: switch (session.isMine) {
            null => null,
            final isMine => () => unawaited(_setOwner(isMine: isMine)),
          },
        ),
        _ => AppSheetButton(label: texts.identityDone, onPressed: leave),
      },
      below: [
        if (isComparing)
          SheetWay(
            texts.compareDifferent,
            onPressed: session.isBusy
                ? null
                : () => session.answer(isSame: false),
          ),
      ],
      children: [
        if (session.failure case final failure?)
          SheetNotice(texts.failure(failure)),
        if (state == ComparisonState.mismatch) SheetNotice(text),
        if (isComparing) session.shown(texts),
        if (asksOwner) ...session.ownerQuestion(texts),
      ],
    );
  }

  AppSheetPage _sheet(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    Widget part(String title, String text) => Padding(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: theme.text(AppTextSizes.title, weight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            text,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ],
      ),
    );
    return _pageOf(
      'sheet',
      title: texts.identitySheetTitle,
      text: texts.identitySheetText,
      isReadFirst: true,
      button: _primary(texts.setupKeyWritten, () => _go(_Step.type)),
      children: [
        part(
          texts.identitySheetDevice,
          texts.identitySheetDeviceText(Brand.shortName),
        ),
        const SizedBox(height: 14),
        part(texts.identitySheetAccount, texts.identitySheetAccountText),
        const SizedBox(height: 12),
        AppKeySheet(
          text: _shownGroups.join('-'),
          label: texts.identityKeyField,
        ),
        const SizedBox(height: 12),
        SheetNote(
          ref.watch(closesWhenLeftProvider)
              ? texts.identitySheetStay
              : texts.identitySheetOnce,
        ),
      ],
    );
  }

  List<String> get _shownGroups => _shownKey.trim().split(RegExp(r'\s+'));

  AppSheetPage _type(AppLocalizations texts) => _pageOf(
    'type',
    title: texts.identityTypeTitle,
    text: texts.identityTypeText,
    focus: _typedFocus,
    button: _primary(texts.identitySetUp, () => unawaited(_finish())),
    children: [
      WrittenKeyField(
        controller: _typed,
        focusNode: _typedFocus,
        label: texts.identityKeyField,
        shown: _shownGroups,
        count: _shownGroups.length,
        keepsCase: true,
        enabled: !_isBusy,
        hint: texts.identityTypeHint,
        error: switch (_failure) {
          null => null,
          AccountFailure.wrongRecoveryKey => texts.identityTypeWrong,
          final failure => texts.failure(failure),
        },
        onSubmitted: () => unawaited(_finish()),
      ),
    ],
  );

  AppSheetPage _key(AppLocalizations texts) {
    final isBackup = _step == _Step.backupKey;
    final isWithheld =
        ref.read(identityStatusProvider).backup == BackupState.withheld;
    return _pageOf(
      isBackup ? 'backup' : 'key',
      title: isBackup ? texts.backupRenew : texts.identityEnterTitle,
      text: !isBackup
          ? texts.identityEnterText
          : isWithheld
          ? texts.backupRenewWithheld
          : texts.backupRenewText,
      focus: _typedFocus,
      button: _primary(
        isBackup ? texts.backupRenew : texts.identityConfirmDevice,
        () => unawaited(_useKey()),
      ),
      children: [
        // Left as it is typed: capitals matter, and it may be a phrase.
        AppTextField(
          label: texts.identityEnterField,
          isLabelInside: true,
          controller: _typed,
          focusNode: _typedFocus,
          maxLines: 3,
          enabled: !_isBusy,
          error: _failure == null ? null : texts.failure(_failure!),
          // Nothing is corrected or learned.
          keyboardType: TextInputType.visiblePassword,
          action: TextInputAction.done,
          onSubmitted: (_) => unawaited(_useKey()),
        ),
      ],
    );
  }

  AppSheetPage _reset(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    return _pageOf(
      'reset',
      title: texts.resetTitle,
      text: texts.resetText,
      focus: _cancelFocus,
      // Where the way on stands elsewhere, so that a habit does no harm.
      button: AppSheetButton(
        label: texts.cancel,
        kind: AppButtonKind.secondary,
        focusNode: _cancelFocus,
        onPressed: _isBusy ? null : _back,
      ),
      below: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: AppButton(
            label: texts.resetButton,
            kind: AppButtonKind.danger,
            isWide: true,
            busy: _isBusy,
            onPressed: () => unawaited(_begin(replace: true)),
          ),
        ),
      ],
      children: [
        for (final consequence in [
          texts.resetLoses,
          texts.resetPeople,
          texts.resetDevices,
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: AppIcon(
                    AppIcons.warning,
                    size: AppTextSizes.title,
                    color: theme.colors.warning,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    consequence,
                    style: theme.text(AppTextSizes.body),
                  ),
                ),
              ],
            ),
          ),
        if (_failure case final failure?) SheetNotice(texts.failure(failure)),
      ],
    );
  }
}
