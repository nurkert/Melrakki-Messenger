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
import '../home/link_dialog.dart';
import '../protection/protection.dart';
import '../shared/action_button.dart';
import '../shared/failure_text.dart';
import '../shared/sheet_parts.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import '../workplace/kept_chats.dart';
import 'browser_sign_in_controller.dart';
import 'browser_steps.dart';
import 'sign_in_controller.dart';

/// The way to an account: a new one or one that is there, at the provider that
/// is set or at another one, in the app or in the browser.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _mail = TextEditingController();

  /// For either page, and gone with it.
  final _password = TextEditingController();
  final _addressFocus = FocusNode();
  final _userFocus = FocusNode();
  final _nameFocus = FocusNode();
  final _codeFocus = FocusNode();
  final _mailFocus = FocusNode();
  final _passwordFocus = FocusNode();

  /// The password can be read on the screen, or there is none.
  bool _isRevealed = false;
  bool _isTyped = false;

  /// Somebody wanted to go on with a name or password that cannot be one.
  bool _isShort = false;
  bool _lacksName = false;

  late final _kept = {
    'address': _address,
    'user': _user,
    'name': _name,
    'code': _code,
    'mail': _mail,
  };
  late final LeftPlace _place = ref.read(leftPlaceProvider);
  late final _fields = [_address, _user, _name, _code, _mail, _password];
  late final _focuses = [
    _addressFocus,
    _userFocus,
    _nameFocus,
    _codeFocus,
    _mailFocus,
    _passwordFocus,
  ];

  @override
  void initState() {
    super.initState();
    // Whoever comes back from another app finds what was typed. Only the
    // password is gone, which is kept nowhere.
    for (final MapEntry(key: name, value: field) in _kept.entries) {
      field
        ..text = _place.typed(name)
        ..addListener(() => _place.type(name, field.text));
    }
    _nameBefore = _name.text;
    _password.addListener(_onTyped);
    _name.addListener(_onName);
  }

  void _onTyped() {
    final isTyped = _password.text.isNotEmpty;
    if (isTyped == _isTyped && !_isShort) return;
    setState(() {
      _isTyped = isTyped;
      _isShort = false;
    });
  }

  var _nameBefore = '';

  void _onName() {
    final name = _name.text.trim();
    if (name == _nameBefore) return;
    setState(() {
      _nameBefore = name;
      _lacksName = false;
    });
    _signIn.nameTyped(name);
  }

  @override
  void dispose() {
    _password.removeListener(_onTyped);
    _name.removeListener(_onName);
    // The others keep their text for a moment, see [LeftPlace].
    _password.clear();
    for (final field in _fields) {
      field.dispose();
    }
    for (final focus in _focuses) {
      focus.dispose();
    }
    super.dispose();
  }

  SignInController get _signIn => ref.read(signInProvider.notifier);
  BrowserSignInController get _browser =>
      ref.read(browserSignInProvider.notifier);

  /// No password outlives the page on which it was typed.
  void _onStep(SignInState? before, SignInState now) {
    if (before?.step == now.step) return;
    _password.clear();
    _isShort = _lacksName = _isRevealed = false;
    if (now.step == SignInStep.password && now.user.isNotEmpty) {
      _user.text = now.user;
    }
    if (now.step == SignInStep.mail && _mail.text.isEmpty) {
      _mail.text = now.signUp?.mail ?? '';
    }
  }

  /// A password manager may keep only what has worked, so nothing after the
  /// browser has done it, and nothing on a device that somebody else manages.
  void _onAccount(AccountState? before, AccountState now) {
    if (before == AccountState.signedOut && now != AccountState.ended) {
      TextInput.finishAutofillContext(
        shouldSave:
            _password.text.isNotEmpty &&
            ref.read(deviceProfileProvider) is PersonalProfile,
      );
    }
  }

  Future<void> _choose({required bool isNew}) async {
    _browser.clearProblem();
    final server = await _signIn.choose(isNew: isNew);
    if (server != null && mounted) _openBrowser(server, isNew: isNew);
  }

  void _openBrowser(ServerInfo server, {required bool isNew}) {
    final texts = AppLocalizations.of(context);
    // Not needed any more, and nothing to keep: see [_onAccount].
    _password.clear();
    unawaited(_browser.begin(server, returnPage(texts), isNewAccount: isNew));
  }

  void _submit() {
    if (_user.text.trim().isEmpty) return _userFocus.requestFocus();
    if (_password.text.isEmpty) return _passwordFocus.requestFocus();
    _browser.clearProblem();
    unawaited(_signIn.signIn(user: _user.text, password: _password.text));
  }

  void _create() {
    final name = _name.text.trim();
    final isShort = _password.text.length < shortestAccountPassword;
    if (name.isEmpty || nameProblem(name) != null || isShort) {
      setState(() {
        _lacksName = name.isEmpty;
        _isShort = isShort;
      });
      return (name.isEmpty || nameProblem(name) != null
              ? _nameFocus
              : _passwordFocus)
          .requestFocus();
    }
    _browser.clearProblem();
    unawaited(_send(name, _password.text));
  }

  /// The fields stay usable meanwhile, because a phone would close its keyboard
  /// and a password manager would lose them. If the answer gets lost, they hold
  /// again what was sent: only that can find the account.
  Future<void> _send(String name, String password) async {
    await _signIn.create(name: name, password: password);
    if (!mounted || !ref.read(signInProvider).isLost) return;
    if (_name.text.trim() != name) _name.text = name;
    if (_password.text != password) _password.text = password;
  }

  /// One page back, whichever is in front.
  void _back() {
    final browser = ref.read(browserSignInProvider);
    if (browser.waiting != null || browser.isBusy) {
      return unawaited(_browser.cancel());
    }
    _browser.clearProblem();
    _signIn.back();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    ref
      ..listen(signInProvider, _onStep)
      ..listen(accountStateProvider, _onAccount);
    final state = ref.watch(signInProvider);
    final browser = ref.watch(browserSignInProvider);
    return AppSheet(
      // Using an answer cannot be taken back, everything before it can.
      onBack: state.isBusy || browser.isBusy && browser.waiting != null
          ? null
          : _back,
      // The page of the provider is on its way, and can be called back.
      onLeave: browser.isBusy && browser.waiting == null
          ? () => unawaited(_browser.cancel())
          : null,
      backCorner: (back) => BackCorner(onPressed: back),
      pages: [
        for (final step in state.steps) _pageOf(step, texts, state, browser),
        if (browser.waiting case final waiting?)
          _waiting(texts, browser, waiting),
      ],
    );
  }

  AppSheetPage _page(
    Object key,
    AppLocalizations texts, {
    required String title,
    required String? text,
    List<Widget> children = const [],
    AppSheetButton? button,
    List<Widget> below = const [],
    FocusNode? focus,
    bool isShy = false,
    bool isReadFirst = false,
  }) => AppSheetPage(
    key: ValueKey(key),
    step: sayPart(StartPart.account, texts, ref),
    scene: startScene({...doneBeforeAccount(ref)}, isShy: isShy),
    title: title,
    text: text,
    focus: focus,
    button: button,
    below: below,
    isReadFirst: isReadFirst,
    children: children,
  );

  AppSheetPage _pageOf(
    SignInStep step,
    AppLocalizations texts,
    SignInState state,
    BrowserSignInState browser,
  ) {
    // What went wrong belongs to the page in front.
    final problem = step == state.step ? state.problem : null;
    final isBusy = state.isBusy || browser.isBusy;
    final provider = foreignName(state.provider);
    final said = problem == null ? null : texts.problem(problem);
    final notices = [
      if (step == state.step) const BrowserProblem(),
      if (said != null) SheetNotice(said),
    ];
    AppSheetPage page({
      required String title,
      required String? text,
      required List<Widget> children,
      AppSheetButton? button,
      List<Widget> below = const [],
      FocusNode? focus,
      bool isShy = false,
      bool isReadFirst = false,
    }) => _page(
      step,
      texts,
      title: title,
      text: text,
      focus: focus,
      button: button,
      below: below,
      isShy: isShy,
      isReadFirst: isReadFirst,
      children: children,
    );
    AppSheetButton on(String label, VoidCallback onPressed) =>
        AppSheetButton(label: label, busy: isBusy, onPressed: onPressed);
    Widget way(String label, VoidCallback onPressed) =>
        SheetWay(label, onPressed: isBusy ? null : onPressed);
    return switch (step) {
      SignInStep.start => page(
        title: texts.accountTitleOwn,
        text: texts.accountText,
        button: AppSheetButton(
          label: texts.accountCreate,
          busy: isBusy && state.isNew,
          onPressed: isBusy && !state.isNew
              ? null
              : () => unawaited(_choose(isNew: true)),
        ),
        below: [
          const SizedBox(height: 4),
          AppButton(
            label: texts.accountHave,
            isWide: true,
            busy: isBusy && !state.isNew,
            onPressed: isBusy && state.isNew
                ? null
                : () => unawaited(_choose(isNew: false)),
          ),
          const SizedBox(height: 6),
          AppCornerSetting(
            icon: AppIcon(AppIcons.globe),
            text: texts.providerAt(provider),
            action: texts.providerChange,
            label: texts.providerSpoken(provider),
            onPressed: isBusy ? null : _signIn.changeProvider,
          ),
        ],
        children: [
          if (step == state.step) const BrowserProblem(),
          if (problem != null)
            SheetNotice(texts.signInProblem(problem, offersBrowser: false))
          else if (ref.read(accountProvider).begunSignUp?.name case final name?)
            SheetNotice(
              texts.accountPerhaps(foreignName(name), provider),
              warns: false,
            ),
        ],
      ),
      SignInStep.resume => page(
        title: texts.signUpResumeTitle,
        text: switch (ref.read(accountProvider).begunSignUp?.mail) {
          null => texts.signUpBegunText(provider),
          final mail => texts.signUpResumeText(provider, foreignName(mail)),
        },
        button: on(texts.signUpResume, () => unawaited(_signIn.resume())),
        below: [way(texts.signUpAnew, () => unawaited(_signIn.beginAnew()))],
        children: notices,
      ),
      SignInStep.provider => page(
        title: texts.providerTitle,
        text: texts.providerText,
        focus: _addressFocus,
        button: on(texts.providerUse, _useProvider),
        children: [
          AppTextField(
            label: texts.providerField,
            isLabelInside: true,
            controller: _address,
            focusNode: _addressFocus,
            hint: texts.signInAddressHint,
            error: problem == null
                ? null
                : texts.signInProblem(problem, offersBrowser: false),
            enabled: !isBusy,
            keyboardType: TextInputType.url,
            action: TextInputAction.done,
            onSubmitted: (_) => _useProvider(),
          ),
        ],
      ),
      SignInStep.password => _passwordPage(page, texts, state, browser),
      SignInStep.code => page(
        title: texts.codeTitle,
        text: texts.codeText(provider),
        focus: _codeFocus,
        button: on(texts.next, _takeCode),
        children: [
          AppTextField(
            label: texts.codeField,
            isLabelInside: true,
            controller: _code,
            focusNode: _codeFocus,
            error: said,
            enabled: !isBusy,
            action: TextInputAction.done,
            onSubmitted: (_) => _takeCode(),
          ),
        ],
      ),
      SignInStep.terms => page(
        title: texts.termsTitle,
        text: texts.termsText(provider),
        isReadFirst: true,
        button: on(texts.next, _signIn.termsRead),
        children: [
          if (problem != null) SheetNotice(texts.termsMissing(provider)),
          for (final terms
              in state.signUp?.terms(
                    Localizations.localeOf(context).languageCode,
                  ) ??
                  const <SignUpTerms>[])
            AppRow(
              icon: AppIcons.open,
              title: foreignName(terms.name),
              text: foreignName(terms.page.host),
              onPressed: () => unawaited(_read(terms)),
            ),
          const SizedBox(height: 10),
          AppCheckRow(
            label: texts.termsAccept,
            value: state.signUp?.acceptsTerms ?? false,
            onChanged: isBusy
                ? null
                : (isOn) => _signIn.acceptTerms(isAccepted: isOn),
          ),
        ],
      ),
      SignInStep.mail => page(
        title: texts.mailTitle,
        text: texts.mailText(provider),
        focus: _mailFocus,
        button: on(texts.mailSend, _sendMail),
        children: [
          AppTextField(
            label: texts.mailField,
            isLabelInside: true,
            controller: _mail,
            focusNode: _mailFocus,
            error: said,
            enabled: !isBusy,
            keyboardType: TextInputType.emailAddress,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.email],
            onSubmitted: (_) => _sendMail(),
          ),
        ],
      ),
      SignInStep.mailSent => page(
        title: texts.mailSentTitle,
        text: texts.mailSentText(foreignName(state.signUp?.mail ?? '')),
        button: on(texts.next, _signIn.mailConfirmed),
        below: [
          if (state.isSentAgain)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Semantics(
                liveRegion: true,
                child: Center(child: SheetNote(texts.mailSentAgain)),
              ),
            )
          else
            way(texts.mailAgain, () => unawaited(_signIn.sendMailAgain())),
          // Twice in a hurry leads back once.
          way(texts.mailOther, () {
            if (ref.read(signInProvider).step == step) _signIn.back();
          }),
        ],
        children: [...notices, SheetNote(texts.mailSentHint(provider))],
      ),
      SignInStep.create => _createPage(page, texts, state, browser),
      SignInStep.noWay => page(
        title: state.isNew ? texts.newAccountTitle : texts.signInWelcome,
        text: null,
        button: AppSheetButton(
          label: texts.signInOther,
          kind: AppButtonKind.secondary,
          onPressed: _signIn.changeProvider,
        ),
        children: [
          SheetNotice(
            state.isNew
                ? texts.signUpNoWay(provider)
                : texts.signInNoWay(Brand.shortName),
            warns: false,
          ),
        ],
      ),
    };
  }

  void _useProvider() {
    if (_address.text.trim().isEmpty) return;
    // What the last one could not do says nothing about the next.
    _browser.clearProblem();
    unawaited(_signIn.useProvider(_address.text));
  }

  void _takeCode() {
    if (_code.text.trim().isEmpty) return;
    unawaited(_signIn.takeCode(_code.text));
  }

  void _sendMail() {
    if (_mail.text.trim().isEmpty) return;
    unawaited(_signIn.sendMail(_mail.text));
  }

  Future<void> _read(SignUpTerms terms) => showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => LinkDialog(address: terms.page),
  );

  AppSheetPage _passwordPage(
    _Page page,
    AppLocalizations texts,
    SignInState state,
    BrowserSignInState browser,
  ) {
    final server = state.server;
    final provider = foreignName(state.provider);
    final problem = state.step == SignInStep.password ? state.problem : null;
    final isWrong = problem?.failure == AccountFailure.wrongCredentials;
    final isBusy = state.isBusy || browser.isBusy;
    // Nothing that could be typed would help.
    final needsBrowser =
        problem?.reason == RefusalReason.passwordNotTaken &&
        state.offersBrowser;
    final said = problem == null
        ? null
        : texts.signInProblem(problem, offersBrowser: state.offersBrowser);
    void open() => _openBrowser(server!, isNew: false);
    return page(
      title: texts.signInWelcome,
      text: state.isElsewhere
          ? texts.signInMoved(provider)
          : texts.signInWith(provider),
      focus: _user.text.isEmpty && state.user.isEmpty
          ? _userFocus
          : _passwordFocus,
      isShy: _isTyped && !_isRevealed,
      button: AppSheetButton(
        label: needsBrowser ? texts.signInBrowser : texts.signInTitle,
        busy: isBusy,
        onPressed: needsBrowser ? open : _submit,
      ),
      below: [
        if (state.offersBrowser && !needsBrowser)
          SheetWay(texts.browserInstead, onPressed: isBusy ? null : open),
      ],
      children: [
        if (state.step == SignInStep.password) const BrowserProblem(),
        if (said != null && !isWrong) SheetNotice(said),
        if (server != null && server.answersElsewhere) ...[
          SheetNote(
            texts.answersElsewhere(
              provider,
              foreignName(server.address.authority),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _together([
          AppTextField(
            label: texts.signInUser,
            isLabelInside: true,
            controller: _user,
            focusNode: _userFocus,
            autofillHints: const [AutofillHints.username],
            onSubmitted: (_) => _passwordFocus.requestFocus(),
          ),
          const SizedBox(height: 10),
          AppTextField(
            label: texts.password,
            isLabelInside: true,
            controller: _password,
            focusNode: _passwordFocus,
            hint: texts.signInPasswordHint(Brand.shortName),
            error: isWrong ? said : null,
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            onReveal: _onReveal,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submit(),
          ),
        ]),
      ],
    );
  }

  AppSheetPage _createPage(
    _Page page,
    AppLocalizations texts,
    SignInState state,
    BrowserSignInState browser,
  ) {
    final server = state.server;
    final provider = foreignName(state.provider);
    final problem = state.step == SignInStep.create ? state.problem : null;
    final isBusy = state.isBusy || browser.isBusy;
    final name = _name.text.trim();
    final nameError = switch (nameProblem(name)) {
      NameProblem.letters => texts.nameLetters,
      NameProblem.start => texts.nameStart,
      NameProblem.onlyDigits => texts.nameDigits,
      NameProblem.tooLong => texts.nameLong(longestUserName),
      null when _lacksName => texts.newAccountNoName,
      null when state.name == NameState.taken => texts.refusedNameTaken,
      null when state.name == NameState.notAllowed => texts.refusedName,
      null => switch (problem?.reason) {
        RefusalReason.nameTaken ||
        RefusalReason.nameNotAllowed => texts.problem(problem!),
        _ => null,
      },
    };
    final passwordError = _isShort
        ? texts.newAccountShort(shortestAccountPassword)
        : problem?.reason == RefusalReason.weakPassword
        ? texts.problem(problem!)
        : null;
    final isAtField = const [
      RefusalReason.nameTaken,
      RefusalReason.nameNotAllowed,
      RefusalReason.weakPassword,
    ].contains(problem?.reason);
    return page(
      title: texts.newAccountTitle,
      text: texts.newAccountText(provider),
      focus: _nameFocus,
      isShy: _isTyped && !_isRevealed,
      button: AppSheetButton(
        label: texts.accountCreate,
        busy: isBusy,
        onPressed: _create,
      ),
      below: [
        if (state.offersBrowser)
          SheetWay(
            texts.browserInstead,
            onPressed: isBusy || state.isLost
                ? null
                : () => _openBrowser(server!, isNew: true),
          ),
      ],
      children: [
        if (state.step == SignInStep.create) const BrowserProblem(),
        if (problem != null && !isAtField)
          SheetNotice(
            state.isLost && problem.failure == AccountFailure.unreachable
                ? texts.newAccountLost
                : texts.problem(problem),
          ),
        if (server != null && server.answersElsewhere) ...[
          SheetNote(
            texts.answersElsewhere(
              provider,
              foreignName(server.address.authority),
            ),
          ),
          const SizedBox(height: 12),
        ],
        _together([
          AppTextField(
            label: texts.signInUser,
            isLabelInside: true,
            controller: _name,
            focusNode: _nameFocus,
            hint: state.name == NameState.free
                ? texts.newAccountFree(foreignName(name))
                : texts.newAccountNameHint,
            error: nameError,
            enabled: !state.isLost,
            formatters: const [_SmallLetters()],
            // iOS reads only the first one, and does not know the other.
            autofillHints: const [
              AutofillHints.username,
              AutofillHints.newUsername,
            ],
            onSubmitted: (_) => _passwordFocus.requestFocus(),
          ),
          const SizedBox(height: 10),
          AppTextField(
            label: texts.password,
            isLabelInside: true,
            controller: _password,
            focusNode: _passwordFocus,
            hint: texts.newAccountPassword(
              shortestAccountPassword,
              Brand.shortName,
            ),
            error: passwordError,
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            onReveal: _onReveal,
            enabled: !state.isLost,
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.newPassword],
            onSubmitted: (_) => _create(),
          ),
        ]),
      ],
    );
  }

  void _onReveal(bool isRevealed) => setState(() => _isRevealed = isRevealed);

  /// Name and password, which a password manager fills at once. What has worked
  /// is offered for keeping by [_onAccount].
  static Widget _together(List<Widget> fields) => AppSecretGroup(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: fields,
    ),
  );

  AppSheetPage _waiting(
    AppLocalizations texts,
    BrowserSignInState browser,
    BrowserSignIn waiting,
  ) {
    final server = foreignName(waiting.page.host);
    return _page(
      'browser',
      texts,
      title: waiting.isNewAccount ? texts.browserNewTitle : texts.browserTitle,
      text: waiting.isNewAccount
          ? texts.browserNewText(server, Brand.shortName)
          : texts.browserText(Brand.shortName, server),
      button: AppSheetButton(
        label: browser.isBusy ? texts.browserFinishing : texts.browserAgain,
        kind: AppButtonKind.secondary,
        busy: browser.isBusy,
        onPressed: () => unawaited(_browser.openAgain()),
      ),
      below: [if (!browser.isBusy) SheetWay(texts.cancel, onPressed: _back)],
      children: [
        if (browser.isBusy)
          Semantics(liveRegion: true, label: texts.browserFinishing)
        else
          const BrowserProblem(),
      ],
    );
  }
}

typedef _Page = AppSheetPage Function({
  required String title,
  required String? text,
  required List<Widget> children,
  AppSheetButton? button,
  List<Widget> below,
  FocusNode? focus,
  bool isShy,
  bool isReadFirst,
});

/// A phone begins a name with a capital, which no server wants.
class _SmallLetters extends TextInputFormatter {
  const _SmallLetters();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final small = newValue.text.toLowerCase();
    // A letter that gets longer would move the cursor. It is refused anyway.
    return small.length == newValue.text.length
        ? newValue.copyWith(text: small)
        : newValue;
  }
}

/// The server ended the session. What is left here can be deleted now.
class SessionEndedScreen extends ConsumerWidget {
  const SessionEndedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final (:isBusy, :failure, problem: _) = ref.watch(sessionRenewalProvider);
    final drafts = ref.watch(draftsProvider).all;
    final user = ref.read(accountProvider).identity?.userId ?? '';
    // On a workplace device everything is gone already.
    final isKept = ref.read(keptChatsProvider) == null;
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('ended'),
          scene: closed,
          title: texts.endedTitle,
          text: isKept
              ? texts.endedText(foreignId(user))
              : texts.endedGone(foreignId(user)),
          button: AppSheetButton(
            label: isKept ? texts.endedDelete : texts.endedAgain,
            kind: AppButtonKind.secondary,
            busy: isBusy,
            onPressed: () => unawaited(
              isKept
                  ? _askToDelete(context, ref, texts)
                  : ref.read(sessionRenewalProvider.notifier).deleteEnded(),
            ),
          ),
          children: [
            if (failure != null) SheetNotice(texts.failure(failure)),
            if (drafts.isNotEmpty) ...[
              Semantics(
                header: true,
                child: Text(
                  texts.endedDrafts,
                  style: AppTheme.of(context)
                      .text(AppTextSizes.body, weight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 8),
              for (final draft in drafts) ...[
                AppNotice(
                  icon: AppIcon(AppIcons.edit),
                  text: draft,
                  actions: [
                    AppButton(
                      label: texts.copy,
                      onPressed: () => unawaited(
                        Clipboard.setData(ClipboardData(text: draft)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
            ],
          ],
        ),
      ],
    );
  }

  /// Nobody loses their messages by an Enter that was meant for a text.
  Future<void> _askToDelete(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations texts,
  ) async {
    final deletion = ref.read(sessionRenewalProvider.notifier);
    final sure = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: texts.endedAskTitle,
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: texts.endedAskDelete,
            kind: AppButtonKind.danger,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            texts.endedAskText,
            style: AppTheme.of(context).text(AppTextSizes.body),
          ),
        ),
      ),
    );
    if (sure ?? false) await deletion.deleteEnded();
  }
}
