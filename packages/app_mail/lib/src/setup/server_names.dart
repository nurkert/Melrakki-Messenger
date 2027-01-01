// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import '../content/mail_head.dart' show MailDomain;

/// Whether two names belong to the same owner by the Public Suffix List. A name of
/// which the list knows nothing belongs to nobody.
bool isSameOwner(String one, String other) {
  final owner = MailDomain.of(one).registrable;
  return owner != null && owner == MailDomain.of(other).registrable;
}

/// Names of the owner of [host] that stand in [certificate], in small letters,
/// those with a `*` too.
///
/// This is a search for letters and proves nothing. It says where to look next,
/// and the certificate is checked there from the beginning.
Set<String> ownNamesIn(X509Certificate certificate, String host) {
  final owner = MailDomain.of(host).registrable;
  return owner == null ? const {} : ownNamesInBytes(certificate.der, owner);
}

Set<String> ownNamesInBytes(List<int> der, String owner) {
  final text = latin1.decode(der);
  return {
    for (final found in RegExp(
      r'(?:\*\.)?(?:[a-z0-9_-]{1,64}\.)*'
      '${RegExp.escape(owner)}'
      // What follows in a certificate can look like a digit.
      r'(?![a-z-]|\.[a-z0-9])',
      caseSensitive: false,
    ).allMatches(text).take(200))
      _withoutLength(found[0]!).toLowerCase(),
  };
}

/// The byte before a name is its length, which can look like a letter.
String _withoutLength(String name) =>
    name.codeUnitAt(0) == name.length - 1 ? name.substring(1) : name;

/// Whether [names] of a certificate fit to [host].
bool areFor(Set<String> names, String host) {
  final dot = host.indexOf('.');
  return names.contains(host) ||
      dot > 0 && names.contains('*${host.substring(dot)}');
}

final _hostName = RegExp(
  r'^(?:\*\.)?(?:[a-z0-9-]{1,63}\.)+[a-z][a-z0-9-]{1,62}$',
  caseSensitive: false,
);

/// For whom a certificate says that it is, if that is the name of a server.
String? nameOn(X509Certificate certificate) {
  final name = RegExp(r'(?:^|[/,])\s*CN\s*=\s*([^/,]+)')
      .firstMatch(certificate.subject)?[1]
      ?.trim();
  return name != null && name.length < 254 && _hostName.hasMatch(name)
      ? name.toLowerCase()
      : null;
}

/// Whether one letter is missing, too many, another one or in the wrong place.
bool isOneSlipAway(String one, String other) {
  if (one == other || (one.length - other.length).abs() > 1) return false;
  var start = 0;
  while (start < one.length &&
      start < other.length &&
      one[start] == other[start]) {
    start++;
  }
  var end = 0;
  while (end < one.length - start &&
      end < other.length - start &&
      one[one.length - 1 - end] == other[other.length - 1 - end]) {
    end++;
  }
  final (a, b) = (
    one.substring(start, one.length - end),
    other.substring(start, other.length - end),
  );
  return a.length <= 1 && b.length <= 1 ||
      a.length == 2 && b.length == 2 && a[0] == b[1] && a[1] == b[0];
}
