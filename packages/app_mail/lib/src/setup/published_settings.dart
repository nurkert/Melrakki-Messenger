// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:xml/xml.dart';

/// Fetches what [address] holds, or null if nothing of use is there.
typedef FetchSettings = Future<String?> Function(Uri address);

/// What a provider publishes about its servers, in the form that Thunderbird has
/// made common. Only the servers of the domain itself are asked, only over
/// HTTPS, and they learn the domain and no address. Both places are asked at
/// once, and the first one counts.
Future<MailSettings?> publishedSettings(
  String domain, {
  FetchSettings fetch = fetchSettings,
}) async {
  for (final text in [
    for (final place in [
      Uri.https('autoconfig.$domain', '/mail/config-v1.1.xml'),
      Uri.https(domain, '/.well-known/autoconfig/mail/config-v1.1.xml'),
    ])
      fetch(place).onError((_, _) => null),
  ]) {
    final found = await text;
    if (found == null) continue;
    if (readSettings(found, domain) case final settings?) return settings;
  }
  return null;
}

/// Limits of an answer that nobody has reason to pass.
const _longest = 64 << 10;
const _time = Duration(seconds: 6);

/// Nothing is sent but the request itself, and no step leaves HTTPS.
Future<String?> fetchSettings(Uri address, {SecurityContext? trusted}) async {
  final client = HttpClient(context: trusted)
    ..connectionTimeout = _time
    ..userAgent = null;
  Future<String?> ask() async {
    var at = address;
    for (var hops = 0; hops < 4; hops++) {
      if (!at.isScheme('https') || at.userInfo.isNotEmpty) return null;
      final request = await client.getUrl(at);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        final target = response.headers.value(HttpHeaders.locationHeader);
        unawaited(response.drain<void>().onError((_, _) {}));
        if (target == null) return null;
        at = at.resolve(target);
        continue;
      }
      if (response.statusCode != HttpStatus.ok) return null;
      final bytes = BytesBuilder();
      await for (final part in response) {
        bytes.add(part);
        if (bytes.length > _longest) return null;
      }
      return utf8.decode(bytes.takeBytes(), allowMalformed: true);
    }
    return null;
  }

  try {
    return await ask().timeout(_time);
  } on Object {
    // There is none, or it does not answer. Why does not matter.
    return null;
  } finally {
    client.close(force: true);
  }
}

/// The best servers that [text] names for [domain], or null. Without encryption
/// none counts. The user name still has the words that stand for the address, see
/// [filledIn]: whoever looks for servers does not know it, and no name of a server
/// can have a part of it.
MailSettings? readSettings(String text, String domain) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(text);
  } on XmlException {
    return null;
  }
  ({MailServer server, String userName})? best(String kind, String type) {
    ({MailServer server, String userName})? found;
    for (final one in document.findAllElements(kind)) {
      if (one.getAttribute('type')?.toLowerCase() != type) continue;
      String textOf(String name) =>
          one.getElement(name)?.innerText.trim() ?? '';
      final security = switch (textOf('socketType').toUpperCase()) {
        'SSL' => TransportSecurity.tls,
        'STARTTLS' => TransportSecurity.startTls,
        _ => null,
      };
      if (security == null) continue;
      final ways = [
        for (final way in one.findElements('authentication'))
          way.innerText.trim().toLowerCase(),
      ];
      // Within the encryption a plain password is as good as any other way.
      if (ways.isNotEmpty &&
          !ways.any((way) => way.startsWith('password') || way == 'plain')) {
        continue;
      }
      final MailServer server;
      try {
        server = MailServer(
          host: textOf('hostname').replaceAll('%EMAILDOMAIN%', domain),
          port: int.tryParse(textOf('port')) ?? 0,
          security: security,
        );
      } on AccountException {
        continue;
      }
      // A name without a dot, or a number, is nothing that a provider has.
      if (!server.host.contains('.') ||
          InternetAddress.tryParse(server.host) != null) {
        continue;
      }
      final userName = textOf('username');
      final candidate = (
        server: server,
        userName: userName.isEmpty ? '%EMAILADDRESS%' : userName,
      );
      if (security == TransportSecurity.tls) return candidate;
      found ??= candidate;
    }
    return found;
  }

  final incoming = best('incomingServer', 'imap');
  final outgoing = best('outgoingServer', 'smtp');
  if (incoming == null || outgoing == null) return null;
  return MailSettings(
    userName: incoming.userName,
    incoming: incoming.server,
    outgoing: outgoing.server,
  );
}

/// A published user name for [address].
String filledIn(String text, String address) {
  final at = address.lastIndexOf('@');
  return text
      .replaceAll('%EMAILADDRESS%', address)
      .replaceAll('%EMAILLOCALPART%', address.substring(0, at))
      .replaceAll('%EMAILDOMAIN%', address.substring(at + 1));
}
