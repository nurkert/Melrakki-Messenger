// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:meta/meta.dart';

import '../web/open_web.dart';

enum OneClickEnd {
  /// The server said yes.
  done,

  /// It said anything else, also that the answer is somewhere else.
  refused,

  /// Nobody answered. The request may have arrived all the same.
  noAnswer,
}

/// Leaves a list with the one request of RFC 8058, after somebody has pressed
/// the button for it.
///
/// The server learns what stands in the address, which tells it who leaves, and
/// the internet address of the user. Nothing it answers is read but the number:
/// no page, no cookie, and it can send nobody elsewhere.
final class OneClick {
  OneClick({
    @visibleForTesting OpenWeb? web,
    @visibleForTesting this._time = time,
  }) : _web = web ?? OpenWeb();

  static const time = Duration(seconds: 20);
  static const _body = 'List-Unsubscribe=One-Click';

  final OpenWeb _web;
  final Duration _time;

  Future<OneClickEnd> send(Uri address) async {
    if (!address.isScheme('https') || address.host.isEmpty) {
      return OneClickEnd.refused;
    }
    try {
      return await _web.ask(_time, (client) async {
        final request = await client.postUrl(
          address.replace(userInfo: '').removeFragment(),
        );
        final body = ascii.encode(_body);
        request
          ..followRedirects = false
          ..persistentConnection = false
          ..headers.removeAll(HttpHeaders.acceptEncodingHeader)
          ..headers.set(
            HttpHeaders.contentTypeHeader,
            'application/x-www-form-urlencoded',
          )
          ..contentLength = body.length
          ..add(body);
        final answer = await request.close();
        return answer.statusCode >= 200 && answer.statusCode < 300
            ? OneClickEnd.done
            : OneClickEnd.refused;
      });
    } on Object {
      return OneClickEnd.noAnswer;
    }
  }
}
