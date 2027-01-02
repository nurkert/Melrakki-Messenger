// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../content/head_reader.dart' show personOf;
import '../talks/filing_rules.dart' show Identities;

/// Who gets a mail. Everybody stands there once, and where the others see them if
/// the user has written them there as well.
final class Recipients {
  const Recipients._(this.to, this.cc, this.bcc);

  /// Fails with [MailFailure.invalidAddress] if one of them is no address, or if
  /// nobody is in [to].
  factory Recipients.of({
    required Iterable<MailContact> to,
    Iterable<MailContact> cc = const [],
    Iterable<String> bcc = const [],
  }) {
    final identities = Identities();
    final seen = <String>{};
    List<MailContact> once(Iterable<MailContact> people) {
      final list = <MailContact>[];
      for (final one in people) {
        final person = personOf('', one.address);
        final identity = identities.of(person.address);
        if (!person.isValid || identity == null) {
          throw const MailException(MailFailure.invalidAddress);
        }
        if (seen.add(identity)) list.add(MailContact(person.address, one.name));
      }
      return list;
    }

    final result = Recipients._(
      once(to),
      once(cc),
      once(bcc.map(MailContact.new)),
    );
    if (result.to.isEmpty) {
      throw const MailException(MailFailure.invalidAddress);
    }
    return result;
  }

  final List<MailContact> to, cc;

  /// Nothing may write them into the mail.
  final List<MailContact> bcc;
}
