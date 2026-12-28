// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show BridgeSettings;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../lanes/lanes_controller.dart';
import '../shared/failure_text.dart';
import '../start/local_store.dart';
import 'bridge_compare.dart';
import 'composer_bars.dart';
import 'unreaders_dialog.dart';

/// The bridges that the user was told about, by their bots. While one of them
/// is still not in order, nothing is explained in full again: the same setting
/// is missing in most of them.
const _told = 'bridges_told';

String _title(AppLocalizations texts, BridgeCheck? bridge) => switch (bridge) {
  null => texts.unreachedNobody,
  BridgeCheck(:final service?) => texts.unreachedService(service),
  _ => texts.unreachedBridge,
};

String _why(AppLocalizations texts, BridgeCheck bridge) =>
    bridge.trust == BridgeTrust.noDevice
    ? texts.unreachedWhyNoDevice
    : texts.unreachedWhy;

/// What is written here does not arrive. Stands there before anything is
/// written, and goes by itself.
ComposerBar? reachBar(WidgetRef ref, String chatId) {
  final (:unreached, :bridge) = ref.watch(
    timelineProvider(chatId).select(
      (view) => (unreached: view.state.unreached, bridge: view.state.bridge),
    ),
  );
  if (bridge?.trust?.getsKeys ?? false) {
    _forget(ref.read(localStoreProvider), bridge!.bot.id);
  }
  if (unreached == null) return null;
  // A bridge that reads is not why nobody else does.
  final deaf = bridge?.isDeaf ?? false ? bridge : null;
  final texts = AppLocalizations.of(ref.context);
  return (
    rank: BarRank.unreached,
    bar: AppComposerBar(
      id: 'unreached ${deaf?.bot.id ?? ''}',
      name: _title(texts, deaf),
      warns: true,
      build: (context, {required isTight}) =>
          ReachNote(chatId: chatId, bridge: deaf, isTight: isTight),
    ),
  );
}

/// The next time something is wrong with it, that is explained again.
void _forget(LocalStore store, String bot) {
  final told = store[_told]?.split(' ') ?? const <String>[];
  if (!told.contains(bot)) return;
  store[_told] = [
    for (final one in told)
      if (one != bot) one,
  ].join(' ');
}

class ReachNote extends ConsumerStatefulWidget {
  const ReachNote({
    super.key,
    required this.chatId,
    required this.bridge,
    required this.isTight,
  });

  final String chatId;

  /// Null if there is none: then nobody here has a device that can read.
  final BridgeCheck? bridge;
  final bool isTight;

  @override
  ConsumerState<ReachNote> createState() => _ReachNoteState();
}

class _ReachNoteState extends ConsumerState<ReachNote> {
  late final _store = ref.read(localStoreProvider);
  late bool _isFull = widget.bridge != null && _store[_told] == null;

  @override
  void initState() {
    super.initState();
    if (!_isFull) _keep();
  }

  void _keep() {
    final bot = widget.bridge?.bot.id;
    if (bot == null) return;
    _store[_told] = {...?_store[_told]?.split(' '), bot}.join(' ');
  }

  void _open(AppLocalizations texts) {
    _keep();
    setState(() => _isFull = false);
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (_) => widget.bridge == null
            ? UnreadersDialog(chatId: widget.chatId)
            : ReachDialog(chatId: widget.chatId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final bridge = widget.bridge;
    final title = _title(texts, bridge);
    if (!_isFull || widget.isTight || bridge == null) {
      return AppNoticeLine(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        isTight: widget.isTight,
        isWide: ref.watch(
          lanesProvider(widget.chatId).select((lanes) => lanes.tabs.isNotEmpty),
        ),
        text: title,
        onPressed: () => _open(texts),
      );
    }
    // The area may still find out that there is no room for it.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _isFull && !widget.isTight) _keep();
        });
      })
      ..scheduleFrame();
    return AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      title: title,
      text: texts.unreachedCard,
      actions: [
        AppButton(
          label: texts.issueSeen,
          onPressed: () => setState(() => _isFull = false),
        ),
        AppButton(label: texts.unreachedHelp, onPressed: () => _open(texts)),
      ],
    );
  }
}

/// Why nothing arrives through the bridge of a chat, and what helps: the
/// setting for whoever runs the server, or the comparison by hand.
class ReachDialog extends ConsumerStatefulWidget {
  const ReachDialog({super.key, required this.chatId});

  final String chatId;

  @override
  ConsumerState<ReachDialog> createState() => _ReachDialogState();
}

class _ReachDialogState extends ConsumerState<ReachDialog> {
  /// What the page is about, also once all is well.
  BridgeCheck? _shown;
  BridgeDevice? _comparing;
  bool _isBusy = false;
  AccountFailure? _failure;

  Future<void> _trust(BridgeDevice device) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final failure = await ref
        .read(timelineProvider(widget.chatId).notifier)
        .trustBridge(device);
    if (!mounted) return;
    if (failure == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final now = ref.watch(
      timelineProvider(widget.chatId).select((view) => view.state.bridge),
    );
    final isDeaf = now?.isDeaf ?? false;
    final bridge = (isDeaf ? now : _shown ?? now);
    if (isDeaf) _shown = now;
    final comparing = _comparing;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy
          ? null
          : () => setState(() {
              _comparing = null;
              _failure = null;
            }),
      pages: [
        AppDialogPage(
          key: const ValueKey('reach'),
          title: _title(texts, bridge),
          child: bridge == null || !isDeaf
              ? _words(texts.unreachedDone)
              : _ways(texts, bridge),
        ),
        if (comparing != null && bridge != null && isDeaf)
          _comparePage(texts, bridge, comparing),
      ],
    );
  }

  Widget _words(String text) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
  );

  Widget _ways(AppLocalizations texts, BridgeCheck bridge) {
    final hasDevice = bridge.trust != BridgeTrust.noDevice;
    final nobodyReads = ref.watch(
      timelineProvider(widget.chatId)
          .select((view) => view.state.unreached == Unreached.everybody),
    );
    final setting = hasDevice ? BridgeSettings.signs : BridgeSettings.encrypts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _words(_why(texts, bridge)),
        AppSectionLabel(texts.unreachedAsk, inset: 4),
        _words(texts.unreachedAskText),
        const SizedBox(height: 10),
        CopyButton(
          label: texts.unreachedCopyMessage,
          text: hasDevice
              ? texts.unreachedMessage(setting)
              : texts.unreachedMessageNoDevice(setting),
        ),
        AppSectionLabel(texts.unreachedOwn, inset: 4),
        _words(texts.unreachedOwnText),
        const SizedBox(height: 10),
        AppFact(label: texts.unreachedSetting, value: setting),
        const SizedBox(height: 10),
        CopyButton(label: texts.unreachedCopySetting, text: setting),
        // Where others have read it, it would be there twice.
        if (nobodyReads) ...[
          const SizedBox(height: 18),
          _words(texts.unreachedOld),
        ],
        if (bridge.unsigned.isNotEmpty &&
            BridgeSettings.askFingerprint(bridge.bot.id) != null) ...[
          const SizedBox(height: 12),
          for (final device in bridge.unsigned)
            AppRow(
              icon: AppIcons.lock,
              title: texts.compareBridge,
              text: texts.compareBridgeRow,
              value: bridge.unsigned.length > 1 ? device.id : null,
              onPressed: () => setState(() => _comparing = device),
            ),
        ],
      ],
    );
  }

  AppDialogPage _comparePage(
    AppLocalizations texts,
    BridgeCheck bridge,
    BridgeDevice device,
  ) => compareBridgePage(
    context,
    bot: bridge.bot.id,
    device: device.id,
    fingerprint: device.fingerprint,
    isThere: bridge.unsigned.contains(device),
    isBusy: _isBusy,
    failure: switch (_failure) {
      null => null,
      final failure => texts.failure(failure),
    },
    onCancel: () => setState(() => _comparing = null),
    onSame: () => unawaited(_trust(device)),
  );
}
