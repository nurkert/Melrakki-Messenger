// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import 'app_text_input.dart' show isTouchPlatform;

/// Fields that a password manager fills at once, such as a name and a password.
///
/// What is typed here is never offered for keeping by itself: whoever knows
/// that it has worked calls [TextInput.finishAutofillContext].
class AppSecretGroup extends StatelessWidget {
  const AppSecretGroup({super.key, this.account, required this.child});

  /// For a secret without a user name of its own: what a manager files it
  /// under. The system gets it as a field, and nobody sees one.
  final String? account;
  final Widget child;

  @override
  Widget build(BuildContext context) => AutofillGroup(
    onDisposeAction: AutofillContextAction.cancel,
    child: account == null
        ? child
        : _UnseenAccount(account: account!, child: child),
  );
}

class _UnseenAccount extends StatefulWidget {
  const _UnseenAccount({required this.account, required this.child});

  final String account;
  final Widget child;

  @override
  State<_UnseenAccount> createState() => _UnseenAccountState();
}

class _UnseenAccountState extends State<_UnseenAccount>
    implements AutofillClient {
  AutofillGroupState? _group;

  @override
  String get autofillId => 'AppAccount-$hashCode';

  @override
  TextInputConfiguration get textInputConfiguration => TextInputConfiguration(
    autocorrect: false,
    enableSuggestions: false,
    enableIMEPersonalizedLearning: false,
    readOnly: true,
    autofillConfiguration: AutofillConfiguration(
      uniqueIdentifier: autofillId,
      autofillHints: const [AutofillHints.username],
      currentEditingValue: TextEditingValue(text: widget.account),
    ),
  );

  /// It has only this one name, whatever a manager would like to call it.
  @override
  void autofill(TextEditingValue newEditingValue) {}

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final group = AutofillGroup.maybeOf(context);
    if (group == _group) return;
    _group?.unregister(autofillId);
    _group = group?..register(this);
  }

  @override
  void dispose() {
    _group?.unregister(autofillId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Puts the text of the clipboard into a field, as long as there may be one.
/// What it is, is read only when it is pressed: some systems ask then.
class AppPasteButton extends StatefulWidget {
  const AppPasteButton({
    super.key,
    required this.onPaste,
    this.isWide = false,
    this.otherwise,
  });

  /// Null while it is not possible.
  final ValueChanged<String>? onPaste;

  /// With its word, below a field.
  final bool isWide;

  /// Stands here while there is nothing to paste.
  final Widget? otherwise;

  @override
  State<AppPasteButton> createState() => _AppPasteButtonState();
}

class _AppPasteButtonState extends State<AppPasteButton> {
  final _clipboard = ClipboardStatusNotifier();

  @override
  void dispose() {
    _clipboard.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (mounted && text != null && text.isNotEmpty) widget.onPaste?.call(text);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: _clipboard,
    builder: (context, status, _) {
      if (status != ClipboardStatus.pasteable) {
        return widget.otherwise ?? const SizedBox();
      }
      final label = WidgetsLocalizations.of(context).pasteButtonLabel;
      final onPressed = widget.onPaste == null ? null : _paste;
      final icon = AppIcon(
        AppIcons.paste,
        color: AppTheme.of(context).colors.textMuted,
      );
      return widget.isWide
          ? AppButton(
              label: label,
              icon: icon,
              kind: AppButtonKind.quiet,
              isWide: true,
              onPressed: onPressed,
            )
          : AppIconButton(
              icon: icon,
              label: label,
              touch: isTouchPlatform,
              onPressed: onPressed,
            );
    },
  );
}
