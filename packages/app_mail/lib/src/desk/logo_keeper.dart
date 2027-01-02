// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../store/mail_logos.dart';
import '../web/logo_finder.dart';
import '../web/web_pictures.dart';

/// An account with the logos that it has.
typedef LogoAccount = ({String id, MailLogos logos});

/// Gets the logos of conversations that somebody has seen in the list, a few at
/// a time and each at most once a month, for all accounts together.
final class LogoKeeper {
  LogoKeeper(
    this._source, {
    required this._isOnline,
    required this._accounts,
    required this._now,
    required this._tell,
  });

  /// So long nobody asks the same domain again, whether it had one or not.
  static const again = Duration(days: 30);

  /// The same if nobody has answered there, so nobody has learned anything.
  static const afterSilence = Duration(days: 7);
  static const together = 2;

  /// What waits. Of a longer list nobody has seen the beginning lately.
  static const waiting = 200;

  final LogoSource _source;
  final bool Function(LogoAccount account) _isOnline;
  final Iterable<LogoAccount> Function() _accounts;
  final DateTime Function() _now;
  final void Function() _tell;

  final _waiting = <String, Set<(LogoAccount, int)>>{};
  final _asked = <String>{};
  var _isClosed = false;

  /// Until when what was seen here needs no other look.
  final _quiet = <(String, int), DateTime>{};

  Future<void> want(LogoAccount held, int conversation, String domain) async {
    final one = (held.id, conversation);
    final now = _now();
    if (_isClosed || (_quiet[one]?.isAfter(now) ?? false)) return;
    // Two rows of the same list can ask in the same moment.
    _quiet[one] = now.add(const Duration(minutes: 1));
    try {
      if (await held.logos.fresh(domain, now) case final here?) {
        await held.logos.link(domain, conversation);
        _quiet[one] = here.due;
        return;
      }
      for (final other in [..._accounts()]) {
        final there = other == held
            ? null
            : await other.logos.fresh(domain, now);
        if (there == null) continue;
        await held.logos.keep(domain, [conversation], there);
        _quiet[one] = there.due;
        if (there.picture != null) _tell();
        return;
      }
    } on AccountException {
      // The vault closes, or the account goes.
      return;
    }
    (_waiting[domain] ??= {}).add((held, conversation));
    if (_waiting.length > waiting) _waiting.remove(_waiting.keys.first);
    go();
  }

  /// Begins with what waits, where there is a connection.
  void go() {
    while (!_isClosed && _asked.length < together) {
      final next = _waiting.keys
          .where((domain) => !_asked.contains(domain) && _hasConnection(domain))
          .firstOrNull;
      if (next == null) return;
      _asked.add(next);
      unawaited(
        _ask(next).whenComplete(() {
          _asked.remove(next);
          go();
        }),
      );
    }
  }

  bool _hasConnection(String domain) =>
      _waiting[domain]?.any((place) => _isOnline(place.$1)) ?? false;

  Future<void> _ask(String domain) async {
    Uint8List? picture;
    var isSilent = false;
    try {
      picture = await _source.find(domain);
    } on WebPictureFailure catch (failure) {
      isSilent = failure.isSilent;
    }
    if (_isClosed) return;
    // The connection has gone meanwhile, so this says nothing. It waits on.
    if (isSilent && !_hasConnection(domain)) return;
    final places = _waiting.remove(domain) ?? const <(LogoAccount, int)>{};
    final now = _now();
    final logo = (
      picture: picture,
      loaded: picture == null ? null : now,
      asked: now,
      due: now.add(isSilent ? afterSilence : again),
    );
    for (final held in {for (final (held, _) in places) held}) {
      try {
        await held.logos.keep(domain, [
          for (final (other, id) in places)
            if (other == held) id,
        ], logo);
      } on AccountException {
        // It was removed.
      }
    }
    for (final (held, id) in places) {
      _quiet[(held.id, id)] = logo.due;
    }
    if (picture != null) _tell();
  }

  void close() {
    _isClosed = true;
    _waiting.clear();
    _source.close();
  }
}
