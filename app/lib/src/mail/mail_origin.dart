// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show MailDomain, hiddenSender;
import 'package:flutter/foundation.dart';

import '../../l10n/generated/app_localizations.dart';

/// From which address a mail came, as far as anything is known about that.
///
/// It is made of the address and the verdict of the check, and of nothing that
/// the sender says about itself: no name, no subject.
@immutable
final class MailOrigin {
  const MailOrigin._(this.local, this.domain, this.via, this.mark);

  /// Null for an own mail and for one without a clear sender.
  static MailOrigin? of(MailItem mail) {
    final MailItem(:from, :mark, :isOwn) = mail;
    final at = from?.address.lastIndexOf('@') ?? -1;
    if (isOwn || at < 0) return null;
    final written = from!.address;
    final relay = _domainOf(written.substring(at + 1), mark);
    // One form for all of them: who wrote, and the relay behind it. Anybody can
    // write an address that looks as if a relay had made it, but just as well the
    // other one itself. That nobody has confirmed it stands beside both. Only of
    // what was found to be false the address is shown as it stands there.
    if (mark != SenderMark.isFalse) {
      if (hiddenSender(written) case (:final local, :final domain)) {
        return MailOrigin._(
          _cleanLocal(local),
          _domainOf(domain, mark),
          relay,
          mark,
        );
      }
    }
    return MailOrigin._(
      _cleanLocal(written.substring(0, at)),
      relay,
      mail.passedBy,
      mark,
    );
  }

  final String local;
  final String domain;

  /// The domain through which the mail came, if that is confirmed and another one.
  final String? via;
  final SenderMark mark;

  String get address => '$local@$domain';

  /// In the letters of its owner only if it is confirmed: then the check has
  /// also seen that they look like those of nobody else. Otherwise as networks
  /// write it, so that `exаmple.org` with a letter of another alphabet is no
  /// `example.org`.
  static String _domainOf(String written, SenderMark mark) {
    final domain = MailDomain.of(written);
    final shown = mark == SenderMark.none
        ? domain.unicode ?? domain.ascii
        : domain.ascii;
    return shown ?? cleanName(written, longest: 255);
  }

  static final _marks = RegExp(r'(\p{M}{2})\p{M}+', unicode: true);

  /// Without what nobody sees, and without towers of accents that would reach
  /// into the line above.
  static String _cleanLocal(String local) =>
      cleanName(local, longest: 255).replaceAllMapped(_marks, (m) => m[1]!);

  @override
  bool operator ==(Object other) =>
      other is MailOrigin &&
      other.address.toLowerCase() == address.toLowerCase() &&
      other.via == via &&
      other.mark == mark;

  @override
  int get hashCode => Object.hash(address.toLowerCase(), via, mark);
}

extension MailOriginTexts on AppLocalizations {
  /// The same in words, without what is known about the sender.
  String mailOrigin(MailOrigin origin) => [
    '\u2068${origin.address}\u2069',
    if (origin.via case final via?) mailVia('\u2068$via\u2069'),
  ].join(' ');
}
