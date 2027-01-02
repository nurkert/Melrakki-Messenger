// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';
import 'mail_texts.dart';

/// Who gets a copy, by address: everybody sees the first ones, and nobody the
/// others.
typedef MailCopies = ({List<String> cc, List<String> bcc});

const noCopies = (cc: <String>[], bcc: <String>[]);

/// "Copy to ben@example.org · Blind copy to …", or null without any.
String? copiesSaid(AppLocalizations texts, MailCopies copies) {
  String names(List<String> all) => all.map(shownAddress).join(', ');
  final said = [
    if (copies.cc.isNotEmpty) texts.mailCopyTo(names(copies.cc)),
    if (copies.bcc.isNotEmpty) texts.mailBlindCopyTo(names(copies.bcc)),
  ];
  return said.isEmpty ? null : said.join(' · ');
}

/// What is wrong with the addresses in [typed], if something is.
String? addressesProblem(AppLocalizations texts, String typed) {
  final (:good, :bad) = mailAddressesIn(typed);
  if (bad.firstOrNull case final one?) {
    return good.isEmpty && !typed.contains(RegExp('[,;]'))
        ? texts.mailFailAddress
        : texts.mailAddressWrong(foreignName(one));
  }
  return null;
}

/// The two fields for copies. The blind ones say what they mean: a mistake there
/// cannot be taken back.
class MailCopyFields extends StatelessWidget {
  const MailCopyFields({
    super.key,
    required this.cc,
    required this.bcc,
    required this.isChecked,
    this.isEnabled = true,
    this.focusNode,
    this.autofocus = false,
    this.onChanged,
  });

  final TextEditingController cc, bcc;

  /// What is wrong is said.
  final bool isChecked;
  final bool isEnabled;

  /// Of the first one.
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    Widget field(
      String label,
      String hint,
      TextEditingController controller, {
      FocusNode? focusNode,
      bool autofocus = false,
    }) => AppTextField(
      label: label,
      controller: controller,
      focusNode: focusNode,
      hint: hint,
      error: isChecked ? addressesProblem(texts, controller.text) : null,
      autofocus: autofocus,
      enabled: isEnabled,
      keyboardType: TextInputType.emailAddress,
      onChanged: onChanged,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field(
          texts.mailCcField,
          texts.mailCcHint,
          cc,
          focusNode: focusNode,
          autofocus: autofocus,
        ),
        const SizedBox(height: 16),
        field(texts.mailBccField, texts.mailBccHint, bcc),
      ],
    );
  }
}

/// Asks who gets a copy of an answer. Null if nothing was changed.
Future<MailCopies?> askForCopies(BuildContext context, MailCopies now) =>
    showAppDialog<MailCopies>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => _CopiesDialog(now),
    );

class _CopiesDialog extends StatefulWidget {
  const _CopiesDialog(this.now);

  final MailCopies now;

  @override
  State<_CopiesDialog> createState() => _CopiesDialogState();
}

class _CopiesDialogState extends State<_CopiesDialog> {
  late final _cc = TextEditingController(text: widget.now.cc.join(', '));
  late final _bcc = TextEditingController(text: widget.now.bcc.join(', '));
  bool _isChecked = false;

  @override
  void dispose() {
    _cc.dispose();
    _bcc.dispose();
    super.dispose();
  }

  void _save() {
    final cc = mailAddressesIn(_cc.text), bcc = mailAddressesIn(_bcc.text);
    if (cc.bad.isNotEmpty || bcc.bad.isNotEmpty) {
      return setState(() => _isChecked = true);
    }
    Navigator.pop(context, (cc: cc.good, bcc: bcc.good));
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.mailCopies,
      closeLabel: texts.close,
      actions: [
        AppButton(
          label: texts.save,
          kind: AppButtonKind.primary,
          onPressed: _save,
        ),
      ],
      child: MailCopyFields(
        cc: _cc,
        bcc: _bcc,
        isChecked: _isChecked,
        autofocus: true,
        onChanged: (_) {
          if (_isChecked) setState(() => _isChecked = false);
        },
      ),
    );
  }
}

/// The addresses of [people], for a field.
String addressesText(Iterable<MailContact> people) =>
    people.map((one) => one.address).join(', ');
