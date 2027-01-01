// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:meta/meta.dart';

import 'open_web.dart';
import 'public_address.dart';

/// How much is taken from a server that a mail names.
abstract final class WebPictureLimits {
  static const bytes = 10 * 1000 * 1000;
  static const redirects = 3;

  /// For the whole way, with all redirects.
  static const time = Duration(seconds: 20);

  /// So many at once, whatever a mail asks for.
  static const together = 4;

  static const silent = OpenWebLimits.silent;
}

/// Nothing is said about why: it could hold an address from the mail.
final class WebPictureFailure implements Exception {
  const WebPictureFailure({this.isSilent = true});

  /// No server has answered at all, as without a connection.
  final bool isSilent;
}

/// What a server has answered, and where that was after all redirects.
typedef WebAnswer = ({Uri address, Uint8List bytes});

/// Loads pictures that a mail names, after somebody has asked for them.
///
/// The server learns that somebody asked, when, and from which internet address:
/// that cannot be avoided, and the button says so. It learns nothing else. There
/// is no cookie, no name of this program, no language, and no page that the
/// question comes from. Only `https` and only the open internet are asked.
final class WebPictures {
  WebPictures({
    @visibleForTesting Future<List<InternetAddress>> Function(String)? lookup,
    @visibleForTesting bool Function(Uint8List) mayAsk = isPublicAddress,
    @visibleForTesting SecurityContext? trust,
    @visibleForTesting int port = 443,
    @visibleForTesting this._time = WebPictureLimits.time,
  }) : _web = OpenWeb(lookup: lookup, mayAsk: mayAsk, trust: trust, port: port);

  final OpenWeb _web;
  final Duration _time;

  var _running = 0;
  final _waiting = <Completer<void>>[];

  final _clients = <HttpClient>{};
  var _isClosed = false;

  /// Ends what is on its way. Nothing is asked after it.
  void close() {
    _isClosed = true;
    for (final client in [..._clients]) {
      client.close(force: true);
    }
  }

  /// Connections that are not encrypted yet.
  @visibleForTesting
  int get beginning => _web.beginning;

  /// The bytes of the picture at [address]. Throws only [WebPictureFailure].
  Future<Uint8List> load(Uri address) async =>
      (await ask(address, accept: 'image/*', takes: isPicture)).bytes;

  /// What is at [address], if its type is one that [takes] says yes to. Throws
  /// only [WebPictureFailure].
  ///
  /// [mayGo] is asked before each step, also after a redirect. Of more than
  /// [most] bytes nothing is returned, or with [cuts] the beginning.
  Future<WebAnswer> ask(
    Uri address, {
    required String accept,
    required bool Function(ContentType? type) takes,
    int most = WebPictureLimits.bytes,
    bool cuts = false,
    bool Function(Uri address)? mayGo,
  }) async {
    if (_running >= WebPictureLimits.together) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _running++;
    }
    var isSilent = true;
    HttpClient? own;
    try {
      if (_isClosed) throw const WebPictureFailure();
      return await _web.ask(_time, (client) {
        _clients.add(own = client);
        return _follow(
          client,
          address,
          accept: accept,
          takes: takes,
          most: most,
          cuts: cuts,
          mayGo: mayGo,
          onAnswer: () => isSilent = false,
        );
      });
    } on Object {
      throw WebPictureFailure(isSilent: isSilent);
    } finally {
      _clients.remove(own);
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeAt(0).complete();
      }
    }
  }

  /// What it claims. Whoever draws it looks at its first bytes.
  static bool isPicture(ContentType? type) =>
      type?.primaryType == 'image' && type?.subType != 'svg+xml' ||
      type?.mimeType == 'application/octet-stream';

  Future<WebAnswer> _follow(
    HttpClient client,
    Uri address, {
    required String accept,
    required bool Function(ContentType? type) takes,
    required int most,
    required bool cuts,
    required bool Function(Uri address)? mayGo,
    required void Function() onAnswer,
  }) async {
    var next = address;
    for (var step = 0; step <= WebPictureLimits.redirects; step++) {
      if (!next.isScheme('https') || next.host.isEmpty) break;
      if (!(mayGo?.call(next) ?? true)) break;
      final request = await client.getUrl(
        // A name and a password in an address would be sent along.
        next.replace(userInfo: '').removeFragment(),
      );
      request
        ..followRedirects = false
        ..persistentConnection = false
        ..headers.removeAll(HttpHeaders.acceptEncodingHeader)
        ..headers.set(HttpHeaders.acceptHeader, accept);
      final answer = await request.close();
      onAnswer();
      if (answer.isRedirect) {
        final to = answer.headers.value(HttpHeaders.locationHeader);
        if (to == null || to.length > 8192) break;
        next = next.resolve(to);
        continue;
      }
      if (answer.statusCode != HttpStatus.ok ||
          !cuts && answer.contentLength > most ||
          !takes(answer.headers.contentType) ||
          answer.headers.value(HttpHeaders.contentEncodingHeader) != null) {
        break;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in answer) {
        final room = most - bytes.length;
        if (part.length > room) {
          if (!cuts) throw const WebPictureFailure();
          bytes.add(part.sublist(0, room));
          break;
        }
        bytes.add(part);
      }
      return (address: next, bytes: bytes.takeBytes());
    }
    throw const WebPictureFailure();
  }
}
