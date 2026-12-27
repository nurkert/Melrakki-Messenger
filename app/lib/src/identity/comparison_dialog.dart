// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'comparison_session.dart';
import 'identity_providers.dart';

Future<void> showComparison(
  BuildContext context,
  IdentityComparison comparison,
) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => ComparisonDialog(comparison),
);

/// Leads through one comparison. Closing it ends the comparison. Closing the
/// question whose device it is leaves it without an answer, which gives nothing.
class ComparisonDialog extends ConsumerStatefulWidget {
  const ComparisonDialog(this.comparison, {super.key});

  final IdentityComparison comparison;

  @override
  ConsumerState<ComparisonDialog> createState() => _ComparisonDialogState();
}

class _ComparisonDialogState extends ConsumerState<ComparisonDialog> {
  late final _session = ComparisonSession(widget.comparison);

  @override
  void initState() {
    super.initState();
    _session.addListener(_onChange);
  }

  void _onChange() => setState(() {});

  @override
  void dispose() {
    _session
      ..removeListener(_onChange)
      ..dispose();
    super.dispose();
  }

  Future<void> _setOwner(bool isMine) async {
    // It may have been closed meanwhile.
    if (!await _session.setOwner(isMine: isMine) || !mounted) return;
    if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final state = _session.state;
    final asksOwner = _session.asksOwner;
    final isBusy = _session.isBusy;
    final lacksSecrets = !ref.watch(
      identityStatusProvider.select(
        (status) => status.isComplete || !status.keepsSecrets,
      ),
    );
    final text = _session.text(texts, lacksSecrets: lacksSecrets);
    void leave() => Navigator.pop(context);
    return AppDialog(
      // The question begins at its top, also if the pictures were scrolled.
      key: ValueKey(asksOwner),
      title: asksOwner ? texts.ownerQuestion : texts.compareTitle,
      closeLabel: texts.close,
      actions: switch (state) {
        ComparisonState.asked => [
          // Enter, pressed while writing, must not accept it.
          AppButton(label: texts.cancel, autofocus: true, onPressed: leave),
          AppButton(
            label: texts.compareAccept,
            kind: AppButtonKind.primary,
            busy: isBusy,
            onPressed: _session.accept,
          ),
        ],
        ComparisonState.waiting || ComparisonState.checking => [
          AppButton(label: texts.cancel, onPressed: leave),
        ],
        ComparisonState.comparing => [
          AppButton(
            label: texts.compareDifferent,
            onPressed: isBusy ? null : () => _session.answer(isSame: false),
          ),
          AppButton(
            label: texts.compareSame,
            kind: AppButtonKind.primary,
            busy: isBusy,
            onPressed: () => _session.answer(isSame: true),
          ),
        ],
        // Nothing has the keyboard, so that Enter answers nothing.
        _ when asksOwner => [
          AppButton(
            label: texts.identityDone,
            kind: AppButtonKind.primary,
            busy: isBusy,
            onPressed: switch (_session.isMine) {
              null => null,
              final isMine => () => unawaited(_setOwner(isMine)),
            },
          ),
        ],
        _ => [
          AppButton(
            label: texts.identityDone,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: leave,
          ),
        ],
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state == ComparisonState.mismatch)
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: text,
            )
          else
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(text, style: theme.text(AppTextSizes.body)),
              ),
            ),
          if (asksOwner) ...[
            const SizedBox(height: 14),
            ..._session.ownerQuestion(texts),
          ],
          if (state == ComparisonState.comparing) ...[
            const SizedBox(height: 16),
            _session.shown(texts),
          ],
          if (state == ComparisonState.waiting ||
              state == ComparisonState.checking) ...[
            const SizedBox(height: 18),
            const Center(child: AppSpinner()),
          ],
          if (_session.failure case final failure?) ...[
            const SizedBox(height: 14),
            AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: texts.failure(failure),
            ),
          ],
        ],
      ),
    );
  }
}

/// Shows what other devices and people ask for, one after the other.
class ComparisonRequests extends ConsumerStatefulWidget {
  const ComparisonRequests({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ComparisonRequests> createState() => _ComparisonRequestsState();
}

class _ComparisonRequestsState extends ConsumerState<ComparisonRequests> {
  late final StreamSubscription<void> _requests;
  final _waiting = <IdentityComparison>[];
  bool _isShowing = false;

  @override
  void initState() {
    super.initState();
    _requests = ref
        .read(accountProvider)
        .ownIdentity
        .requests
        .listen((request) => unawaited(_show(request)));
  }

  @override
  void dispose() {
    unawaited(_requests.cancel());
    super.dispose();
  }

  Future<void> _show(IdentityComparison request) async {
    // Nobody can fill the screen by asking again and again.
    _waiting
      ..removeWhere((old) => old.userId == request.userId)
      ..add(request);
    if (_isShowing) return;
    _isShowing = true;
    while (_waiting.isNotEmpty && mounted) {
      final next = _waiting.removeAt(0);
      // It may have been taken back meanwhile.
      if (next.state != ComparisonState.asked) continue;
      await showComparison(context, next);
    }
    _isShowing = false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
