// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../brand.g.dart';
import 'this_build.dart';

/// Nobody has answered, or not with a list of releases.
final class NotLooked implements Exception {
  const NotLooked();
}

/// Finds out which version is the newest one, by asking GitHub for the list of
/// releases of the repository. Only after a press: the app never looks by
/// itself, and there is no server of ours that could count who does.
///
/// GitHub learns the internet address, when, and that somebody asked about this
/// app. It is not told who, nor which version they have: what is newer is found
/// out here.
final class NewerVersion {
  const NewerVersion({@visibleForTesting this._api});

  /// Instead of GitHub.
  final Uri? _api;

  /// Who is asked, as people read it. Null for a repository that is elsewhere.
  static String? get host => _question == null ? null : 'github.com';

  /// Whether looking makes sense here. What came from a store is made newer by
  /// it, and an iPhone takes an app from nowhere else.
  static bool get isOffered =>
      !ThisBuild.isFromStore &&
      defaultTargetPlatform != TargetPlatform.iOS &&
      host != null;

  /// The page with the files of [version], or the one with all of them.
  static Uri page([String? version]) => Uri.parse(
    '${Brand.repository}/releases${version == null ? '' : '/tag/$_line$version'}',
  );

  /// How the tags of this app begin. An early preview is an app of its own, so
  /// it hears of newer previews only, and the real app of none.
  static const _line = Brand.isPreview ? 'preview-v' : 'v';

  static Uri? get _question => questionFor(Brand.repository);

  @visibleForTesting
  static Uri? questionFor(String repository) {
    final address = Uri.parse(repository);
    return switch (address.pathSegments) {
      [final owner, final name]
          when address.isScheme('https') && address.host == 'github.com' =>
        Uri.https('api.github.com', '/repos/$owner/$name/releases', const {
          'per_page': '20',
        }),
      _ => null,
    };
  }

  static const _most = 4 * 1000 * 1000;
  static const _time = Duration(seconds: 20);

  /// The newest version that is offered now, or null if there is none. It can
  /// be older than this one. Throws only [NotLooked].
  Future<String?> newest() async {
    final question = _api ?? _question;
    if (question == null) throw const NotLooked();
    final client = HttpClient()..connectionTimeout = _time;
    try {
      return newestIn(jsonDecode(await _ask(client, question).timeout(_time)));
    } on Object {
      throw const NotLooked();
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _ask(HttpClient client, Uri question) async {
    var next = question;
    // GitHub leads on where a repository has got another name.
    for (var step = 0; step < 3; step++) {
      final request = await client.getUrl(next)
        ..followRedirects = false;
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        // GitHub refuses requests without one. It names no version.
        ..set(HttpHeaders.userAgentHeader, 'look-for-newer-version');
      final answer = await request.close();
      if (answer.isRedirect) {
        next = next.resolve(answer.headers.value('location') ?? '');
        if (next.origin != question.origin) break;
        continue;
      }
      if (answer.statusCode != HttpStatus.ok) break;
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in answer) {
        bytes.add(chunk);
        if (bytes.length > _most) throw const NotLooked();
      }
      return utf8.decode(bytes.takeBytes());
    }
    throw const NotLooked();
  }

  /// The highest version in what GitHub says. One without files was taken back,
  /// see docs/RELEASE.md, and an older one never stands in for it.
  @visibleForTesting
  static String? newestIn(Object? answer, {String line = _line}) {
    (String, bool)? found;
    for (final release in answer as List) {
      final {
        'tag_name': String tag,
        'draft': bool isDraft,
        'assets': List<Object?> files,
      } = release as Map;
      if (isDraft || !tag.startsWith(line)) continue;
      final version = tag.substring(line.length);
      if (!_version.hasMatch(version)) continue;
      if (found == null || isNewer(version, than: found.$1)) {
        found = (version, files.isNotEmpty);
      }
    }
    return switch (found) {
      (final version, true) => version,
      _ => null,
    };
  }

  /// As `tool/prepare_release.py` takes them. So nothing else that stands there
  /// is ever shown or opened.
  static final _version = RegExp(
    r'^(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$',
  );

  static bool isNewer(String version, {required String than}) {
    final a = _numbers(version), b = _numbers(than);
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  static List<int> _numbers(String version) => [
    for (final part in version.split('.')) int.parse(part),
  ];
}
