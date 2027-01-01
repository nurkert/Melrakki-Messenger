// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bot_message.dart';
import 'bridge_text.dart';
import 'connector.dart';

/// What the bot of a bridge has said last about one account of the user.
final class NotedLogin {
  const NotedLogin({
    required this.name,
    required this.time,
    required this.isOut,
    this.isTold = false,
    this.isOwn = false,
  });

  /// Null if it did not say how the account is called.
  final String? name;

  /// When the server got that.
  final DateTime time;

  /// Whether it is signed out.
  final bool isOut;

  /// Whether the user knows that already.
  final bool isTold;

  /// Whether the user has signed it out, not the service. That is no news.
  final bool isOwn;

  NotedLogin _with({String? name, DateTime? time, bool? isTold}) => NotedLogin(
    name: name ?? this.name,
    time: time ?? this.time,
    isOut: isOut,
    isTold: isTold ?? this.isTold,
    isOwn: isOwn,
  );
}

/// What was said in one chat with the bot of a bridge about the accounts of the
/// user, from what is made for programs alone. Whoever calls this has checked
/// that it is from the bot.
final class LoginNotes {
  LoginNotes() : _all = {};

  /// Reads what [write] has made. Whatever is odd is left out.
  factory LoginNotes.read(String text) {
    final notes = LoginNotes();
    Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return notes;
    }
    if (json is! Map<String, Object?>) return notes;
    for (final MapEntry(key: login, :value) in json.entries.take(_most)) {
      if (value case {'at': final int at, 'out': final bool isOut}) {
        notes._all[login] = NotedLogin(
          name: switch (value['name']) {
            final String name => name,
            _ => null,
          },
          time: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
          isOut: isOut,
          isTold: value['told'] == true,
          isOwn: value['own'] == true,
        );
      }
    }
    return notes;
  }

  /// Far more accounts than somebody has at one service.
  static const _most = 20;

  final Map<String, NotedLogin> _all;

  /// By the ID that the bridge gives an account.
  Map<String, NotedLogin> get all => Map.unmodifiable(_all);

  String write() => jsonEncode({
    for (final MapEntry(key: login, value: one) in _all.entries)
      login: {
        'at': one.time.millisecondsSinceEpoch,
        'out': one.isOut,
        'name': ?one.name,
        if (one.isTold) 'told': true,
        if (one.isOwn) 'own': true,
      },
  });

  /// Takes in what a message from [time] says. It can come in any order: only
  /// the newest counts, and of two at the same time the later call. False if
  /// nothing has changed.
  bool take(AccountNotice notice, LoginState state, DateTime time) {
    final before = _all[notice.login];
    if (before != null && time.isBefore(before.time)) return false;
    final name = switch (BridgeText(notice.name ?? '', max: 60).value) {
      '' => before?.name,
      final name => name,
    };
    switch (state) {
      case LoginState.signInAgain:
        // A bridge says it again after each of its starts. After the user has
        // signed out it means that somebody had signed in once more.
        if (before != null && before.isOut && !before.isOwn) {
          _all[notice.login] = before._with(name: name, time: time);
          return true;
        }
        if (before == null && !_hasRoom()) return false;
        _all[notice.login] = NotedLogin(name: name, time: time, isOut: true);
      case LoginState.signedOut:
        // The user has done that. Nobody has to hear of it, but what is written
        // in its chats does not arrive.
        if (before == null && !_hasRoom()) return false;
        // Read once more.
        if (before != null && before.isOwn && before.time == time) return false;
        _all[notice.login] = NotedLogin(
          name: name,
          time: time,
          isOut: true,
          isTold: true,
          isOwn: true,
        );
      case LoginState.connected || LoginState.importing:
        if (before == null && !_hasRoom()) return false;
        _all[notice.login] = NotedLogin(name: name, time: time, isOut: false);
      case LoginState.connecting ||
          LoginState.interrupted ||
          LoginState.unknown:
        // Neither says whether it is signed in.
        return false;
    }
    return true;
  }

  /// Whether another account can be noted. The oldest one gives way of which
  /// there is nothing left to say.
  bool _hasRoom() {
    if (_all.length < _most) return true;
    String? oldest;
    for (final MapEntry(key: login, value: one) in _all.entries) {
      if (one.isOut && !one.isTold) continue;
      if (oldest == null || one.time.isBefore(_all[oldest]!.time)) {
        oldest = login;
      }
    }
    return _all.remove(oldest) != null;
  }

  /// The user was told that [login] is signed out.
  bool tell(String login) {
    final one = _all[login];
    if (one == null || !one.isOut || one.isTold) return false;
    _all[login] = one._with(isTold: true);
    return true;
  }
}
