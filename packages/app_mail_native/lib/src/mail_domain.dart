// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'questions.dart';

/// A domain as networks write it, as people read it, and the part of it that
/// belongs to somebody.
final class MailDomain {
  const MailDomain({this.ascii, this.unicode, this.registrable});

  /// Converts [name] by UTS 46 and looks it up in the Public Suffix List.
  factory MailDomain.of(String name) => name.length > 255
      ? const MailDomain()
      : askAbout(Question.domain, utf8.encode(name), extraOf([]), (answer) {
          final reader = AnswerReader(answer);
          return MailDomain(
            ascii: reader.maybe(),
            unicode: reader.maybe(),
            registrable: reader.maybe(),
          );
        });

  /// In small letters, with `xn--`. Null if it is no name of a host.
  final String? ascii;
  final String? unicode;

  /// `example.co.uk` for `mail.example.co.uk`. Null for a suffix itself, and
  /// where the list has no rule.
  final String? registrable;
}
