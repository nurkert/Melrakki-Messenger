// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bridge_text.dart';
import 'safe_pattern.dart';

/// Where a value of a web sign-in is taken from.
enum WebSource {
  cookie,

  /// All cookies of a request in one line.
  cookieHeader,
  header,
  storage,
  userAgent,

  /// A field of the body of a request.
  requestBody,

  /// The address that the page leads to in the end.
  redirectUrl,

  /// Something with a name that the app has to know. Unknown ones cannot be
  /// read.
  special,
}

/// One place in which a value can be found.
final class WebPlace {
  const WebPlace({
    required this.source,
    required this.key,
    this.domain,
    this.url,
  });

  final WebSource source;

  /// The name of the cookie, the header, the entry or the field.
  final String key;

  /// For a cookie: the domain it has to belong to.
  final String? domain;

  /// The address of the request it is taken from. See [WebPage.mayRead].
  final SafePattern? url;
}

/// One value that a bridge needs from the page of a service.
final class WebValue {
  const WebValue({
    required this.id,
    required this.places,
    this.pattern,
    this.isOptional = false,
  });

  /// The name under which the bridge expects the value.
  final String id;

  /// Any of them will do.
  final List<WebPlace> places;
  final SafePattern? pattern;
  final bool isOptional;

  /// Whether the bridge can work with [value].
  bool accepts(String value) =>
      value.isNotEmpty && (pattern?.matches(value) ?? true);
}

/// A cookie that has to be there before the page opens, so that a sign-in goes
/// on which the bridge has begun.
final class WebCookie {
  const WebCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.path = '/',
    this.isHttpOnly = false,
  });

  final String name;
  final Secret value;

  /// Lies within [WebPage.domains]. It is set for encrypted pages only, even if
  /// the bridge does not ask for that.
  final String domain;
  final String path;
  final bool isHttpOnly;
}

/// What a bridge wants to run in the page. Comes only from the API of a
/// confirmed bridge. Runs only in the window of this sign-in, and only in a
/// main frame for which [WebPage.allows] says yes, asked anew for each.
final class WebScripts {
  const WebScripts({this.atStart, this.collect, this.isNeeded = false});

  /// Runs before the scripts of the page. Its result means nothing.
  final String? atStart;

  /// Runs once the document is there and ends with an object that holds some of
  /// the values by their IDs. The others are taken from their places.
  final String? collect;

  /// Whether the sign-in cannot work without [collect].
  final bool isNeeded;
}

/// A frame of another company in the page of a service, for a security check.
final class WebFrame {
  const WebFrame({required this.host, required this.path});

  final String host;

  /// With what its address begins.
  final String path;
}

/// The page of a service on which somebody signs in, and all it may lead to.
final class WebPage {
  const WebPage({
    required this.start,
    required this.domains,
    required this.values,
    this.finishedAt,
    this.asDesktop = false,
    this.asItself = false,
    this.userAgent,
    this.cookies = const [],
    this.scripts,
    this.isBackground = false,
    this.needsReview = false,
    this.closedFrames = const [],
  });

  final Uri start;

  /// Only pages on these domains and below them may open.
  final Set<String> domains;
  final List<WebValue> values;
  final SafePattern? finishedAt;

  /// Whether the service shows the page only to a browser on a computer.
  final bool asDesktop;

  /// Whether the service turns away a browser that names itself differently.
  /// Counts more than [asDesktop].
  final bool asItself;

  /// How the browser should name itself. A wish that may be ignored.
  final String? userAgent;

  final List<WebCookie> cookies;
  final WebScripts? scripts;

  /// Whether the bridge says that nobody has to do anything on the page.
  final bool isBackground;

  /// Whether no profile limits this page: the bridge alone has chosen it. The
  /// user has to see [start], [domains] and the names of [values] and agree
  /// before anything of it opens.
  final bool needsReview;

  /// Frames that the page would like to have. None of them opens: whether they
  /// may is not decided, and nothing reads this list but its own test.
  final List<WebFrame> closedFrames;

  /// Whether [other] is the same in everything: where it begins and may lead,
  /// what is taken from it and how, and what runs in it. A page that is open
  /// already may serve another sign-in only then.
  bool isSameAs(WebPage other) => _all == other._all;

  String get _all => jsonEncode([
    '$start',
    [...domains]..sort(),
    for (final value in values)
      [
        value.id,
        value.pattern?.source,
        value.isOptional,
        for (final place in value.places)
          [place.source.name, place.key, place.domain, place.url?.source],
      ],
    finishedAt?.source,
    asDesktop,
    asItself,
    userAgent,
    for (final cookie in cookies)
      [
        cookie.name,
        cookie.value.use((value) => value),
        cookie.domain,
        cookie.path,
        cookie.isHttpOnly,
      ],
    [scripts?.atStart, scripts?.collect, scripts?.isNeeded],
    isBackground,
    needsReview,
    for (final frame in closedFrames) [frame.host, frame.path],
  ]);

  /// Whether [address] may open in the window of this sign-in.
  bool allows(String address) {
    final host = secureHost(address);
    return host != null && domains.any((domain) => isWithin(host, domain));
  }

  /// Whether a value may be taken from [place] at [address], which is that of
  /// the page or of the request. Has to be asked every time: the pattern of a
  /// place can fit addresses that do not belong to this sign-in.
  bool mayRead(WebPlace place, String address) {
    if (!allows(address)) return false;
    final domain = place.domain;
    return (domain == null || isWithin(secureHost(address)!, domain)) &&
        (place.url?.matches(address) ?? true);
  }

  /// Whether [address] shows that the sign-in is over.
  bool isFinishedAt(String address) =>
      allows(address) && (finishedAt?.matches(address) ?? false);
}

/// Strict on purpose: no user name, port, backslash, space or other alphabet,
/// so that no two programs can read a different host out of the address.
final _address = RegExp(r'^https://([a-z0-9.-]+)(?:[/?#][!-\[\]-~]*)?$');
final _domain = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{0,61}[a-z0-9]$',
);

bool isDomain(String text) => text.length <= 253 && _domain.hasMatch(text);

bool isWithin(String host, String domain) =>
    host == domain || host.endsWith('.$domain');

/// The host of an encrypted address. Null for everything unusual.
String? secureHost(String address) {
  if (address.length > 2048) return null;
  final host = _address.firstMatch(address)?[1];
  return host != null && isDomain(host) ? host : null;
}
