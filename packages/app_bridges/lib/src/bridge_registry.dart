// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:app_core/app_core.dart' show Stamp;

import 'bot_profile.dart';
import 'bridge_search.dart';
import 'bridge_shares.dart';
import 'bridge_sources.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'conversation_resolver.dart';
import 'message_words.dart';
import 'profile_book.dart';
import 'room_words.dart';
import 'user_id.dart';

/// A bridge that the user has confirmed. Only [BridgeRegistry] makes one, and
/// only it knows whether it still holds, see [BridgeRegistry.holds].
final class ConfirmedBridge {
  const ConfirmedBridge._({
    required this.id,
    required this.account,
    required this.bot,
    required this.service,
    required this.confirmedAt,
  });

  final BridgeId id;

  /// The Matrix account through which it was confirmed.
  final String account;

  /// The full Matrix ID. Every message is checked against it.
  final String bot;
  final ServiceId service;
  final DateTime confirmedAt;

  /// Whether another server than that of the user runs it.
  bool get isElsewhere =>
      partsOfUserId(bot)?.server != partsOfUserId(account)?.server;
}

/// What the user saw when they confirmed a bridge.
final class ShownBridge {
  const ShownBridge({
    required this.serviceName,
    this.evidence = const {},
    this.warnings = const {},
    this.announced = const {},
    this.profile,
    this.isAdded = false,
    this.ghosts,
    this.source,
  });

  factory ShownBridge._read(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    Set<T> known<T extends Enum>(String key, List<T> values) => {
      for (final name in _words(json[key])) ?values.asNameMap()[name],
    };
    return ShownBridge(
      serviceName: BridgeText(json['name']! as String, max: 40),
      evidence: known('evidence', Evidence.values),
      warnings: known('warnings', CandidateWarning.values),
      announced: _words(json['announced']),
      profile: json['profile'] as String?,
      isAdded: json['isAdded'] == true,
      ghosts: json['ghosts'] as String?,
      source: json['source'] as String?,
    );
  }

  final BridgeText serviceName;
  final Set<Evidence> evidence;
  final Set<CandidateWarning> warnings;

  /// Names of services that the bot gave itself although they are not those of
  /// [profile], and to which the user agreed.
  final Set<String> announced;

  /// The profile that described the bot. Null without one for its service.
  final String? profile;

  /// Whether that did not come with the app, see [BotProfile.isAdded].
  final bool isAdded;

  /// Which users it takes for people of the service, as a pattern.
  final String? ghosts;

  /// All of an added profile, see [ProfileBook.sourceOf]. It names pages and
  /// commands, so another text under the same name is another profile.
  final String? source;

  ShownBridge _with({
    required Set<String> announced,
    required Set<CandidateWarning> warnings,
    required BotProfile? profile,
    required String? source,
  }) => ShownBridge(
    serviceName: serviceName,
    evidence: evidence,
    warnings: warnings,
    announced: announced,
    profile: profile?.id,
    isAdded: profile?.isAdded ?? false,
    ghosts: profile?.signs.ghosts?.source,
    source: source,
  );

  /// With what the user has said since, see [KnownBridge.own], and when they
  /// said yes, knowing which stop.
  String _write(
    Set<String> own,
    Set<String> notOwn, {
    required Stamp yes,
    required StopTimes over,
  }) => jsonEncode({
    'name': serviceName.value,
    'evidence': [for (final one in evidence) one.name],
    'warnings': [for (final one in warnings) one.name],
    'announced': [...announced],
    'profile': profile,
    'isAdded': isAdded,
    'ghosts': ghosts,
    'source': source,
    if (own.isNotEmpty) 'own': [...own],
    if (notOwn.isNotEmpty) 'notOwn': [...notOwn],
    'yes': writeStamp(yes),
    if (over.isNotEmpty) 'over': over,
  });
}

Set<String> _words(Object? list) => {
  if (list is List) ...list.whereType<String>(),
};

/// Why a confirmed bridge has stopped. Nothing is sent to it and nothing of it
/// counts until the user has confirmed it again.
final class BridgeStop {
  const BridgeStop({
    this.announced = const {},
    this.hasOtherIdentity = false,
    this.identity,
    this.hasOtherProfile = false,
    this.doubts = const {},
    this.isProposal = false,
    this.isTold = false,
    this.isNew = false,
  });

  factory BridgeStop._read(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    final doubts = CandidateWarning.values.asNameMap();
    return BridgeStop(
      doubts: {for (final name in _words(json['doubts'])) ?doubts[name]},
      isProposal: json['isProposal'] == true,
      isTold: json['isTold'] == true,
      isNew: json['isNew'] == true,
      announced: _words(json['announced']),
      hasOtherIdentity: json['hasOtherIdentity'] == true,
      identity: json['identity'] as String?,
      hasOtherProfile: json['profile'] == true,
    );
  }

  /// Other services that the bot has named as its own, in its own words.
  final Set<String> announced;

  /// Its encryption identity is not the one from before.
  final bool hasOtherIdentity;

  /// With [hasOtherIdentity] the one that it has now, null if it has none. The
  /// user agrees to this one and to no later one.
  final String? identity;

  /// The added profile is gone or not the one from before.
  final bool hasOtherProfile;

  /// What this device has found against a bridge that the user has confirmed on
  /// another one. With [isNew] also what they agreed to there, because an entry
  /// cannot be asked.
  final Set<CandidateWarning> doubts;

  /// The user has said yes on another device, and this one has not seen for
  /// itself yet that the bridge is the same.
  final bool isProposal;

  /// Whether another device of the user has stopped it.
  final bool isTold;

  /// The user has never said yes to it on this device, only on another one. The
  /// server can have left out that it was stopped or removed since, so no entry
  /// alone makes it count here. Nothing but a yes of a person ends this.
  final bool isNew;

  /// Whether it is only new here: nobody has stopped it, and it was not found to
  /// be another one than there.
  bool get isOnlyNew =>
      isNew &&
      !isTold &&
      !hasOtherIdentity &&
      !hasOtherProfile &&
      announced.isEmpty;

  /// Whether nothing speaks against it, but nobody could say.
  bool get isUnchecked =>
      isProposal &&
      !isTold &&
      announced.isEmpty &&
      doubts.isEmpty &&
      !hasOtherIdentity &&
      !hasOtherProfile;

  BridgeStop _and(BridgeStop other) => BridgeStop(
    announced: {...announced, ...other.announced},
    hasOtherIdentity: hasOtherIdentity || other.hasOtherIdentity,
    identity: other.hasOtherIdentity ? other.identity : identity,
    hasOtherProfile: hasOtherProfile || other.hasOtherProfile,
    doubts: {...doubts, ...other.doubts},
    isProposal: isProposal || other.isProposal,
    isTold: isTold || other.isTold,
    isNew: isNew || other.isNew,
  );

  /// Whether [other] names a reason that this one does not have. Which
  /// identity it is now is none: two devices could tell each other for ever.
  bool _lacks(BridgeStop other) =>
      !hasOtherIdentity && other.hasOtherIdentity ||
      !announced.containsAll(other.announced);

  /// With [at], when other devices were told.
  String _write(StopTimes at) => jsonEncode({
    if (at.isNotEmpty) 'at': at,
    if (doubts.isNotEmpty) 'doubts': [for (final one in doubts) one.name],
    if (isProposal) 'isProposal': true,
    if (isTold) 'isTold': true,
    if (isNew) 'isNew': true,
    'announced': [...announced],
    'hasOtherIdentity': hasOtherIdentity,
    'identity': identity,
    'profile': hasOtherProfile,
  });

  @override
  bool operator ==(Object other) =>
      other is BridgeStop &&
      other.hasOtherIdentity == hasOtherIdentity &&
      other.identity == identity &&
      other.hasOtherProfile == hasOtherProfile &&
      other.isProposal == isProposal &&
      other.isTold == isTold &&
      other.isNew == isNew &&
      other.doubts.length == doubts.length &&
      other.doubts.containsAll(doubts) &&
      other.announced.length == announced.length &&
      other.announced.containsAll(announced);

  @override
  int get hashCode => Object.hash(
    hasOtherIdentity,
    identity,
    hasOtherProfile,
    isProposal,
    isTold,
    isNew,
    Object.hashAllUnordered(doubts),
    Object.hashAllUnordered(announced),
  );
}

/// A bridge in the list of the user.
final class KnownBridge {
  const KnownBridge._(
    this.bridge,
    this.shown, {
    required this.isForNewChats,
    this.own = const {},
    this._notOwn = const {},
    this._identity,
    this.stop,
    required this._yes,
    this._over = const {},
    this._stops = const {},
  });

  final ConfirmedBridge bridge;
  final ShownBridge shown;

  /// Whether new chats of its service go through it. See
  /// [BridgeRegistry.forNewChats].
  final bool isForNewChats;

  /// The users that stand for the user themself at the service, see
  /// [BridgeRegistry.setOwn].
  final Set<String> own;

  /// Of whom the user has said that they are somebody else.
  final Set<String> _notOwn;

  /// Null as long as nothing of it was seen.
  final String? _identity;

  /// Null while it holds.
  final BridgeStop? stop;

  /// When and where the user said yes, and the stops of which they knew.
  final Stamp _yes;
  final StopTimes _over;

  /// When [stop] was told to other devices, or by them. Empty for a reason that
  /// concerns this device alone.
  final StopTimes _stops;

  /// Every stop that somebody who says yes to this one knows.
  StopTimes get _seen => joined(_over, _stops);

  BridgePair get _pair => (bot: bridge.bot, service: bridge.service.value);

  /// Whether the user agreed to another identity than [now], which is null if
  /// nobody said, or has not agreed to a changed one yet.
  bool knewOther(BotIdentity? now) =>
      (stop?.hasOtherIdentity ?? false) ||
      now != null && _identity != null && _identity != now.key;

  KnownBridge _with({
    ConfirmedBridge? bridge,
    ShownBridge? shown,
    bool? isForNewChats,
    Set<String>? own,
    Set<String>? notOwn,
    String? identity,
    BridgeStop? stop,
    StopTimes? stops,
  }) => KnownBridge._(
    bridge ?? this.bridge,
    shown ?? this.shown,
    isForNewChats: isForNewChats ?? this.isForNewChats,
    own: own ?? this.own,
    notOwn: notOwn ?? _notOwn,
    identity: identity ?? _identity,
    stop: stop ?? this.stop,
    yes: _yes,
    over: _over,
    stops: stops ?? _stops,
  );

  /// After this device has found the same as the user on another one. If it is
  /// new here, they are still asked, with the [doubts] about it.
  KnownBridge _proven(String? identity, Set<CandidateWarning> doubts) =>
      KnownBridge._(
        bridge,
        shown,
        isForNewChats: isForNewChats,
        own: own,
        notOwn: _notOwn,
        identity: identity ?? _identity,
        stop: stop!.isNew ? BridgeStop(isNew: true, doubts: doubts) : null,
        yes: _yes,
        over: _over,
      );

  StoredBridge _write() => StoredBridge(
    id: bridge.id.value,
    bot: bridge.bot,
    service: bridge.service.value,
    confirmedAt: bridge.confirmedAt,
    isForNewChats: isForNewChats,
    identity: _identity,
    shown: shown._write(own, _notOwn, yes: _yes, over: _over),
    stop: stop?._write(_stops),
  );
}

enum NotConfirmedReason {
  /// There is a warning to which the user has not said yes.
  warned,

  /// Something is not any more as the user has seen it.
  changed,

  /// Nobody could say which identity the bot has now.
  noAnswer,

  /// The bridge is not in the list any more, or the session is over.
  gone,
}

/// Nothing was confirmed and nothing has changed.
final class NotConfirmed implements Exception {
  const NotConfirmed(this.reason);

  final NotConfirmedReason reason;

  @override
  String toString() => 'NotConfirmed(${reason.name})';
}

/// The bridges that the user of one account has confirmed. The one place where
/// something that was found becomes something that is trusted.
///
/// It never writes to a bot. What a bot or a room says can only stop a bridge,
/// never confirm one.
final class BridgeRegistry {
  BridgeRegistry._(
    this._sources,
    this._records,
    this._book,
    this._now,
    this._shares,
  );

  /// Reads what is stored. An entry that cannot be read is left where it is and
  /// counts as not confirmed. Fails only if the records cannot be read at all.
  /// With [shares] the devices of the user tell each other what is confirmed.
  static Future<BridgeRegistry> open(
    BridgeSources sources,
    BridgeRecords records,
    ProfileBook book, {
    DateTime Function() now = DateTime.now,
    BridgeShares? shares,
  }) async {
    final registry = BridgeRegistry._(sources, records, book, now, shares);
    for (final row in await records.readBridges()) {
      if (registry._read(row) case final known?) {
        registry._all[known.bridge.id] = known;
      }
    }
    registry._news = sources.news.listen(
      registry._hear,
      onDone: registry.close,
    );
    registry._look();
    registry._told = shares?.changes.listen((_) => registry._meet());
    registry._meet();
    // What came before the last end can be missing in the records.
    if (registry._all.isNotEmpty) await registry._readMarks();
    return registry;
  }

  /// How long the server may take to name an identity.
  static const patience = Duration(seconds: 10);

  /// Far more accounts than somebody has at one service.
  static const _mostOwn = 50;

  /// Many times the number of names that an honest bot has.
  static const _mostNames = 16;

  final BridgeSources _sources;
  final BridgeRecords _records;
  final ProfileBook _book;
  final DateTime Function() _now;

  /// Null where nothing is shared.
  final BridgeShares? _shares;
  final _all = <BridgeId, KnownBridge>{};
  final _changes = StreamController<List<KnownBridge>>.broadcast();
  StreamSubscription<BridgeNews>? _news;
  StreamSubscription<void>? _told;
  Future<void> _turn = Future.value();
  var _isClosed = false;

  /// Oldest first.
  List<KnownBridge> get bridges => List.unmodifiable(_all.values);

  Stream<List<KnownBridge>> get changes => _changes.stream;

  KnownBridge? operator [](BridgeId id) => _all[id];

  KnownBridge? _read(StoredBridge row) {
    try {
      final account = _sources.account;
      if (row.id.isEmpty || row.service.isEmpty || !_canBeBot(row.bot)) {
        return null;
      }
      final shown = jsonDecode(row.shown) as Map;
      return KnownBridge._(
        ConfirmedBridge._(
          id: BridgeId(row.id),
          account: account,
          bot: row.bot,
          service: ServiceId(row.service),
          confirmedAt: row.confirmedAt,
        ),
        ShownBridge._read(row.shown),
        isForNewChats: row.isForNewChats,
        own: _words(shown['own']),
        notOwn: _words(shown['notOwn']),
        identity: row.identity,
        yes:
            readStamp(shown['yes']) ??
            Stamp(math.max(row.confirmedAt.millisecondsSinceEpoch, 1), ''),
        over: readStopTimes(shown['over']) ?? const {},
        stops: switch (row.stop) {
          null => const {},
          final text =>
            readStopTimes((jsonDecode(text) as Map)['at']) ?? const {},
        },
        stop: switch (row.stop) {
          null => null,
          final text => BridgeStop._read(text),
        },
      );
    } catch (_) {
      return null;
    }
  }

  bool _canBeBot(String id) =>
      partsOfUserId(id) != null && id != _sources.account;

  /// Whether [bridge] is still what the user has confirmed, at this moment.
  /// Asked right before anything goes to its bot, and with no wait in between.
  /// Whoever holds an object from before a new confirmation has to get the new
  /// one.
  bool holds(ConfirmedBridge bridge) {
    if (_isClosed || !identical(_all[bridge.id]?.bridge, bridge)) return false;
    try {
      _lookAt(bridge.id);
    } catch (_) {
      return false; // the session is over
    }
    return _all[bridge.id]?.stop == null;
  }

  /// The bridges of [service] that hold.
  List<ConfirmedBridge> of(ServiceId service) => [
    for (final known in [..._all.values])
      if (known.bridge.service == service && holds(known.bridge)) known.bridge,
  ];

  /// Where a new chat of [service] begins. Null if there is none, if it has
  /// stopped, or if the user has to say which: another one is never taken in
  /// silence.
  ConfirmedBridge? forNewChats(ServiceId service) {
    for (final known in _all.values) {
      if (known.bridge.service == service && known.isForNewChats) {
        return holds(known.bridge) ? known.bridge : null;
      }
    }
    return null;
  }

  Future<void> useForNewChats(BridgeId id) => _inTurn(() async {
    final chosen = _all[id];
    if (chosen == null) throw const NotConfirmed(NotConfirmedReason.gone);
    await _store([
      for (final known in _all.values)
        if (known.bridge.service == chosen.bridge.service &&
            known.isForNewChats != (known == chosen))
          (known, known._with(isForNewChats: known == chosen)),
    ]);
    await _tell(
      SharedBridges.keyForNewChats(chosen.bridge.service.value),
      SharedBridges.writeForNewChats(chosen.bridge.bot),
    );
  });

  /// The profile of [bridge]: the one that the user has seen, or for one of the
  /// app its successor. Null without one.
  BotProfile? profileOf(ConfirmedBridge bridge) {
    final shown = _all[bridge.id]?.shown;
    return shown == null ? null : _profileOf(bridge.service, shown);
  }

  /// How the bot of [bridge] says what became of a message, by its profile or
  /// by the one for all bridges of its kind.
  DeliveryRules? deliveryOf(ConfirmedBridge bridge) =>
      profileOf(bridge)?.delivery ??
      _book.profiles
          .where((one) => one.service == null && !one.isAdded)
          .map((one) => one.delivery)
          .nonNulls
          .firstOrNull;

  BotProfile? _profileOf(ServiceId service, ShownBridge shown) {
    final own = shown.profile == null ? null : _book[shown.profile!];
    if (own != null && own.isAdded == shown.isAdded) return own;
    // Never an added one in place of one of the app.
    return shown.isAdded
        ? null
        : _book.profiles
              .where((one) => one.service == service && !one.isAdded)
              .firstOrNull;
  }

  /// What the bot of [bridge] means by [word] about an account. Where its own
  /// profile does not say it, the general ones do: such bots share their words.
  LoginState stateOf(ConfirmedBridge bridge, String word) =>
      [
            ?profileOf(bridge),
            ..._book.profiles.where(
              (one) => one.service == null && !one.isAdded,
            ),
          ]
          .map((one) => one.stateOf(word))
          .firstWhere(
            (state) => state != LoginState.unknown,
            orElse: () => LoginState.unknown,
          );

  String? _sourceOf(BotProfile? profile) =>
      profile == null ? null : _book.sourceOf(profile);

  /// Whether [user] stands for somebody at the service of [bridge]. Only on the
  /// server of its bot, and nobody if the profile does not tell.
  bool isGhost(ConfirmedBridge bridge, String user) =>
      user != bridge.bot &&
      user != bridge.account &&
      isGhostOf(profileOf(bridge), bridge.bot, user);

  /// The users of [bridge] that stand for the user themself. A profile that has
  /// changed since can describe others.
  Set<String> ownOf(ConfirmedBridge bridge) => {
    for (final user in _all[bridge.id]?.own ?? const <String>{})
      if (isGhost(bridge, user)) user,
  };

  /// Notes that [user] stands for the user themself at the service of the
  /// bridge [id], or takes that back, because the user has said so. Throws
  /// [NotConfirmed].
  Future<void> setOwn(BridgeId id, String user, {required bool isOwn}) =>
      _inTurn(() async {
        final known = _all[id];
        if (known == null) throw const NotConfirmed(NotConfirmedReason.gone);
        if (known.own.contains(user) == isOwn) return;
        if (isOwn && !_canBeOwn(known, user)) {
          throw const NotConfirmed(NotConfirmedReason.changed);
        }
        final (own, notOwn) = ({...known.own}, {...known._notOwn});
        isOwn ? own.add(user) : own.remove(user);
        isOwn ? notOwn.remove(user) : notOwn.add(user);
        if (notOwn.length > _mostOwn) notOwn.remove(notOwn.first);
        final next = known._with(own: own, notOwn: notOwn);
        await _store([(known, next)]);
        _tellOwn(next);
      });

  /// The same for all of [users] because the bridge itself has said so, see
  /// [ConversationResolver.ownIn] and [learnOwn]: a name proves nothing. The
  /// word of the user stands above it. Whoever cannot be meant is left out.
  Future<void> learnOwn(BridgeId id, Set<String> users) async {
    bool isNew(KnownBridge? known, String user) =>
        known != null &&
        !known.own.contains(user) &&
        !known._notOwn.contains(user) &&
        _canBeOwn(known, user);
    if (_isClosed || !users.any((user) => isNew(_all[id], user))) return;
    try {
      await _inTurn(() async {
        final known = _all[id];
        final own = {
          ...?known?.own,
          for (final user in users)
            if (isNew(known, user)) user,
        };
        if (known == null || own.length == known.own.length) return;
        final next = known._with(own: {...own.take(_mostOwn)});
        await _store([(known, next)]);
        _tellOwn(next);
      });
    } on NotConfirmed {
      // The session has ended meanwhile.
    }
  }

  bool _canBeOwn(KnownBridge known, String user) =>
      known.own.length < _mostOwn &&
      holds(known.bridge) &&
      isGhost(known.bridge, user);

  /// The bridge that made a room with [mark]. Null if it is nobody's word that
  /// counts, or if the bridge has stopped.
  ConfirmedBridge? madeBy(BridgeMark mark) {
    final all = [
      for (final known in [..._all.values])
        if (mark.bot == known.bridge.bot &&
            _covers(known, mark.protocol) &&
            (mark.sender == known.bridge.bot ||
                isGhost(known.bridge, mark.sender)) &&
            holds(known.bridge))
          known,
    ];
    // One bot can speak for two services.
    return (all
                .where((known) => _isOwnName(known, mark.protocol))
                .firstOrNull ??
            all.firstOrNull)
        ?.bridge;
  }

  bool _isOwnName(KnownBridge known, String name) => isNameOf(
    _profileOf(known.bridge.service, known.shown),
    known.bridge.service,
    name,
  );

  bool _covers(KnownBridge known, String name) =>
      known.shown.announced.contains(name) || _isOwnName(known, name);

  /// Whether a confirmed bridge of [bot] goes by [name].
  bool _isKnownName(String bot, String name) => _all.values.any(
    (known) => known.bridge.bot == bot && _covers(known, name),
  );

  /// The user has seen [candidate] and said yes. [accepted] are the warnings to
  /// which they have said yes once more.
  ///
  /// Counts once it is stored. Throws [NotConfirmed]. If the same bot was
  /// confirmed for the same service before, it keeps its ID and its chats.
  Future<ConfirmedBridge> confirm(
    BridgeCandidate candidate, {
    Set<CandidateWarning> accepted = const {},
  }) => _inTurn(() async {
    if (candidate.account != _sources.account || !_canBeBot(candidate.bot)) {
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    if (candidate.warnings.any(
      (one) => one.needsYes && !accepted.contains(one),
    )) {
      throw const NotConfirmed(NotConfirmedReason.warned);
    }
    final now = await _askFor(candidate.bot);
    final pair = (bot: candidate.bot, service: candidate.service.value);
    final before = _of(pair);
    // Not one that comes while this waits: nobody has seen that.
    final over = before == null
        ? _readShares()?.timesOf(pair) ?? const <String, int>{}
        : before._seen;
    if (before?.stop case final stop? when stop.isNew && !stop.isOnlyNew) {
      // Something came that the page of a candidate does not say.
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    final isWarned = candidate.warnings.contains(
      CandidateWarning.identityChanged,
    );
    final isOther =
        (now?.isChanged ?? false) ||
        _all.values.any(
          (known) => known.bridge.bot == candidate.bot && known.knewOther(now),
        );
    if (isOther && !isWarned ||
        now != null &&
            now.key != candidate.identity &&
            (isOther || candidate.identity != null)) {
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    if (before?.stop?.hasOtherProfile ?? false) {
      // The page of a candidate does not say that, see [confirmAgain].
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    if (isWarned && now == null) {
      throw const NotConfirmed(NotConfirmedReason.noAnswer);
    }
    final names = {
      for (final mark in await _marks())
        if (mark.bot == candidate.bot && mark.sender == mark.bot) mark.protocol,
    };
    if ({...names, ...?before?.stop?.announced}.any(
      (name) =>
          !candidate.otherNames.contains(name) &&
          !isNameOf(candidate.profile, candidate.service, name) &&
          !_isKnownName(candidate.bot, name),
    )) {
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    return _confirm(
      before: before,
      over: over,
      bot: candidate.bot,
      service: candidate.service,
      identity: now == null ? candidate.identity ?? before?._identity : now.key,
      isChanged: now?.isChanged ?? false,
      shown: ShownBridge(
        serviceName: candidate.serviceName,
        evidence: candidate.evidence,
        warnings: candidate.warnings,
        announced: candidate.otherNames,
        profile: candidate.profile?.id,
        isAdded: candidate.isAdded,
        ghosts: candidate.profile?.signs.ghosts?.source,
        source: _sourceOf(candidate.profile),
      ),
    );
  });

  /// The user has seen why the bridge [id] has stopped, and said yes to it as
  /// it is now. Throws [NotConfirmed] if [seen] is not all.
  Future<ConfirmedBridge> confirmAgain(
    BridgeId id, {
    required BridgeStop seen,
  }) => _inTurn(() async {
    var agreed = seen;
    if (_all[id] case final known? when known.stop?.isUnchecked ?? false) {
      await _prove(known);
      if (_all[id] case KnownBridge(stop: null, :final bridge)) return bridge;
      // It is the same, and there is nothing that the user has not seen.
      if (_all[id]?.stop case final now?
          when known.stop == seen && now == const BridgeStop(isNew: true)) {
        agreed = now;
      }
    }
    final first = _all[id];
    if (first == null) throw const NotConfirmed(NotConfirmedReason.gone);
    final now = await _askFor(first.bridge.bot);
    if (_isClosed) throw const NotConfirmed(NotConfirmedReason.gone);
    // Something can have come meanwhile.
    if (now != null && _all[id] != null) _identified(_all[id]!, now);
    final known = _all[id];
    if (known == null) throw const NotConfirmed(NotConfirmedReason.gone);
    if (known.stop != agreed) {
      throw const NotConfirmed(NotConfirmedReason.changed);
    }
    if (now == null &&
        (seen.hasOtherIdentity ||
            (seen.isProposal || seen.isNew) && known._identity != null)) {
      throw const NotConfirmed(NotConfirmedReason.noAnswer);
    }
    final bridge = known.bridge;
    final profile = _profileOf(bridge.service, known.shown);
    return _confirm(
      before: known,
      over: known._seen,
      bot: bridge.bot,
      service: bridge.service,
      identity: now == null ? known._identity : now.key,
      isChanged: now?.isChanged ?? false,
      shown: known.shown._with(
        announced: {...known.shown.announced, ...seen.announced},
        warnings: {...known.shown.warnings, ...seen.doubts},
        profile: profile,
        source: _sourceOf(profile),
      ),
    );
  });

  Future<BotIdentity?> _askFor(String bot) async {
    try {
      final all = await _sources.askIdentities({bot}).timeout(patience);
      return all[bot];
    } catch (_) {
      return null;
    }
  }

  Future<ConfirmedBridge> _confirm({
    required KnownBridge? before,
    required StopTimes over,
    required String bot,
    required ServiceId service,
    required String? identity,
    required bool isChanged,
    required ShownBridge shown,
  }) async {
    if (_isClosed) throw const NotConfirmed(NotConfirmedReason.gone);
    if (isChanged && identity != null) {
      try {
        await _sources.acceptIdentity(bot, identity).timeout(patience);
      } catch (_) {
        throw const NotConfirmed(NotConfirmedReason.changed);
      }
    }
    final others = [
      for (final known in _all.values)
        if (known.bridge.service == service && known != before) known,
    ];
    final pair = (bot: bot, service: service.value);
    final known = KnownBridge._(
      ConfirmedBridge._(
        id: before?.bridge.id ?? _newId(),
        account: _sources.account,
        bot: bot,
        service: service,
        confirmedAt: _now(),
      ),
      shown,
      isForNewChats: before?.isForNewChats ?? others.isEmpty,
      own: before?.own ?? const {},
      notOwn: before?._notOwn ?? const {},
      identity: identity,
      yes: _stampAfter([before?._yes, _readShares()?.yes[pair]?.at]),
      over: over,
    );
    await _store([(before, known)]);
    // Together with this one, others learn what came meanwhile.
    _meet();
    _look();
    // For a new one nobody has listened until now.
    unawaited(_readMarks());
    return known.bridge;
  }

  /// Everything that the rooms say. Nothing if they cannot be read.
  Future<List<BridgeMark>> _marks() async {
    try {
      return [
        for (final room in await _sources.markedRooms().timeout(patience))
          ...room.marks,
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _readMarks() async => _hear(BridgeNews(await _marks()));

  BridgeId _newId() {
    final id = BridgeId(_records.newBridgeId());
    if (id.value.isEmpty || _all.containsKey(id)) {
      throw StateError('An ID that is not new');
    }
    return id;
  }

  /// Forgets a bridge. Its chats stay as rooms of Matrix.
  Future<void> remove(BridgeId id) => _inTurn(() async {
    final gone = _all[id];
    if (gone == null) return;
    // First this: ended in between, nothing brings the bridge back.
    if (_shares case final shares?) {
      final pair = gone._pair;
      if (SharedBridges.canShare(pair)) {
        final at = _stampAfter([gone._yes, _readShares()?.yes[pair]?.at]);
        await shares.write(
          SharedBridges.keyOfYes(pair),
          SharedYes.gone(at).toJson(),
        );
      }
    }
    final left = [
      for (final known in _all.values)
        if (known != gone && known.bridge.service == gone.bridge.service) known,
    ];
    await _store([
      // With several left the user has to say which.
      if (left case [final only] when !only.isForNewChats)
        (only, only._with(isForNewChats: true)),
    ], removed: id);
    _meet();
  });

  /// First on the disk, then here. Each of [saved] is what was there before and
  /// what takes its place.
  Future<void> _store(
    List<(KnownBridge?, KnownBridge)> saved, {
    BridgeId? removed,
  }) async {
    await _records.writeBridges([
      for (final (_, known) in saved) known._write(),
    ], removed: removed?.value);
    if (_isClosed) throw const NotConfirmed(NotConfirmedReason.gone);
    for (final (before, known) in saved) {
      final now = _all[known.bridge.id];
      _all[known.bridge.id] = known._identity == null
          ? known._with(identity: now?._identity)
          : known;
      // What came while it was written was not seen by anybody.
      if (now?.stop case final stop?
          when stop != before?.stop && stop != const BridgeStop(isNew: true)) {
        final next = _all[known.bridge.id]!;
        final at = standing(now!._stops, next._over);
        _stop(next, stop, at: at.isEmpty ? null : at);
      }
    }
    _all.remove(removed);
    _publish();
  }

  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) {
      if (_isClosed) throw const NotConfirmed(NotConfirmedReason.gone);
      return step();
    });
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  void _publish() {
    if (!_isClosed) _changes.add(bridges);
  }

  // What stops a bridge.

  void _hear(BridgeNews news) {
    if (_isClosed) return;
    for (final mark in news.marks) {
      // Only the bot itself speaks for the bridge. Anybody could stop it
      // otherwise.
      if (mark.sender == mark.bot) _named(mark.bot, mark.protocol);
    }
    _look();
  }

  /// The bot of [bridge] has introduced itself in the chat with it as [bot].
  /// That is a claim as well: it can only stop the bridge.
  void introduced(ConfirmedBridge bridge, RecognisedBot bot) {
    if (_isClosed || !_all.containsKey(bridge.id)) return;
    final service = bot.profile.service;
    if (service == bridge.service) return;
    final name = service?.value ?? bot.serviceName.value;
    // Without a profile there is only the name it was confirmed with.
    if (name == _all[bridge.id]!.shown.serviceName.value) return;
    _named(bridge.bot, name);
  }

  void _named(String bot, String name) {
    if (_isKnownName(bot, name)) return;
    for (final known in [..._all.values]) {
      if (known.bridge.bot != bot) continue;
      if ((known.stop?.announced.length ?? 0) < _mostNames) {
        _stop(known, BridgeStop(announced: {name}));
      }
    }
  }

  void _look() {
    for (final id in [..._all.keys]) {
      try {
        _lookAt(id);
      } catch (_) {
        return; // the session is over
      }
    }
  }

  void _lookAt(BridgeId id) {
    final known = _all[id]!;
    final now = _sources.identityOf(known.bridge.bot);
    // What this device has from before can be old, see [_prove].
    if (now != null && !(known.stop?.isUnchecked ?? false)) {
      _identified(known, now);
    }
    if (known.shown.isAdded) {
      final profile = _profileOf(known.bridge.service, known.shown);
      if (profile == null ||
          profile.signs.ghosts?.source != known.shown.ghosts ||
          _sourceOf(profile) != known.shown.source) {
        _stop(_all[id]!, const BridgeStop(hasOtherProfile: true));
      }
    }
  }

  void _identified(KnownBridge known, BotIdentity now) {
    // Once stopped it stays so, but what the user agrees to is the newest.
    final isStopped = known.stop?.hasOtherIdentity ?? false;
    if (!isStopped && known._identity == now.key) return;
    if (isStopped || known._identity != null || now.isChanged) {
      _stop(known, BridgeStop(hasOtherIdentity: true, identity: now.key));
    } else {
      // The first one seen counts, as for every contact.
      _all[known.bridge.id] = known._with(identity: now.key);
      _save(known.bridge.id);
    }
  }

  /// With [at] other devices know of it already.
  void _stop(KnownBridge known, BridgeStop why, {StopTimes? at}) {
    final before = known.stop;
    final stop = before?._and(why) ?? why;
    // What this device has never found to be the same is not news to others.
    final isNews =
        at == null &&
        _shares != null &&
        !stop.isProposal &&
        !stop.isNew &&
        (before ?? const BridgeStop())._lacks(why);
    final stops = isNews ? _timeOfStop(known) : at;
    if (stop == before && stops == null) return;
    _all[known.bridge.id] = known._with(
      stop: stop,
      stops: joined(known._stops, stops ?? const {}),
    );
    _publish();
    _save(known.bridge.id);
    if (isNews) _tellStop(_all[known.bridge.id]!, _readShares()!);
  }

  /// It holds here already. If it cannot be written, the next start finds the
  /// same again: the identity is still another one, and the mark still there.
  void _save(BridgeId id) => _inTurn(() async {
    if (_all[id] case final known?) {
      await _records.writeBridges([known._write()]);
    }
  }).ignore();

  // What the devices of the user tell each other.

  KnownBridge? _of(BridgePair pair) =>
      _all.values.where((known) => known._pair == pair).firstOrNull;

  SharedBridges? _readShares() {
    final shares = _shares;
    return shares == null
        ? null
        : SharedBridges.read(shares.values, account: _sources.account);
  }

  /// Later than all of [before], also where a clock is wrong.
  Stamp _stampAfter(Iterable<Stamp?> before) => Stamp(
    math.max(
      math.max(_now().millisecondsSinceEpoch, 1),
      (latestOf(before)?.time ?? 0) + 1,
    ),
    _shares?.device ?? '',
  );

  /// Later than every stop that this device has ever told of [known].
  StopTimes _timeOfStop(KnownBridge known) {
    final device = _shares!.device;
    final before = joined(known._seen, _readShares()!.timesOf(known._pair));
    return {
      device: _stampAfter([
        if (before[device] case final time?) Stamp(time, device),
      ]).time,
    };
  }

  /// Brings together what is here and what the devices have told each other. It
  /// looks at all of it each time, so it does not matter what came first, or
  /// where the program has ended.
  void _meet() {
    if (_isClosed || _shares == null) return;
    final SharedBridges told;
    try {
      told = _readShares()!;
    } catch (_) {
      return; // the session is over
    }
    // First what this device alone knows: a yes or a removal could take it away.
    for (final known in [..._all.values]) {
      var next = known;
      if (known.stop case final stop?
          when known._stops.isEmpty &&
              !stop.isProposal &&
              !stop.isNew &&
              const BridgeStop()._lacks(stop)) {
        // Stopped before devices told each other.
        next = known._with(stops: _timeOfStop(known));
        _all[known.bridge.id] = next;
        _save(known.bridge.id);
      }
      if (_tellStop(next, told) case final stop?) {
        (told.stops[known._pair] ??= []).add(stop);
      }
    }
    for (final MapEntry(key: pair, value: yes) in told.yes.entries) {
      final known = _of(pair);
      if (known != null && known._yes.compareTo(yes.at) >= 0) continue;
      if (!yes.isGone) {
        _propose(pair, yes, known);
      } else if (known != null) {
        _drop(known.bridge.id);
      }
    }
    for (final MapEntry(key: pair, value: stops) in told.stops.entries) {
      for (final stop in stops) {
        final known = _of(pair);
        if (known == null || !stands(stop.at, known._seen)) continue;
        _stop(
          known,
          BridgeStop(
            announced: stop.announced,
            hasOtherIdentity: stop.hasOtherIdentity,
            identity: stop.identity,
            isTold: true,
          ),
          at: {stop.at.device: stop.at.time},
        );
      }
    }
    for (final MapEntry(key: pair, value: (:own, :notOwn))
        in told.own.entries) {
      final known = _of(pair);
      if (known == null ||
          _isSame(known.own, own) && _isSame(known._notOwn, notOwn)) {
        continue;
      }
      _all[known.bridge.id] = known._with(own: own, notOwn: notOwn);
      _publish();
      _save(known.bridge.id);
    }
    for (final known in [..._all.values]) {
      _tellYes(known, told);
      if (!told.own.containsKey(known._pair) &&
          (known.own.isNotEmpty || known._notOwn.isNotEmpty)) {
        _tellOwn(known);
      }
    }
    _settleNewChats(told);
    unawaited(_proveAll());
  }

  static bool _isSame(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  static bool _isLater(Stamp stamp, Stamp? other) =>
      other == null || stamp.compareTo(other) > 0;

  /// The user has said [yes] on another device. Here it is a proposal.
  void _propose(BridgePair pair, SharedYes yes, KnownBridge? before) {
    if (!_canBeBot(pair.bot)) return;
    final service = ServiceId(pair.service);
    final own = yes.profile == null ? null : _book[yes.profile!];
    final isSameProfile =
        yes.addedPrint == null ||
        own != null &&
            own.isAdded &&
            own.service == service &&
            _printOf(own) == yes.addedPrint;
    final added = yes.addedPrint != null && isSameProfile ? own : null;
    final shown = ShownBridge(
      serviceName: _nameFor(service, yes),
      evidence: yes.evidence,
      warnings: yes.warnings,
      announced: yes.announced,
      profile: yes.profile,
      isAdded: yes.addedPrint != null,
      ghosts: added?.signs.ghosts?.source,
      source: _sourceOf(added),
    );
    // What this device has seen of the same bridge still counts. Where one of
    // the two has seen no identity, the other one counts, as if it came now.
    final isKnown =
        before != null &&
        before.stop == null &&
        (before._identity == yes.identity ||
            (before._identity == null || yes.identity == null) &&
                standing(yes.over, before._over).isEmpty) &&
        before.shown.isAdded == shown.isAdded &&
        before.shown.source == shown.source;
    final known = KnownBridge._(
      ConfirmedBridge._(
        id: before?.bridge.id ?? _newId(),
        account: _sources.account,
        bot: pair.bot,
        service: service,
        confirmedAt: DateTime.fromMillisecondsSinceEpoch(
          math.min(yes.at.time, _latestDate),
          isUtc: true,
        ),
      ),
      shown,
      isForNewChats: before?.isForNewChats ?? false,
      own: before?.own ?? const {},
      notOwn: before?._notOwn ?? const {},
      identity: isKnown ? yes.identity ?? before._identity : yes.identity,
      stop: isKnown
          ? null
          : BridgeStop(
              isProposal: true,
              hasOtherProfile: !isSameProfile,
              isNew: before?.stop?.isNew ?? before == null,
            ),
      yes: yes.at,
      over: yes.over,
    );
    _all[known.bridge.id] = known;
    // A stop of which that yes did not know.
    if (standing(before?._stops ?? const {}, yes.over) case final at
        when at.isNotEmpty) {
      _stop(
        known,
        BridgeStop(
          announced: before!.stop!.announced,
          hasOtherIdentity: before.stop!.hasOtherIdentity,
          identity: before.stop!.identity,
          isTold: before.stop!.isTold,
        ),
        at: at,
      );
    }
    _publish();
    _save(known.bridge.id);
  }

  /// The largest time that [DateTime] takes.
  static const _latestDate = 8640000000000000;

  String? _printOf(BotProfile profile) => switch (_sourceOf(profile)) {
    null => null,
    final source => _shares?.fingerprint(source),
  };

  /// Never what an entry says where a profile of this device knows better, and
  /// never the name of another service.
  BridgeText _nameFor(ServiceId service, SharedYes yes) {
    final known = _book.profiles
        .where((one) => one.service == service && one.serviceName != null)
        .firstOrNull;
    return BridgeText(
      known?.serviceName ??
          (_book.isLikeKnown(yes.name) ? service.value : yes.name),
      max: 40,
    );
  }

  /// Gone from here because another device said so.
  void _drop(BridgeId id) {
    _all.remove(id);
    _publish();
    _inTurn(() async {
      if (!_all.containsKey(id)) {
        await _records.writeBridges(const [], removed: id.value);
      }
    }).ignore();
  }

  void _tellYes(KnownBridge known, SharedBridges told) {
    final theirs = told.yes[known._pair];
    final isLater = _isLater(known._yes, theirs?.at);
    // The first identity that was seen, if the user has said yes before that.
    final hasFirst =
        known._yes == theirs?.at &&
        theirs?.identity == null &&
        known._identity != null &&
        known.stop == null;
    if (!isLater && !hasFirst) return;
    final KnownBridge(:shown) = known;
    final yes = SharedYes(
      at: known._yes,
      over: known._over,
      name: shown.serviceName.value,
      identity: known._identity,
      profile: shown.profile,
      addedPrint: shown.isAdded
          ? _shares!.fingerprint(shown.source ?? '')
          : null,
      evidence: shown.evidence,
      warnings: shown.warnings,
      announced: shown.announced,
    ).toJson();
    final key = SharedBridges.keyOfYes(known._pair);
    // What others could not read, or what has no room, stays here.
    if (!SharedBridges.canShare(known._pair) ||
        SharedYes.read(yes) == null ||
        !SharedBridges.hasRoomFor(_shares!.values, key, yes)) {
      return;
    }
    _shares.write(key, yes).ignore();
  }

  /// Tells others when this device has stopped [known] last, unless it is in
  /// [told] or has to wait for room. Returns what it has written.
  SharedStop? _tellStop(KnownBridge known, SharedBridges told) {
    final KnownBridge(_pair: pair, :stop, :_stops, :_over) = known;
    final device = _shares!.device;
    final time = _stops[device];
    if (stop == null || time == null || !SharedBridges.canShare(pair)) {
      return null;
    }
    final at = Stamp(time, device);
    if (!stands(at, told.timesOf(pair))) return null;
    final (key, all) = (
      SharedBridges.keyOfStop(pair, device),
      SharedStop(
        at: at,
        hasOtherIdentity: stop.hasOtherIdentity,
        identity: stop.identity,
        announced: stop.announced,
      ),
    );
    final value = all.toJson();
    // Others that do not know the bridge, or have stopped it already, can wait.
    // What they still use must not.
    final isUrgent =
        told.yes.containsKey(pair) &&
        !(told.stops[pair]?.any((one) => stands(one.at, _over)) ?? false);
    if (!isUrgent && !SharedBridges.hasRoomFor(_shares.values, key, value)) {
      return null;
    }
    _shares.write(key, value).ignore();
    return all;
  }

  /// Writes [value] unless it is new and would take the room of a stop.
  Future<void> _tell(String key, Map<String, Object?> value) async {
    final shares = _shares;
    if (shares == null) return;
    final values = shares.values;
    if (values.containsKey(key) ||
        SharedBridges.hasRoomFor(values, key, value)) {
      await shares.write(key, value);
    }
  }

  void _tellOwn(KnownBridge known) {
    if (!SharedBridges.canShare(known._pair)) return;
    _tell(
      SharedBridges.keyOfOwn(known._pair),
      SharedBridges.writeOwn((own: known.own, notOwn: known._notOwn)),
    ).ignore();
  }

  /// Through which of several bridges of one service new chats go is the same
  /// on all devices. If it cannot be told, the user has to say it.
  void _settleNewChats(SharedBridges told) {
    final services = {for (final known in _all.values) known.bridge.service};
    for (final service in services) {
      final all = [
        for (final known in _all.values)
          if (known.bridge.service == service) known,
      ];
      final bot = told.forNewChats[service.value];
      final chosen =
          all.where((known) => known.bridge.bot == bot).firstOrNull ??
          (all.length == 1
              ? all.single
              : bot == null
              ? all.where((known) => known.isForNewChats).firstOrNull
              : null);
      if (chosen != null &&
          chosen.bridge.bot != bot &&
          SharedBridges.canShare(chosen._pair)) {
        _tell(
          SharedBridges.keyForNewChats(service.value),
          SharedBridges.writeForNewChats(chosen.bridge.bot),
        ).ignore();
      }
      for (final known in all) {
        final isChosen = known == chosen;
        if (known.isForNewChats == isChosen) continue;
        _all[known.bridge.id] = known._with(isForNewChats: isChosen);
        _publish();
        _save(known.bridge.id);
      }
    }
  }

  var _isProving = false;

  /// Looks at all proposals about which nothing is known here.
  Future<void> _proveAll() async {
    if (_isProving) return;
    _isProving = true;
    final tried = <ConfirmedBridge>{};
    try {
      while (!_isClosed) {
        final next = _all.values
            .where(
              (known) =>
                  (known.stop?.isUnchecked ?? false) &&
                  !tried.contains(known.bridge),
            )
            .firstOrNull;
        if (next == null) return;
        tried.add(next.bridge);
        await _prove(next);
      }
    } finally {
      _isProving = false;
    }
  }

  /// Compares what the user has confirmed on another device with what this one
  /// sees: the identity of the bot, how it calls itself, its server and its
  /// profile. Without an answer it stays a proposal.
  Future<void> _prove(KnownBridge proposal) async {
    final KnownBridge(:bridge, :shown) = proposal;
    final now = await _askFor(bridge.bot);
    if (_isClosed || now == null) return;
    final seen = await BridgeSearch(
      _sources,
      _book,
      this,
    ).typed(bridge.bot, bridge.service);
    KnownBridge? current() => switch (_all[bridge.id]) {
      final known?
          when !_isClosed &&
              identical(known.bridge, bridge) &&
              (known.stop?.isUnchecked ?? false) =>
        known,
      _ => null,
    };
    final known = current();
    if (known == null || seen == null) return;
    final isOther = known._identity == null
        ? now.isChanged
        : known._identity != now.key;
    final names = {
      for (final name in seen.otherNames)
        if (!_isKnownName(bridge.bot, name)) name,
    };
    final all = {
      for (final one in seen.warnings)
        if (one.needsYes &&
            one != CandidateWarning.otherService &&
            one != CandidateWarning.identityChanged)
          one,
    };
    final doubts = all.difference(shown.warnings);
    if (isOther || names.isNotEmpty || doubts.isNotEmpty) {
      _stop(
        known,
        BridgeStop(
          hasOtherIdentity: isOther,
          identity: isOther ? now.key : null,
          announced: names,
          doubts: doubts,
        ),
      );
      return;
    }
    // For one that is new here, the yes of the user does that.
    if (now.isChanged && now.key != null && !known.stop!.isNew) {
      try {
        // Exactly the one to which the user has said yes.
        await _sources.acceptIdentity(bridge.bot, now.key!).timeout(patience);
      } catch (_) {
        return;
      }
    }
    if (current() case final known?) {
      _all[bridge.id] = known._proven(now.key, all);
      _publish();
      _save(bridge.id);
      _look();
      _meet();
    }
  }

  /// Looks at everything once more: what the rooms say, and which identities
  /// the server names. Called when the account is online and before the chat
  /// with a bot is opened. Never fails, and ends in time.
  Future<void> review() async {
    if (_isClosed || _all.isEmpty) return;
    await _proveAll();
    if (_isClosed) return;
    final before = {..._all};
    await _readMarks();
    try {
      final now = await _sources
          .askIdentities({for (final known in before.values) known.bridge.bot})
          .timeout(patience);
      if (_isClosed) return;
      for (final known in before.values) {
        final current = _all[known.bridge.id];
        // Confirmed anew meanwhile, with what was the case then.
        if (!identical(current?.bridge, known.bridge)) continue;
        if (now[known.bridge.bot] case final identity?
            when !(current!.stop?.isUnchecked ?? false)) {
          _identified(current, identity);
        }
      }
    } catch (_) {
      // Unknown. Nothing changes.
    }
  }

  /// Nothing holds any more. What is stored stays.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _news?.cancel().ignore();
    _told?.cancel().ignore();
    _all.clear();
    _changes.add(const []);
    unawaited(_changes.close());
  }
}

/// Whether [name], which a bot gives its service, means [service].
bool isNameOf(BotProfile? profile, ServiceId service, String name) =>
    name == service.value ||
    (profile?.signs.protocols.contains(name) ?? false) ||
    (profile?.signs.called.contains(name) ?? false);

/// Whether [user] is one of the users that [bot] makes for people, by the
/// pattern of [profile] and only on the server of the bot.
bool isGhostOf(BotProfile? profile, String bot, String user) {
  final parts = partsOfUserId(user);
  return profile != null &&
      parts != null &&
      user != bot &&
      parts.server == partsOfUserId(bot)?.server &&
      profile.isGhost(parts.name);
}
