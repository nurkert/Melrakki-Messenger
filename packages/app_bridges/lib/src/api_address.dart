// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'api_port.dart';
import 'web_page.dart' show isWithin;

/// Where the API of a bridge can be reached.
final class ApiAddress {
  ApiAddress._(this.value, this.host, {required this.isNamedByServer});

  /// Reads what somebody typed or a server has named. Throws a
  /// [FormatException] without the text for everything unusual.
  /// [allowLoopback] accepts plain HTTP to this computer, for tests.
  factory ApiAddress(
    String text, {
    bool isNamedByServer = false,
    bool allowLoopback = false,
  }) {
    final whole = text.contains('://') ? text : 'https://$text';
    final parts = text.length > 500 ? null : _form.firstMatch(whole.trim());
    final host = parts?[2];
    final port = int.tryParse(parts?[3] ?? '443');
    final isLoopback = _loopback.contains(host);
    if (parts == null ||
        port == null ||
        port < 1 ||
        port > 65535 ||
        host!.contains('..') ||
        parts[4]!.split('/').any((part) => part == '.' || part == '..') ||
        parts[1] == 'http' && !(allowLoopback && isLoopback)) {
      throw const FormatException('Not an address of a bridge');
    }
    final path = parts[4]!.replaceFirst(_end, '');
    final at = parts[3] == null || parts[1] == 'https' && port == 443
        ? host
        : '$host:$port';
    return ApiAddress._(
      '${parts[1]}://$at$path',
      host,
      isNamedByServer: isNamedByServer,
    );
  }

  /// No user name, query or other alphabet, so that nobody reads another host
  /// out of it than the program does.
  static final _form = RegExp(
    r'^(https?)://([a-z0-9](?:[a-z0-9.-]*[a-z0-9])?)(?::([0-9]{1,5}))?'
    r'((?:/[A-Za-z0-9._~-]*)*)$',
  );

  /// What a guide may name along with it, and slashes.
  static final _end = RegExp(r'(?:/_matrix/provision(?:/v[0-9]+)?)?/*$');
  static const _loopback = {'127.0.0.1', 'localhost'};

  /// The whole address without a slash at its end, as it is shown and kept.
  final String value;
  final String host;

  /// Whether the server of the user has named it, see [namedByServer].
  final bool isNamedByServer;

  /// Whether it certainly belongs to whoever runs [server].
  bool belongsTo(String server) =>
      isNamedByServer || isWithin(host, _withoutPort(server));

  /// The address of one call, with every part encoded.
  Uri call(int version, List<String> path, Map<String, String> query) {
    final parts = path.map(Uri.encodeComponent).join('/');
    final asked = [
      for (final MapEntry(:key, :value) in query.entries)
        '$key=${Uri.encodeComponent(value)}',
    ].join('&');
    return Uri.parse('$value/_matrix/provision/v$version/$parts?$asked');
  }

  @override
  bool operator ==(Object other) => other is ApiAddress && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;

  static String _withoutPort(String server) =>
      server.replaceFirst(RegExp(r':[0-9]+$'), '');

  static const _maxNamed = 20;

  /// The addresses that the server of the user names in a public file, the one
  /// that mautrix-manager reads as well. They are a hint: the file does not say
  /// which bots they belong to, and each has to be confirmed like any other.
  /// Empty if there is no such file. [server] is the part of the user's Matrix
  /// ID after the colon.
  static Future<List<ApiAddress>> namedByServer(
    ApiLine line,
    String server,
  ) async {
    const limit = Duration(seconds: 15);
    try {
      final host = ApiAddress(_withoutPort(server)).host;
      final reply = await line
          .send(
            ApiRequest(
              method: ApiMethod.get,
              address: Uri.https(host, '/.well-known/matrix/mautrix'),
              limit: limit,
              maxBytes: 64 * 1024,
            ),
          )
          .timeout(limit * 2);
      if (reply.status != 200) return const [];
      final json = jsonDecode(reply.body);
      final named = json is Map ? json['fi.mau.bridges'] : null;
      if (named is! List) return const [];
      final result = <ApiAddress>{};
      for (final text in named.take(_maxNamed)) {
        try {
          // The rest may be right.
          if (text is String) {
            result.add(ApiAddress(text, isNamedByServer: true));
          }
        } on FormatException {
          continue;
        }
      }
      return [...result];
    } on Exception {
      return const [];
    }
  }
}
