// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

final class InsecureAddress implements Exception {
  const InsecureAddress();
}

/// Sends nothing without TLS, wherever the address comes from.
final class SecureHttpClient extends http.BaseClient {
  SecureHttpClient({http.Client? inner, this.allowLoopback = false})
    : _longest = null,
      _inner =
          inner ??
          IOClient(
            HttpClient()..connectionTimeout = const Duration(seconds: 15),
          );

  SecureHttpClient._brief(SecureHttpClient of)
    : _inner = of._inner,
      allowLoopback = of.allowLoopback,
      _longest = 1000 * 1000;

  /// The same line for what a server says before somebody is signed in. All of
  /// that is short, and an answer that does not end is given up.
  late final SecureHttpClient brief = _longest == null
      ? SecureHttpClient._brief(this)
      : this;

  final http.Client _inner;
  final int? _longest;

  /// Plain HTTP to this computer, for test servers.
  final bool allowLoopback;

  bool accepts(Uri url) =>
      url.isScheme('https') ||
      allowLoopback &&
          url.isScheme('http') &&
          {'127.0.0.1', '::1', 'localhost'}.contains(url.host);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!accepts(request.url)) throw const InsecureAddress();
    // The inner client would follow a redirect to plain HTTP.
    request.followRedirects = false;
    final response = await _inner.send(request);
    final longest = _longest;
    if (longest == null) return response;
    return http.StreamedResponse(
      _upTo(longest, response.stream, request.url),
      response.statusCode,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      reasonPhrase: response.reasonPhrase,
    );
  }

  static Stream<List<int>> _upTo(
    int longest,
    Stream<List<int>> parts,
    Uri address,
  ) async* {
    var length = 0;
    await for (final part in parts) {
      length += part.length;
      if (length > longest) {
        throw http.ClientException('The answer is too long', address);
      }
      yield part;
    }
  }

  /// A GET without credentials that follows redirects, each one checked.
  Future<http.Response> getFollowing(Uri url) async {
    for (var hops = 0; ; hops++) {
      final response = await get(url);
      final target = response.headers['location'];
      if (!response.isRedirect || target == null || hops == 5) return response;
      url = url.resolve(target);
    }
  }

  @override
  void close() => _inner.close();
}
