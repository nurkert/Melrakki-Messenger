// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/link_dialog.dart';
import '../media/avatar_store.dart';
import '../shared/failure_text.dart';
import 'begun_text.dart';
import 'mail_checker.dart';
import 'mail_folders_dialog.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_tidy_dialog.dart';
import 'order_rules_dialog.dart';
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

/// With [checkerOf] at the question who checks the senders of that account.
Future<void> openMailAccounts(
  BuildContext context, {
  String address = '',
  String? checkerOf,
}) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => MailAccountsDialog(address: address, checkerOf: checkerOf),
);

/// What is open beside the list of accounts. [stranger] and [servers] are also for
/// an account that is there already.
enum _Step {
  add,
  stranger,
  servers,
  name,
  signature,
  aliases,
  alias,
  password,
  checker,
  remove,
}

/// The mail accounts of the user: what state they are in, a new one, and the way
/// out of each.
class MailAccountsDialog extends ConsumerStatefulWidget {
  const MailAccountsDialog({super.key, this.address = '', this.checkerOf});

  /// To begin a new account with.
  final String address;

  /// The ID of the account whose question comes first.
  final String? checkerOf;

  @override
  ConsumerState<MailAccountsDialog> createState() => _MailAccountsDialogState();
}

class _MailAccountsDialogState extends ConsumerState<MailAccountsDialog> {
  late final _address = TextEditingController(text: widget.address);
  final _password = TextEditingController();
  final _name = TextEditingController();
  final _signature = TextEditingController();
  final _user = TextEditingController();
  final _alias = TextEditingController();

  /// The other address whose page is open. Without an ID it is a new one.
  OwnMailAddress _opened = const OwnMailAddress(address: '');

  /// Addresses to which mails came and that could be the user's own.
  List<String> _proposed = const [];
  final _incoming = TextEditingController();
  final _outgoing = TextEditingController();
  late final MailDesk _desk = ref.read(mailDeskProvider)!;

  /// What lies on the list of accounts, or on the page of [_shown]. Without an
  /// account there is no list.
  final _steps = <_Step>[];

  /// The account whose page is open.
  String? _shown;
  int _unsent = 0;

  /// A text that was begun for a mail from there.
  bool _hasBegun = false;

  /// What is known about the provider, without asking anybody, and of whom.
  MailProviderHint? _hint;
  String _hintFor = '';
  Timer? _pause;

  /// The servers that were found last, for the fields as they were then.
  MailServersFound? _found;
  (String, String)? _foundFor;

  /// What is going on, in one line. Null while nothing is.
  String? _doing;
  bool _isBusy = false;
  bool _isChecked = false;
  MailFailure? _failure;

  /// Where on a page something is said.
  final _said = GlobalKey();
  final _places = (incoming: GlobalKey(), outgoing: GlobalKey());

  @override
  void initState() {
    super.initState();
    if (_desk.accounts.isEmpty || widget.address.isNotEmpty) {
      _steps.add(_Step.add);
    } else if (widget.checkerOf case final id?) {
      _shown = id;
      _steps.add(_Step.checker);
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
      _signature,
      _user,
      _alias,
      _incoming,
      _outgoing,
    ]) {
      text.dispose();
    }
    super.dispose();
  }

  AppLocalizations get _texts => AppLocalizations.of(context);

  OwnMailAccount? get _account =>
      _desk.accounts.where((one) => one.id == _shown).firstOrNull;

  /// Of the account that is open, or as it was typed.
  String? get _mail => _account?.address ?? mailAddressIn(_address.text);

  static String _domainOf(String address) =>
      foreignName(address.substring(address.lastIndexOf('@') + 1));

  void _look() {
    final address = mailAddressIn(_address.text) ?? '';
    if (address == _hintFor) return;
    _pause?.cancel();
    _hintFor = address;
    if (_hint != null) setState(() => _hint = null);
    if (address.isEmpty) return;
    _pause = Timer(AppDurations.base, () => unawaited(_learn(address)));
  }

  Future<void> _learn(String address) async {
    _hintFor = address;
    try {
      final hint = await _desk.hintFor(address);
      if (mounted && _hintFor == address) setState(() => _hint = hint);
    } on MailException {
      // Said once somebody goes on.
    }
  }

  /// Moves the page so that [place] can be read: with large letters or a keyboard
  /// it can lie below the edge.
  void _show(GlobalKey place) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final context = place.currentContext;
        if (!mounted || context == null || !context.mounted) return;
        final box = context.findRenderObject()!;
        final page = RenderAbstractViewport.maybeOf(box);
        final position = Scrollable.maybeOf(context)?.position;
        if (page == null || position == null) return;
        final begin = page.getOffsetToReveal(box, 0).offset;
        final end = page.getOffsetToReveal(box, 1).offset;
        final now = position.pixels;
        // Of something higher than the page the beginning counts.
        final to = now > begin || end > begin ? begin : max(now, end);
        unawaited(
          position.moveTo(
            to.clamp(position.minScrollExtent, position.maxScrollExtent),
            duration: AppTheme.of(context).duration(AppDurations.base),
          ),
        );
      });

  void _tell(String doing) {
    setState(() => _doing = doing);
    _show(_said);
  }

  /// Says whether [work] went well. What went wrong stands in [_failure].
  Future<bool> _run(Future<void> Function() work) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    try {
      await work();
      return true;
    } on MailException catch (e) {
      if (mounted) {
        setState(() => _failure = e.failure);
        _show(_said);
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _doing = null;
        });
      }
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
    final left = _steps.isEmpty ? null : _steps.removeLast();
    // The password is still needed while the servers are looked at.
    if (left == null) {
      _shown = null;
    } else if (left != _Step.servers && left != _Step.stranger ||
        _shown != null) {
      _password.clear();
    }
  });

  void _edited(String _) {
    if (_isChecked || _failure != null) {
      setState(() {
        _isChecked = false;
        _failure = null;
      });
    }
  }

  // A new account

  /// What others see: as in another account, or as in the chats.
  String get _usualName =>
      _desk.accounts
          .map((one) => one.name.trim())
          .where((name) => name.isNotEmpty)
          .firstOrNull ??
      ref.read(meProvider)?.name.trim() ??
      '';

  void _keepFound(MailServersFound found) {
    _found = found;
    _incoming.text = found.incoming.host;
    _outgoing.text = found.outgoing.host;
    _foundFor = (_incoming.text, _outgoing.text);
  }

  Future<void> _begin() async {
    final address = mailAddressIn(_address.text);
    if (address == null || _password.text.isEmpty) {
      return setState(() => _isChecked = true);
    }
    MailServersFound? found;
    await _run(() async {
      _tell(_texts.mailsLooking(_domainOf(address)));
      found = await _desk.findServers(address);
    });
    if (!mounted) return;
    if (found case final found?) await _goOn(found);
  }

  /// With the servers that were looked for: signs in, or says what is missing.
  Future<void> _goOn(MailServersFound found) async {
    setState(() => _keepFound(found));
    final settings = found.settings;
    if (settings == null) {
      if (found.failure case final failure?) {
        // About the address or the network. The fields would not help.
        setState(() => _failure = failure);
        _show(_said);
      } else if (_steps.last == _Step.servers) {
        _show(
          found.incoming.server == null ? _places.incoming : _places.outgoing,
        );
      }
      if (_steps.last == _Step.add &&
          (found.failure == null ||
              found.failure == MailFailure.unknownSettings)) {
        _go(_Step.servers);
      }
      return;
    }
    if (found.strangers.isNotEmpty) return _go(_Step.stranger);
    await _signIn(settings, {settings.incoming.host, settings.outgoing.host});
  }

  /// [seen] are servers that the user has typed or agreed to.
  Future<void> _signIn(MailSettings settings, Set<String> seen) async {
    final user = _user.text.trim();
    final all = MailSettings(
      incoming: settings.incoming,
      outgoing: settings.outgoing,
      userName: user.isEmpty ? settings.userName : user,
    );
    final isTyped = _steps.contains(_Step.servers);
    final isAgreed = _steps.last == _Step.stranger;
    final confirmed = isTyped || isAgreed ? seen : const <String>{};
    final account = _account;
    final address = _mail;
    if (address == null) return;
    final isDone = await _run(() async {
      _tell(_texts.mailsSigningIn(foreignName(settings.incoming.host)));
      if (account != null) {
        await _desk.changeServers(account.id, all, confirmed: confirmed);
      } else {
        await _desk.addAccount(
          address: address,
          password: _password.text,
          settings: all,
          confirmed: confirmed,
          name: _usualName,
        );
      }
    });
    if (!mounted || !isDone) return;
    if (account == null) TextInput.finishAutofillContext();
    _password.clear();
    setState(_steps.clear);
  }

  /// With what stands in the fields for the servers.
  Future<void> _check() async {
    if (_incoming.text.trim().isEmpty || _outgoing.text.trim().isEmpty) {
      return setState(() => _isChecked = true);
    }
    final typed = (_incoming.text, _outgoing.text);
    // Nobody has changed anything since they were found.
    if (_found case final known?
        when known.settings != null && _foundFor == typed) {
      return _goOn(known);
    }
    MailServersFound? found;
    await _run(() async {
      final address = _mail!;
      _tell(_texts.mailsLooking(_domainOf(address)));
      found = await _desk.findServers(
        address,
        incoming: typed.$1,
        outgoing: typed.$2,
      );
    });
    if (!mounted) return;
    if (found case final found?) await _goOn(found);
  }

  // One that is there

  void _openServers(OwnMailAccount account) {
    final settings = account.settings!;
    MailServerFinding at(MailServer server) =>
        MailServerFinding(host: server.host, server: server);
    _keepFound(
      MailServersFound(
        incoming: at(settings.incoming),
        outgoing: at(settings.outgoing),
        source: MailSettingsSource.remembered,
      ),
    );
    final user = settings.userName ?? '';
    final local = account.address.split('@').first;
    _user.text = [account.address, local].contains(user) ? '' : user;
    _go(_Step.servers);
  }

  Future<void> _renew(OwnMailAccount account) async {
    if (_password.text.isEmpty) return setState(() => _isChecked = true);
    final isDone = await _run(
      () => _desk.renewPassword(account.id, _password.text),
    );
    if (mounted && isDone) _back();
  }

  Future<void> _rename(OwnMailAccount account) async {
    final isDone = await _run(() => _desk.rename(account.id, _name.text));
    if (mounted && isDone) _back();
  }

  Future<void> _sign(OwnMailAccount account) async {
    final isDone = await _run(() => _desk.sign(account.id, _signature.text));
    if (mounted && isDone) _back();
  }

  Future<void> _openAliases(OwnMailAccount account) async {
    _proposed = const [];
    _go(_Step.aliases);
    await _propose(account);
  }

  /// Looks which addresses could be the user's own. Nothing waits for it.
  Future<void> _propose(OwnMailAccount account) async {
    try {
      final found = await _desk.proposedAliases(account.id);
      if (mounted) setState(() => _proposed = found);
    } on MailException {
      // They are only a help.
    }
  }

  void _openAlias(OwnMailAddress alias) {
    _opened = alias;
    _alias.text = alias.address;
    _name.text = alias.name;
    _signature.text = alias.signature;
    _go(_Step.alias);
  }

  Future<void> _saveAlias(OwnMailAccount account) async {
    final address = mailAddressIn(_alias.text);
    if (address == null) return setState(() => _isChecked = true);
    final isDone = await _run(
      () => _desk.saveAlias(
        account.id,
        OwnMailAddress(
          id: _opened.id,
          address: address,
          name: _name.text,
          signature: _signature.text,
        ),
      ),
    );
    if (!mounted || !isDone) return;
    _back();
    await _propose(account);
  }

  Future<void> _removeAlias(OwnMailAccount account) async {
    final isDone = await _run(() => _desk.removeAlias(account.id, _opened.id));
    if (!mounted || !isDone) return;
    _back();
    await _propose(account);
  }

  Future<void> _answer(OwnMailAccount account, CheckerAnswer answer) async {
    final isDone = await _run(
      () => _desk.answerChecker(account.id, account.checker!.server, answer),
    );
    if (!mounted || !isDone) return;
    if (answer == CheckerAnswer.later && widget.checkerOf != null) {
      return Navigator.of(context).pop();
    }
    // The page of the account says what holds now, and where to change it.
    _back();
  }

  Future<void> _askToRemove(OwnMailAccount account) async {
    var unsent = 0;
    await _run(() async => unsent = await _desk.countUnsent(account.id));
    if (!mounted) return;
    _unsent = unsent;
    final store = ref.read(localStoreProvider);
    _hasBegun = store
        .namesWith(mailDraftsOf(account.id))
        .any(
          (name) => begunWords(
            store,
            name.substring(mailDraftName('').length),
          ).isNotEmpty,
        );
    _go(_Step.remove);
  }

  Future<void> _remove(OwnMailAccount account) async {
    final isDone = await _run(() => _desk.removeAccount(account.id));
    if (!mounted || !isDone) return;
    setState(() {
      _steps.clear();
      _shown = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final accounts = ref.watch(mailNowProvider.select((now) => now.accounts));
    final account = accounts.where((one) => one.id == _shown).firstOrNull;
    // The last one leaves the list a moment before everything of it is gone.
    final hasList = accounts.isNotEmpty || _steps.isEmpty || _shown != null;
    final isFirst = hasList
        ? _steps.isEmpty && account == null
        : _steps.length <= 1;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy || isFirst ? null : _back,
      pages: [
        if (hasList) _listPage(texts, accounts),
        if (account != null) _accountPage(texts, account),
        for (final step in _steps)
          ?switch (step) {
            _Step.add => _addPage(texts),
            _Step.stranger => _strangerPage(texts),
            _Step.servers => _serversPage(texts, account),
            _ when account == null => null,
            _Step.name => _namePage(texts, account),
            _Step.signature => _signaturePage(texts, account),
            _Step.aliases => _aliasesPage(texts, account),
            _Step.alias => _aliasPage(texts, account),
            _Step.password => _passwordPage(texts, account),
            _Step.checker when account.checker == null => null,
            _Step.checker => _checkerPage(texts, account),
            _Step.remove => _removePage(texts, account),
          },
      ],
    );
  }

  /// What went wrong on the page of [step], or what is going on there. With the
  /// way out of it, if there is one.
  Widget _state(AppLocalizations texts, _Step? step) {
    if (_steps.lastOrNull != step) return const SizedBox();
    if (_doing case final doing?) {
      final theme = AppTheme.of(context);
      return Padding(
        key: _said,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
        child: Semantics(
          liveRegion: true,
          child: Text(
            doing,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
        ),
      );
    }
    final failure = _failure;
    if (failure == null) return const SizedBox();
    final help = _found?.help ?? _hint?.help;
    return Padding(
      key: _said,
      padding: const EdgeInsets.only(top: 14),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        // Of a search it means that nothing at all can be reached.
        text:
            failure == MailFailure.noConnection &&
                _found?.failure == MailFailure.noConnection
            ? texts.mailFailOffline
            : texts.mailFailure(failure),
        actions: [
          if (help != null && help.isScheme('https'))
            if (failure == MailFailure.appPasswordNeeded)
              _helpButton(texts.mailsAppPasswordOpen, help)
            else if (const {
              MailFailure.imapOff, MailFailure.passwordOrImapOff, //
            }.contains(failure))
              _helpButton(texts.mailsSwitchOn, help),
          if (step != _Step.servers && _isAboutServers(failure))
            AppButton(
              label: texts.mailsByHand,
              onPressed: () => _go(_Step.servers),
            ),
        ],
      ),
    );
  }

  /// Whether other servers could help, once some were looked for.
  bool _isAboutServers(MailFailure failure) =>
      _found != null &&
      !const {
        MailFailure.wrongPassword, MailFailure.appPasswordNeeded, //
        MailFailure.imapOff, MailFailure.passwordOrImapOff,
        MailFailure.tooManyAttempts, MailFailure.alreadyAdded,
        MailFailure.passwordNotTaken, MailFailure.invalidAddress,
        MailFailure.closed,
      }.contains(failure);

  Widget _helpButton(String label, Uri help) => AppButton(
    label: label,
    onPressed: () => unawaited(
      showAppDialog<void>(
        context,
        closeLabel: _texts.close,
        builder: (_) => LinkDialog(address: help),
      ),
    ),
  );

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
        const MailFoldersRow(),
        if (accounts.isNotEmpty) const MailTidyRow(),
        if (accounts.isNotEmpty) const OrderRulesRow(),
        if (accounts.isNotEmpty) const SenderLogosRow(),
      ],
    ),
  );

  /// One account: what state it is in, and what can be done with it.
  AppDialogPage _accountPage(AppLocalizations texts, OwnMailAccount account) {
    final settings = account.settings;
    final needsPassword = const {
      MailFailure.wrongPassword, MailFailure.appPasswordNeeded, //
      MailFailure.passwordOrImapOff, MailFailure.imapOff,
    }.contains(account.problem);
    return AppDialogPage(
      key: const ValueKey('account'),
      title: shownAddress(account.address),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(texts.mailAccountState(account)),
          if (settings != null) ...[
            AppRow(
              icon: AppIcons.lock,
              title: needsPassword
                  ? texts.mailsRenew
                  : texts.mailsChangePassword,
              onPressed: _isBusy
                  ? null
                  : () {
                      unawaited(_learn(account.address));
                      _go(_Step.password);
                    },
            ),
            AppRow(
              icon: AppIcons.person,
              title: texts.mailsNameField,
              text: account.name.trim().isEmpty
                  ? texts.mailsNameNone
                  : foreignName(account.name),
              onPressed: _isBusy
                  ? null
                  : () {
                      _name.text = account.name;
                      _go(_Step.name);
                    },
            ),
            AppRow(
              icon: AppIcons.edit,
              title: texts.mailSignature,
              text: account.signature.isEmpty
                  ? texts.mailSignatureNone
                  : foreignName(account.signature.split('\n').first),
              onPressed: _isBusy
                  ? null
                  : () {
                      _signature.text = account.signature;
                      _go(_Step.signature);
                    },
            ),
            AppRow(
              icon: AppIcons.mail,
              title: texts.mailAliases,
              text: account.aliases.isEmpty
                  ? texts.mailAliasesNone
                  : account.aliases
                        .map((one) => shownAddress(one.address))
                        .join(', '),
              onPressed: _isBusy
                  ? null
                  : () => unawaited(_openAliases(account)),
            ),
            AppRow(
              icon: AppIcons.globe,
              title: texts.mailsServers,
              text: {
                settings.incoming.host, settings.outgoing.host, //
              }.map(foreignName).join(', '),
              onPressed: _isBusy ? null : () => _openServers(account),
            ),
            if (account.checker case final checker?)
              AppRow(
                icon: AppIcons.shield,
                title: texts.mailChecker,
                text: checker.isTrusted
                    ? foreignName(checker.server)
                    : checker.asks
                    ? texts.mailCheckerOpen
                    : texts.mailCheckerNone,
                onPressed: _isBusy ? null : () => _go(_Step.checker),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: AppSwitchRow(
                label: texts.mailKeys,
                hint: texts.mailKeysText,
                value: account.asksForKeys,
                onChanged: _isBusy
                    ? null
                    : (isOn) => unawaited(
                        _run(() => _desk.askForKeys(account.id, isOn: isOn)),
                      ),
              ),
            ),
          ],
          AppRow(
            icon: AppIcons.trash,
            title: texts.mailsRemove,
            warns: true,
            onPressed: _isBusy ? null : () => unawaited(_askToRemove(account)),
          ),
          _state(texts, null),
        ],
      ),
    );
  }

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
    onChanged: _edited,
    onSubmitted: (_) => onDone(),
  );

  /// What is worth knowing before anybody is asked.
  Widget? _hintNotice(AppLocalizations texts) {
    final hint = _hint;
    final help = hint?.help;
    if (hint == null) return null;
    if (hint.didYouMean case final meant?) {
      return AppNotice(
        icon: AppIcon(AppIcons.info),
        isNews: true,
        text: texts.mailsDidYouMean(shownAddress(meant)),
        actions: [
          AppButton(
            label: texts.mailsUse(shownAddress(meant)),
            onPressed: _isBusy ? null : () => _address.text = meant,
          ),
        ],
      );
    }
    if (!hint.takesPassword) {
      return AppNotice(
        icon: AppIcon(AppIcons.info),
        text: texts.mailFailNoPassword,
      );
    }
    return hint.needsAppPassword
        ? AppNotice(
            icon: AppIcon(AppIcons.info),
            text: texts.mailsAppPassword(_domainOf(_hintFor)),
            actions: [
              if (help != null && help.isScheme('https'))
                _helpButton(texts.mailsAppPasswordOpen, help),
            ],
          )
        : null;
  }

  AppDialogPage _addPage(AppLocalizations texts) {
    final notice = _hintNotice(texts);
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
              error: _isChecked && mailAddressIn(_address.text) == null
                  ? texts.mailFailAddress
                  : null,
              autofocus: widget.address.isEmpty,
              enabled: !_isBusy,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              onChanged: (text) {
                // The servers of another address say nothing here.
                _found = null;
                _edited(text);
              },
            ),
            if (notice != null) ...[const SizedBox(height: 12), notice],
            const SizedBox(height: 16),
            _passwordField(
              texts,
              autofocus: widget.address.isNotEmpty,
              onDone: () => unawaited(_begin()),
            ),
            _state(texts, _Step.add),
          ],
        ),
      ),
    );
  }

  /// Servers of somebody else that only the name server has named.
  AppDialogPage _strangerPage(AppLocalizations texts) {
    final found = _found;
    final hosts = [...?found?.strangers.map(foreignName)];
    return AppDialogPage(
      key: const ValueKey('stranger'),
      title: texts.mailsStrangerTitle,
      actions: [
        if (!_steps.contains(_Step.servers))
          AppButton(
            label: texts.mailsByHand,
            onPressed: _isBusy ? null : () => _go(_Step.servers),
          ),
        AppButton(
          label: texts.mailsStrangerYes,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () {
            if (found?.settings case final settings?) {
              unawaited(
                _signIn(settings, {
                  settings.incoming.host,
                  settings.outgoing.host,
                }),
              );
            }
          },
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(
            texts.mailsStrangerText(
              _domainOf(_mail ?? ''),
              hosts.length == 2
                  ? texts.mailsStrangerAnd(hosts.first, hosts.last)
                  : hosts.join(', '),
            ),
          ),
          _state(texts, _Step.stranger),
        ],
      ),
    );
  }

  Widget _serverField(
    AppLocalizations texts,
    String label,
    TextEditingController controller,
    String example, {
    required MailServerFinding? finding,
    required bool isSame,
    required GlobalKey place,
  }) {
    final now = isSame ? finding : null;
    final isEmpty = controller.text.trim().isEmpty;
    final meant = now?.didYouMean;
    return Column(
      key: place,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppTextField(
          label: label,
          controller: controller,
          hint: switch (now?.server) {
            null => texts.mailsServerName(example),
            final server => texts.mailsServerFound('${server.port}'),
          },
          error: _isChecked && isEmpty
              ? texts.mailsServerEmpty
              : now == null
              ? null
              : texts.mailServerProblem(now),
          enabled: !_isBusy,
          keyboardType: TextInputType.url,
          onChanged: (text) {
            _edited(text);
            // What is said about the former name goes.
            setState(() {});
          },
        ),
        if (meant != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 0, 0),
            child: AppButton(
              label: texts.mailsUse(foreignName(meant)),
              onPressed: _isBusy
                  ? null
                  : () => setState(() => controller.text = meant),
            ),
          ),
      ],
    );
  }

  AppDialogPage _serversPage(AppLocalizations texts, OwnMailAccount? account) {
    final found = _found;
    final isMissing =
        account == null && found != null && found.settings == null;
    return AppDialogPage(
      key: const ValueKey('servers'),
      title: texts.mailsServers,
      actions: [
        AppButton(
          label: account == null ? texts.mailsConnect : texts.save,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_check()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _words(isMissing ? texts.mailsNotFoundText : texts.mailsServersText),
          _serverField(
            texts,
            texts.mailsIncoming,
            _incoming,
            'imap.example.org',
            finding: found?.incoming,
            isSame: _foundFor?.$1 == _incoming.text,
            place: _places.incoming,
          ),
          const SizedBox(height: 16),
          _serverField(
            texts,
            texts.mailsOutgoing,
            _outgoing,
            'smtp.example.org',
            finding: found?.outgoing,
            isSame: _foundFor?.$2 == _outgoing.text,
            place: _places.outgoing,
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailsUser,
            controller: _user,
            hint: texts.mailsUserHint,
            enabled: !_isBusy,
            action: TextInputAction.done,
            onChanged: _edited,
            onSubmitted: (_) => unawaited(_check()),
          ),
          _state(texts, _Step.servers),
        ],
      ),
    );
  }

  AppDialogPage _namePage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('name'),
        title: texts.mailsNameField,
        actions: [
          AppButton(
            label: texts.save,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_rename(account)),
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTextField(
              label: texts.mailsNameField,
              controller: _name,
              hint: texts.mailsNameHint,
              autofocus: true,
              enabled: !_isBusy,
              capitalization: TextCapitalization.words,
              action: TextInputAction.done,
              onChanged: _edited,
              onSubmitted: (_) => unawaited(_rename(account)),
            ),
            _state(texts, _Step.name),
          ],
        ),
      );

  AppDialogPage _signaturePage(
    AppLocalizations texts,
    OwnMailAccount account,
  ) => AppDialogPage(
    key: const ValueKey('signature'),
    title: texts.mailSignature,
    actions: [
      AppButton(
        label: texts.save,
        kind: AppButtonKind.primary,
        busy: _isBusy,
        onPressed: () => unawaited(_sign(account)),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          label: texts.mailSignature,
          controller: _signature,
          hint: texts.mailSignatureHint,
          autofocus: true,
          enabled: !_isBusy,
          maxLines: 6,
          capitalization: TextCapitalization.sentences,
          onChanged: _edited,
        ),
        _state(texts, _Step.signature),
      ],
    ),
  );

  AppDialogPage _aliasesPage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('aliases'),
        title: texts.mailAliases,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _words(texts.mailAliasesText),
            for (final alias in account.aliases)
              AppRow(
                icon: AppIcons.mail,
                title: shownAddress(alias.address),
                text: alias.name.isEmpty ? null : foreignName(alias.name),
                onPressed: () => _openAlias(alias),
              ),
            AppRow(
              icon: AppIcons.plus,
              title: texts.mailAliasAdd,
              onPressed: () =>
                  _openAlias(OwnMailAddress(address: '', name: account.name)),
            ),
            if (_proposed.isNotEmpty) ...[
              const SizedBox(height: 12),
              AppSectionLabel(texts.mailAliasFound),
              _words(texts.mailAliasFoundText),
              for (final address in _proposed)
                AppRow(
                  icon: AppIcons.plus,
                  title: shownAddress(address),
                  onPressed: () => _openAlias(
                    OwnMailAddress(address: address, name: account.name),
                  ),
                ),
            ],
          ],
        ),
      );

  AppDialogPage _aliasPage(AppLocalizations texts, OwnMailAccount account) {
    final isNew = _opened.id.isEmpty;
    return AppDialogPage(
      key: const ValueKey('alias'),
      title: isNew ? texts.mailAliasAdd : shownAddress(_opened.address),
      actions: [
        AppButton(
          label: texts.save,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(_saveAlias(account)),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: texts.mailField,
            controller: _alias,
            placeholder: 'shop@example.org',
            hint: texts.mailAliasHint,
            error: _isChecked && mailAddressIn(_alias.text) == null
                ? texts.mailFailAddress
                : null,
            autofocus: _opened.address.isEmpty,
            enabled: !_isBusy,
            keyboardType: TextInputType.emailAddress,
            onChanged: _edited,
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailsNameField,
            controller: _name,
            enabled: !_isBusy,
            capitalization: TextCapitalization.words,
            onChanged: _edited,
          ),
          const SizedBox(height: 16),
          AppTextField(
            label: texts.mailSignature,
            controller: _signature,
            hint: texts.mailAliasSignatureHint,
            enabled: !_isBusy,
            maxLines: 6,
            capitalization: TextCapitalization.sentences,
            onChanged: _edited,
          ),
          if (!isNew) ...[
            const SizedBox(height: 12),
            AppRow(
              icon: AppIcons.trash,
              title: texts.mailAliasRemove,
              warns: true,
              leads: false,
              onPressed: _isBusy
                  ? null
                  : () => unawaited(_removeAlias(account)),
            ),
          ],
          _state(texts, _Step.alias),
        ],
      ),
    );
  }

  AppDialogPage _passwordPage(AppLocalizations texts, OwnMailAccount account) =>
      AppDialogPage(
        key: const ValueKey('password'),
        title: texts.mailsChangePassword,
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
              _state(texts, _Step.password),
            ],
          ),
        ),
      );

  AppDialogPage _checkerPage(AppLocalizations texts, OwnMailAccount account) {
    final checker = account.checker!;
    AppButton button(
      String label,
      CheckerAnswer answer, {
      AppButtonKind kind = AppButtonKind.secondary,
    }) => AppButton(
      label: label,
      kind: kind,
      onPressed: _isBusy ? null : () => unawaited(_answer(account, answer)),
    );
    return AppDialogPage(
      key: const ValueKey('checker'),
      title: texts.mailChecker,
      actions: checker.isTrusted
          ? [button(texts.mailCheckerStop, CheckerAnswer.no)]
          : [
              if (checker.asks) ...[
                button(
                  texts.mailCheckerLater,
                  CheckerAnswer.later,
                  kind: AppButtonKind.quiet,
                ),
                button(texts.mailCheckerNo, CheckerAnswer.no),
              ],
              button(
                texts.mailCheckerYes,
                CheckerAnswer.yes,
                // With a name of somebody else the app does not know what is
                // right.
                kind: checker.isOfProvider
                    ? AppButtonKind.primary
                    : AppButtonKind.secondary,
              ),
            ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [MailCheckerText(account), _state(texts, _Step.checker)],
      ),
    );
  }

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
            if (_hasBegun) _words(texts.mailsRemoveBegun),
            _state(texts, _Step.remove),
          ],
        ),
      );
}
