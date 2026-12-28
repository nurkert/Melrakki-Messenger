// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../shared/sheet_parts.dart';
import '../start/environment.dart' show deviceName;
import '../start/left_place.dart';
import 'protection.dart';
import 'protection_texts.dart';

/// Opens the [UnprotectDialog]. On a phone it comes back after somebody has left
/// the app for their password manager.
Future<void> openUnprotect(BuildContext context, WidgetRef ref) async {
  final place = ref.read(leftPlaceProvider)..isUnprotecting = true;
  await showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => const UnprotectDialog(),
  );
  // Only if somebody closes it. When the app is left, this never comes.
  place.isUnprotecting = false;
}

/// Takes the protection away. Whoever has only the open app cannot do it: it
/// takes the passphrase or the recovery key.
class UnprotectDialog extends ConsumerStatefulWidget {
  const UnprotectDialog({super.key});

  @override
  ConsumerState<UnprotectDialog> createState() => _UnprotectDialogState();
}

class _UnprotectDialogState extends ConsumerState<UnprotectDialog> {
  final _passphrase = TextEditingController();
  final _key = TextEditingController();
  final _keyFocus = FocusNode();
  KeyPlace? _place;
  bool _withKey = false;
  bool _isBusy = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    unawaited(_findPlace());
  }

  @override
  void dispose() {
    for (final field in [_passphrase, _key]) {
      field
        ..clear()
        ..dispose();
    }
    _keyFocus.dispose();
    super.dispose();
  }

  Future<void> _findPlace() async {
    KeyPlace? place;
    try {
      place = await ref.read(protectionProvider).newKeyPlace();
    } catch (_) {
      // Said below.
    }
    if (!mounted) return;
    setState(() {
      _place = place;
      _problem = place == null
          ? AppLocalizations.of(context).withoutKeyStore
          : null;
    });
  }

  Future<void> _remove() async {
    final place = _place;
    final typed = _withKey ? _key.text : _passphrase.text;
    if (_isBusy || place == null || typed.trim().isEmpty) return;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final texts = AppLocalizations.of(context);
    String? problem;
    try {
      // From the moment on in which the secret is known to be right, this
      // dialog is gone with everything else.
      await ref
          .read(protectionProvider)
          .remove(
            shown: place,
            passphrase: _withKey ? null : typed,
            recoveryKey: _withKey ? typed : null,
          );
    } on TooManyAttempts catch (error) {
      final seconds = (error.wait.inMilliseconds / 1000).ceil();
      problem = texts.lockWait(
        '${seconds ~/ 60}:${'${seconds % 60}'.padLeft(2, '0')}',
      );
    } on SlotNotOpened {
      problem = _withKey ? texts.lockWrongKey : texts.lockWrongPassphrase;
    } on KeyStoreUnavailable {
      problem = texts.withoutKeyStore;
      // What stands above is not true any more.
      if (mounted) await _findPlace();
    } catch (_) {
      problem = texts.lockUnexpected;
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final place = _place;
    return AppDialog(
      title: texts.unprotectTitle,
      closeLabel: texts.close,
      isHeld: _isBusy,
      actions: [
        AppButton(
          label: texts.cancel,
          onPressed: _isBusy ? null : () => Navigator.pop(context),
        ),
        if (place == null && _problem != null)
          AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            onPressed: () => unawaited(_findPlace()),
          )
        else
          AppButton(
            label: texts.unprotectDo,
            kind: AppButtonKind.danger,
            busy: _isBusy,
            onPressed: place == null ? null : () => unawaited(_remove()),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (place == null)
            _problem == null
                ? const Center(child: AppSpinner())
                : AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: _problem!,
                  )
          else ...[
            for (final text in [
              withoutProtectionText(texts, place),
              texts.unprotectText(Brand.shortName),
            ])
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text(text, style: theme.text(AppTextSizes.body)),
              ),
            const SizedBox(height: 6),
            if (_withKey)
              WrittenKeyField(
                controller: _key,
                focusNode: _keyFocus,
                label: texts.recoveryKey,
                account: keyAccount(texts),
                enabled: !_isBusy,
                error: _problem,
                onSubmitted: () => unawaited(_remove()),
              )
            else
              AppSecretGroup(
                account: deviceName(),
                child: AppTextField(
                  label: texts.passphrase,
                  controller: _passphrase,
                  autofocus: true,
                  enabled: !_isBusy,
                  error: _problem,
                  autofillHints: const [AutofillHints.password],
                  revealLabel: texts.reveal,
                  concealLabel: texts.conceal,
                  action: TextInputAction.done,
                  onSubmitted: (_) => unawaited(_remove()),
                ),
              ),
            const SizedBox(height: 10),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppTextLink(
                label: _withKey
                    ? texts.lockUsePassphrase
                    : texts.lockUseRecovery,
                onPressed: _isBusy
                    ? null
                    : () => setState(() {
                        _withKey = !_withKey;
                        _problem = null;
                      }),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
