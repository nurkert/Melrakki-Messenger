// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'public_address.dart';

/// How much is taken from a server that a mail names.
abstract final class WebPictureLimits {
  static const bytes = 10 * 1000 * 1000;
  static const redirects = 3;

  /// For the whole way, with all redirects.
  static const time = Duration(seconds: 20);

  /// So many at once, whatever a mail asks for.
  static const together = 4;
}

/// Nothing is said about why: it could hold an address from the mail.
final class WebPictureFailure implements Exception {
  const WebPictureFailure();
}

/// Loads pictures that a mail names, after somebody has asked for them.
///
/// The server learns that somebody asked, when, and from which internet address:
/// that cannot be avoided, and the button says so. It learns nothing else. There
/// is no cookie, no name of this program, no language, and no page that the
/// question comes from. Only `https` and only the open internet are asked.
final class WebPictures {
  WebPictures({
    @visibleForTesting Future<List<InternetAddress>> Function(String)? lookup,
    @visibleForTesting this._mayAsk = isPublicAddress,
    @visibleForTesting this._trust,
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final Future<List<InternetAddress>> Function(String) _lookup;
  final bool Function(Uint8List) _mayAsk;
  final SecurityContext? _trust;

  var _running = 0;
  final _waiting = <Completer<void>>[];

  /// The bytes of the picture at [address]. Throws only [WebPictureFailure].
  Future<Uint8List> load(Uri address) async {
    if (_running >= WebPictureLimits.together) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _running++;
    }
    // One client for each picture, so that no server sees two over one line.
    final client = HttpClient(context: _trust)
      ..userAgent = null
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = _connect;
    try {
      return await _follow(client, address).timeout(WebPictureLimits.time);
    } on Object {
      throw const WebPictureFailure();
    } finally {
      client.close(force: true);
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeAt(0).complete();
      }
    }
  }

  /// Connects to the address that was looked at, and not to what the name says
  /// a moment later.
  Future<ConnectionTask<Socket>> _connect(
    Uri address,
    String? proxyHost,
    int? proxyPort,
  ) async {
    final host = address.host;
    final own = InternetAddress.tryParse(host);
    final all = own == null ? await _lookup(host) : [own];
    // If one of them lies inside, the server plays a game.
    if (all.isEmpty || !all.every((one) => _mayAsk(one.rawAddress))) {
      throw const WebPictureFailure();
    }
    final first = all.firstWhere(
      (one) => one.type == InternetAddressType.IPv4,
      orElse: () => all.first,
    );
    final plain = await Socket.startConnect(first, address.port);
    final secure = plain.socket.then(
      (socket) => SecureSocket.secure(
        socket,
        host: host,
        context: _trust,
        supportedProtocols: const ['http/1.1'],
      ),
    );
    return ConnectionTask.fromSocket(secure, plain.cancel);
  }

  /// What it claims. Whoever draws it looks at its first bytes.
  static bool _isPicture(ContentType? type) =>
      type?.primaryType == 'image' && type?.subType != 'svg+xml' ||
      type?.mimeType == 'application/octet-stream';

  Future<Uint8List> _follow(HttpClient client, Uri address) async {
    var next = address;
    for (var step = 0; step <= WebPictureLimits.redirects; step++) {
      if (!next.isScheme('https') || next.host.isEmpty) break;
      final request = await client.getUrl(
        // A name and a password in an address would be sent along.
        next.replace(userInfo: '').removeFragment(),
      );
      request
        ..followRedirects = false
        ..persistentConnection = false
        ..headers.removeAll(HttpHeaders.acceptEncodingHeader)
        ..headers.set(HttpHeaders.acceptHeader, 'image/*');
      final answer = await request.close();
      if (answer.isRedirect) {
        final to = answer.headers.value(HttpHeaders.locationHeader);
        if (to == null || to.length > 8192) break;
        next = next.resolve(to);
        continue;
      }
      if (answer.statusCode != HttpStatus.ok ||
          answer.contentLength > WebPictureLimits.bytes ||
          !_isPicture(answer.headers.contentType) ||
          answer.headers.value(HttpHeaders.contentEncodingHeader) != null) {
        break;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in answer) {
        if (bytes.length + part.length > WebPictureLimits.bytes) {
          throw const WebPictureFailure();
        }
        bytes.add(part);
      }
      return bytes.takeBytes();
    }
    throw const WebPictureFailure();
  }
}
