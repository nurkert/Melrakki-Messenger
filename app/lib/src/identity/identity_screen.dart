// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../shared/action_button.dart';
import '../shared/failure_text.dart';
import '../sharing/sharing_providers.dart';
import 'approval_dialog.dart';
import 'comparison_dialog.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';
import 'recovery_key_field.dart';

enum _Step { overview, sheet, type, key, backupKey, renewKey, reset }

/// The user's Matrix identity: set up, confirmed or, after a clear question,
/// replaced. What it offers follows from the state the account is in.
class IdentityScreen extends ConsumerStatefulWidget {
  const IdentityScreen({super.key});

  @override
  ConsumerState<IdentityScreen> createState() => _IdentityScreenState();
}

class _IdentityScreenState extends ConsumerState<IdentityScreen> {
  final _typed = TextEditingController();
  var _step = _Step.overview;
  IdentitySetup? _setup;

  /// Whether [_setup] is a new recovery key for the identity that is there.
  bool _isRenewal = false;

  /// On the paper while [_setup] is not over.
  String _shownKey = '';
  bool _isBusy = false;
  AccountFailure? _failure;

  OwnIdentity get _identity => ref.read(accountProvider).ownIdentity;
  IdentityPage get _page => ref.read(identityPageProvider.notifier);

  @override
  void initState() {
    super.initState();
    if (_page.takeRenewal()) _step = _Step.renewKey;
  }

  @override
  void dispose() {
    _setup?.cancel();
    _typed
      ..clear()
      ..dispose();
    super.dispose();
  }

  void _go(_Step step) => setState(() {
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
    if (_step == _Step.overview) _isRenewal = false;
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
    _show(setup!, isRenewal: false);
  }

  void _show(IdentitySetup setup, {required bool isRenewal}) {
    _setup = setup;
    _isRenewal = isRenewal;
    _shownKey = setup.recoveryKey;
    // The one that was in use does not wait in the field for the new one.
    _typed.clear();
    _go(_Step.sheet);
  }

  Future<void> _renew() async {
    if (_typed.text.trim().isEmpty) return;
    IdentitySetup? setup;
    final isReady = await _run(() async {
      setup = await _identity.renewKey(_typed.text);
    });
    if (!isReady) return setup?.cancel();
    _show(setup!, isRenewal: true);
  }

  Future<void> _finish() async {
    if (_typed.text.trim().isEmpty) return;
    final isDone = await _run(
      () => _setup!.finish(_typed.text, approve: approveIn(context)),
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
    if (mounted && comparison != null) {
      await showComparison(context, comparison!);
    }
  }

  void _back() => _go(_step == _Step.type ? _Step.sheet : _Step.overview);

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final status = ref.watch(identityStatusProvider);
    final isOverview = _step == _Step.overview;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || _isBusy) return;
        isOverview ? _page.close() : _back();
      },
      child: KeyedSubtree(
        // Each question begins at its top.
        key: ValueKey(isOverview ? status.state : _step),
        child: switch (_step) {
          _Step.overview => _overview(texts, status),
          _Step.sheet => _sheet(texts),
          _Step.type => _type(texts),
          _Step.key || _Step.backupKey || _Step.renewKey => _key(texts),
          _Step.reset => _reset(texts),
        },
      ),
    );
  }

  Widget _backCorner() => BackCorner(onPressed: _isBusy ? null : _back);

  Widget _small(String text) {
    final theme = AppTheme.of(context);
    return Text(
      text,
      textAlign: TextAlign.center,
      style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
    );
  }

  Widget _primary(String label, VoidCallback onPressed) => Center(
    child: AppButton(
      label: label,
      kind: AppButtonKind.primary,
      busy: _isBusy,
      onPressed: onPressed,
    ),
  );

  Widget _button(
    String label,
    VoidCallback onPressed, {
    AppButtonKind kind = AppButtonKind.secondary,
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Center(
      child: AppButton(
        label: label,
        kind: kind,
        onPressed: _isBusy ? null : onPressed,
      ),
    ),
  );

  Widget _hint(String text, {bool warns = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 22),
    child: AppNotice(
      icon: AppIcon(warns ? AppIcons.warning : AppIcons.info),
      tone: warns ? AppNoticeTone.warning : AppNoticeTone.info,
      text: text,
    ),
  );

  /// Why it did not work. With a new key for the same identity, some of it
  /// means something else.
  String _said(AppLocalizations texts, AccountFailure failure) =>
      switch (failure) {
        AccountFailure.unreachable ||
        AccountFailure.tooManyAttempts ||
        // No key opens all of it for now.
        AccountFailure.identityMismatch when _isRenewal =>
          texts.renewUnfinished,
        AccountFailure.identityExists when _isRenewal => texts.renewOvertaken,
        _ => texts.failure(failure),
      };

  Widget _overview(AppLocalizations texts, IdentityStatus status) {
    final state = status.state;
    final shownKey = switch (status.shownKey) {
      // The page itself says it then.
      ShownKey.none || ShownKey.replaced => null,
      ShownKey.undecided => texts.identityShownUndecided,
      ShownKey.works => texts.identityShownWorks,
      ShownKey.worthless when status.canRenewKey =>
        texts.identityShownOldCounts,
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
    final isReplaced = status.shownKey == ShownKey.replaced;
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
      IdentityState.confirmed when isReplaced && isReady => (
        texts.identityShownReplaced,
        texts.identityShownReplacedText,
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
    return AppPage(
      title: title,
      text: text,
      width: 460,
      children: [
        if (_failure case final failure?)
          _hint(_said(texts, failure), warns: true),
        if (shownKey != null)
          _hint(shownKey, warns: status.shownKey == ShownKey.worthless),
        if (!status.keepsSecrets &&
            (state == IdentityState.missing ||
                state == IdentityState.incomplete))
          _hint(texts.identityElsewhere)
        else if (state == IdentityState.missing)
          _hint(texts.identityMissingElsewhere)
        else if (state == IdentityState.incomplete)
          _hint(texts.identityIncompleteElsewhere, warns: true),
        if (canConfirm && !status.takesKey && !canCompare)
          _hint(texts.identityNoWay),
        if (isReady) ...[
          // Without the secrets it says nothing about the backup either.
          if (status.keepsSecrets)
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
          if (!isReplaced &&
              const [
                SharingState.active,
                SharingState.waitingForDevice,
              ].contains(ref.watch(sharingProvider)?.state)) ...[
            const SizedBox(height: 14),
            _small(texts.sharingSentence),
          ],
          const SizedBox(height: 26),
          _primary(texts.identityDone, _page.close),
          if (status.canRenewKey && !isReplaced)
            _button(
              texts.renewTitleKey,
              () => _go(_Step.renewKey),
              kind: AppButtonKind.quiet,
            ),
        ] else ...[
          if (state == IdentityState.missing && status.keepsSecrets)
            _primary(texts.identitySetUp, () => unawaited(_begin())),
          if (state == IdentityState.unknown ||
              state == IdentityState.incomplete ||
              state == IdentityState.missing && !status.keepsSecrets ||
              lacksRecovery)
            _primary(texts.identityCheckAgain, checkAgain),
          if (canConfirm && status.takesKey)
            _primary(texts.identityUseKey, useKey),
          if (canCompare)
            status.takesKey
                ? _button(texts.identityUseDevice, compare)
                : _primary(texts.identityUseDevice, compare),
          if (state == IdentityState.incomplete && status.keepsSecrets)
            _button(texts.identityStartAgain, () => _go(_Step.reset)),
          _button(texts.identityLater, _page.close, kind: AppButtonKind.quiet),
          const SizedBox(height: 14),
          if (!lacksSecrets)
            _small(
              status.keepsSecrets
                  ? texts.identityLaterText
                  : texts.identityLimitedLater,
            ),
          // As long as another device has it, nothing is lost.
          if (status.keepsSecrets &&
              (canConfirm || lacksRecovery && !status.hasOtherDevices)) ...[
            const SizedBox(height: 14),
            Center(
              child: AppTextLink(
                label: texts.identityLost,
                onPressed: _isBusy ? null : () => _go(_Step.reset),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _sheet(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    Widget part(String title, String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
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
    return AppPage(
      leading: _backCorner(),
      width: 460,
      title: _isRenewal ? texts.renewSheetTitle : texts.identitySheetTitle,
      text: _isRenewal ? texts.renewSheetText : texts.identitySheetText,
      children: [
        // The key of this device stays as it is.
        if (!_isRenewal) ...[
          part(
            texts.identitySheetDevice,
            texts.identitySheetDeviceText(Brand.shortName),
          ),
          const SizedBox(height: 22),
        ],
        part(
          _isRenewal ? texts.renewSheetAccount : texts.identitySheetAccount,
          texts.identitySheetAccountText,
        ),
        const SizedBox(height: 12),
        AppKeySheet(
          text: _shownKey.trim().split(RegExp(r'\s+')).join('-'),
          label: texts.identityKeyField,
        ),
        const SizedBox(height: 14),
        _small(
          ref.watch(closesWhenLeftProvider)
              ? texts.identitySheetStay
              : texts.identitySheetOnce,
        ),
        const SizedBox(height: 22),
        _primary(texts.setupKeyWritten, () => _go(_Step.type)),
      ],
    );
  }

  Widget _type(AppLocalizations texts) => AppPage(
    leading: _backCorner(),
    width: 460,
    title: _isRenewal ? texts.renewTypeTitle : texts.identityTypeTitle,
    text: texts.identityTypeText,
    children: [
      RecoveryKeyField(
        label: texts.identityKeyField,
        controller: _typed,
        isBusy: _isBusy,
        error: switch (_failure) {
          null => null,
          AccountFailure.wrongRecoveryKey => texts.identityTypeWrong,
          final failure => _said(texts, failure),
        },
        onSubmitted: () => unawaited(_finish()),
      ),
      const SizedBox(height: 26),
      _primary(
        _isRenewal ? texts.renewUse : texts.identitySetUp,
        () => unawaited(_finish()),
      ),
    ],
  );

  Widget _key(AppLocalizations texts) {
    final isWithheld =
        ref.read(identityStatusProvider).backup == BackupState.withheld;
    final (title, text, button, action) = switch (_step) {
      _Step.backupKey => (
        texts.backupRenew,
        isWithheld ? texts.backupRenewWithheld : texts.backupRenewText,
        texts.backupRenew,
        _useKey,
      ),
      _Step.renewKey => (
        texts.renewTitleKey,
        texts.renewKeyText,
        texts.next,
        _renew,
      ),
      _ => (
        texts.identityEnterTitle,
        texts.identityEnterText,
        texts.identityConfirmDevice,
        _useKey,
      ),
    };
    return AppPage(
      leading: _backCorner(),
      width: 460,
      title: title,
      text: text,
      children: [
        RecoveryKeyField(
          label: texts.identityEnterField,
          controller: _typed,
          isBusy: _isBusy,
          error: _failure == null ? null : texts.failure(_failure!),
          onSubmitted: () => unawaited(action()),
        ),
        const SizedBox(height: 26),
        _primary(button, () => unawaited(action())),
        // Without it only a new identity gets a new key.
        if (_step == _Step.renewKey) ...[
          const SizedBox(height: 18),
          Center(
            child: AppTextLink(
              label: texts.renewKeyLost,
              onPressed: _isBusy ? null : () => _go(_Step.reset),
            ),
          ),
        ],
      ],
    );
  }

  Widget _reset(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    return AppPage(
      leading: _backCorner(),
      width: 460,
      title: texts.resetTitle,
      text: texts.resetText,
      children: [
        for (final consequence in [
          texts.resetLoses,
          texts.resetPeople,
          texts.resetDevices,
        ])
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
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
        if (_failure case final failure?) ...[
          const SizedBox(height: 10),
          _hint(texts.failure(failure), warns: true),
        ],
        const SizedBox(height: 14),
        Center(
          child: AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: _isBusy ? null : _back,
          ),
        ),
        const SizedBox(height: 10),
        Center(
          child: AppButton(
            label: texts.resetButton,
            kind: AppButtonKind.danger,
            busy: _isBusy,
            onPressed: () => unawaited(_begin(replace: true)),
          ),
        ),
      ],
    );
  }
}
