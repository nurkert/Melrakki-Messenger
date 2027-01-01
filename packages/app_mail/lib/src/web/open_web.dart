// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'public_address.dart';

/// Nobody could be asked. Nothing is said about why: it could hold an address
/// from the mail.
final class OpenWebFailure implements Exception {
  const OpenWebFailure();
}

abstract final class OpenWebLimits {
  /// For one address, if there are others to try.
  static const connecting = Duration(seconds: 4);

  /// Of the addresses that a name has, so many are tried.
  static const addresses = 4;

  /// A server can take a connection and never say a word. Dart cannot take back
  /// an encrypted one that has only begun, so no more than these stay behind:
  /// a phone has 256 files and connections for the whole app.
  static const silent = 12;
}

/// Names that are not of the open internet. Only to ask for them would tell
/// the network around the user, or the operator of its DNS, about the mail.
final _inside = RegExp(
  r'(?:^|\.)(?:local|localhost|internal|lan|home|corp|intranet|private'
  r'|home\.arpa|onion|test|invalid)\.?$',
  caseSensitive: false,
);

/// Whether [host] is a name that the open internet can know.
bool isOpenName(String host) => host.contains('.') && !_inside.hasMatch(host);

/// Connects to servers that a mail names: only encrypted, only at [_port] and
/// only in the open internet. They see the internet address of the user and
/// nothing else: no name of this program, no cookie, no other line of it.
final class OpenWeb {
  OpenWeb({
    Future<List<InternetAddress>> Function(String)? lookup,
    this._mayAsk = isPublicAddress,
    this._trust,
    this._port = 443,
  }) : _lookup = lookup ?? InternetAddress.lookup;

  final Future<List<InternetAddress>> Function(String) _lookup;
  final bool Function(Uint8List) _mayAsk;
  final SecurityContext? _trust;

  /// The only one that is asked. A mail does not knock at other doors.
  final int _port;

  var _beginning = 0;

  /// Connections that are not encrypted yet.
  int get beginning => _beginning;

  /// Gives [work] a client of its own, so that no server sees two requests over
  /// one line, and ends everything of it after [time]. Redirects are for [work]:
  /// it has to switch them off in each request.
  Future<T> ask<T>(
    Duration time,
    Future<T> Function(HttpClient client) work,
  ) async {
    var isOver = false;
    final client = HttpClient(context: _trust)
      ..userAgent = null
      ..autoUncompress = false
      ..findProxy = ((_) => 'DIRECT')
      ..connectionFactory = (address, _, _) => _connect(address, () => isOver);
    try {
      return await work(client).timeout(time);
    } finally {
      isOver = true;
      client.close(force: true);
    }
  }

  /// Connects to the addresses that were looked at, and not to what the name
  /// says a moment later.
  Future<ConnectionTask<Socket>> _connect(
    Uri address,
    bool Function() isOver,
  ) async {
    final host = address.host;
    if (address.port != _port) throw const OpenWebFailure();
    final own = InternetAddress.tryParse(host);
    if (own == null && !isOpenName(host)) throw const OpenWebFailure();
    final all = own == null ? await _lookup(host) : [own];
    // If one of them lies inside, the server plays a game.
    if (all.isEmpty || !all.every((one) => _mayAsk(one.rawAddress))) {
      throw const OpenWebFailure();
    }
    bool isShort(InternetAddress one) => one.type == InternetAddressType.IPv4;
    final inOrder = [
      ...all.where(isShort),
      ...all.where((one) => !isShort(one)),
    ];
    return ConnectionTask.fromSocket(
      _secured(host, inOrder.take(OpenWebLimits.addresses), isOver),
      () {},
    );
  }

  Future<Socket> _secured(
    String host,
    Iterable<InternetAddress> addresses,
    bool Function() isOver,
  ) async {
    final socket = await _firstOf(addresses, isOver);
    if (_beginning >= OpenWebLimits.silent) {
      socket.destroy();
      throw const OpenWebFailure();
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
      throw const OpenWebFailure();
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
          timeout: OpenWebLimits.connecting,
        );
      } on SocketException {
        if (isOver()) break;
        continue;
      }
      if (!isOver()) return socket;
      socket.destroy();
      break;
    }
    throw const OpenWebFailure();
  }
}
