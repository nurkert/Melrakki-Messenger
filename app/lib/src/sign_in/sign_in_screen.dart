// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show AccountFailure, ServerInfo;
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
import '../workplace/kept_chats.dart';
import 'browser_sign_in_controller.dart';
import 'browser_steps.dart';
import 'sign_in_controller.dart';

/// First the server, then what it asks for.
class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _addressFocus = FocusNode();
  final _userFocus = FocusNode();
  final _passwordFocus = FocusNode();

  /// The password can be read on the screen, or there is none.
  bool _isRevealed = false;
  bool _isTyped = false;

  @override
  void initState() {
    super.initState();
    _password.addListener(_onTyped);
  }

  void _onTyped() {
    if (_password.text.isNotEmpty == _isTyped) return;
    setState(() => _isTyped = !_isTyped);
  }

  @override
  void dispose() {
    _password
      ..removeListener(_onTyped)
      ..clear();
    for (final field in [_address, _user, _password]) {
      field.dispose();
    }
    for (final focus in [_addressFocus, _userFocus, _passwordFocus]) {
      focus.dispose();
    }
    super.dispose();
  }

  SignInController get _signIn => ref.read(signInProvider.notifier);

  Future<void> _findServer() async {
    ref.read(browserSignInProvider.notifier).clearProblem();
    await _signIn.findServer(_address.text);
    if (!mounted) return;
    final state = ref.read(signInProvider);
    if (state.server != null) _user.text = state.user;
  }

  void _submit() {
    if (_user.text.trim().isEmpty || _password.text.isEmpty) return;
    unawaited(_signIn.signIn(user: _user.text, password: _password.text));
  }

  /// One page back, whichever is in front.
  void _back() {
    final browser = ref.read(browserSignInProvider);
    if (browser.waiting != null || browser.isBusy) {
      return unawaited(ref.read(browserSignInProvider.notifier).cancel());
    }
    _password.clear();
    ref.read(browserSignInProvider.notifier).clearProblem();
    _signIn.back();
  }

  void _openBrowser(ServerInfo server) {
    final texts = AppLocalizations.of(context);
    unawaited(
      ref.read(browserSignInProvider.notifier).begin(server, returnPage(texts)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(signInProvider);
    final browser = ref.watch(browserSignInProvider);
    final error = state.failure == null ? null : texts.failure(state.failure!);
    final server = state.server;
    // With a wrong address, too, nobody answers.
    final serverError = state.failure == AccountFailure.unreachable
        ? texts.signInUnreachable
        : error;
    final at = server == null
        ? ''
        : texts.signInAt(foreignName(server.address.authority));
    AppSheetPage page(
      String key, {
      required String title,
      required String? text,
      required List<Widget> children,
      AppSheetButton? button,
      List<Widget> below = const [],
      FocusNode? focus,
      bool isShy = false,
    }) => AppSheetPage(
      key: ValueKey(key),
      step: StartPart.account.say(texts),
      scene: startScene(const {
        StartPart.passphrase,
        StartPart.key,
      }, isShy: isShy),
      title: title,
      text: text,
      focus: focus,
      button: button,
      below: below,
      children: children,
    );
    AppSheetPage password(String key) => page(
      key,
      title: texts.signInTitle,
      text: at,
      focus: state.user.isEmpty ? _userFocus : _passwordFocus,
      isShy: _isTyped && !_isRevealed,
      button: AppSheetButton(
        label: texts.signInTitle,
        busy: state.isBusy,
        onPressed: _submit,
      ),
      children: _passwordForm(texts, error),
    );
    return AppSheet(
      // Using an answer cannot be taken back, everything before it can.
      onBack: state.isBusy || browser.isBusy && browser.waiting != null
          ? null
          : _back,
      backCorner: (back) => BackCorner(onPressed: back),
      pages: [
        page(
          'server',
          title: texts.signInTitle,
          text: texts.signInText,
          focus: _addressFocus,
          button: AppSheetButton(
            label: texts.next,
            busy: state.isBusy,
            onPressed: () => unawaited(_findServer()),
          ),
          children: [
            // After a lock or a restart there is no page above this one.
            if (server == null) const BrowserProblem(),
            AppTextField(
              label: texts.signInAddress,
              isLabelInside: true,
              controller: _address,
              focusNode: _addressFocus,
              hint: texts.signInAddressHint,
              error: serverError,
              enabled: !state.isBusy,
              keyboardType: TextInputType.url,
              action: TextInputAction.done,
              onSubmitted: (_) => unawaited(_findServer()),
            ),
          ],
        ),
        if (server != null)
          if (state.offersBrowser)
            page(
              'ways',
              title: texts.signInTitle,
              text: at,
              button: AppSheetButton(
                label: texts.signInBrowser,
                busy: browser.isBusy,
                onPressed: () => _openBrowser(server),
              ),
              below: [
                if (state.offersPassword)
                  SheetWay(
                    texts.signInPasswordInstead,
                    onPressed: browser.isBusy ? null : _signIn.usePassword,
                  ),
              ],
              children: [
                const BrowserProblem(),
                SheetNote(texts.signInBrowserText(Brand.shortName)),
              ],
            )
          else if (state.offersPassword)
            password('only password')
          else
            page(
              'no way',
              title: texts.signInTitle,
              text: at,
              button: AppSheetButton(
                label: texts.signInOther,
                kind: AppButtonKind.secondary,
                onPressed: _back,
              ),
              children: [
                SheetNotice(texts.signInNoWay(Brand.shortName), warns: false),
              ],
            ),
        if (server != null && state.offersBrowser && state.wantsPassword)
          password('password'),
        if (browser.waiting case final waiting?)
          page(
            'browser',
            title: texts.browserTitle,
            text: texts.browserText(
              Brand.shortName,
              foreignName(waiting.page.host),
            ),
            button: AppSheetButton(
              label: browser.isBusy
                  ? texts.browserFinishing
                  : texts.browserAgain,
              kind: AppButtonKind.secondary,
              busy: browser.isBusy,
              onPressed: () => unawaited(
                ref.read(browserSignInProvider.notifier).openAgain(),
              ),
            ),
            below: [
              if (!browser.isBusy) SheetWay(texts.cancel, onPressed: _back),
            ],
            children: [
              if (browser.isBusy)
                Semantics(liveRegion: true, label: texts.browserFinishing)
              else
                const BrowserProblem(),
            ],
          ),
      ],
    );
  }

  List<Widget> _passwordForm(AppLocalizations texts, String? error) => [
    AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
            error: error,
            revealLabel: texts.reveal,
            concealLabel: texts.conceal,
            onReveal: (isRevealed) => setState(() => _isRevealed = isRevealed),
            action: TextInputAction.done,
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
  ];
}

/// The server ended the session. What is left here can be deleted now.
class SessionEndedScreen extends ConsumerWidget {
  const SessionEndedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final (:isBusy, :failure) = ref.watch(sessionRenewalProvider);
    final drafts = ref.watch(draftsProvider).all;
    final user = ref.read(accountProvider).identity?.userId ?? '';
    // On a workplace device everything is gone already.
    final isKept = ref.read(keptChatsProvider) == null;
    return AppSheet(
      onBack: null,
      pages: [
        AppSheetPage(
          key: const ValueKey('ended'),
          scene: asleep,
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
