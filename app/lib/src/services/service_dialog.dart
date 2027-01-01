// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/services.dart'
    show AutofillHints, TextInputAction, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/bridge_compare.dart';
import '../shared/failure_text.dart';
import '../web_sign_in/kept_page.dart';
import '../web_sign_in/web_engine.dart';
import '../web_sign_in/web_sign_in.dart';
import '../web_sign_in/web_sign_in_page.dart';
import 'service_providers.dart';
import 'service_ways.dart';
import 'services_providers.dart';
import 'services_texts.dart';
import 'signed_out_chats.dart';

/// The page of a service that the user has confirmed: the accounts there, and
/// signing in. [login] is the account that it is about, in the words of the
/// bridge.
Future<void> openService(
  BuildContext context,
  ShownService service, {
  String? login,
}) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => ServiceDialog(service: service, login: login),
);

/// Goes on with the page that was open when somebody left the app, if there is
/// still a service to sign in to. Otherwise the page goes.
void resumeService(BuildContext context, WidgetRef ref) {
  final kept = ref.read(keptPageProvider);
  final purpose = kept.waits;
  if (purpose == null) return;
  final service = serviceToSignIn(ref.read(servicesProvider), purpose.bridge);
  final held = service == null ? null : kept.offer();
  if (service == null || held == null) return kept.close();
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) =>
          ServiceDialog(service: service, login: purpose.login, held: held),
    ),
  );
}

/// A page over the one that shows how things are.
sealed class _Over {
  const _Over();
}

/// The other ways to sign in, for [renew] or a new account.
final class _Ways extends _Over {
  const _Ways(this.renew);
  final BridgeLogin? renew;
}

final class _Account extends _Over {
  const _Account(this.id);
  final LoginId id;
}

final class _SigningOut extends _Over {
  const _SigningOut(this.id);
  final LoginId id;
}

/// Before a phone shows a code to scan: it cannot scan itself.
final class _OtherScreen extends _Over {
  const _OtherScreen(this.way, this.renew);
  final SignInMethod way;
  final BridgeLogin? renew;
}

/// The sign-in would begin once more for [wish], which the user has to know.
final class _Anew extends _Over {
  const _Anew(this.step, this.wish);
  final StepId step;
  final StepWish wish;
}

class ServiceDialog extends ConsumerStatefulWidget {
  const ServiceDialog({
    super.key,
    required this.service,
    this.login,
    this.held,
  });

  final ShownService service;
  final String? login;

  /// The page that was open before. It belongs to this once it is there.
  final HeldPage? held;

  @override
  ConsumerState<ServiceDialog> createState() => _ServiceDialogState();
}

class _ServiceDialogState extends ConsumerState<ServiceDialog> {
  late final BridgeConnection? _connection = ref.read(
    connectionsProvider,
  )?[BridgeId(widget.service.id)];
  StreamSubscription<ConnectionNow>? _changes;
  late ConnectionNow _now = _connection?.now ?? const ConnectionNow();

  /// Which pages can be shown here. Known before a way is offered.
  WebAbilities? _abilities;
  final _over = <_Over>[];

  /// What names the user was typed for this sign-in. A refused one is changed,
  /// not typed again. No code and no password is ever kept.
  final _names = <FieldKind, String>{};
  var _isSigningOut = false;
  FailReason? _signOutProblem;
  BridgeLogin? _signedOut;

  /// The question for which "back" or a new code did not get away.
  StepId? _lostWish;

  /// The user has just asked for the page, so it opens by itself.
  var _wantsPage = false;
  WebSignIn? _window;

  /// Whether the window is one from before, for which no bridge has asked yet.
  var _isResuming = false;

  /// Whether the sign-in after the return is about to begin.
  var _begins = false;

  /// Whether the page from before was gone.
  var _wasReopened = false;
  StepId? _shown;
  CancelResult? _cancelled;
  BotDevice? _comparing;
  var _isComparing = false;
  var _hasChanged = false;

  /// What the page gave did not get away, and it was not kept.
  var _wasLost = false;

  /// What a bridge says before its question is only about how to talk to it. It
  /// shows once nothing follows.
  Timer? _patience;
  var _isLate = false;

  late final _kept = ref.read(keptPageProvider);

  String get _name => foreignName(widget.service.name);

  @override
  void initState() {
    super.initState();
    final connection = _connection;
    if (connection == null) return widget.held?.close();
    _changes = connection.changes.listen(_onNow);
    _wait();
    // Not while this is built.
    scheduleMicrotask(() {
      if (!mounted) return widget.held?.close();
      unawaited(_look());
      final held = widget.held;
      unawaited(held == null ? connection.open() : _resume(held));
    });
  }

  @override
  void dispose() {
    _patience?.cancel();
    unawaited(_changes?.cancel());
    // The page and what is typed there go with the screen. If the app was left,
    // it was handed on before, see [KeptPage.leave].
    if (_window case final window?) {
      _kept.ended(window);
      window.dispose();
    }
    super.dispose();
  }

  Future<void> _look() async {
    final abilities = await ref.read(webEngineProvider).look();
    if (mounted) setState(() => _abilities = abilities);
  }

  void _onNow(ConnectionNow next) {
    if (!mounted) return;
    final isOther = next.step?.id != _now.step?.id;
    setState(() {
      _now = next;
      if (isOther) _over.removeWhere((one) => one is _Anew);
      // The page of an account that another device has signed out is gone, and
      // does not come back by itself.
      if (next.logins case final logins? when !_isSigningOut) {
        _over.removeWhere(
          (one) => switch (one) {
            _Account(:final id) ||
            _SigningOut(:final id) => !logins.any((login) => login.id == id),
            _ => false,
          },
        );
      }
    });
    if (isOther) _wait();
    if (_isResuming) return _onResuming(next);
    // The bridge does not wait for the page any more.
    if (_window != null && next.step?.id != _shown) {
      unawaited(_window!.cancel());
    }
    if (next.step case final WebStep step when _wantsPage) {
      unawaited(_openPage(step));
    }
  }

  void _wait() {
    _patience?.cancel();
    _isLate = false;
    _patience = Timer(AppDurations.linger, () {
      if (mounted) setState(() => _isLate = true);
    });
  }

  // What the user does

  void _begin({SignInMethod? way, BridgeLogin? renew, bool takeOver = false}) {
    setState(() {
      _wantsPage = true;
      _wasReopened = false;
      _cancelled = null;
      _signedOut = null;
      _over.clear();
      if (!takeOver) _names.clear();
    });
    unawaited(_connection!.signIn(way: way, renew: renew, takeOver: takeOver));
  }

  /// [_begin], but for a code to scan on a phone the user first learns where it
  /// has to stand. Then no code runs out meanwhile.
  void _start(SignInMethod way, BridgeLogin? renew) =>
      way.kind == SignInKind.qr && isTouchPlatform
      ? _lead(_OtherScreen(way, renew))
      : _begin(way: way, renew: renew);

  void _lead(_Over page) => setState(() => _over.add(page));

  void _back() {
    if (_isComparing || _isSigningOut) return;
    setState(() {
      _signOutProblem = null;
      _comparing == null && _over.isNotEmpty
          ? _over.removeLast()
          : _comparing = null;
    });
  }

  Future<void> _signOut(BridgeLogin login) async {
    if (_isSigningOut) return;
    setState(() {
      _isSigningOut = true;
      _signOutProblem = null;
    });
    _wait();
    FailReason? problem;
    try {
      await _connection!.signOut(login);
    } on BridgeFailure catch (failure) {
      problem = failure.reason;
    }
    if (!mounted) return;
    setState(() {
      _isSigningOut = false;
      _signOutProblem = problem;
      if (problem == null) {
        _over.clear();
        _signedOut = login;
      }
    });
    if (problem != null) return;
    // What was said of a sign-in before is not about this.
    _connection?.leave();
    // The page itself offers what the line above the chats would.
    ref.read(signedOutChatsProvider.notifier).answered(widget.service.id);
  }

  void _wish(SignInStep step, StepWish wish) {
    if (step.wishes[wish] == WishWay.anew) return _lead(_Anew(step.id, wish));
    unawaited(_doWish(step.id, wish));
  }

  Future<void> _doWish(StepId step, StepWish wish) async {
    setState(() {
      _over.clear();
      _lostWish = null;
    });
    try {
      await _connection!.wish(step, wish);
    } on EntryException {
      // The bridge has gone on meanwhile, which the next step says.
    } on BridgeFailure {
      // As with an answer: the question is open as before.
      if (mounted) setState(() => _lostWish = step);
    }
  }

  Future<void> _openPage(WebStep step) async {
    if (_window != null) return;
    _wantsPage = _wasLost = false;
    _shown = step.id;
    await _showWindow(
      WebSignIn(
        page: step.page,
        engine: ref.read(webEngineProvider),
        expiresAt: step.expiresAt,
        now: ref.read(clockProvider),
      ),
      _now.renew?.id.value,
    );
  }

  /// The page is there at once, and a new sign-in begins at the bridge. The one
  /// from before is of this app, so nobody has to be asked before it is ended.
  Future<void> _resume(HeldPage held) async {
    final connection = _connection!;
    _kept.taken(held);
    _begins = true;
    if (held.isClosed) {
      _wantsPage = _wasReopened = true;
    } else {
      _isResuming = true;
      unawaited(
        _showWindow(
          WebSignIn.from(
            held,
            engine: ref.read(webEngineProvider),
            now: ref.read(clockProvider),
          ),
          widget.login,
        ),
      );
    }
    for (var i = 0; ; i++) {
      await connection.open();
      if (!mounted || !_begins) return;
      // The network of a phone needs a moment too, and the page would be lost.
      if (connection.now.problem != ContactProblem.unreachable || i == 9) break;
      await Future<void>.delayed(AppDurations.turn);
      if (!mounted || !_begins) return;
    }
    final renew = [
      for (final one in connection.now.logins ?? const <BridgeLogin>[])
        if (one.id.value == widget.login) one,
    ].firstOrNull;
    // The account of which it was is not there any more, so it means another.
    if (connection.now.phase == ConnectionPhase.open &&
        (widget.login == null || renew != null)) {
      await connection.signIn(
        // The one that has led to this very page.
        way: connection.ways
            .where(
              (way) => connection.pageOf(way)?.isSameAs(held.page) ?? false,
            )
            .firstOrNull,
        renew: renew,
        takeOver: true,
      );
      if (!mounted || connection.now.isSigningIn) return;
    }
    if (_begins) _stopResuming();
  }

  /// The page from before is gone: the system has ended the engine while the app
  /// was out of sight, or right after. It is opened again from its beginning, in
  /// the same sign-in.
  void _onLost(WebSignIn window) {
    if (_window != window ||
        window.phase != WebSignInPhase.ended ||
        window.end != WebSignInEnd.crashed &&
            window.end != WebSignInEnd.unreachable) {
      return;
    }
    _isResuming = false;
    _window = null;
    _shown = null;
    _wantsPage = _wasReopened = true;
    // Not while it tells.
    scheduleMicrotask(() {
      unawaited(window.cancel());
      // Otherwise the page opens as soon as the bridge asks for it.
      if (!mounted) return;
      if (_now.step case final WebStep step) unawaited(_openPage(step));
    });
  }

  void _onResuming(ConnectionNow next) {
    switch (next.step) {
      case null || WaitStep():
        return;
      case WebStep(:final id, :final page, :final expiresAt)
          when page.isSameAs(_window!.page):
        _isResuming = false;
        _shown = id;
        _window!.adopt(expiresAt: expiresAt);
      case final step:
        _stopResuming();
        // Another page begins in the usual way.
        if (step is WebStep) {
          _wantsPage = true;
          scheduleMicrotask(() {
            if (mounted && _now.step?.id == step.id) unawaited(_openPage(step));
          });
        }
    }
  }

  /// Nothing goes from this page to a bridge.
  void _stopResuming() {
    _isResuming = _begins = _wantsPage = false;
    final window = _window;
    _window = null;
    unawaited(window?.cancel());
  }

  Future<void> _showWindow(WebSignIn window, String? login) async {
    _window = window;
    _kept.opened(window, (
      user: ref.read(userIdProvider),
      bridge: widget.service.id,
      login: login,
    ));
    final navigator = Navigator.of(context);
    final theme = AppTheme.of(context);
    final route = PageRouteBuilder<void>(
      // What lies below goes on as below any dialog. Behind an opaque route it
      // would rest, and all of it at once would hear of what has changed while
      // that goes.
      opaque: false,
      transitionDuration: theme.duration(AppDurations.fast),
      reverseTransitionDuration: theme.duration(AppDurations.fast),
      pageBuilder: (_, _, _) => PopScope(
        canPop: false,
        // The back button of a system.
        onPopInvokedWithResult: (_, _) => unawaited(window.cancel()),
        child: WebSignInPage(
          signIn: window,
          service: _name,
          isChecked: _connection!.isChecked,
          wasReopened: _wasReopened,
        ),
      ),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    );
    unawaited(navigator.push(route));
    if (window.isFromBefore) window.addListener(() => _onLost(window));
    unawaited(window.start());
    final values = await window.result;
    _kept.ended(window);
    if (route.isActive) navigator.removeRoute(route);
    if (!mounted) return;
    // Its page still looks at it until the route has gone.
    WidgetsBinding.instance.addPostFrameCallback((_) => window.dispose());
    // Another one has taken its place, or none was wanted any more.
    if (_window != window) return;
    final step = _shown;
    _window = null;
    _shown = null;
    if (values == null || step == null) {
      _isResuming = _begins = false;
      // The bridge may have gone on to something else, which has a page here.
      final now = _connection!.now.step?.id;
      return step == null || now == step ? _cancel() : null;
    }
    try {
      await _connection!.answer(step, SignInAnswer(values));
    } on EntryException {
      // The bridge has gone on meanwhile, which the next step says. If not, it
      // still waits for a page that cannot give it what it needs.
      if (_connection!.now.step?.id == step) await _cancel();
    } on BridgeFailure {
      // If the step does not say more, the question is open as before.
      if (mounted) setState(() => _wasLost = true);
    }
  }

  Future<void> _cancel() async {
    final result = await _connection!.cancel();
    if (mounted && result != null) setState(() => _cancelled = result);
  }

  /// Back to the accounts, as they are now.
  void _leave() {
    setState(() {
      _cancelled = null;
      _names.clear();
      _over.clear();
    });
    _connection!.leave();
    unawaited(_connection.open());
  }

  Future<void> _compared(BotDevice device) async {
    setState(() => _isComparing = true);
    final isThere = await _connection!.checkByHand(device);
    if (!mounted) return;
    setState(() {
      _isComparing = false;
      _hasChanged = !isThere;
      if (isThere) _comparing = null;
    });
  }

  // What it looks like

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // The accounts here are nothing for whoever signs in next.
    ref.listen(accountStateProvider, (_, state) {
      final route = ModalRoute.of(context);
      if ((state == AccountState.signedOut || state == AccountState.ended) &&
          (route?.isActive ?? false)) {
        Navigator.of(context).removeRoute(route!);
      }
    });
    final step = _now.step;
    final comparing = _comparing;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isComparing || _isSigningOut ? null : _back,
      pages: [
        switch (step) {
          null => _accounts(texts),
          SignInFailed(reason: FailReason.cancelled) => _accounts(texts),
          SignInFailed() => _failed(texts, step),
          SignInDone(:final login) => _done(texts, login),
          CheckDone(:final login) => _done(texts, login, isCheck: true),
          AskStep() => _ask(texts, step),
          ShowStep() => _show(texts, step),
          WebStep() => _page(texts, step),
          WaitStep() || PasskeyStep() => _waits(texts, step),
        },
        for (final over in _over) ?_overPage(texts, over),
        if (comparing != null)
          compareBridgePage(
            context,
            bot: widget.service.bot,
            device: comparing.id,
            fingerprint: comparing.fingerprint,
            isThere: !_hasChanged,
            isBusy: _isComparing,
            onCancel: () => setState(() => _comparing = null),
            onSame: () => unawaited(_compared(comparing)),
          ),
      ],
    );
  }

  Widget _words(String text, {bool isQuiet = false}) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: isQuiet
            ? theme.text(AppTextSizes.small, color: theme.colors.textMuted)
            : theme.text(AppTextSizes.body),
      ),
    );
  }

  String _reads(AppLocalizations texts) =>
      texts.serviceReads(widget.service.bot, ref.watch(userIdProvider));

  Widget _warning(String text) => AppNotice(
    icon: AppIcon(AppIcons.warning),
    tone: AppNoticeTone.warning,
    text: text,
  );

  /// Of the words of a bridge a few lines are enough.
  List<Widget> _said(AppLocalizations texts, BridgeText? words) => [
    if (words != null && !words.isEmpty) ...[
      const SizedBox(height: 14),
      AppFact(
        label: texts.serviceServerSays,
        value: '\u2068${BridgeText(words.value, max: 300).value}\u2069',
      ),
    ],
  ];

  List<Widget> _left(AppLocalizations texts) => [
    if (_now.leftovers.refused > 0) ...[
      const SizedBox(height: 14),
      _warning(texts.serviceLeftRefused(_name)),
    ] else if (_now.leftovers.waiting > 0 && _isLate) ...[
      const SizedBox(height: 14),
      _words(texts.serviceLeftWaiting, isQuiet: true),
    ],
  ];

  /// Whether signing in again helps [login], or is the next step after the one
  /// in the app of the service.
  static bool _isOut(BridgeLogin login) =>
      login.state == LoginState.signInAgain ||
      login.state == LoginState.signedOut ||
      login.help == LoginHelp.signIn;

  /// The ways that can be gone here, and the first of them that is not only for
  /// those who know what they do.
  List<SignInMethod> get _ways => switch ((_connection, _abilities)) {
    (final connection?, final abilities?) => waysOnDevice(
      connection,
      abilities,
    ),
    _ => const [],
  };

  SignInMethod? get _firstWay =>
      _ways.where((way) => !way.isForExperts).firstOrNull;

  /// Whether there is another way than the one that is offered already.
  bool get _hasOtherWays => _ways.length > 1;

  /// By the first way, or to the ones for experts if there is no other.
  void _startFirst(BridgeLogin? renew) => switch (_firstWay) {
    final way? => _start(way, renew),
    null => _lead(_Ways(renew)),
  };

  AppDialogPage _accounts(AppLocalizations texts) {
    final connection = _connection;
    final logins = _now.logins;
    final out = [
      for (final one in logins ?? const <BridgeLogin>[])
        if (_isOut(one)) one,
    ];
    // The account that it is about is not there any more, so none of the others
    // is meant.
    final isGone =
        widget.login != null &&
        _signedOut == null &&
        logins != null &&
        !logins.any((one) => one.id.value == widget.login);
    final again =
        out.where((one) => one.id.value == widget.login).firstOrNull ??
        (out.length == 1 && !isGone ? out.single : null);
    final isOpen = _now.phase == ConnectionPhase.open;
    final problem = _now.problem;
    final canBegin = isOpen && _ways.isNotEmpty;
    final isForAll = _firstWay != null;
    // Unless somebody has signed in there once more.
    final signedOut = logins?.any((one) => one.id == _signedOut?.id) ?? false
        ? null
        : _signedOut;
    final risk = connection == null
        ? null
        : texts.serviceRisk(connection.risk, _name);
    return AppDialogPage(
      key: const ValueKey('accounts'),
      title: cleanName(widget.service.name),
      foot: _words(_reads(texts), isQuiet: true),
      actions: [
        if (problem != null && problem != ContactProblem.notConfirmed)
          AppButton(
            label: texts.tryAgain,
            onPressed: () => unawaited(connection!.open()),
          ),
        if (problem == ContactProblem.botNotChecked && _now.devices.isNotEmpty)
          AppButton(
            label: texts.compareBridge,
            kind: AppButtonKind.primary,
            onPressed: () => setState(() {
              _hasChanged = false;
              _comparing = _now.devices.first;
            }),
          ),
        if (isOpen && isForAll && _hasOtherWays)
          AppButton(
            label: texts.serviceOtherWay,
            onPressed: () => _lead(_Ways(again)),
          ),
        if (canBegin)
          AppButton(
            label: again != null
                ? texts.serviceSignInAgain
                : isGone || (logins?.isEmpty ?? true)
                ? texts.serviceSignIn
                : texts.serviceAddAccount,
            // Nothing is wrong with an account that works, and one that is
            // asked something by the service is not helped by it.
            kind:
                !isForAll ||
                    again == null && !isGone && (logins?.isNotEmpty ?? false) ||
                    again?.help == LoginHelp.openApp
                ? AppButtonKind.secondary
                : AppButtonKind.primary,
            onPressed: () => _startFirst(again),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (risk != null) ...[_words(risk), const SizedBox(height: 14)],
          // Which one it is, where that is not clear.
          if (hasTwin(ref.watch(servicesProvider), widget.service) ||
              isElsewhere(widget.service.bot, ref.watch(userIdProvider))) ...[
            AppFact(
              label: texts.servicesAddress,
              value: foreignId(widget.service.bot),
            ),
            const SizedBox(height: 14),
          ],
          if (_now.step != null) ...[
            _words(
              [
                texts.serviceFailCancelled,
                if (_cancelled == CancelResult.mayRunOutLater)
                  texts.serviceMayRunOut,
              ].join(' '),
              isQuiet: true,
            ),
          ],
          if (signedOut != null)
            Semantics(
              liveRegion: true,
              child: _words(texts.serviceSignedOut(_nameOf(signedOut))),
            ),
          // Also of a sign-in before the app was started again.
          ..._left(texts),
          if (_now.step != null || !_now.leftovers.isEmpty || signedOut != null)
            const SizedBox(height: 14),
          ..._chatsOfGone(texts),
          for (final one in logins ?? const <BridgeLogin>[])
            AppRow(
              key: ValueKey(one.id.value),
              icon: AppIcons.person,
              title: _nameOf(one),
              text: texts.loginState(one.state),
              leads: isOpen,
              onPressed: isOpen ? () => _lead(_Account(one.id)) : null,
            ),
          for (final one in logins ?? const <BridgeLogin>[])
            if (one.help == LoginHelp.openApp) ...[
              const SizedBox(height: 10),
              _warning(texts.loginHelp(one.help, _name)!),
            ],
          if (isOpen && (logins?.isEmpty ?? false))
            _words(texts.serviceNoAccount),
          if (isOpen && (logins?.any((one) => !_isOut(one)) ?? false))
            _words(texts.serviceSignOutHint, isQuiet: true),
          if (_now.phase == ConnectionPhase.opening && logins == null)
            Padding(
              padding: const EdgeInsets.all(18),
              child: Center(
                child: Semantics(
                  label: texts.serviceAsking,
                  child: const AppLateSpinner(),
                ),
              ),
            ),
          if (problem != null) ...[
            const SizedBox(height: 10),
            _warning(texts.contactProblem(problem)),
            if (problem == ContactProblem.notUnderstood)
              ..._said(texts, _now.words),
          ],
          if (isOpen) ..._noWay(texts),
          if (canBegin) ...[
            const SizedBox(height: 14),
            if (again != null)
              _words(texts.serviceReplaces, isQuiet: true)
            else if (out.length > 1)
              _words(texts.serviceChooseAgain),
          ],
        ],
      ),
    );
  }

  /// The chats into which nothing comes any more, and the way back of those that
  /// are out of the list.
  List<Widget> _chatsOfGone(AppLocalizations texts) {
    final id = widget.service.id;
    final dead = ref.watch(deadChatsProvider(id)).length;
    final aside = ref.watch(asideCountProvider(id));
    final chats = ref.read(signedOutChatsProvider.notifier);
    return [
      if (dead > 0)
        AppRow(
          key: const ValueKey('hide chats'),
          icon: AppIcons.eyeOff,
          title: texts.serviceDeadHide(dead),
          text: texts.serviceDeadHideText,
          leads: false,
          onPressed: () => chats.hide(id),
        ),
      if (aside > 0)
        AppRow(
          key: const ValueKey('show chats'),
          icon: AppIcons.eye,
          title: texts.serviceDeadShow(aside),
          text: texts.serviceDeadShowText,
          leads: false,
          onPressed: () => chats.show(id),
        ),
      if (dead > 0 || aside > 0) const SizedBox(height: 8),
    ];
  }

  /// Why one cannot sign in here, or not in the way that is meant for everybody.
  List<Widget> _noWay(AppLocalizations texts) {
    if (_abilities == null || _firstWay != null) return const [];
    final reason = _obstacle(texts);
    if (reason == null && _ways.isNotEmpty) return const [];
    return [
      const SizedBox(height: 10),
      AppNotice(
        icon: AppIcon(AppIcons.info),
        text: reason ?? texts.serviceNoWay,
      ),
    ];
  }

  String? _obstacle(AppLocalizations texts) {
    if (pageObstacle(_connection!, _abilities!)
        case (final page, final obstacle)?) {
      return [
        switch (obstacle) {
          WebObstacle.noPages => texts.webNoPages(_name),
          WebObstacle.noEngine => texts.webNoEngine(_name),
          WebObstacle.notReadable => texts.webNotReadable(_name),
        },
        if (obstacle != WebObstacle.noEngine)
          switch (webElsewhere(page)) {
            WebElsewhere.appleOrLinux => texts.webElsewhere,
            WebElsewhere.linux => texts.webElsewhereLinux,
            WebElsewhere.nowhere => texts.webNowhere,
          },
      ].join(' ');
    }
    return null;
  }

  /// Null if what it is about is gone.
  AppDialogPage? _overPage(AppLocalizations texts, _Over over) {
    BridgeLogin? named(LoginId id) => (_now.logins ?? const <BridgeLogin>[])
        .where((one) => one.id == id)
        .firstOrNull;
    return switch (over) {
      _Ways(:final renew) => _waysPage(texts, renew),
      _Account(:final id) => switch (named(id)) {
        final login? => _accountPage(texts, login),
        null => null,
      },
      _SigningOut(:final id) => switch (named(id)) {
        final login? => _signOutPage(texts, login),
        null => null,
      },
      _OtherScreen(:final way, :final renew) => _otherScreenPage(
        texts,
        way,
        renew,
      ),
      _Anew(:final step, :final wish) => _anewPage(texts, step, wish),
    };
  }

  AppDialogPage _waysPage(AppLocalizations texts, BridgeLogin? renew) {
    final ways = _ways;
    AppRow row(SignInMethod way) {
      final (title, text) = texts.signInWay(way.kind, _name);
      // Two ways of the same kind are told apart by the words of the bridge.
      final isAlone = ways.where((one) => one.kind == way.kind).length == 1;
      final said = way.text;
      return AppRow(
        key: ValueKey(way.id),
        icon: switch (way.kind) {
          SignInKind.web => AppIcons.link,
          _ => AppIcons.person,
        },
        title: title,
        text:
            isAlone && way.kind != SignInKind.other ||
                said == null ||
                said.isEmpty
            ? text
            : '\u2068${BridgeText(said.value, max: 80).value}\u2069',
        onPressed: () => _start(way, renew),
      );
    }

    return AppDialogPage(
      key: const ValueKey('ways'),
      title: texts.serviceWaysTitle,
      foot: _words(_reads(texts), isQuiet: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final way in ways)
            if (!way.isForExperts) row(way),
          if (ways.any((way) => way.isForExperts)) ...[
            AppSectionLabel(texts.serviceWaysExperts),
            for (final way in ways)
              if (way.isForExperts) row(way),
          ],
        ],
      ),
    );
  }

  AppDialogPage _accountPage(AppLocalizations texts, BridgeLogin login) {
    final canBegin = _isOut(login) && _ways.isNotEmpty;
    return AppDialogPage(
      key: const ValueKey('account'),
      title: cleanName(login.name.isEmpty ? login.id.value : login.name.value),
      actions: [
        AppButton(
          label: texts.serviceSignOut,
          onPressed: () => _lead(_SigningOut(login.id)),
        ),
        if (canBegin)
          AppButton(
            label: texts.serviceSignInAgain,
            kind: login.help == LoginHelp.openApp || _firstWay == null
                ? AppButtonKind.secondary
                : AppButtonKind.primary,
            onPressed: () => _startFirst(login),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(texts.loginState(login.state)),
          if (texts.loginHelp(login.help, _name) case final help?) ...[
            const SizedBox(height: 10),
            _words(help, isQuiet: true),
          ],
          if (_isOut(login)) ..._noWay(texts),
          if (canBegin) ...[
            const SizedBox(height: 10),
            _words(texts.serviceReplaces, isQuiet: true),
          ],
        ],
      ),
    );
  }

  AppDialogPage _signOutPage(AppLocalizations texts, BridgeLogin login) =>
      AppDialogPage(
        key: const ValueKey('sign out'),
        title: texts.serviceSignOutTitle(cleanName(widget.service.name)),
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: _isSigningOut ? null : _back,
          ),
          AppButton(
            label: texts.serviceSignOut,
            kind: AppButtonKind.danger,
            busy: _isSigningOut,
            onPressed: () => unawaited(_signOut(login)),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _words(texts.serviceSignOutText(_nameOf(login), _name)),
            // A silent bridge can take minutes.
            if (_isSigningOut && _isLate) ...[
              const SizedBox(height: 14),
              Semantics(
                liveRegion: true,
                child: _words(
                  ref.watch(closesWhenLeftProvider)
                      ? texts.serviceStaysSignOut
                      : texts.serviceGoesOn,
                  isQuiet: true,
                ),
              ),
            ],
            if (_signOutProblem case final problem?) ...[
              const SizedBox(height: 14),
              _warning(texts.failReason(problem, _name)),
            ],
          ],
        ),
      );

  AppDialogPage _otherScreenPage(
    AppLocalizations texts,
    SignInMethod way,
    BridgeLogin? renew,
  ) => AppDialogPage(
    key: const ValueKey('other screen'),
    title: texts.serviceScreenTitle,
    actions: [
      AppButton(
        label: texts.serviceScreenShow,
        onPressed: () => _begin(way: way, renew: renew),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _words(texts.serviceScreenText(_name)),
        const SizedBox(height: 10),
        StepsToDo([
          texts.serviceScreen1,
          texts.serviceScreen2(_name),
          texts.serviceScreen3(_name),
        ]),
        const SizedBox(height: 10),
        _words(texts.serviceScreenHere(_name), isQuiet: true),
      ],
    ),
  );

  static String _wishLabel(
    AppLocalizations texts,
    StepWish wish,
    WishWay way,
  ) => switch ((wish, way)) {
    (_, WishWay.bridge) => texts.stepWish(wish, way),
    (StepWish.back, WishWay.anew) => texts.serviceStartAgain,
    (StepWish.sendAgain, WishWay.anew) => texts.serviceNewCode,
  };

  AppDialogPage _anewPage(AppLocalizations texts, StepId step, StepWish wish) =>
      AppDialogPage(
        key: const ValueKey('anew'),
        title: _wishLabel(texts, wish, WishWay.anew),
        actions: [
          AppButton(label: texts.cancel, autofocus: true, onPressed: _back),
          AppButton(
            label: _wishLabel(texts, wish, WishWay.anew),
            kind: AppButtonKind.primary,
            onPressed: () => unawaited(_doWish(step, wish)),
          ),
        ],
        child: _words(texts.stepWish(wish, WishWay.anew)),
      );

  List<Widget> _lost(AppLocalizations texts, SignInStep step) => [
    if (step.id == _lostWish) ...[
      const SizedBox(height: 14),
      _warning(texts.serviceFailUnreachable),
    ],
  ];

  List<Widget> _wishes(AppLocalizations texts, SignInStep step) => [
    for (final MapEntry(key: wish, value: way) in step.wishes.entries)
      AppButton(
        label: _wishLabel(texts, wish, way),
        kind: AppButtonKind.quiet,
        onPressed: () => _wish(step, wish),
      ),
  ];

  String _nameOf(BridgeLogin login) =>
      foreignName(login.name.isEmpty ? login.id.value : login.name.value);

  AppDialogPage _waits(AppLocalizations texts, SignInStep step) {
    final said = step.instructions;
    return AppDialogPage(
      key: const ValueKey('waits'),
      title: texts.serviceConnecting(cleanName(widget.service.name)),
      actions: [_cancelButton(texts)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(child: AppSpinner()),
          ),
          Semantics(
            liveRegion: true,
            child: _words(
              !_isLate
                  ? texts.serviceStarting
                  // Closing this is not leaving the app, which ends it there.
                  : ref.watch(closesWhenLeftProvider)
                  ? texts.serviceStays
                  : texts.serviceGoesOn,
            ),
          ),
          if (_isLate) ..._said(texts, said),
        ],
      ),
    );
  }

  Widget _cancelButton(AppLocalizations texts) =>
      AppButton(label: texts.cancel, onPressed: () => unawaited(_cancel()));

  /// The window is not open: the user has come back, or something was refused.
  AppDialogPage _page(AppLocalizations texts, WebStep step) => AppDialogPage(
    key: const ValueKey('page'),
    title: cleanName(widget.service.name),
    actions: [
      _cancelButton(texts),
      AppButton(
        label: texts.servicePageOpen,
        kind: AppButtonKind.primary,
        onPressed: () => unawaited(_openPage(step)),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_wasLost) ...[
          _warning(texts.serviceFailUnreachable),
          const SizedBox(height: 14),
        ] else if (step.problem case final problem?) ...[
          _warning(texts.failReason(problem.reason, _name)),
          ..._said(texts, problem.text),
          const SizedBox(height: 14),
        ],
        _words(texts.servicePageWaits(_name)),
      ],
    ),
  );

  AppDialogPage _show(AppLocalizations texts, ShowStep step) => AppDialogPage(
    key: const ValueKey('show'),
    title: switch (step.kind) {
      ShowKind.emoji => texts.serviceShowEmoji,
      ShowKind.code => texts.serviceShowCode,
      ShowKind.qr => texts.serviceScanTitle,
    }(cleanName(widget.service.name)),
    actions: [_cancelButton(texts)],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (step.kind == ShowKind.qr) ...[
          CodeToScan(step: step, service: _name),
          const SizedBox(height: 14),
          StepsToDo([
            texts.serviceScan1(_name),
            texts.serviceScan2,
            texts.serviceScan3,
          ]),
          const SizedBox(height: 10),
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: CodeInSight(
              child: Semantics(
                liveRegion: true,
                child: Text(
                  step.data.use((code) => code),
                  // Letter by letter, so that it can be written down.
                  semanticsLabel: step.kind == ShowKind.code
                      ? step.data.use((code) => code.split('').join(' '))
                      : null,
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: AppTheme.of(context)
                      .text(AppTextSizes.display, weight: FontWeight.w700),
                ),
              ),
            ),
          ),
        // Nobody says when: the limit of the app is longer than that of a code.
        if (step.kind != ShowKind.emoji)
          _words(texts.serviceCodeSoon, isQuiet: true),
        ..._said(texts, step.instructions),
        if (ref.watch(closesWhenLeftProvider)) ...[
          const SizedBox(height: 14),
          _words(texts.serviceStaysPhone(_name)),
        ],
        ..._lost(texts, step),
        if (step.wishes.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 4, children: _wishes(texts, step)),
        ],
      ],
    ),
  );

  AppDialogPage _ask(AppLocalizations texts, AskStep step) {
    final kinds = {for (final field in step.fields) field.kind};
    return AppDialogPage(
      key: ValueKey('ask ${step.id.value}'),
      title: step.fields.any((field) => field.options.isNotEmpty)
          ? texts.serviceAskChoice
          : kinds.contains(FieldKind.phone)
          ? texts.servicePhoneTitle
          : kinds.contains(FieldKind.code)
          ? texts.serviceAskCode
          : kinds.contains(FieldKind.password)
          ? texts.serviceAskPassword
          : texts.serviceAskOther,
      child: _Questions(
        key: ValueKey(step.id.value),
        step: step,
        service: _name,
        said: [
          ..._lost(texts, step),
          ..._said(texts, step.instructions),
          // The question ends with the connection, and nobody could answer it
          // later.
          if (ref.watch(closesWhenLeftProvider)) ...[
            const SizedBox(height: 14),
            _words(
              kinds.contains(FieldKind.phone)
                  ? texts.serviceStaysPhone(_name)
                  : texts.serviceStays,
              isQuiet: true,
            ),
          ],
        ],
        names: _names,
        wishes: _wishes(texts, step),
        onAnswer: (answer) => _connection!.answer(step.id, answer),
        onCancel: () => unawaited(_cancel()),
      ),
    );
  }

  AppDialogPage _done(
    AppLocalizations texts,
    BridgeLogin login, {
    bool isCheck = false,
  }) => AppDialogPage(
    key: const ValueKey('done'),
    title: texts.serviceDoneTitle(cleanName(widget.service.name)),
    actions: [
      AppButton(
        label: texts.serviceDone,
        kind: AppButtonKind.primary,
        autofocus: true,
        onPressed: () {
          _connection!.leave();
          Navigator.pop(context);
        },
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppRow(
          icon: AppIcons.check,
          title: _nameOf(login),
          text: texts.loginState(login.state),
          leads: false,
        ),
        if (_now.isOther) ...[
          const SizedBox(height: 10),
          _warning(texts.serviceDoneOther(_nameOf(_now.renew!))),
        ],
        const SizedBox(height: 10),
        _words(
          isCheck
              ? texts.serviceCheckDone(_name)
              : texts.serviceDoneText(_name),
        ),
        ..._left(texts),
      ],
    ),
  );

  AppDialogPage _failed(AppLocalizations texts, SignInFailed step) {
    final reason = step.reason;
    final renew = _now.renew;
    final way = _connection!.way;
    return AppDialogPage(
      key: const ValueKey('failed'),
      title: texts.serviceFailedTitle(cleanName(widget.service.name)),
      actions: [
        AppButton(
          label: reason == FailReason.busy ? texts.cancel : texts.back,
          autofocus: true,
          onPressed: _leave,
        ),
        if (reason == FailReason.busy)
          AppButton(
            label: texts.serviceSignInHere,
            onPressed: () => _begin(way: way, renew: renew, takeOver: true),
          )
        else if (reason == FailReason.notFound)
          AppButton(
            label: texts.serviceSignIn,
            kind: AppButtonKind.primary,
            onPressed: () => _begin(way: way),
          )
        else if (hasOtherWay(reason) && _hasOtherWays)
          AppButton(
            label: texts.serviceOtherWay,
            onPressed: () => _lead(_Ways(renew)),
          )
        else if (canRepeat(reason))
          AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            onPressed: () => _begin(way: way, renew: renew),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: _words(texts.failReason(reason, _name)),
          ),
          if (saysMore(reason)) ..._said(texts, step.text),
          ..._left(texts),
        ],
      ),
    );
  }
}

/// The questions of one step. What is typed here is a secret: it lives in the
/// fields alone, goes to the bridge once, and is cleared with them.
class _Questions extends StatefulWidget {
  const _Questions({
    super.key,
    required this.step,
    required this.service,
    required this.said,
    required this.names,
    required this.wishes,
    required this.onAnswer,
    required this.onCancel,
  });

  final AskStep step;
  final String service;
  final List<Widget> said;

  /// What was entered before in this sign-in, by its kind. Names alone.
  final Map<FieldKind, String> names;
  final List<Widget> wishes;
  final Future<void> Function(SignInAnswer answer) onAnswer;
  final VoidCallback onCancel;

  @override
  State<_Questions> createState() => _QuestionsState();
}

class _QuestionsState extends State<_Questions> {
  late final _fields = {
    for (final field in widget.step.fields)
      field.id: TextEditingController(
        text: field.initial?.value ?? widget.names[field.kind],
      ),
  };

  late final _places = {
    for (final field in widget.step.fields) field.id: GlobalKey(),
  };

  /// The telephone number that is none yet.
  String? _badNumber;
  EntryException? _problem;
  var _wasLost = false;
  var _isBusy = false;

  @override
  void dispose() {
    for (final field in _fields.values) {
      field
        ..clear()
        ..dispose();
    }
    super.dispose();
  }

  /// What goes to the bridge for [field].
  String? _entryOf(SignInField field) {
    final typed = _fields[field.id]!.text;
    if (field.kind != FieldKind.phone || typed.trim().isEmpty) return typed;
    return numberToSend(typed);
  }

  Future<void> _give() async {
    if (_isBusy) return;
    final entries = {
      for (final field in widget.step.fields) field.id: _entryOf(field),
    };
    final bad = entries.entries.where((one) => one.value == null).firstOrNull;
    if (bad != null) {
      setState(() => _badNumber = bad.key);
      return _showField(bad.key);
    }
    for (final field in widget.step.fields) {
      if (field.kind.isName) {
        widget.names[field.kind] = _fields[field.id]!.text;
      }
    }
    setState(() {
      _isBusy = true;
      _wasLost = false;
      _problem = null;
      _badNumber = null;
    });
    try {
      await widget.onAnswer(
        SignInAnswer({
          for (final MapEntry(:key, :value) in entries.entries)
            key: Secret(value!),
        }),
      );
    } on EntryException catch (problem) {
      if (mounted) setState(() => _problem = problem);
    } on BridgeFailure {
      // The same as with the page.
      if (mounted) setState(() => _wasLost = true);
    }
    if (!mounted) return;
    setState(() => _isBusy = false);
    if (_problem case final problem?) _showField(problem.field);
  }

  /// With large text the button is far below the field, and nobody would see
  /// what is wrong there.
  void _showField(String? id) {
    final place = _places[id] ?? _places.values.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = place.currentContext;
      if (context == null || !context.mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: AppTheme.of(context).duration(AppDurations.fast),
        ),
      );
    });
  }

  String? _errorOf(AppLocalizations texts, SignInField field) {
    if (_badNumber == field.id) {
      return hasZeroTooMany(_fields[field.id]!.text)
          ? texts.servicePhoneZero
          : texts.servicePhoneBad;
    }
    if (_problem case final problem?
        when problem.field == field.id || problem.field == null) {
      return texts.entryProblem(problem.problem);
    }
    if (_wasLost && field == widget.step.fields.last) {
      return texts.serviceFailUnreachable;
    }
    return switch (widget.step.problem) {
      final problem? when field == widget.step.fields.last => texts.failReason(
        problem.reason,
        widget.service,
      ),
      _ => null,
    };
  }

  static TextInputType _keyboard(FieldKind kind) => switch (kind) {
    FieldKind.phone => TextInputType.phone,
    FieldKind.email => TextInputType.emailAddress,
    // Backup codes have letters.
    FieldKind.code ||
    FieldKind.username ||
    FieldKind.password ||
    FieldKind.token ||
    FieldKind.choice ||
    FieldKind.text ||
    FieldKind.unknown => TextInputType.visiblePassword,
  };

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final fields = widget.step.fields;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final field in fields) ...[
          if (field.options.isNotEmpty) ...[
            AppChoices<String>(
              label: _label(field),
              value: _fields[field.id]!.text,
              autofocus: field == fields.first,
              choices: [
                for (final option in field.options)
                  (
                    value: option.value,
                    title: '\u2068${option.label.value}\u2069',
                    text: null,
                  ),
              ],
              onChanged: (value) =>
                  setState(() => _fields[field.id]!.text = value),
            ),
            if (_errorOf(texts, field) case final error?)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.warning,
                    ),
                  ),
                ),
              ),
          ] else
            AppTextField(
              key: _places[field.id],
              label: field.kind == FieldKind.phone
                  ? texts.servicePhone
                  : _label(field),
              controller: _fields[field.id]!,
              autofocus: field == fields.first,
              hint: field.kind == FieldKind.phone
                  ? _phoneHint(texts, field)
                  : field.isOptional
                  ? texts.serviceAskSkip
                  : switch (field.hint) {
                      final hint? when !hint.isEmpty =>
                        '\u2068${BridgeText(hint.value, max: 200).value}\u2069',
                      _ => null,
                    },
              error: _errorOf(texts, field),
              revealLabel: field.kind.isHidden ? texts.reveal : null,
              concealLabel: field.kind.isHidden ? texts.conceal : null,
              keyboardType: _keyboard(field.kind),
              autofillHints: field.kind == FieldKind.phone
                  ? const [AutofillHints.telephoneNumber]
                  : null,
              onChanged: field.kind == FieldKind.phone
                  ? (_) => setState(() => _badNumber = null)
                  : null,
              action: field == fields.last
                  ? TextInputAction.done
                  : TextInputAction.next,
              onSubmitted: (_) => field == fields.last ? _give() : null,
            ),
          const SizedBox(height: 14),
        ],
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            texts.serviceAskWhy(widget.service),
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
        ...widget.said,
        if (widget.wishes.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 4, children: widget.wishes),
        ],
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            AppButton(label: texts.cancel, onPressed: widget.onCancel),
            AppButton(
              label: texts.next,
              kind: AppButtonKind.primary,
              busy: _isBusy,
              onPressed: () => unawaited(_give()),
            ),
          ],
        ),
      ],
    );
  }

  /// The number as it will leave, so that a slip is seen before.
  String _phoneHint(AppLocalizations texts, SignInField field) {
    final number = numberToSend(_fields[field.id]!.text);
    return number == null
        ? texts.servicePhoneHint
        : texts.servicePhoneGoes(
            '\u2066${readableNumber(number.substring(1)) ?? number}\u2069',
          );
  }

  static String _label(SignInField field) =>
      BridgeText(field.label.value, max: 80).value;
}
