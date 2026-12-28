// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../protection/protection.dart';
import '../shared/action_button.dart';
import '../shared/device_help.dart';
import '../shared/failure_text.dart';
import '../shared/key_check.dart';
import '../shared/sheet_parts.dart';
import '../sharing/sharing_providers.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import 'approval_dialog.dart';
import 'comparison_session.dart';
import 'identity_providers.dart';
import 'identity_texts.dart';
import 'recovery_key_field.dart';

enum _Step {
  /// The app sets up the identity of a new account.
  fresh,

  /// The key of that identity, now or later.
  keep,
  keepType,
  overview,
  sheet,
  type,
  key,
  backupKey,
  renewKey,
  reset,
  compare,
}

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

  /// Whether [_setup] is a new recovery key for the identity that is there.
  bool _isRenewal = false;
  ComparisonSession? _comparison;

  /// Kept by the person while [_setup] is not over.
  String _shownKey = '';

  /// Which groups of the key are asked for, since the last look at it.
  KeyCheck? _check;
  bool _isBusy = false;
  AccountFailure? _failure;

  OwnIdentity get _identity => ref.read(accountProvider).ownIdentity;
  late final LeftPlace _place = ref.read(leftPlaceProvider);

  /// Where a key comes from another app or goes there. Whoever leaves for that
  /// comes back to the same page.
  static const _lasting = {
    _Step.key,
    _Step.backupKey,
    _Step.renewKey,
    _Step.keep,
    _Step.keepType,
  };
  IdentityPage get _page => ref.read(identityPageProvider.notifier);

  @override
  void initState() {
    super.initState();
    final wantsNewKey = _page.takeRenewal();
    final status = ref.read(identityStatusProvider);
    final left = _Step.values.asNameMap()[_place.identityStep];
    if (left != null &&
        (status.holdsKey || left != _Step.keep && left != _Step.keepType)) {
      _step = left;
      if (left == _Step.keepType) _check = KeyCheck(_heldGroups);
    } else if (status.isNewAccount) {
      _step = _Step.fresh;
      WidgetsBinding.instance.addPostFrameCallback((_) => _setUp());
    } else if (status.holdsKey) {
      // Before another one can be made, the user needs this one.
      _step = _Step.keep;
    } else if (wantsNewKey) {
      _step = _Step.renewKey;
    }
    _noteStep();
  }

  void _noteStep() =>
      _place.identityStep = _lasting.contains(_step) ? _step.name : null;

  /// Without a question: nobody else can have been in this account.
  Future<void> _setUp() async {
    if (!mounted) return;
    final isDone = await _run(
      () => _identity.setUpNew(approve: approveIn(context)),
    );
    if (!mounted) return;
    if (isDone) {
      return _go(_identity.heldKey == null ? _Step.overview : _Step.keep);
    }
    // Somebody else has begun it, or it was cut off where only the user can
    // decide. From there it goes on as with any other account.
    if (!_identity.status.isNewAccount) {
      final failure = _failure;
      _go(_Step.overview);
      setState(() => _failure = failure);
    }
  }

  Future<void> _keep() async {
    if (!_isKept()) return;
    if (await _run(() => _identity.keepKey(_heldGroups.join(' '))) && mounted) {
      _page.close();
    }
  }

  /// Whether what is typed shows that somebody has the key. If not, the field
  /// says what is wrong.
  bool _isKept() {
    if (_isBusy || _typed.text.trim().isEmpty) return false;
    if (_check!.passes(_typed.text)) return true;
    setState(() => _failure = AccountFailure.wrongRecoveryKey);
    return false;
  }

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
      _check = null;
    }
    _typed.clear();
    if (step == _Step.type || step == _Step.keepType) {
      // From here on it has to come from where it was kept, and other groups
      // are asked for after every look at it.
      unawaited(DeviceHelp.forgetSecret());
      _check =
          _check?.again() ??
          KeyCheck(step == _Step.type ? _shownGroups : _heldGroups);
    }
    _step = step;
    _noteStep();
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
    if (!_isKept()) return;
    final isDone = await _run(
      () => _setup!.finish(
        // With spaces, as the standard writes it.
        _shownGroups.join(' '),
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

  void _back() => _go(switch (_step) {
    _Step.type => _Step.sheet,
    _Step.keepType => _Step.keep,
    _ => _Step.overview,
  });

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final status = ref.watch(identityStatusProvider);
    ref.listen(identityStatusProvider, (before, now) {
      final isGone = (before?.holdsKey ?? false) && !now.holdsKey;
      final isShown = _step == _Step.keep || _step == _Step.keepType;
      // Another device has made a new one, and this opens nothing any more.
      if (isGone && isShown && !_isBusy) _go(_Step.overview);
    });
    return AppSheet(
      onBack: _isBusy ? null : _back,
      onLeave: _isBusy ? null : _page.close,
      backCorner: (back) => BackCorner(onPressed: back),
      pages: [
        ...switch (_step) {
          _Step.fresh => [_fresh(texts)],
          _Step.keep => [_keepSheet(texts)],
          _Step.keepType => [_keepSheet(texts), _keepType(texts)],
          _ => [_overview(texts, status)],
        },
        ...switch (_step) {
          _Step.overview ||
          _Step.fresh ||
          _Step.keep ||
          _Step.keepType => const [],
          _Step.sheet => [_sheet(texts)],
          _Step.type => [_sheet(texts), _type(texts)],
          _Step.key || _Step.backupKey || _Step.renewKey => [_key(texts)],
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
            ? sayPart(StartPart.identity, AppLocalizations.of(context), ref)
            : null),
    scene: startScene({
      ...doneBeforeAccount(ref),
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

  AppSheetPage _overview(AppLocalizations texts, IdentityStatus status) {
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
      ('overview', state, isReady, isReplaced),
      title: title,
      text: text,
      isDone: isReady,
      look: isReady ? AppFoxLook.ahead : AppFoxLook.sheet,
      button: _primary(first.$1, first.$2),
      below: [
        for (final (label, onPressed) in ways.skip(1)) _way(label, onPressed),
        if (isReady && status.canRenewKey && !isReplaced)
          _way(texts.renewTitleKey, () => _go(_Step.renewKey)),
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
            _link(texts.identityLost, () => _go(_Step.reset)),
        ],
      ],
      children: [
        if (_failure case final failure?) SheetNotice(_said(texts, failure)),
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
        if (isReady &&
            !isReplaced &&
            const [
              SharingState.active,
              SharingState.waitingForDevice,
            ].contains(ref.watch(sharingProvider)?.state)) ...[
          const SizedBox(height: 14),
          SheetNote(texts.sharingSentence),
        ],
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

  AppSheetPage _fresh(AppLocalizations texts) {
    final failure = _failure;
    return _pageOf(
      'fresh',
      title: texts.freshTitle,
      text: texts.freshText,
      button: AppSheetButton(
        label: failure == null ? texts.freshBusy : texts.tryAgain,
        busy: failure == null,
        onPressed: () => unawaited(_setUp()),
      ),
      below: [if (failure != null) _way(texts.identityLater, _page.close)],
      children: [
        if (failure != null) ...[
          SheetNotice(texts.failure(failure)),
          SheetNote(texts.freshFailed),
        ],
      ],
    );
  }

  List<String> get _heldGroups =>
      (_identity.heldKey ?? '').trim().split(RegExp(r'\s+'));

  AppSheetPage _keepSheet(AppLocalizations texts) => _pageOf(
    'keep',
    title: texts.keepTitle,
    text: texts.keepText,
    isReadFirst: true,
    button: _primary(texts.setupKeyWritten, () => _go(_Step.keepType)),
    below: [_way(texts.identityLater, _page.close)],
    children: [
      KeyToKeep(
        text: _heldGroups.join('-'),
        label: texts.identityKeyField,
        isAsked: _step == _Step.keepType,
      ),
      const SizedBox(height: 12),
      if (_isProtected) ...[
        SheetNote(texts.keepWhich(Brand.shortName)),
        const SizedBox(height: 8),
      ],
      SheetNote(texts.keepLater),
    ],
  );

  AppSheetPage _keepType(AppLocalizations texts) {
    final groups = _heldGroups;
    return _pageOf(
      'keep type',
      title: texts.setupConfirmTitle,
      text: askForGroups(texts, _check!),
      focus: _typedFocus,
      button: _primary(texts.identityDone, () => unawaited(_keep())),
      children: [
        WrittenKeyField(
          controller: _typed,
          focusNode: _typedFocus,
          label: texts.identityKeyField,
          account: ref.read(userIdProvider),
          check: _check,
          count: groups.length,
          keepsCase: true,
          enabled: !_isBusy,
          hint: texts.identityTypeHint,
          error: switch (_failure) {
            null => null,
            AccountFailure.wrongRecoveryKey =>
              saidOfKey(texts, _check!, _typed.text) ?? texts.identityTypeWrong,
            final failure => texts.failure(failure),
          },
          onSubmitted: () => unawaited(_keep()),
        ),
      ],
    );
  }

  bool get _isProtected => ref.watch(protectionProvider).isProtected;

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
      title: _isRenewal
          ? texts.renewSheetTitle
          : _isProtected
          ? texts.identitySheetTitle
          : texts.setupKeyTitle,
      text: _isRenewal
          ? texts.renewSheetText
          : _isProtected
          ? texts.identitySheetText
          : null,
      isReadFirst: true,
      button: _primary(texts.setupKeyWritten, () => _go(_Step.type)),
      children: [
        // The key of this device stays as it is.
        if (!_isRenewal && _isProtected) ...[
          part(
            texts.identitySheetDevice,
            texts.identitySheetDeviceText(Brand.shortName),
          ),
          const SizedBox(height: 14),
        ],
        part(
          _isRenewal || !_isProtected
              ? texts.renewSheetAccount
              : texts.identitySheetAccount,
          texts.identitySheetAccountText,
        ),
        const SizedBox(height: 12),
        KeyToKeep(
          text: _shownGroups.join('-'),
          label: texts.identityKeyField,
          isAsked: _step == _Step.type,
          mayLeave: !ref.watch(closesWhenLeftProvider),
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
    title: texts.setupConfirmTitle,
    text: '${askForGroups(texts, _check!)} ${texts.identityTypeText}',
    focus: _typedFocus,
    button: _primary(
      _isRenewal ? texts.renewUse : texts.identitySetUp,
      () => unawaited(_finish()),
    ),
    children: [
      WrittenKeyField(
        controller: _typed,
        focusNode: _typedFocus,
        label: texts.identityKeyField,
        account: ref.read(userIdProvider),
        check: _check,
        count: _shownGroups.length,
        keepsCase: true,
        enabled: !_isBusy,
        hint: texts.identityTypeHint,
        error: switch (_failure) {
          null => null,
          AccountFailure.wrongRecoveryKey =>
            saidOfKey(texts, _check!, _typed.text) ?? texts.identityTypeWrong,
          final failure => _said(texts, failure),
        },
        onSubmitted: () => unawaited(_finish()),
      ),
    ],
  );

  AppSheetPage _key(AppLocalizations texts) {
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
    return _pageOf(
      _step,
      title: title,
      text: text,
      focus: _typedFocus,
      button: _primary(button, () => unawaited(action())),
      // Without it only a new identity gets a new key.
      below: [
        if (_step == _Step.renewKey)
          _link(texts.renewKeyLost, () => _go(_Step.reset)),
      ],
      children: [
        RecoveryKeyField(
          account: ref.read(userIdProvider) ?? '',
          label: texts.identityEnterField,
          controller: _typed,
          focusNode: _typedFocus,
          isBusy: _isBusy,
          error: _failure == null ? null : texts.failure(_failure!),
          onSubmitted: () => unawaited(action()),
        ),
      ],
    );
  }

  Widget _link(String label, VoidCallback onPressed) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Center(
      child: AppTextLink(label: label, onPressed: _isBusy ? null : onPressed),
    ),
  );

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
