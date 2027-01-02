// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../media/chosen_files.dart';
import '../start/local_store.dart';
import 'mail_providers.dart' show mailDraftName;

/// Under which name a new mail is kept, and its files wait. Each mail that is
/// passed on has one of its own, so that none takes the place of another.
const newMailSlot = 'mail:new';
String forwardSlot(String accountId, String mailId) =>
    '$_forwardSlot$accountId:$mailId';
const _forwardSlot = 'mail:forward:';

/// The mail that is passed on with [slot], and its account. Null for another one.
({String accountId, String mailId})? forwardedWith(String slot) {
  if (!slot.startsWith(_forwardSlot)) return null;
  final at = slot.lastIndexOf(':');
  return (
    accountId: slot.substring(_forwardSlot.length, at),
    mailId: slot.substring(at + 1),
  );
}

/// Whether [id] names a new mail, and no conversation.
bool isMailSlot(String id) => id == newMailSlot || id.startsWith(_forwardSlot);

/// A new mail as it was typed so far. Nothing in it has been looked at.
@immutable
final class TypedMail {
  const TypedMail({
    this.accountId = '',
    this.from = '',
    this.to = '',
    this.cc = '',
    this.bcc = '',
    this.subject = '',
    this.text = '',
    this.files = const [],
    this.isCut = false,
  });

  /// From which account and which of its addresses. Empty while nobody has
  /// chosen.
  final String accountId, from;
  final String to, cc, bcc, subject, text;

  /// The names of the files that go along, and whether the text of a mail that
  /// is passed on was too long. Their bytes are kept nowhere but in memory.
  final List<String> files;
  final bool isCut;

  bool get isEmpty => '$to$cc$bcc$subject$text'.isEmpty;

  TypedMail withFiles(List<String> files) => TypedMail(
    accountId: accountId,
    from: from,
    to: to,
    cc: cc,
    bcc: bcc,
    subject: subject,
    text: text,
    files: files,
    isCut: isCut,
  );

  @override
  bool operator ==(Object other) =>
      other is TypedMail &&
      other.accountId == accountId &&
      other.from == from &&
      other.to == to &&
      other.cc == cc &&
      other.bcc == bcc &&
      other.subject == subject &&
      other.text == text &&
      listEquals(other.files, files) &&
      other.isCut == isCut;

  @override
  int get hashCode => Object.hash(accountId, from, to, cc, bcc, subject, text);
}

/// What was typed for a new mail that nobody has sent yet. It is in the vault:
/// a phone closes everything when somebody looks something up elsewhere.
final class NewMailInput {
  NewMailInput(this._store, [this.slot = newMailSlot]);

  final LocalStore _store;

  /// See [newMailSlot].
  final String slot;
  late final _name = mailDraftName(slot.substring('mail:'.length));

  TypedMail get typed {
    final kept = _store[_name] ?? '';
    Object? read;
    try {
      read = jsonDecode(kept);
    } on FormatException {
      // Nothing, or from an older version: a line each, then the text.
    }
    if (read case final Map<String, Object?> all) {
      String of(String name) => switch (all[name]) {
        final String text => text,
        _ => '',
      };
      return TypedMail(
        accountId: of('account'),
        from: of('from'),
        to: of('to'),
        cc: of('cc'),
        bcc: of('bcc'),
        subject: of('subject'),
        text: of('text'),
        files: [
          if (all['files'] case final List<Object?> names)
            ...names.whereType<String>(),
        ],
        isCut: all['isCut'] == true,
      );
    }
    final lines = kept.split('\n');
    return lines.length < 3
        ? const TypedMail()
        : TypedMail(
            to: lines[0],
            subject: lines[1],
            text: lines.skip(2).join('\n'),
          );
  }

  void keep(TypedMail mail) => _store[_name] = mail.isEmpty
      ? null
      : jsonEncode({
          'account': mail.accountId,
          'from': mail.from,
          'to': mail.to,
          if (mail.cc.isNotEmpty) 'cc': mail.cc,
          if (mail.bcc.isNotEmpty) 'bcc': mail.bcc,
          'subject': mail.subject,
          'text': mail.text,
          if (mail.files.isNotEmpty) 'files': mail.files,
          if (mail.isCut) 'isCut': true,
        });
}

/// What belongs to a new mail that has gone to the desk, for whoever takes it
/// back. Only in memory: after a start its words are still there, and its files
/// have to be chosen again.
typedef SentNewMail = ({String slot, ChosenFiles? files});

/// By the account and the mail.
final sentNewMailsProvider = Provider<Map<(String, String), SentNewMail>>(
  (_) => {},
);
