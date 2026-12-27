// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';

const alice = '@alice:example.test';
const whatsapp = ServiceId('whatsapp');
const signal = ServiceId('signal');

/// The full ID of [name] on the server of [alice].
String here(String name) => '@$name:example.test';

BridgeMark mark(
  String bot,
  String protocol, {
  String? by,
  String name = 'Name',
}) => BridgeMark.read(by ?? bot, {
  'bridgebot': bot,
  'protocol': {'id': protocol, 'displayname': name},
})!;

/// A server with invented accounts. It notes every question, and can be slow,
/// silent or broken in each of them.
final class InventedServer extends SilentSources {
  final accounts = <String, String?>{};
  final states = <String, NameState>{};
  final rooms = <MarkedRoom>[];
  final contacts = <String>{};

  /// The identities that the server names, and those this device knows.
  final identities = <String, String?>{};
  final known = <String, String>{};
  final accepted = <(String, String)>[];

  /// What was asked, in order.
  final asked = <String>[];

  /// How each question behaves instead of being answered.
  final faults = <String, Future<Never> Function()>{};

  static Future<Never> silence() => Completer<Never>().future;
  static Future<Never> fail() async => throw StateError('broken');
  static Future<Never> failAtOnce() => throw StateError('broken at once');

  var isSignedIn = true;
  var running = 0;
  var mostAtOnce = 0;

  /// How long a question for a name takes.
  var pause = Duration.zero;

  Future<T> _answer<T>(String question, String about, T Function() answer) {
    asked.add('$question $about'.trim());
    if (faults[question] case final fault?) return fault();
    // As it is at the time of the question.
    final now = answer();
    return Future(() => now);
  }

  @override
  String get account =>
      isSignedIn ? super.account : throw StateError('nobody is signed in');

  void add(String name, {String? called, NameState? state, String? identity}) {
    accounts[here(name)] = called;
    if (state != null) states[name] = state;
    if (identity != null) identities[here(name)] = identity;
  }

  void addRoom(List<BridgeMark> marks, {Set<String>? others}) => rooms.add(
    MarkedRoom(
      id: '!${rooms.length}:example.test',
      marks: marks,
      others: others,
    ),
  );

  @override
  Future<List<MarkedRoom>> markedRooms() =>
      _answer('rooms', '', () => [...rooms]);

  @override
  Future<Set<String>> privateContacts() =>
      _answer('contacts', '', () => {...contacts});

  @override
  Future<BotProfileAnswer> profileOf(String user) => _answer(
    'profile',
    user,
    () => accounts.containsKey(user)
        ? BotProfileAnswer(Existence.there, name: accounts[user])
        : const BotProfileAnswer(Existence.missing),
  );

  @override
  Future<NameState> nameState(String name) async {
    running++;
    if (running > mostAtOnce) mostAtOnce = running;
    try {
      if (pause > Duration.zero) await Future<void>.delayed(pause);
      return await _answer(
        'name',
        name,
        () => states[name] ?? NameState.unknown,
      );
    } finally {
      running--;
    }
  }

  @override
  Future<Map<String, BotIdentity>> askIdentities(Set<String> users) => _answer(
    'identities',
    users.join(' '),
    () => {
      for (final user in users)
        if (identities.containsKey(user))
          user: BotIdentity(
            identities[user],
            isChanged:
                known.containsKey(user) && known[user] != identities[user],
          ),
    },
  );

  @override
  BotIdentity? identityOf(String user) {
    if (!isSignedIn) throw StateError('nobody is signed in');
    final now = seen[user];
    return now == null
        ? null
        : BotIdentity(
            now,
            isChanged: known[user] != null && known[user] != now,
          );
  }

  /// What the sync has brought to this device.
  final seen = <String, String>{};

  @override
  Future<void> acceptIdentity(String user, String identity) =>
      _answer('accept', user, () {
        accepted.add((user, identity));
        known[user] = identity;
      });
}
