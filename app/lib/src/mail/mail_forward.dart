// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../media/chosen_files.dart';
import 'mail_draft.dart';
import 'mail_parts.dart';
import 'mail_providers.dart';
import 'mail_write_dialog.dart';

/// What goes along with a mail that passes on another one.
typedef Forwarded = ({TypedMail mail, List<ChosenFile> files});

/// The mail cannot be read here, so nothing of it can be passed on.
final class NothingToForward implements Exception {
  const NothingToForward();
}

/// Begins a new mail with the words and the files of [mail], which [talk] holds.
/// It goes to nobody until the user says to whom. What he has begun for the same
/// mail before is there again.
Future<void> forwardMail(
  BuildContext context,
  WidgetRef ref,
  MailTalk talk,
  MailItem mail,
  MailsRead read,
) {
  final texts = AppLocalizations.of(context);
  return writeMail(
    context,
    ref,
    slot: forwardSlot(talk.accountId, mail.id),
    begin: () async =>
        forwardedOf(texts, talk.accountId, mail, await read.of(mail.id)),
  );
}

/// Pictures within the words that are smaller than this are signs and logos, and
/// stay behind.
const _leastPicture = 20 * 1000;

/// What [read], the mail [mail], hands on: its words with who wrote them and
/// when, and its files. Nothing of it is asked for in the web.
Future<Forwarded> forwardedOf(
  AppLocalizations texts,
  String accountId,
  MailItem mail,
  ReadMailNow read,
) async {
  final content = read.viewed.mail;
  if (content is! MailContent ||
      content.seal == MailSeal.encrypted ||
      content.seal == MailSeal.signedInside) {
    throw const NothingToForward();
  }
  final view = read.viewed.view;
  // Text that hides something, or that nobody here understands.
  if (view == null && read.viewed.mayHideText) throw const NothingToForward();
  final (:text, :isCut) = forwardedText(view?.pieces ?? const []);
  final from = mail.from;
  final t = mail.time.toUtc();
  String two(int number) => '$number'.padLeft(2, '0');
  final lines = [
    '',
    '',
    '---------- ${texts.mailForwardLine} ----------',
    if (from != null)
      '${texts.mailFromField}: '
          '${from.name.isEmpty ? from.address : '${from.name} <${from.address}>'}',
    '${texts.mailForwardDate}: ${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)} UTC',
    '${texts.mailSubjectField}: ${mail.subject}',
    '',
    text,
  ];
  final files = <ChosenFile>[];
  for (final file in content.files) {
    if (file.place == FilePlace.ofSeal ||
        file.place == FilePlace.inText && file.decodedSize < _leastPicture) {
      continue;
    }
    final Uint8List bytes;
    try {
      bytes = await readFile(read.raw, file);
    } on Exception {
      // Without one of them it would be another mail than it looks.
      throw const NothingToForward();
    }
    files.add(ChosenFile.ofBytes(mailExport(texts, file, bytes).name, bytes));
  }
  return (
    mail: TypedMail(
      accountId: accountId,
      from: mail.answersFrom,
      subject: forwardSubject(mail.subject),
      text: lines.join('\n').trimRight(),
      forwards: mail.id,
      files: [for (final file in files) file.name],
      isCut: isCut || (view?.isCut ?? false),
    ),
    files: files,
  );
}
