// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'bot_logins.dart';
import 'bridge_invitations.dart';
import 'bridged_chats.dart';
import 'matrix_bridges.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// What the screens learn of bridges, in words that know none. Brings together
/// who was found, who was confirmed, which accounts were signed out, and how
/// many chats are still on their way.
final class MatrixServices implements ChatServices {
  MatrixServices(this._bridges, this._bridged, this._arriving, this._logins);

  final MatrixBridges _bridges;
  final BridgedChats _bridged;
  final BridgeInvitations _arriving;

  /// Null on a workplace device.
  final BotLogins? _logins;

  final _changes = StreamController<ServicesNow>.broadcast();
  MatrixClient? _client;
  StreamSubscription<void>? _news;

  /// The bots that have marked rooms here, whether confirmed or not.
  var _bots = const <String>{};
  Map<String, BridgeCandidate>? _candidates;

  /// The services that a profile of the app describes, with their names.
  var _known = const <(String, String)>{};
  Future<void>? _looking;
  Future<void> _reading = Future.value();
  var _hasRead = false;

  /// How each stop is shown, so that a yes belongs to exactly that one.
  final _stops = <BridgeId, (BridgeStop, ServiceStop)>{};

  @override
  ServicesNow now = ServicesNow();

  @override
  Stream<ServicesNow> get changes => _changes.stream;

  void attach(MatrixClient client) {
    _client = client;
    _news = _bridges.news.listen((news) {
      final bots = BridgeQuestion.botsIn(news.marks, _bridges.account);
      if (!_bots.containsAll(bots)) _read();
    });
    publish();
    // After the first sync there is nothing before it.
    if (client.prevBatch != null) _read();
  }

  void detach() {
    _client = null;
    // What is still on its way is nothing for the next session.
    _looking = null;
    unawaited(_news?.cancel());
    _news = null;
    _bots = const {};
    _candidates = null;
    _hasRead = false;
    _stops.clear();
    publish();
  }

  void close() => unawaited(_changes.close());

  /// The server has answered.
  void onOnline() {
    if (!_hasRead) _read();
  }

  /// Reads which bots have marked rooms. Asks nobody.
  void _read() {
    final client = _client;
    if (client == null) return;
    _hasRead = true;
    _reading = _reading.then((_) async {
      try {
        final marks = await quietly(() async {
          // The SDK tells of a sync before it is stored.
          late final Map<String, List<BridgeMark>> marks;
          await client.store.transaction(
            () async => marks = await client.store.bridgeMarks.read(),
          );
          return marks;
        });
        if (_client != client) return;
        _bots = BridgeQuestion.botsIn([
          for (final MapEntry(key: id, value: marks) in marks.entries)
            if (client.getRoomById(RoomId(id))?.membership == Membership.join)
              ...marks,
        ], _bridges.account);
        publish();
      } on AccountException {
        // Closed meanwhile. The next marks try again.
        _hasRead = false;
      }
    });
  }

  /// Tells everybody how things are now.
  void publish() {
    if (_changes.isClosed) return;
    final registry = _client == null ? null : _bridged.openRegistry;
    final known = registry?.bridges ?? const <KnownBridge>[];
    final confirmed = {for (final one in known) one.bridge.bot};
    now = ServicesNow(
      unanswered: {
        for (final bot in _bots)
          if (!confirmed.contains(bot)) bot,
      },
      found: _candidates == null
          ? null
          : [
              for (final one in _candidates!.values)
                BridgeQuestion.describe(one),
            ],
      isLooking: _looking != null,
      shown: [
        for (final KnownBridge(:bridge, :shown, :stop) in known)
          ShownService(
            id: bridge.id.value,
            service: bridge.service.value,
            name: shown.serviceName.value,
            bot: bridge.bot,
            canSignIn: registry!.profileOf(bridge)?.hasWayHere ?? false,
            hasAccounts: registry.profileOf(bridge) != null,
            stop: stop == null ? null : _shownStop(bridge.id, stop),
          ),
      ],
      signedOut: _client == null ? const [] : _logins?.signedOut ?? const [],
      unreadable: _client == null ? const [] : _logins?.unreadable ?? const [],
      out: _client == null ? const {} : _logins?.out ?? const {},
      arriving: _arriving.waiting,
      missing: _candidates == null
          ? const []
          : _missing({
              for (final one in known) one.bridge.service.value,
              for (final one in _candidates!.values)
                BridgeQuestion.describe(one).service,
            }),
    );
    _changes.add(now);
  }

  /// What the app could connect, but for [there].
  List<String> _missing(Set<String> there) => {
    for (final (id, name) in _known)
      if (!there.contains(id)) name,
  }.toList()..sort();

  ServiceStop _shownStop(BridgeId id, BridgeStop stop) {
    if (_stops[id] case (final seen, final shown)? when seen == stop) {
      return shown;
    }
    final shown = ServiceStop(
      hasOtherIdentity: stop.hasOtherIdentity,
      hasIdentity: stop.identity != null,
      hasOtherDescription: stop.hasOtherProfile,
      otherNames: stop.announced,
    );
    _stops[id] = (stop, shown);
    return shown;
  }

  @override
  Future<void> look() {
    if (_looking case final looking?) return looking;
    late final Future<void> looking;
    looking = _look().whenComplete(() {
      if (!identical(_looking, looking)) return;
      _looking = null;
      publish();
    });
    return _looking = looking;
  }

  Future<void> _look() async {
    final client = _client;
    if (client == null) return;
    // Whoever listens learns that it has begun.
    scheduleMicrotask(publish);
    try {
      final registry = await _bridged.registry();
      final profiles = await _bridged.profiles();
      final found = await BridgeSearch(_bridges, profiles, registry).inRooms();
      if (_client != client) return;
      _known = {
        for (final BotProfile(:service, :serviceName, :isAdded)
            in profiles.profiles)
          if (!isAdded && service != null && serviceName != null)
            (service.value, serviceName),
      };
      _candidates = {
        for (final one in BridgeQuestion.among(found.candidates))
          BridgeQuestion.describe(one).id: one,
      };
    } on Exception {
      // Without the profiles nothing is known about bridges.
      if (_client == client) _candidates ??= const {};
    }
  }

  @override
  Future<ServiceProblem?> show(FoundService service) => _try(() async {
    final candidate = _candidates?[service.id];
    if (candidate == null) return ServiceProblem.changed;
    final now = BridgeQuestion.describe(candidate);
    // Fewer doubts and another number are fine.
    if (now.bot != service.bot ||
        now.name != service.name ||
        !service.doubts.containsAll(now.doubts) ||
        !service.otherNames.containsAll(now.otherNames)) {
      return ServiceProblem.changed;
    }
    await (await _bridged.registry()).confirm(
      candidate,
      // The page of a service with doubts names all of them.
      accepted: service.isSure ? const {} : candidate.warnings,
    );
    _candidates?.remove(service.id);
    return null;
  });

  @override
  Future<ServiceProblem?> showAgain(ShownService service) => _try(() async {
    final id = BridgeId(service.id);
    final (stop, shown) = _stops[id] ?? (null, null);
    if (stop == null || !identical(shown, service.stop)) {
      return ServiceProblem.changed;
    }
    await (await _bridged.registry()).confirmAgain(id, seen: stop);
    return null;
  });

  @override
  Future<ServiceProblem?> stopShowing(String id) => _try(() async {
    await (await _bridged.registry()).remove(BridgeId(id));
    _stops.remove(BridgeId(id));
    // So that the way back is there.
    await look();
    return null;
  });

  @override
  Future<void> dismiss(SignedOutService service) =>
      _logins?.tell(service).onError((_, _) {}) ?? Future.value();

  @override
  Future<void> dismissUnreadable(UnreadableService service) =>
      _logins?.tellUnreadable(service).onError((_, _) {}) ?? Future.value();

  Future<ServiceProblem?> _try(
    Future<ServiceProblem?> Function() action,
  ) async {
    try {
      return await action();
    } on NotConfirmed catch (e) {
      return switch (e.reason) {
        NotConfirmedReason.warned ||
        NotConfirmedReason.changed => ServiceProblem.changed,
        NotConfirmedReason.noAnswer => ServiceProblem.noAnswer,
        NotConfirmedReason.gone => ServiceProblem.failed,
      };
    } on Exception {
      return ServiceProblem.failed;
    } finally {
      publish();
    }
  }
}
