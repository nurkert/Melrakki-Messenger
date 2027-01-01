// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../home/link_dialog.dart';
import '../shared/failure_text.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_tidy_dialog.dart';
import 'sender_logos.dart';

/// The way to the mail accounts, in the dialog for the own account. Not there
/// where the app has no mail.
class MailRow extends ConsumerWidget {
  const MailRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(mailDeskProvider) == null) return const SizedBox();
    final texts = AppLocalizations.of(context);
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    return AppRow(
      icon: AppIcons.mail,
      title: accounts.isEmpty ? texts.mailsAdd : texts.mailsTitle,
      value: accounts.length > 1 ? '${accounts.length}' : null,
      text: accounts.length == 1 ? shownAddress(accounts.single.address) : null,
      warns: accounts.any((one) => one.state == MailAccountState.stopped),
      onPressed: () => unawaited(openMailAccounts(context)),
    );
  }
}

Future<void> openMailAccounts(BuildContext context, {String address = ''}) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => MailAccountsDialog(address: address),
    );

enum _Step { add, unknown, servers }

/// The mail accounts of the user: what state they are in, a new one, and the way
/// out of each.
class MailAccountsDialog extends ConsumerStatefulWidget {
  const MailAccountsDialog({super.key, this.address = ''});

  /// To begin a new account with.
  final String address;

  @override
  ConsumerState<MailAccountsDialog> createState() => _MailAccountsDialogState();
}

class _MailAccountsDialogState extends ConsumerState<MailAccountsDialog> {
  late final _address = TextEditingController(text: widget.address);
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _user = TextEditingController();
  final _incoming = TextEditingController();
  final _outgoing = TextEditingController();
  late final MailDesk _desk = ref.read(mailDeskProvider)!;

  /// What lies on the list of accounts. Without an account there is no list.
  final _steps = <_Step>[];

  /// The account whose password is asked for again, or that is to be removed.
  OwnMailAccount? _renewing, _removing;

  /// The account whose page is open.
  String? _shown;
  int _unsent = 0;

  /// What is known about the address that was typed, without asking anybody.
  MailSettingsProposal? _known;
  String _knownFor = '';
  Timer? _pause;
  bool _isBusy = false;
  bool _isChecked = false;
  MailFailure? _failure;

  @override
  void initState() {
    super.initState();
    if (_desk.accounts.isEmpty || widget.address.isNotEmpty) {
      _steps.add(_Step.add);
    }
    _address.addListener(_look);
    if (widget.address.isNotEmpty) _look();
  }

  @override
  void dispose() {
    _pause?.cancel();
    _password.clear();
    for (final text in [
      _address,
      _password,
      _name,
      _user,
      _incoming,
      _outgoing,
    ]) {
      text.dispose();
    }
    super.dispose();
  }

  String? get _typed => mailAddressIn(_address.text);

  void _look() {
    final address = _typed ?? '';
    if (address == _knownFor) return;
    _knownFor = address;
    if (_known != null) setState(() => _known = null);
    _pause?.cancel();
    if (address.isEmpty) return;
    _pause = Timer(AppDurations.base, () async {
      try {
        final found = await _desk.proposeSettings(address);
        if (!mounted || _knownFor != address) return;
        setState(
          () => _known = found
              .where((one) => one.source == MailSettingsSource.builtIn)
              .firstOrNull,
        );
      } on MailException {
        // Said once somebody goes on.
      }
    });
  }

  Future<T?> _run<T>(Future<T> Function() work) async {
    if (_isBusy) return null;
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    try {
      return await work();
    } on MailException catch (e) {
      if (mounted) setState(() => _failure = e.failure);
      return null;
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _go(_Step step) => setState(() {
    _steps.add(step);
    _isChecked = false;
    _failure = null;
  });

  void _back() => setState(() {
    _failure = null;
    _isChecked = false;
    _password.clear();
    if (_renewing != null || _removing != null) {
      _renewing = _removing = null;
    } else if (_shown != null && _steps.isEmpty) {
      _shown = null;
    } else {
      _steps.removeLast();
    }
  });

  static String _written(MailServer server) => '${server.host}:${server.port}';

  /// Implicit TLS, but where a port is known for the other way.
  static MailServer? _serverIn(String text) {
    final parts = text.trim().split(':');
    final port = parts.length == 2 ? int.tryParse(parts.last) : null;
    if (port == null) return null;
    try {
      return MailServer(
        host: parts.first,
        port: port,
        security: const {143, 587, 25, 2525}.contains(port)
            ? TransportSecurity.startTls
            : TransportSecurity.tls,
      );
    } on AccountException {
      return null;
    }
  }

  MailSettings? get _settings {
    final (incoming, outgoing) = (
      _serverIn(_incoming.text),
      _serverIn(_outgoing.text),
    );
    final user = _user.text.trim();
    return incoming == null || outgoing == null || user.isEmpty
        ? null
        : MailSettings(userName: user, incoming: incoming, outgoing: outgoing);
  }

  void _fill(MailSettings settings) {
    _user.text = settings.userName;
    _incoming.text = _written(settings.incoming);
    _outgoing.text = _written(settings.outgoing);
  }

  Future<void> _begin() async {
    final address = _typed;
    if (address == null || _password.text.isEmpty) {
      return setState(() => _isChecked = true);
    }
    final found = await _run(() => _desk.proposeSettings(address));
    if (!mounted || found == null) return;
    final known = found
        .where((one) => one.source == MailSettingsSource.builtIn)
        .firstOrNull;
    if (known != null) return _add(known.settings);
    final guess = found.firstOrNull?.settings;
    if (guess != null) {
      _fill(guess);
    } else if (_user.text.isEmpty) {
      _user.text = address;
    }
    _go(_Step.unknown);
  }

  Future<void> _ask() async {
    final address = _typed!;
    final found = await _run(
      () => _desk.proposeSettings(address, asksProvider: true),
    );
    if (!mounted || found == null) return;
    final best = found.firstOrNull;
    if (best == null) {
      return setState(() => _failure = MailFailure.unknownSettings);
    }
    _fill(best.settings);
    _go(_Step.servers);
  }

  Future<void> _add(MailSettings settings) async {
    final added = await _run(
      () => _desk.addAccount(
        address: _typed!,
        password: _password.text,
        settings: settings,
        name: _name.text.trim(),
      ),
    );
    if (!mounted || added == null) return;
    TextInput.finishAutofillContext();
    _password.clear();
    setState(_steps.clear);
  }

  Future<void> _renew(OwnMailAccount account) async {
    if (_password.text.isEmpty) return;
    var isDone = false;
    await _run(() async {
      await _desk.renewPassword(account.id, _password.text);
      isDone = true;
    });
    if (mounted && isDone) _back();
  }

  Future<void> _askToRemove(OwnMailAccount account) async {
    final unsent = await _run(() => _desk.countUnsent(account.id));
    if (!mounted) return;
    setState(() {
      _removing = account;
      _unsent = unsent ?? 0;
    });
  }

  Future<void> _remove(OwnMailAccount account) async {
    var isDone = false;
    await _run(() async {
      await _desk.removeAccount(account.id);
      isDone = true;
    });
    if (!mounted || !isDone) return;
    setState(() {
      _removing = null;
      _shown = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    final hasList = accounts.isNotEmpty || _steps.isEmpty;
    final isFirst = !hasList && _steps.length <= 1;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy || isFirst ? null : _back,
      pages: [
        if (hasList) _listPage(texts, accounts),
        for (final account in accounts)
          if (account.id == _shown) _accountPage(texts, account),
        for (final step in _steps)
          switch (step) {
            _Step.add => _addPage(texts),
            _Step.unknown => _unknownPage(texts),
            _Step.servers => _serversPage(texts),
          },
        if (_renewing case final account?) _renewPage(texts, account),
        if (_removing case final account?) _removePage(texts, account),
      ],
    );
  }

  Widget _problem(AppLocalizations texts) => switch (_failure) {
    null => const SizedBox(),
    final failure => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: texts.mailFailure(failure),
      ),
    ),
  };

  Widget _words(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
    child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
  );

  AppDialogPage _listPage(
    AppLocalizations texts,
    List<OwnMailAccount> accounts,
  ) => AppDialogPage(
    key: const ValueKey('accounts'),
    title: texts.mailsTitle,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (accounts.isEmpty) _words(texts.mailsNone),
        for (final account in accounts)
          AppRow(
            icon: account.state == MailAccountState.stopped
                ? AppIcons.warning
                : AppIcons.mail,
            title: shownAddress(account.address),
            text: texts.mailAccountState(account),
            warns: account.state == MailAccountState.stopped,
            onPressed: () => setState(() {
              _failure = null;
              _shown = account.id;
            }),
          ),
        AppRow(
          icon: AppIcons.plus,
          title: texts.mailsAdd,
          onPressed: () => _go(_Step.add),
        ),
        if (accounts.isNotEmpty) const MailTidyRow(),
        if (accounts.isNotEmpty) const SenderLogosRow(),
      ],
    ),
  );

  /// One account: what state it is in, and what can be done with it.
  AppDialogPage _accountPage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('account'),
        title: shownAddress(account.address),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _words(texts.mailAccountState(account)),
            if (account.state == MailAccountState.stopped)
              AppRow(
                icon: AppIcons.lock,
                title: texts.mailsRenew,
                onPressed: _isBusy
                    ? null
                    : () => setState(() {
                        _failure = null;
                        _renewing = account;
                      }),
              ),
            AppRow(
              icon: AppIcons.trash,
              title: texts.mailsRemove,
              warns: true,
              onPressed: _isBusy
                  ? null
                  : () => unawaited(_askToRemove(account)),
            ),
            if (_removing == null && _renewing == null) _problem(texts),
          ],
        ),
      );

  Widget _passwordField(
    AppLocalizations texts, {
    required VoidCallback onDone,
    bool autofocus = false,
  }) => AppTextField(
    label: texts.mailsPassword,
    controller: _password,
    hint: texts.mailsPasswordHint,
    error: _isChecked && _password.text.isEmpty
        ? texts.mailsPasswordMissing
        : null,
    revealLabel: texts.reveal,
    concealLabel: texts.conceal,
    autofocus: autofocus,
    enabled: !_isBusy,
    action: TextInputAction.done,
    autofillHints: const [AutofillHints.password],
    onChanged: (_) {
      if (_isChecked || _failure != null) {
        setState(() {
          _isChecked = false;
          _failure = null;
        });
      }
    },
    onSubmitted: (_) => onDone(),
  );

  AppDialogPage _addPage(AppLocalizations texts) {
    final known = _known;
    final help = known?.help;
    return AppDialogPage(
      key: const ValueKey('add'),
      title: texts.mailsAdd,
      actions: [
        AppButton(
          label: texts.mailsConnect,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_begin()),
        ),
      ],
      child: AppSecretGroup(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTextField(
              label: texts.mailField,
              controller: _address,
              placeholder: 'anna@example.org',
              error: _isChecked && _typed == null
                  ? texts.mailFailAddress
                  : null,
              autofocus: widget.address.isEmpty,
              enabled: !_isBusy,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onChanged: (_) {
                if (_isChecked) setState(() => _isChecked = false);
              },
            ),
            if (known != null && known.needsAppPassword) ...[
              const SizedBox(height: 12),
              AppNotice(
                icon: AppIcon(AppIcons.info),
                text: texts.mailsAppPassword(
                  foreignName(_knownFor.substring(_knownFor.indexOf('@') + 1)),
                ),
                actions: [
                  if (help != null && help.isScheme('https'))
                    AppButton(
                      label: texts.mailsAppPasswordOpen,
                      onPressed: () => unawaited(
                        showAppDialog<void>(
                          context,
                          closeLabel: texts.close,
                          builder: (_) => LinkDialog(address: help),
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            _passwordField(
              texts,
              autofocus: widget.address.isNotEmpty,
              onDone: () => unawaited(_begin()),
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: texts.mailsNameField,
              controller: _name,
              enabled: !_isBusy,
              capitalization: TextCapitalization.words,
              action: TextInputAction.done,
              onSubmitted: (_) => unawaited(_begin()),
            ),
            if (_steps.lastOrNull == _Step.add) _problem(texts),
          ],
        ),
      ),
    );
  }

  AppDialogPage _unknownPage(AppLocalizations texts) {
    final address = _typed ?? '';
    final domain = foreignName(address.substring(address.indexOf('@') + 1));
    return AppDialogPage(
      key: const ValueKey('unknown'),
      title: texts.mailsUnknownTitle,
      actions: [
        AppButton(
          label: texts.mailsByHand,
          onPressed: _isBusy ? null : () => _go(_Step.servers),
        ),
        AppButton(
          label: texts.mailsAsk(domain),
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_ask()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(texts.mailsUnknownText(domain)),
          if (_steps.lastOrNull == _Step.unknown) _problem(texts),
        ],
      ),
    );
  }

  AppDialogPage _serversPage(AppLocalizations texts) {
    void connect() {
      final settings = _settings;
      settings == null
          ? setState(() => _isChecked = true)
          : unawaited(_add(settings));
    }

    Widget server(
      String label,
      TextEditingController controller,
      String example, {
      TextInputAction action = TextInputAction.next,
    }) => AppTextField(
      label: label,
      controller: controller,
      hint: texts.mailsServerHint(example),
      error: _isChecked && _serverIn(controller.text) == null
          ? texts.mailsServerWrong
          : null,
      enabled: !_isBusy,
      keyboardType: TextInputType.url,
      action: action,
      onChanged: (_) {
        if (_isChecked) setState(() => _isChecked = false);
      },
      onSubmitted: action == TextInputAction.done ? (_) => connect() : null,
    );
    return AppDialogPage(
      key: const ValueKey('servers'),
      title: texts.mailsUnknownTitle,
      actions: [
        AppButton(
          label: texts.mailsConnect,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: connect,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(texts.mailsConfirmText),
          server(texts.mailsIncoming, _incoming, 'imap.example.org:993'),
          const SizedBox(height: 16),
          server(texts.mailsOutgoing, _outgoing, 'smtp.example.org:465'),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailsUser,
            controller: _user,
            error: _isChecked && _user.text.trim().isEmpty
                ? texts.mailsUserMissing
                : null,
            enabled: !_isBusy,
            action: TextInputAction.done,
            onSubmitted: (_) => connect(),
          ),
          _problem(texts),
        ],
      ),
    );
  }

  AppDialogPage _renewPage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('renew'),
        title: texts.mailsRenew,
        actions: [
          AppButton(
            label: texts.mailsConnect,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_renew(account)),
          ),
        ],
        child: AppSecretGroup(
          account: account.address,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _words(shownAddress(account.address)),
              _passwordField(
                texts,
                autofocus: true,
                onDone: () => unawaited(_renew(account)),
              ),
              _problem(texts),
            ],
          ),
        ),
      );

  AppDialogPage _removePage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('remove'),
        title: texts.mailsRemoveTitle(shownAddress(account.address)),
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: _isBusy ? null : _back,
          ),
          AppButton(
            label: texts.mailsRemove,
            kind: AppButtonKind.danger,
            busy: _isBusy,
            onPressed: () => unawaited(_remove(account)),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _words(texts.mailsRemoveText),
            if (_unsent > 0)
              AppNotice(
                icon: AppIcon(AppIcons.warning),
                tone: AppNoticeTone.warning,
                text: texts.mailsRemoveUnsent(_unsent),
              ),
            _problem(texts),
          ],
        ),
      );
}
