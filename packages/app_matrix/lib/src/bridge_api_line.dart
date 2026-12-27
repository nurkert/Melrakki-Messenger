// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_bridges/app_bridges.dart';
import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import 'secure_http.dart';

/// The way to the API of one bridge. It has connections of its own, so nothing
/// of the Matrix account goes along, and closing it ends only these.
final class BridgeApiLine implements ApiLine {
  BridgeApiLine({
    @visibleForTesting http.Client? inner,
    @visibleForTesting bool allowLoopback = false,
  }) : _http = SecureHttpClient(inner: inner, allowLoopback: allowLoopback);

  final SecureHttpClient _http;
  final _closed = Completer<void>();

  @override
  Future<ApiReply> send(ApiRequest request) async {
    if (_closed.isCompleted) throw const ApiLineBroken(isSent: false);
    final ended = Completer<void>();
    void end() => ended.isCompleted ? null : ended.complete();
    var isTimeout = false;
    final limit = Timer(request.limit, () {
      isTimeout = true;
      end();
    });
    unawaited(_closed.future.then((_) => end()));
    unawaited(request.ended?.then((_) => end()));
    try {
      final sent = http.AbortableRequest(
        request.method.name.toUpperCase(),
        request.address,
        abortTrigger: ended.future,
      );
      request.token?.use(
        (token) => sent.headers['authorization'] = 'Bearer $token',
      );
      if (request.method == ApiMethod.post) {
        sent
          ..headers['content-type'] = 'application/json'
          ..bodyBytes = request.body?.use(utf8.encode) ?? utf8.encode('{}');
      }
      final reply = await Future.any([
        _http.send(sent),
        // Also if whatever is below does not know how to give up.
        ended.future.then<Never>((_) => throw const ApiLineBroken()),
      ]);
      final bytes = BytesBuilder(copy: false);
      await for (final part in reply.stream) {
        bytes.add(part);
        if (ended.isCompleted || bytes.length > request.maxBytes) {
          throw const ApiLineBroken();
        }
      }
      return ApiReply(
        reply.statusCode,
        utf8.decode(bytes.takeBytes(), allowMalformed: true),
      );
      // Whatever it is, it can name the address and what stands in it.
    } catch (problem) {
      throw ApiLineBroken(
        isSent: _canHaveArrived(problem),
        isTimeout: isTimeout,
      );
    } finally {
      limit.cancel();
      end();
    }
  }

  /// Whether the bridge can have got a request that ended with [problem]. Only
  /// what certainly happened before the first byte counts as not sent.
  static bool _canHaveArrived(Object problem) => switch (problem) {
    InsecureAddress() || HandshakeException() => false,
    SocketException(:final osError, :final message) =>
      !message.startsWith('Failed host lookup') &&
          !_unreachable.contains(osError?.errorCode),
    _ => true,
  };

  /// Refused, no way to the host, no way to the network.
  static final _unreachable = switch (Platform.operatingSystem) {
    'macos' || 'ios' => const {61, 65, 51},
    'windows' => const {10061, 10065, 10051},
    _ => const {111, 113, 101},
  };

  @override
  void close() {
    if (_closed.isCompleted) return;
    _closed.complete();
    _http.close();
  }
}
