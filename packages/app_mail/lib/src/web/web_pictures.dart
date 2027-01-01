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

  /// For one address, if there are others to try.
  static const connecting = Duration(seconds: 4);

  /// Of the addresses that a name has, so many are tried.
  static const addresses = 4;

  /// So many at once, whatever a mail asks for.
  static const together = 4;

  /// A server can take a connection and never say a word. Dart cannot take back
  /// an encrypted one that has only begun, so no more than these stay behind:
  /// a phone has 256 files and connections for the whole app.
  static const silent = 12;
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
    @visibleForTesting this._mayAsk = isPublicAddress,
    @visibleForTesting this._trust,
    @visibleForTesting this._port = 443,
    @visibleForTesting this._time = WebPictureLimits.time,
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final Future<List<InternetAddress>> Function(String) _lookup;
  final bool Function(Uint8List) _mayAsk;
  final SecurityContext? _trust;

  /// The only one that is asked. A mail does not knock at other doors.
  final int _port;
  final Duration _time;

  var _running = 0;
  final _waiting = <Completer<void>>[];
  var _beginning = 0;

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
  int get beginning => _beginning;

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
    var isOver = false;
    var isSilent = true;
    // One client for each picture, so that no server sees two over one line.
    final client = HttpClient(context: _trust)
      ..userAgent = null
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (address, _, _) => _connect(address, () => isOver);
    _clients.add(client);
    try {
      if (_isClosed) throw const WebPictureFailure();
      return await _follow(
        client,
        address,
        accept: accept,
        takes: takes,
        most: most,
        cuts: cuts,
        mayGo: mayGo,
        onAnswer: () => isSilent = false,
      ).timeout(_time);
    } on Object {
      throw WebPictureFailure(isSilent: isSilent);
    } finally {
      isOver = true;
      _clients.remove(client);
      client.close(force: true);
      if (_waiting.isEmpty) {
        _running--;
      } else {
        _waiting.removeAt(0).complete();
      }
    }
  }

  /// Names that are not of the open internet. Only to ask for them would tell
  /// the network around the user, or the operator of its DNS, about the mail.
  static final _inside = RegExp(
    r'(?:^|\.)(?:local|localhost|internal|lan|home|corp|intranet|private'
    r'|home\.arpa|onion|test|invalid)\.?$',
    caseSensitive: false,
  );

  /// Connects to the addresses that were looked at, and not to what the name
  /// says a moment later.
  Future<ConnectionTask<Socket>> _connect(
    Uri address,
    bool Function() isOver,
  ) async {
    final host = address.host;
    if (address.port != _port) throw const WebPictureFailure();
    final own = InternetAddress.tryParse(host);
    if (own == null && (!host.contains('.') || _inside.hasMatch(host))) {
      throw const WebPictureFailure();
    }
    final all = own == null ? await _lookup(host) : [own];
    // If one of them lies inside, the server plays a game.
    if (all.isEmpty || !all.every((one) => _mayAsk(one.rawAddress))) {
      throw const WebPictureFailure();
    }
    bool isShort(InternetAddress one) => one.type == InternetAddressType.IPv4;
    final inOrder = [
      ...all.where(isShort),
      ...all.where((one) => !isShort(one)),
    ];
    return ConnectionTask.fromSocket(
      _secured(host, inOrder.take(WebPictureLimits.addresses), isOver),
      () {},
    );
  }

  Future<Socket> _secured(
    String host,
    Iterable<InternetAddress> addresses,
    bool Function() isOver,
  ) async {
    final socket = await _firstOf(addresses, isOver);
    if (_beginning >= WebPictureLimits.silent) {
      socket.destroy();
      throw const WebPictureFailure();
    }
    _beginning++;
    try {
      final secure = await SecureSocket.secure(
        socket,
        host: host,
        context: _trust,
        supportedProtocols: const ['http/1.1'],
      );
      if (!isOver()) return secure;
      secure.destroy();
      throw const WebPictureFailure();
    } finally {
      _beginning--;
    }
  }

  /// One of the two kinds of addresses may lead nowhere in this network.
  Future<Socket> _firstOf(
    Iterable<InternetAddress> addresses,
    bool Function() isOver,
  ) async {
    for (final address in addresses) {
      final Socket socket;
      try {
        socket = await Socket.connect(
          address,
          _port,
          timeout: WebPictureLimits.connecting,
        );
      } on SocketException {
        if (isOver()) break;
        continue;
      }
      if (!isOver()) return socket;
      socket.destroy();
      break;
    }
    throw const WebPictureFailure();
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
