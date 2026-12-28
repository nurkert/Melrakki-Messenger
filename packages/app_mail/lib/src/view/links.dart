// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart';

/// Turns the links of one mail into those that may be opened, and compares what
/// their text says with where they lead.
final class LinkReader {
  /// [known] are domains the user deals with. One that only looks like them is
  /// an imitation.
  LinkReader({Iterable<String> known = const []})
    : _known = {for (final name in known) name.toLowerCase()};

  final Set<String> _known;
  final _domains = <String, _Domain>{};
  late final _knownDomains = [for (final name in _known) _domainOf(name)];

  static const _longest = 8192;
  static final _controls = RegExp('[\u0000-\u0020\u007F-\u009F]');

  /// Null if it is of a kind that is never opened. [text] is what the mail shows
  /// for it.
  ShownLink? read(String? address, String text) {
    if (address == null || address.length > _longest) return null;
    // Browsers skip these signs, so "java\nscript:" is a script for them.
    final uri = Uri.tryParse(address.replaceAll(_controls, ''));
    if (uri == null) return null;
    return switch (uri.scheme) {
      'mailto' => _toPerson(uri, text),
      'tel' => _toNumber(uri, text),
      'matrix' => ShownLink(uri, place: _decoded(uri.path)),
      'http' || 'https' when uri.host.isNotEmpty => _toPage(uri, text),
      _ => null,
    };
  }

  ShownLink _toPage(Uri uri, String text) {
    final target = _domainOf(_decoded(uri.host));
    final named = _namedIn(text);
    return ShownLink(
      uri,
      place: target.shown,
      doubts: {
        if (uri.userInfo.isNotEmpty) LinkDoubt.hiddenPlace,
        if (named != null && named.owner != target.owner) LinkDoubt.otherPlace,
        if (target.isDisguised ||
            [?named, ..._knownDomains].any(target.imitates))
          LinkDoubt.imitation,
      },
    );
  }

  static final _host = RegExp(
    r'(https?://|www\.)?((?:[\p{L}\p{N}-]+\.)+[\p{L}][\p{L}\p{N}-]+)'
    r'(?![\p{L}\p{N}@-])',
    unicode: true,
    caseSensitive: false,
  );

  /// The first domain in [text]. An address of a person names none.
  _Domain? _namedIn(String text) {
    final start = text.length > 500 ? text.substring(0, 500) : text;
    for (final match in _host.allMatches(start)) {
      if (match.start > 0 && start[match.start - 1] == '@') continue;
      final domain = _domainOf(
        '${match[1] == 'www.' ? 'www.' : ''}${match[2]}',
      );
      // Without a rule in the list it may be a file, such as "Offer.pdf".
      if (match[1] != null || domain.isListed) return domain;
    }
    return null;
  }

  static final _mail = RegExp(r'[^\s<>@:]+@[^\s<>@]+[^\s<>@.,;:)]');

  /// Keeps the address, the subject and the text. A mail may not name files to
  /// send along, or people who get it unseen.
  ShownLink? _toPerson(Uri uri, String text) {
    final address = _decoded(uri.path);
    final Map<String, String> asked;
    try {
      asked = uri.queryParameters;
    } on Object {
      return null;
    }
    final query = [
      for (final name in const ['subject', 'body'])
        if (asked[name] case final value?)
          '$name=${Uri.encodeComponent(value)}',
    ].join('&');
    final named = _mail.stringMatch(text)?.toLowerCase();
    return ShownLink(
      Uri(
        scheme: 'mailto',
        path: uri.path,
        query: query.isEmpty ? null : query,
      ),
      place: address,
      doubts: {
        if (named != null && !address.toLowerCase().contains(named))
          LinkDoubt.otherPlace,
      },
    );
  }

  static final _noDigit = RegExp('[^0-9]');

  ShownLink _toNumber(Uri uri, String text) {
    final number = _decoded(uri.path);
    final called = number.replaceAll(_noDigit, '');
    final named = text.replaceAll(_noDigit, '');
    // Without the first digits, which differ with and without a country.
    final end = named.length > 6 ? named.substring(named.length - 6) : null;
    return ShownLink(
      uri,
      place: number,
      doubts: {if (end != null && !called.endsWith(end)) LinkDoubt.otherPlace},
    );
  }

  static String _decoded(String text) {
    try {
      return Uri.decodeComponent(text);
    } on Object {
      return text;
    }
  }

  _Domain _domainOf(String name) =>
      _domains[name] ??= _Domain(name.toLowerCase());
}

final class _Domain {
  factory _Domain(String name) {
    final domain = MailDomain.of(name);
    final readable = domain.unicode ?? name;
    final looks = Looks.of(readable);
    final registrable = domain.registrable;
    return _Domain._(
      owner: registrable ?? _withoutWww(domain.ascii ?? name),
      isListed: registrable != null,
      isDisguised: looks.isDisguised,
      ownerLooks: registrable == null
          ? Looks.of(_withoutWww(readable))
          : Looks.of(MailDomain.of(registrable).unicode ?? registrable),
      shown: looks.isDisguised ? domain.ascii ?? name : readable,
    );
  }

  const _Domain._({
    required this.owner,
    required this.isListed,
    required this.isDisguised,
    required this.ownerLooks,
    required this.shown,
  });

  static String _withoutWww(String name) =>
      name.startsWith('www.') ? name.substring(4) : name;

  final String owner;
  final bool isListed;
  final bool isDisguised;
  final Looks ownerLooks;
  final String shown;

  bool imitates(_Domain other) =>
      owner != other.owner && ownerLooks.isLike(other.ownerLooks);
}
