// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart';

import 'html_reader.dart' show seenLetters;

/// Turns the links of one mail into those that may be opened, and compares what
/// their text says with where they lead.
final class LinkReader {
  /// [known] are domains the user deals with. One that only looks like them is
  /// an imitation.
  LinkReader({Iterable<String> known = const []})
    : _known = {for (final name in known) name.toLowerCase()};

  final Set<String> _known;
  final _domains = <String, _Domain>{};
  final _imitations = <_Domain, bool>{};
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
      'matrix' => ShownLink(uri, place: seenLetters(_decoded(uri.path))),
      'http' || 'https' when uri.host.isNotEmpty => _toPage(uri, text),
      _ => null,
    };
  }

  ShownLink _toPage(Uri uri, String text) {
    final target = _domainOf(_decoded(uri.host));
    final named = _namedIn(text);
    final isImitation = _imitations[target] ??= _knownDomains.any(
      target.imitates,
    );
    return ShownLink(
      uri,
      place: target.shown,
      doubts: {
        if (uri.userInfo.isNotEmpty) LinkDoubt.hiddenPlace,
        if (named.any((one) => one.owner != target.owner)) LinkDoubt.otherPlace,
        if (target.isDisguised || isImitation || named.any(target.imitates))
          LinkDoubt.imitation,
      },
    );
  }

  /// The domains in the beginning of [text]. All of them, because one that is
  /// hidden in front of the others could be the right one. An address of a person
  /// names none.
  Set<_Domain> _namedIn(String text) {
    if (!text.contains('.')) return const {};
    // Spaces that nobody sees must not push a name out of what is looked at.
    final words = text.replaceAll(_spaces, ' ').trimLeft();
    final start = words.length > 500 ? words.substring(0, 500) : words;
    final found = <_Domain>{};
    // Whole runs of letters first, or many hyphens would take the square of
    // their number.
    for (final match in _run.allMatches(start)) {
      final before = start.substring(0, match.start);
      final name = match[0]!.replaceAll(_edges, '');
      if (before.endsWith('@') ||
          start.startsWith('@', match.end) ||
          !_name.hasMatch(name)) {
        continue;
      }
      final isAddress = _scheme.hasMatch(before);
      final domain = _domainOf(name);
      // Without a rule in the list it may be a file, such as "Offer.pdf".
      if (isAddress || name.startsWith(_www) || domain.isListed) {
        found.add(domain);
      }
      if (found.length == 8) break;
    }
    return found;
  }

  static final _run = RegExp(r'[\p{L}\p{N}\p{M}.-]+', unicode: true);
  static final _edges = RegExp(r'^[.-]+|[.-]+$');
  static final _name = RegExp(r'\.[\p{L}][^.]+$', unicode: true);
  static final _scheme = RegExp(r'https?://$', caseSensitive: false);
  static final _www = RegExp(r'www\.', caseSensitive: false);
  static final _spaces = RegExp(r'\s+');
  static final _mail = RegExp(r'[^\s<>@:]+@[^\s<>@]+[^\s<>@.,;:)]');

  static final _breaks = RegExp('[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

  /// Keeps the address, the subject and the text. A mail may not name files to
  /// send along, or people who get it unseen: more than one address counts as
  /// another place.
  ShownLink? _toPerson(Uri uri, String text) {
    final address = _decoded(uri.path);
    // A line end would begin a line of the head, such as "Bcc".
    if (_breaks.hasMatch(address)) return null;
    final Map<String, String> asked;
    try {
      // Only forms write a space as a plus.
      asked = uri
          .replace(query: uri.query.replaceAll('+', '%2B'))
          .queryParameters;
    } on Object {
      return null;
    }
    final query = [
      for (final name in const ['subject', 'body'])
        if (asked[name] case final value?)
          '$name=${Uri.encodeComponent(name == 'subject' ? value.replaceAll(_breaks, ' ') : value)}',
    ].join('&');
    final named = {
      for (final match in _mail.allMatches(text)) match[0]!.toLowerCase(),
    };
    final meant = {
      for (final one in address.toLowerCase().split(_between))
        if (one.trim().isNotEmpty) one.trim(),
    };
    return ShownLink(
      Uri(
        scheme: 'mailto',
        path: uri.path,
        query: query.isEmpty ? null : query,
      ),
      place: seenLetters(address),
      doubts: {
        if (meant.length > 1 && !named.containsAll(meant) ||
            named.isNotEmpty && !meant.containsAll(named))
          LinkDoubt.otherPlace,
      },
    );
  }

  static final _between = RegExp('[,;]');
  static final _noDigit = RegExp('[^0-9]');

  /// With a star or a hash it would be a command for the telephone network, such
  /// as one that sends calls elsewhere, and a comma or a "p" dials on.
  static final _number = RegExp(r'^\+?[0-9 ().\-/]{2,40}$');

  ShownLink? _toNumber(Uri uri, String text) {
    final number = _decoded(uri.path).split(';').first;
    if (!_number.hasMatch(number)) return null;
    final called = number.replaceAll(_noDigit, '');
    final named = text.replaceAll(_noDigit, '');
    // Without the first digits, which differ with and without a country.
    final end = named.length > 6 ? named.substring(named.length - 6) : null;
    return ShownLink(
      Uri(scheme: 'tel', path: number.replaceAll(_filling, '')),
      place: number,
      doubts: {if (end != null && !called.endsWith(end)) LinkDoubt.otherPlace},
    );
  }

  static final _filling = RegExp(r'[ ().\-/]');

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
