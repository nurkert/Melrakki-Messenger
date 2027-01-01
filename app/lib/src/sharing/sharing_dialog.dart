// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../identity/recovery_key_field.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import 'sharing_providers.dart';

extension SharingTexts on AppLocalizations {
  /// For the line in the settings.
  String sharingShort(SharingState state) => switch (state) {
    SharingState.unknown => sharingUnknown,
    SharingState.notConfirmed ||
    SharingState.off ||
    SharingState.offEverywhere => noticesOff,
    SharingState.needsKey => sharingShortKey,
    SharingState.waitingForDevice => sharingShortWaiting,
    SharingState.active => sharingOn,
  };

  /// What is so now, and what follows from it.
  (String title, String text) sharingState(
    BuildContext context,
    SharingStatus status, {
    required bool isOffline,
  }) => switch (status.state) {
    SharingState.unknown => (sharingUnknown, sharingUnknownText),
    SharingState.notConfirmed => (sharingUnconfirmed, sharingUnconfirmedText),
    SharingState.off => (sharingOff, sharingOffText),
    SharingState.offEverywhere => (
      sharingOffEverywhere,
      sharingOffEverywhereText,
    ),
    SharingState.needsKey => (sharingNeedsKey, sharingNeedsKeyText),
    SharingState.waitingForDevice => (
      sharingWaiting,
      sharingWaitingText(Brand.shortName),
    ),
    SharingState.active => (
      sharingOn,
      isOffline
          ? sharingOffline
          : switch (status.lastDone) {
              null => sharingFirst,
              final time => sharingSince(moment(context, time, clockTime())),
            },
    ),
  };

  String sharedKinds(Set<SharedKind> kinds) {
    final names = [
      for (final kind in SharedKind.values)
        if (kinds.contains(kind))
          switch (kind) {
            SharedKind.drafts => sharedDrafts,
            SharedKind.pins => pinnedChats,
            SharedKind.shortcuts => sharedShortcuts,
            SharedKind.services => sharedServices,
            SharedKind.people => sharedPeople,
            SharedKind.names => sharedNames,
          },
    ];
    final last = names.removeLast();
    return names.isEmpty ? last : sharingKinds(names.join(', '), last);
  }
}

/// The line in the settings. Without anything to share there is none.
class SharingRow extends ConsumerWidget {
  const SharingRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sharingProvider.select((status) => status?.state));
    if (state == null) return const SizedBox();
    final texts = AppLocalizations.of(context);
    return AppRow(
      icon: AppIcons.devices,
      title: texts.sharingTitle,
      value: texts.sharingShort(state),
      onPressed: () => unawaited(
        showAppDialog<void>(
          context,
          closeLabel: texts.close,
          builder: (_) => const SharingDialog(),
        ),
      ),
    );
  }
}

enum _Page { overview, key, stop }

/// What the user's devices share, how it stands, and the ways to begin and to
/// stop.
class SharingDialog extends ConsumerStatefulWidget {
  const SharingDialog({super.key});

  @override
  ConsumerState<SharingDialog> createState() => _SharingDialogState();
}

class _SharingDialogState extends ConsumerState<SharingDialog> {
  final _key = TextEditingController();
  var _page = _Page.overview;
  bool _isBusy = false;
  AccountFailure? _failure;

  /// Chosen on [_Page.stop], but not done yet.
  bool? _stopsEverywhere;

  @override
  void dispose() {
    _key
      ..clear()
      ..dispose();
    super.dispose();
  }

  void _go(_Page page) => setState(() {
    _key.clear();
    _stopsEverywhere = null;
    _failure = null;
    _page = page;
  });

  Future<AccountFailure?> _run(
    Future<void> Function(StateSharing sharing) action,
  ) async {
    final sharing = ref.read(accountProvider).sharing;
    if (_isBusy || sharing == null) return AccountFailure.wrongState;
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await failureIn(() => action(sharing));
    if (mounted) {
      setState(() {
        _isBusy = false;
        _failure = failure;
      });
    }
    return failure;
  }

  Future<void> _turnOn() async {
    final failure = await _run((sharing) => sharing.turnOn());
    // Nobody else has the key.
    if (mounted && failure == AccountFailure.wrongState) _go(_Page.key);
  }

  Future<void> _useKey() async {
    final key = _key.text;
    if (key.trim().isEmpty) return;
    final failure = await _run((sharing) => sharing.turnOn(recoveryKey: key));
    if (mounted && failure == null) _go(_Page.overview);
  }

  Future<void> _stop() async {
    final everywhere = _stopsEverywhere;
    if (everywhere == null) return;
    final failure = await _run(
      (sharing) => sharing.turnOff(everywhere: everywhere),
    );
    if (mounted && failure == null) _go(_Page.overview);
  }

  void _confirmDevice() {
    final page = ref.read(identityPageProvider.notifier);
    Navigator.of(context).popUntil((route) => route.isFirst);
    page.open();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // The session has ended, and there is nothing left to say here.
    ref.listen(sharingProvider, (_, status) {
      if (status != null) return;
      if (ModalRoute.of(context) case final route? when route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
    final status = ref.watch(sharingProvider) ?? const SharingStatus();
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : () => _go(_Page.overview),
      pages: [
        _overview(texts, status),
        if (_page == _Page.key) _keyPage(texts),
        if (_page == _Page.stop) _stopPage(texts),
      ],
    );
  }

  Widget _words(String text) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }

  Widget _notice(
    String title,
    String text, {
    List<Widget> actions = const [],
  }) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: AppNotice(
      icon: AppIcon(AppIcons.info),
      title: title,
      text: text,
      actions: actions,
    ),
  );

  Widget _problem(AccountFailure failure) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: AppLocalizations.of(context).failure(failure),
    ),
  );

  AppDialogPage _overview(AppLocalizations texts, SharingStatus status) {
    final state = status.state;
    final (title, text) = texts.sharingState(
      context,
      status,
      isOffline: ref.watch(accountStateProvider) != AccountState.online,
    );
    final useKey = AppButton(
      label: texts.sharingUseKey,
      onPressed: _isBusy ? null : () => _go(_Page.key),
    );
    final appName = Brand.shortName;
    return AppDialogPage(
      key: const ValueKey('sharing'),
      title: texts.sharingTitle,
      actions: [
        if (state == SharingState.active ||
            state == SharingState.waitingForDevice)
          AppButton(
            label: texts.sharingStop,
            onPressed: _isBusy ? null : () => _go(_Page.stop),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppNotice(
            icon: AppIcon(switch (state) {
              SharingState.active => AppIcons.check,
              SharingState.waitingForDevice ||
              SharingState.unknown => AppIcons.clock,
              _ => AppIcons.info,
            }),
            title: title,
            text: text,
            actions: switch (state) {
              SharingState.notConfirmed => [
                AppButton(
                  label: texts.identityNoteOpen,
                  onPressed: _confirmDevice,
                ),
              ],
              SharingState.off => [
                AppButton(
                  label: texts.sharingTurnOn,
                  busy: _isBusy,
                  onPressed: () => unawaited(_turnOn()),
                ),
              ],
              SharingState.offEverywhere ||
              SharingState.needsKey ||
              SharingState.waitingForDevice => [useKey],
              SharingState.unknown || SharingState.active => const [],
            },
          ),
          if (state == SharingState.active) ...[
            if (!status.isRecoverable)
              _notice(
                texts.sharingNewKey,
                texts.sharingNewKeyText,
                actions: [useKey],
              ),
            if (status.newer.isNotEmpty)
              _notice(
                texts.sharingNewer,
                texts.sharingNewerText(
                  texts.sharedKinds(status.newer),
                  appName,
                ),
              ),
            if (status.full.isNotEmpty)
              _notice(
                texts.sharingFull,
                texts.sharingFullText(texts.sharedKinds(status.full)),
              ),
            if (status.unreadable.isNotEmpty)
              _notice(
                texts.sharingUnreadable,
                texts.sharingUnreadableText(
                  texts.sharedKinds(status.unreadable),
                ),
              ),
          ],
          if (_page == _Page.overview)
            if (_failure case final failure?) _problem(failure),
          const SizedBox(height: 14),
          _words(texts.sharingText),
          const SizedBox(height: 10),
          _words(texts.sharingServer),
        ],
      ),
    );
  }

  AppDialogPage _keyPage(AppLocalizations texts) => AppDialogPage(
    key: const ValueKey('key'),
    title: texts.identityEnterTitle,
    actions: [
      AppButton(
        label: texts.next,
        kind: AppButtonKind.primary,
        busy: _isBusy,
        onPressed: () => unawaited(_useKey()),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _words(texts.identityEnterText),
        const SizedBox(height: 14),
        RecoveryKeyField(
          account: ref.read(userIdProvider) ?? '',
          label: texts.identityEnterField,
          controller: _key,
          isBusy: _isBusy,
          error: _failure == null ? null : texts.failure(_failure!),
          onSubmitted: () => unawaited(_useKey()),
        ),
      ],
    ),
  );

  AppDialogPage _stopPage(AppLocalizations texts) => AppDialogPage(
    key: const ValueKey('stop'),
    title: texts.sharingStop,
    actions: [
      AppButton(
        label: texts.cancel,
        autofocus: true,
        onPressed: _isBusy ? null : () => _go(_Page.overview),
      ),
      AppButton(
        label: texts.sharingStop,
        kind: AppButtonKind.primary,
        busy: _isBusy,
        onPressed: _stopsEverywhere == null ? null : () => unawaited(_stop()),
      ),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _words(texts.sharingStopQuestion),
        const SizedBox(height: 10),
        AppChoices<bool>(
          label: texts.sharingStopQuestion,
          value: _stopsEverywhere,
          onChanged: _isBusy
              ? null
              : (everywhere) => setState(() => _stopsEverywhere = everywhere),
          choices: [
            (
              value: false,
              title: texts.sharingStopHere,
              text: texts.sharingStopHereText,
            ),
            (
              value: true,
              title: texts.sharingStopAll,
              text: texts.sharingStopAllText,
            ),
          ],
        ),
        if (_failure case final failure?) _problem(failure),
      ],
    ),
  );
}
