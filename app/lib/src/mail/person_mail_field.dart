// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import 'mail_answer.dart';
import 'mail_files.dart';
import 'mail_part.dart';

/// The field in the conversation with a person while the user writes a mail to
/// them. It is another one than that for messages, with a text of its own, and
/// has no way to send one.
class PersonMailField extends ConsumerStatefulWidget {
  const PersonMailField({
    super.key,
    required this.talk,
    required this.maxHeight,
    required this.takesFocus,
    required this.onStored,
    this.ownAddress,
    this.sign,
  });

  final MailTalk talk;
  final double maxHeight;

  /// The keyboard goes to it as soon as it is there.
  final bool takesFocus;

  /// From which own address it goes, if the person writes to several of them.
  final String? ownAddress;

  /// Leads back to the messages, where neither tabs nor lines do.
  final Widget? sign;

  /// The mail is among the others now, and waits to go out.
  final ValueChanged<MailItem> onStored;

  @override
  ConsumerState<PersonMailField> createState() => PersonMailFieldState();
}

class PersonMailFieldState extends ConsumerState<PersonMailField>
    with MailFiles, MailAnswering {
  MailPartView get _part => ref.read(mailPartProvider(widget.talk.id));

  @override
  String get filesFor => widget.talk.id;
  @override
  OpenMailTalk? get openMail => _part.open;
  @override
  MailTalk? get answeredTalk => _part.talk ?? widget.talk;
  @override
  List<MailItem> get answerable => _part.mails;
  @override
  bool mayAnswer(MailItem mail) => mail.mayStandWithPerson;
  @override
  MailAnswer get answer =>
      ref.read(mailPartProvider(widget.talk.id).notifier).answer;

  /// Only while it is this field that the user has before them.
  @override
  bool get maySendMail => ref.read(mailWayProvider) == widget.talk.id;

  @override
  String? get ownAddress => widget.ownAddress;

  @override
  void onMailStored(MailItem sent) => widget.onStored(sent);

  @override
  void initState() {
    super.initState();
    if (!widget.takesFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) answerFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(mailPartProvider(widget.talk.id));
    return answerField(
      AppLocalizations.of(context),
      most: widget.maxHeight,
      sign: widget.sign,
    );
  }
}
