// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart' show Stamp;

import 'bridge_search.dart';
import 'user_id.dart';

/// What the devices of the user tell each other about bridges, encrypted by
/// whoever implements it. There is none on a device that shares nothing.
///
/// Of two versions of a value the later one stays, and what a device has
/// written stays there until it is written over.
abstract interface class BridgeShares {
  /// The name of this device in what it writes.
  String get device;

  /// By their keys, as they are at this moment. They come from other devices,
  /// so everything in them can be wrong.
  Map<String, Map<String, Object?>> get values;

  /// Counts at once and completes when it is stored here. Fields that [value]
  /// does not name stay as they are.
  Future<void> write(String key, Map<String, Object?> value);

  /// Something came from another device. Never carries an error.
  Stream<void> get changes;

  /// The same for the same [text], and for no other one.
  String fingerprint(String text);
}

/// A bot and one service for which it speaks. The IDs of bridges are made on
/// each device, so they are of no use between two.
typedef BridgePair = ({String bot, String service});

/// By device the time of its latest stop. Each device counts for itself: the
/// clock of one says nothing about what it knew of another.
typedef StopTimes = Map<String, int>;

/// Whether [over] does not cover [stop], so that nobody has seen it yet.
bool stands(Stamp stop, StopTimes over) => stop.time > (over[stop.device] ?? 0);

/// Those of [times] that [over] does not cover, so which nobody has seen yet.
StopTimes standing(StopTimes times, StopTimes over) => {
  for (final MapEntry(key: device, value: time) in times.entries)
    if (time > (over[device] ?? 0)) device: time,
};

/// The later time of each device.
StopTimes joined(StopTimes a, StopTimes b) => {...a, ...standing(b, a)};

/// That the user has said yes to a bridge, or has removed it.
///
/// For the device that reads it this is a proposal: it has the yes of the user
/// in it, but whether the bridge is what they have seen is for that device to
/// find out.
final class SharedYes {
  const SharedYes({
    required this.at,
    this.over = const {},
    this.name = '',
    this.identity,
    this.profile,
    this.addedPrint,
    this.evidence = const {},
    this.warnings = const {},
    this.announced = const {},
  }) : isGone = false;

  const SharedYes.gone(this.at)
    : isGone = true,
      over = const {},
      name = '',
      identity = null,
      profile = null,
      addedPrint = null,
      evidence = const {},
      warnings = const {},
      announced = const {};

  /// When and where it was said. The latest counts.
  final Stamp at;

  /// Whether the user has removed the bridge.
  final bool isGone;

  /// The stops of which the user knew.
  final StopTimes over;
  final String name;
  final String? identity;
  final String? profile;

  /// The fingerprint of the profile if that did not come with the app.
  final String? addedPrint;
  final Set<Evidence> evidence;
  final Set<CandidateWarning> warnings;
  final Set<String> announced;

  /// Whether [stop] still stands after this yes. A stop that the user did not
  /// know then does, also if the yes is the later one.
  bool isStoppedBy(Stamp stop) => stands(stop, over);

  /// Null for everything that is damaged or beyond the limits.
  static SharedYes? read(Map<String, Object?> json) {
    final at = readStamp(json['at']);
    if (at == null) return null;
    if (json['gone'] == true) return SharedYes.gone(at);
    final over = json['over'] == null
        ? const <String, int>{}
        : readStopTimes(json['over']);
    final announced = _names(json['announced']);
    final evidence = _names(json['evidence']);
    final warnings = _names(json['warnings']);
    final added = json['added'];
    if (json
        case {
          'name': final String name,
          'identity': final String? identity,
          'profile': final String? profile,
        }
        when name.isNotEmpty &&
            name.length <= _longest &&
            _fits(identity) &&
            _fits(profile) &&
            (added == null || added is String && _fits(added)) &&
            over != null &&
            announced != null &&
            evidence != null &&
            warnings != null) {
      return SharedYes(
        at: at,
        over: over,
        name: name,
        identity: identity,
        profile: profile,
        addedPrint: added as String?,
        // One that only a newer version knows is a doubt here again.
        evidence: {for (final one in evidence) ?_evidence[one]},
        warnings: {for (final one in warnings) ?_warnings[one]},
        announced: announced,
      );
    }
    return null;
  }

  /// Names every field, because those that are left out stay.
  Map<String, Object?> toJson() => {
    'at': writeStamp(at),
    'gone': isGone ? true : null,
    'over': over.isEmpty ? null : over,
    'name': isGone ? null : name,
    'identity': identity,
    'profile': profile,
    'added': addedPrint,
    'evidence': isGone ? null : [for (final one in evidence) one.name],
    'warnings': isGone ? null : [for (final one in warnings) one.name],
    'announced': isGone ? null : [...announced],
  };

  static final _evidence = Evidence.values.asNameMap();
  static final _warnings = CandidateWarning.values.asNameMap();
}

/// That a bridge in use was not any more what the user has confirmed.
final class SharedStop {
  const SharedStop({
    required this.at,
    this.hasOtherIdentity = false,
    this.identity,
    this.announced = const {},
  });

  final Stamp at;
  final bool hasOtherIdentity;
  final String? identity;
  final Set<String> announced;

  /// A stop counts as long as it can be told when it was, whatever became of
  /// the reasons.
  static SharedStop? read(Map<String, Object?> json) {
    final at = readStamp(json['at']);
    if (at == null) return null;
    final identity = json['identity'];
    return SharedStop(
      at: at,
      hasOtherIdentity: json['other'] == true,
      identity: identity is String && _fits(identity) ? identity : null,
      announced: _names(json['announced']) ?? const {},
    );
  }

  /// With as many names as have room. That there is a stop always has to get
  /// there, and a bot can give itself as many names as it likes.
  Map<String, Object?> toJson() {
    final names = <String>[];
    for (final name in announced) {
      if (_bytes([...names, name]) <= _mostOfNames) names.add(name);
    }
    return {
      'at': writeStamp(at),
      'other': hasOtherIdentity ? true : null,
      'identity': _fits(identity) ? identity : null,
      'announced': names,
    };
  }

  static const _mostOfNames = 100;
}

/// Who the user is at a service, and who they are not.
typedef SharedOwn = ({Set<String> own, Set<String> notOwn});

/// Everything about bridges that the devices of the user have told each other.
/// Each thing that can change alone has an entry of its own. Otherwise, the
/// later change of one would take the other away.
final class SharedBridges {
  SharedBridges._(this.yes, this.stops, this.own, this.forNewChats);

  /// Leaves out what is damaged or cannot be a bridge of [account].
  factory SharedBridges.read(
    Map<String, Map<String, Object?>> values, {
    required String account,
  }) {
    final all = SharedBridges._({}, {}, {}, {});
    for (final MapEntry(:key, value: json) in values.entries) {
      if (key.startsWith('$_use ')) {
        final service = key.substring(_use.length + 1);
        if (json['bot'] case final String bot when _isService(service)) {
          all.forNewChats[service] = bot;
        }
        continue;
      }
      final parts = key.split(' ');
      // A stop has the device that wrote it in its name.
      if (parts.first == _stop && parts.length > 1) parts.removeAt(1);
      final [kind, bot, ...rest] = parts.length < 3 ? const ['', ''] : parts;
      final service = rest.join(' ');
      if (partsOfUserId(bot) == null ||
          bot == account ||
          !_isService(service)) {
        continue;
      }
      final pair = (bot: bot, service: service);
      switch (kind) {
        case _yes when all.yes.length < mostShared:
          if (SharedYes.read(json) case final one?) all.yes[pair] = one;
        case _stop:
          if (SharedStop.read(json) case final one?) {
            (all.stops[pair] ??= []).add(one);
          }
        case _own:
          all.own[pair] = (
            own: _users(json['own']),
            notOwn: _users(json['not']),
          );
      }
    }
    return all;
  }

  /// Far more than somebody has.
  static const mostShared = 100;

  /// How many bytes everything together may have with one more entry. A stop is
  /// never asked, because it always has to get there, so there is room for one
  /// of each yes in this.
  static const room = 11 * 1024;

  /// What the name and the value of a stop have at most beside the bridge.
  static const _sizeOfStop = 270;

  final Map<BridgePair, SharedYes> yes;

  /// Each device writes only its own latest one, so none can take the place of
  /// that of another device.
  final Map<BridgePair, List<SharedStop>> stops;
  final Map<BridgePair, SharedOwn> own;

  /// By service the bot through which new chats go.
  final Map<String, String> forNewChats;

  static const _yes = 'yes';
  static const _stop = 'stop';
  static const _own = 'own';
  static const _use = 'use';
  static const _chat = 'chat';

  /// When each device has stopped [pair] last.
  StopTimes timesOf(BridgePair pair) => {
    for (final SharedStop(:at) in stops[pair] ?? const []) at.device: at.time,
  };

  static String keyOfYes(BridgePair pair) =>
      '$_yes ${pair.bot} ${pair.service}';
  static String keyOfStop(BridgePair pair, String device) =>
      '$_stop $device ${pair.bot} ${pair.service}';
  static String keyOfOwn(BridgePair pair) =>
      '$_own ${pair.bot} ${pair.service}';
  static String keyForNewChats(String service) => '$_use $service';

  static Map<String, Object?> writeOwn(SharedOwn own) => {
    'own': [..._few(own.own)],
    'not': [..._few(own.notOwn)],
  };

  static Map<String, Object?> writeForNewChats(String bot) => {'bot': bot};

  /// The chat with [bot] that the devices use, or null. It is only the one to
  /// look at first: whether it is such a chat is for this device to find out.
  static String? chatWith(
    Map<String, Map<String, Object?>> values,
    String bot,
  ) => switch (values['$_chat $bot']?['id']) {
    final String id when id.length <= _longestId => id,
    _ => null,
  };

  static (String, Map<String, Object?>) writeChat(String bot, String id) =>
      ('$_chat $bot', {'id': id});

  /// Whether other devices could read [pair].
  static bool canShare(BridgePair pair) => _isService(pair.service);

  /// Whether [key] can be written without taking the room of a stop.
  static bool hasRoomFor(
    Map<String, Map<String, Object?>> values,
    String key,
    Map<String, Object?> value,
  ) {
    final all = {...values, key: value};
    // What a record has beside its value.
    int sizeOf(String name, int value) => name.length + 120 + value;
    var size = 0;
    for (final MapEntry(key: name, value: one) in all.entries) {
      size += sizeOf(name, _bytes(one));
      if (!name.startsWith('$_yes ') || one['gone'] == true) continue;
      final pair = name.substring(_yes.length);
      if (!all.keys.any((k) => k.startsWith('$_stop ') && k.endsWith(pair))) {
        size += sizeOf(pair, _sizeOfStop);
      }
    }
    return size <= room;
  }

  static bool _isService(String service) =>
      service.isNotEmpty && _fits(service);

  static Set<String> _users(Object? list) => {
    if (list is List)
      for (final user in list.take(_mostOwn))
        if (user is String && partsOfUserId(user) != null) user,
  };

  static Iterable<String> _few(Set<String> users) =>
      users.where((user) => user.length <= _longestId).take(_mostOwn);

  static const _mostOwn = 6;
  static const _longestId = 255;
}

/// The latest of [stamps], or null without any.
Stamp? latestOf(Iterable<Stamp?> stamps) => stamps.nonNulls.fold(
  null,
  (a, b) => a == null || b.compareTo(a) > 0 ? b : a,
);

/// Null for one that cannot be. There has to be room for later ones.
Stamp? readStamp(Object? json) => switch (json) {
  [final int time, final String device]
      when time > 0 && time < _latest && _fits(device) =>
    Stamp(time, device),
  _ => null,
};

List<Object?> writeStamp(Stamp stamp) => [stamp.time, stamp.device];

int _bytes(Object? json) => utf8.encode(jsonEncode(json)).length;

/// Null for anything else than times of devices.
StopTimes? readStopTimes(Object? json) =>
    json is Map &&
        json.length <= _mostDevices &&
        json.entries.every((one) => readStamp([one.value, one.key]) != null)
    ? json.cast<String, int>()
    : null;

const _mostDevices = 50;
const _latest = 1 << 52;
const _mostNames = 16;
const _longest = 100;

bool _fits(String? text) => text == null || text.length <= _longest;

Set<String>? _names(Object? list) =>
    list is List &&
        list.length <= _mostNames &&
        list.every((one) => one is String && _fits(one))
    ? {...list.cast<String>()}
    : null;
