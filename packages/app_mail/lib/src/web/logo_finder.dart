// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../content/run_apart.dart';
import '../talks/filing_rules.dart';
import '../view/html_reader.dart' show parseBounded;
import 'web_pictures.dart';

/// Draws a picture from the web anew, small and without anything else that its
/// file holds. Null if it is none, or none that can stand for somebody. It comes
/// from the app, because pictures are opened there.
typedef DrawLogo = Future<Uint8List?> Function(Uint8List file);

/// How much is asked of the website of a sender.
abstract final class LogoLimits {
  /// The links to icons stand at the beginning of a page.
  static const page = 256 * 1024;
  static const picture = 1000 * 1000;

  /// Icons that the page names and that are tried.
  static const named = 4;

  /// For reading the page, on an isolate of its own.
  static const reading = Duration(seconds: 2);
}

/// Where logos come from.
abstract interface class LogoSource {
  /// The logo of [domain], which is the part of a domain that belongs to
  /// somebody. Null if it has none that is fit. Throws [WebPictureFailure] if
  /// nobody there has answered.
  Future<Uint8List?> find(String domain);

  /// Ends what is on its way.
  void close();
}

/// Finds the logo of a domain: the icon that its own website has for phones and
/// browsers. Nobody else is asked, also no service that collects such pictures
/// and no other domain to which the website points or passes on. So nobody can
/// borrow the logo of somebody else by a link to it, and no third one learns who
/// writes to the user.
///
/// The website learns what [WebPictures] says: an internet address, and when.
/// The address of a mail or of a person never gets here.
final class LogoFinder implements LogoSource {
  LogoFinder(this._web, this._draw, {@visibleForTesting this._port = 443});

  final WebPictures _web;
  final int _port;
  final DrawLogo _draw;

  @override
  Future<Uint8List?> find(String domain) async {
    if (ownerOf('x@$domain') != domain) return null;
    var isSilent = true;
    Uri? home;
    final named = <Uri>{};
    for (final host in [domain, 'www.$domain']) {
      final front = Uri(scheme: 'https', host: host, port: _port, path: '/');
      try {
        final page = await _web.ask(
          front,
          accept: 'text/html',
          takes: (type) => type?.mimeType == 'text/html',
          most: LogoLimits.page,
          cuts: true,
          mayGo: (address) => _isOf(address, domain),
        );
        isSilent = false;
        home ??= page.address;
        named.addAll(await _iconsIn(page));
      } on WebPictureFailure catch (failure) {
        if (!failure.isSilent) {
          isSilent = false;
          home ??= front;
        }
      }
      if (named.isNotEmpty) break;
    }
    if (isSilent) throw const WebPictureFailure();
    for (final address in {
      ...named
          .where((address) => _isOf(address, domain))
          .take(LogoLimits.named),
      // Where phones look for it if the page names none.
      home!.resolve('/apple-touch-icon.png'),
      // And browsers, for as long as there are icons. It is small.
      home.resolve('/favicon.ico'),
    }) {
      try {
        final icon = await _web.ask(
          address,
          accept: 'image/*',
          takes: WebPictures.isPicture,
          most: LogoLimits.picture,
          mayGo: (address) => _isOf(address, domain),
        );
        if (await _draw(icon.bytes) case final logo?) return logo;
      } on WebPictureFailure {
        // The next one may be there.
      }
    }
    return null;
  }

  @override
  void close() => _web.close();

  static bool _isOf(Uri address, String domain) =>
      ownerOf('x@${address.host}') == domain;

  static Future<List<Uri>> _iconsIn(WebAnswer page) async {
    final found = await runApart(page.bytes, _read, LogoLimits.reading);
    return [
      for (final link in found.answer ?? const <String>[])
        ?_resolved(page.address, link),
    ];
  }

  static Uri? _resolved(Uri page, String link) {
    try {
      return page.resolve(link);
    } on FormatException {
      return null;
    }
  }

  static List<String> _read(Uint8List bytes) =>
      iconsOf(utf8.decode(bytes, allowMalformed: true));
}

/// Of the HTML of a page, where it says that its icons are: first those for a
/// phone, which are drawn to stand alone, and the largest of each kind first. Not
/// those that are too small, and none of a kind that is not drawn here.
@visibleForTesting
List<String> iconsOf(String html) {
  final end = html.indexOf(_headEnd);
  final document = parseBounded(end < 0 ? html : html.substring(0, end))
      .document;
  final base = document.querySelector('base')?.attributes['href'];
  final found = <({bool isForPhones, int side, String link})>[];
  for (final element in document.querySelectorAll('link')) {
    final link = element.attributes['href']?.trim() ?? '';
    final kinds = (element.attributes['rel'] ?? '').toLowerCase().split(_gaps);
    final isForPhones = kinds.any(
      const {'apple-touch-icon', 'apple-touch-icon-precomposed'}.contains,
    );
    if (!isForPhones && !kinds.contains('icon') ||
        link.isEmpty ||
        link.length > 2000 ||
        link.startsWith('data:') ||
        _notDrawn.hasMatch(link) ||
        _notDrawnType.hasMatch(element.attributes['type'] ?? '')) {
      continue;
    }
    final sides = [
      for (final size in _size.allMatches(element.attributes['sizes'] ?? ''))
        int.parse(size[1]!),
    ]..sort();
    final side = sides.lastOrNull;
    // One that does not say it can be of any size. A browser takes 16 for it.
    if (side != null && side < 48) continue;
    found.add((isForPhones: isForPhones, side: side ?? 0, link: link));
  }
  int rank(({bool isForPhones, int side, String link}) one) =>
      (one.isForPhones ? 1 << 20 : 0) + one.side;
  found.sort((a, b) => rank(b).compareTo(rank(a)));
  return [
    for (final one in found)
      if (base == null)
        one.link
      else
        ?switch (Uri.tryParse(base)) {
          null => null,
          final base => _joined(base, one.link),
        },
  ];
}

String? _joined(Uri base, String link) {
  try {
    return '${base.resolve(link)}';
  } on FormatException {
    return null;
  }
}

final _headEnd = RegExp(r'</head|<body', caseSensitive: false);
final _gaps = RegExp(r'\s+');
final _size = RegExp(r'\b(\d{1,4})x\d{1,4}\b', caseSensitive: false);

/// Drawings made of code, and the old format of Windows.
final _notDrawn = RegExp(r'\.(?:svgz?|ico)(?:[?#]|$)', caseSensitive: false);
final _notDrawnType = RegExp('svg|icon', caseSensitive: false);
