// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'bridge_registry.dart' show ConfirmedBridge;
import 'connector.dart';
import 'telephone_number.dart' show numberToSend;

/// An account whose bridges can name the telephone numbers of people.
abstract interface class HasNumbers {
  /// Null on a workplace device, which does not read the contacts.
  BridgeNumbers? get numbers;
}

/// The telephone numbers that bridges say of people whose ID is none, such as
/// those with an internal one (`lid-`) at WhatsApp. They are there to find
/// somebody in the contacts of this device, so they come and go with the switch
/// for those, and stay on this device.
abstract interface class BridgeNumbers {
  /// The user reads the contacts here. [kept] is what was known before, and
  /// [keep] gets what is known from now on, or null for nothing. Asks nobody.
  void use(String? kept, {required void Function(String? text) keep});

  /// From now on bridges may be asked.
  void ask();

  /// Ends it: whatever is on its way counts no more, and nothing is known.
  void forget();
}

/// A way through the API to [bridge], for one question. Null without one. The
/// caller closes it.
typedef OpenBridgeApi = Future<BridgeConnector?> Function(
  ConfirmedBridge bridge,
);

/// Somebody in a private chat whose number nothing else says.
typedef Unnumbered = ({ConfirmedBridge bridge, String user});

/// What is known of the people of one bridge.
final class _Told {
  _Told(this.at, this.numbers);

  final DateTime at;

  /// By Matrix ID. Empty for somebody of whom the bridge has said none, so that
  /// it is not asked for them again and again.
  final Map<String, String> numbers;
}

/// Asks for the contacts of each bridge that answers through its API, and keeps
/// of them the numbers of those who are in a private chat and have none.
///
/// Rarely, one request after the other, and never through the chat with a bot.
final class AskedNumbers implements BridgeNumbers {
  /// [people] are those in question at this moment, [bridges] those that the
  /// user has confirmed, or null while that is not known. [holds] says whether
  /// one still is as the user has confirmed it, and [isOnline] whether there is
  /// a session with a server that answers. Without [open] nobody is asked.
  AskedNumbers({
    required this._people,
    required this._bridges,
    required this._holds,
    required this._isOnline,
    required this._onChanged,
    this._open,
    this._now = DateTime.now,
  });

  final Iterable<Unnumbered> Function() _people;
  final Set<BridgeId>? Function() _bridges;
  final bool Function(ConfirmedBridge bridge) _holds;
  final bool Function() _isOnline;
  final void Function() _onChanged;
  final OpenBridgeApi? _open;
  final DateTime Function() _now;

  /// How long an answer counts.
  static const _age = Duration(days: 1);

  /// How soon a bridge is asked again because somebody new has come. Nobody can
  /// make the app ask all the time by bringing one chat after the other.
  static const _pause = Duration(minutes: 10);

  /// After a question without an answer.
  static const _afterFailure = Duration(hours: 1);

  /// Chats come one after the other, and one question is enough for them.
  static const _soon = Duration(seconds: 3);

  /// For each step of a question.
  static const _patience = Duration(seconds: 90);

  /// More than anybody writes with.
  static const _most = 5000;

  void Function(String? text)? _keep;
  var _mayAsk = false;
  var _isAsking = false;
  final _told = <BridgeId, _Told>{};

  /// When a bridge that has failed may be asked again.
  final _failed = <BridgeId, DateTime>{};

  /// What began before the last end counts no more.
  var _turn = 0;
  Timer? _timer;
  DateTime? _timerAt;
  BridgeConnector? _way;

  /// The number that [bridge] has said of [user].
  String? of(ConfirmedBridge bridge, String user) =>
      switch (_told[bridge.id]?.numbers[user]) {
        null || '' => null,
        final number => number,
      };

  @override
  void use(String? kept, {required void Function(String? text) keep}) {
    forget();
    _keep = keep;
    _told.addAll(_read(kept));
    if (_told.isNotEmpty) _onChanged();
    look();
  }

  @override
  void ask() {
    if (_keep == null) return;
    _mayAsk = true;
    look();
  }

  @override
  void forget() {
    pause();
    _keep = null;
    _mayAsk = false;
    _failed.clear();
    if (_told.isEmpty) return;
    _told.clear();
    _onChanged();
  }

  /// The session has ended. What is known waits for the next one, or for
  /// [forget].
  void pause() {
    _turn++;
    _timer?.cancel();
    _timer = _timerAt = null;
    _way?.close().ignore();
    _way = null;
  }

  /// The chats, the bridges or the connection can have changed.
  void look() {
    if (_keep == null) return;
    _dropGone();
    if (!_mayAsk || _open == null || _isAsking || !_isReady()) return;
    final now = _now();
    DateTime? next;
    for (final at in _dueAt(_wanted(), now).values) {
      if (next == null || at.isBefore(next)) next = at;
    }
    if (next == null) {
      _timer?.cancel();
      _timer = _timerAt = null;
      return;
    }
    final soonest = now.add(_soon);
    final at = next.isBefore(soonest) ? soonest : next;
    // It is not put off by whatever else happens.
    if (_timerAt case final before? when !before.isAfter(at)) return;
    _timer?.cancel();
    _timerAt = at;
    _timer = Timer(at.difference(now), () {
      _timer = _timerAt = null;
      unawaited(_askAll());
    });
  }

  /// By bridge whom to ask for.
  Map<BridgeId, (ConfirmedBridge, Set<String>)> _wanted() {
    final wanted = <BridgeId, (ConfirmedBridge, Set<String>)>{};
    for (final (:bridge, :user) in _people()) {
      final (_, users) = wanted[bridge.id] ??= (bridge, {});
      if (users.length < _most) users.add(user);
    }
    return wanted;
  }

  /// When each bridge is next: also one of which nobody is in question any more,
  /// so that what it has said goes.
  Map<BridgeId, DateTime> _dueAt(
    Map<BridgeId, (ConfirmedBridge, Set<String>)> wanted,
    DateTime now,
  ) => {
    for (final id in {...wanted.keys, ..._told.keys})
      id: _dueOf(id, wanted, now),
  };

  DateTime _dueOf(
    BridgeId id,
    Map<BridgeId, (ConfirmedBridge, Set<String>)> wanted,
    DateTime now,
  ) {
    final told = _told[id];
    final users = wanted[id]?.$2 ?? const <String>{};
    final isNew = users.any(
      (user) => !(told?.numbers.containsKey(user) ?? false),
    );
    var due = told == null
        ? now
        // The clock was set back.
        : told.at.isAfter(now)
        ? now
        : told.at.add(isNew ? _pause : _age);
    if (_failed[id] case final until?
        when until.isAfter(due) && until.difference(now) <= _age) {
      due = until;
    }
    return due;
  }

  /// Without a session or its bridges nobody seems to be in question.
  bool _isReady() => _isOnline() && _bridges() != null;

  /// What a bridge has said goes with the yes to it.
  void _dropGone() {
    final bridges = _bridges();
    if (bridges == null || _told.keys.every(bridges.contains)) return;
    _told.removeWhere((id, _) => !bridges.contains(id));
    _write();
    _onChanged();
  }

  Future<void> _askAll() async {
    if (_isAsking || !_isReady()) return;
    final turn = _turn;
    _isAsking = true;
    try {
      final wanted = _wanted();
      final now = _now();
      for (final MapEntry(key: id, value: at) in _dueAt(wanted, now).entries) {
        if (at.isAfter(now)) continue;
        final (bridge, users) = wanted[id] ?? (null, const <String>{});
        if (bridge == null) {
          if (_told.remove(id) != null) _write();
          continue;
        }
        final found = await _contactsOf(bridge, turn);
        if (turn != _turn) return;
        if (found == null || !_holds(bridge)) continue;
        _failed.remove(id);
        final before = _told[id]?.numbers ?? const {};
        final numbers = {
          for (final user in users)
            user:
                found.numbers[user] ??
                // An account that did not answer may have known them.
                (found.isWhole ? null : before[user]) ??
                '',
        };
        _told[id] = _Told(_now(), numbers);
        _write();
        if (numbers.entries.any(
          (one) => (before[one.key] ?? '') != one.value,
        )) {
          _onChanged();
        }
      }
    } finally {
      _isAsking = false;
      look();
    }
  }

  /// The numbers of the contacts of [bridge], by Matrix ID. Null if it did not
  /// answer, and then it is left alone for a while.
  Future<({Map<String, String> numbers, bool isWhole})?> _contactsOf(
    ConfirmedBridge bridge,
    int turn,
  ) async {
    bool isOver() => turn != _turn || !_holds(bridge);
    void leave(Duration time) {
      if (turn == _turn) _failed[bridge.id] = _now().add(time);
    }

    BridgeConnector? way;
    try {
      // Its type is this one, also where the caller has a narrower one: the
      // timeout could not end that with null.
      Future<BridgeConnector?> open() async => _open!(bridge);
      final opening = open();
      // One that comes too late is closed as well.
      way = await opening.timeout(
        _patience,
        onTimeout: () {
          opening.then((late) => late?.close()).ignore();
          return null;
        },
      );
      if (way == null || isOver()) {
        leave(_afterFailure);
        return null;
      }
      _way = way;
      final canAsk =
          way.bridge.id == bridge.id &&
          way.bridge.bot == bridge.bot &&
          // What goes through a chat would be a message to the bot.
          way.secretTrail == SecretTrail.none &&
          way.actions.contains(BridgeAbility.contacts);
      final people = way.people;
      if (!canAsk || people == null) {
        leave(_age);
        return null;
      }
      final status = await _statusOf(way);
      final numbers = <String, String>{};
      var (answered, failed) = (0, 0);
      for (final login in status?.logins ?? const <BridgeLogin>[]) {
        if (login.state != LoginState.connected) {
          failed++;
          continue;
        }
        if (isOver()) return null;
        try {
          final found = await people.contacts(login.id).timeout(_patience);
          for (final person in found) {
            if (person case BridgePerson(
              :final user?,
              numbers: [final number, ...],
            )) {
              numbers.putIfAbsent(user, () => number);
            }
          }
          answered++;
        } on Exception {
          failed++;
        }
      }
      if (answered == 0) {
        leave(_afterFailure);
        return null;
      }
      return (numbers: numbers, isWhole: failed == 0);
      // Whatever it is, it can name somebody or an address. Nobody has asked for
      // this, so nobody is told either.
    } catch (_) {
      leave(_afterFailure);
      return null;
    } finally {
      if (identical(_way, way)) _way = null;
      way?.close().ignore();
    }
  }

  /// How [way] stands now. The first word is what was known. Once the second has
  /// come, no other request of this way is under way any more.
  static Future<BridgeStatus?> _statusOf(BridgeConnector way) {
    final done = Completer<void>();
    BridgeStatus? last;
    var words = 0;
    void end() => done.isCompleted ? null : done.complete();
    final heard = way.status.listen(
      (status) {
        last = status;
        if (++words == 2) end();
      },
      onError: (_) => end(),
      onDone: end,
    );
    final limit = Timer(_patience, end);
    return done.future.then((_) {
      limit.cancel();
      unawaited(heard.cancel());
      return last;
    });
  }

  void _write() => _keep?.call(
    _told.isEmpty
        ? null
        : jsonEncode({
            for (final MapEntry(key: id, value: told) in _told.entries)
              id.value: [told.at.millisecondsSinceEpoch, told.numbers],
          }),
  );

  /// What cannot be read is asked for anew.
  static Map<BridgeId, _Told> _read(String? text) {
    if (text == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value) in (jsonDecode(text) as Map).entries)
          if (value case [final int at, final Map<String, Object?> numbers])
            BridgeId(
              key as String,
            ): _Told(DateTime.fromMillisecondsSinceEpoch(at), {
              for (final MapEntry(key: user, value: number) in numbers.entries)
                if (number is String)
                  user: number.isEmpty ? '' : numberToSend(number) ?? '',
            }),
      };
      // It is our own text. If it is not, it is as good as none.
    } on Object {
      return const {};
    }
  }
}
