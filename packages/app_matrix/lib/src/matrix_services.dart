// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';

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
  @visibleForTesting
  BotLogins? get logins => _logins;

  final _changes = StreamController<ServicesNow>.broadcast();
  MatrixClient? _client;
  StreamSubscription<void>? _news;

  /// The bots that have marked rooms here, whether confirmed or not.
  var _bots = const <String>{};
  Map<String, BridgeCandidate>? _candidates;

  /// Those that were found by their names, and the last one that was typed.
  Map<String, BridgeCandidate>? _byName;
  BridgeCandidate? _typed;
  var _isSearchOpen = false;
  Future<void>? _searching;

  /// Ends the search that is running, so that it asks nobody any more.
  void Function()? _endSearch;

  /// What the accounts at the confirmed ones are called.
  var _accounts = const <BridgeId, List<String>>{};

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
    _looking = _searching = null;
    _endSearch?.call();
    unawaited(_news?.cancel());
    _news = null;
    _bots = const {};
    _candidates = _byName = null;
    _typed = null;
    _isSearchOpen = false;
    _accounts = const {};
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
    // One that is only new here is offered like one that was found, if it was.
    bool isOffered(KnownBridge one) => one.stop?.isOnlyNew ?? false;
    final confirmed = {
      for (final one in known)
        if (!isOffered(one)) one.bridge.bot,
    };
    String idOf(ConfirmedBridge one) => '${one.bot} ${one.service.value}';
    final byName = _byName == null
        ? null
        : [
            for (final MapEntry(key: id, value: one) in _byName!.entries)
              if (!(_candidates?.containsKey(id) ?? false) &&
                  !known.any(
                    (it) =>
                        it.bridge.bot == one.bot &&
                        it.bridge.service == one.service,
                  ))
                BridgeQuestion.describe(one),
          ];
    now = ServicesNow(
      unanswered: {
        for (final bot in _bots)
          if (!confirmed.contains(bot)) bot,
      },
      found: _candidates == null
          ? null
          : [
              for (final MapEntry(key: id, value: one) in _candidates!.entries)
                if (!known.any((it) => !isOffered(it) && idOf(it.bridge) == id))
                  BridgeQuestion.describe(one),
            ],
      byName: byName,
      typed: _typed == null ? null : BridgeQuestion.describe(_typed!),
      isLooking: _looking != null,
      isSearching: _searching != null,
      isSearchOpen: _isSearchOpen,
      shown: [
        for (final KnownBridge(:bridge, :shown, :stop) in known.where(
          (one) =>
              !isOffered(one) ||
              !(_candidates?.containsKey(idOf(one.bridge)) ?? false),
        ))
          ShownService(
            id: bridge.id.value,
            service: bridge.service.value,
            name: shown.serviceName.value,
            bot: bridge.bot,
            canSignIn: registry!.profileOf(bridge)?.hasWayHere ?? false,
            hasAccounts: registry.profileOf(bridge) != null,
            accounts: _accounts[bridge.id] ?? const [],
            stop: stop == null ? null : _shownStop(bridge.id, stop),
          ),
      ],
      signedOut: _client == null ? const [] : _logins?.signedOut ?? const [],
      unreadable: _client == null ? const [] : _logins?.unreadable ?? const [],
      out: _client == null ? const {} : _logins?.out ?? const {},
      signedIn: _client == null ? const {} : _logins?.signedIn ?? const {},
      isSure: registry != null,
      arriving: _arriving.waiting,
      missing: _candidates == null
          ? const []
          : _missing({
              for (final one in known) one.bridge.service.value,
              for (final one in _candidates!.values) one.service.value,
              for (final one in byName ?? const <FoundService>[]) one.service,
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
      doubts: {for (final one in stop.doubts) BridgeQuestion.doubtFor(one)},
      isProposal: stop.isProposal,
      isUnchecked: stop.isUnchecked,
      isTold: stop.isTold,
      isNew: stop.isNew,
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
        for (final MapEntry(:key, :value) in _namesIn(profiles).entries)
          (key, value),
      };
      _accounts = {
        for (final one in found.candidates)
          ?one.confirmed: [for (final account in one.accounts) account.value],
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

  /// The services that the app itself describes, by their IDs.
  static Map<String, String> _namesIn(ProfileBook profiles) => {
    for (final BotProfile(:service, :serviceName, :isAdded)
        in profiles.profiles)
      if (!isAdded && service != null && serviceName != null)
        service.value: serviceName,
  };

  @override
  Future<void> search() {
    if (_searching case final searching?) return searching;
    late final Future<void> searching;
    searching = _search().whenComplete(() {
      if (!identical(_searching, searching)) return;
      _searching = null;
      publish();
    });
    return _searching = searching;
  }

  Future<void> _search() async {
    final client = _client;
    if (client == null) return;
    scheduleMicrotask(publish);
    try {
      final registry = await _bridged.registry();
      final profiles = await _bridged.profiles();
      if (_client != client) return;
      final found = await _last(BridgeSearch(_bridges, profiles, registry));
      if (_client != client || found == null) return;
      _byName = {
        for (final one in BridgeQuestion.byName(found.candidates))
          BridgeQuestion.describe(one).id: one,
      };
      _isSearchOpen = found.unanswered.contains(BridgeFinder.usualNames);
    } on Exception {
      if (_client != client) return;
      _byName ??= const {};
      _isSearchOpen = true;
    }
  }

  /// What [search] has found in the end. Null if the session ended before.
  Future<FoundBridges?> _last(BridgeSearch search) {
    final done = Completer<FoundBridges?>();
    FoundBridges? last;
    void end() {
      _endSearch = null;
      if (!done.isCompleted) done.complete(last);
    }

    final heard = search.find().listen((found) => last = found, onDone: end);
    _endSearch = () {
      last = null;
      unawaited(heard.cancel());
      end();
    };
    return done.future;
  }

  /// Whether another one than [bot] was found by its name for [service].
  bool _hasOthers(String bot, ServiceId service) =>
      _byName?.values.any((one) => one.bot != bot && one.service == service) ??
      false;

  /// A name that is still free belongs to nobody either.
  static bool _isNobody(BridgeCandidate one) =>
      one.warnings.contains(CandidateWarning.notFound) ||
      one.nameState == NameState.free;

  @override
  Future<TypedAddress> typed(String address, {String? service}) async {
    final client = _client;
    final bot = address.trim();
    if (client == null) return const TypedAddress.not(AddressProblem.failed);
    if (partsOfUserId(bot) case final parts?) {
      if (bot == _bridges.account) {
        return const TypedAddress.not(AddressProblem.own);
      }
      try {
        final registry = await _bridged.registry();
        final profiles = await _bridged.profiles();
        final names = _namesIn(profiles);
        final services = service != null
            ? {service}
            : {
                for (final one in profiles.profiles)
                  if (!one.isAdded && one.signs.bots.contains(parts.name))
                    ?one.service?.value,
              };
        if (services.length != 1 || !names.containsKey(services.single)) {
          return TypedAddress.not(
            AddressProblem.whichService,
            services: services.length > 1
                ? {
                    for (final MapEntry(:key, :value) in names.entries)
                      if (services.contains(key)) key: value,
                  }
                : names,
          );
        }
        final id = ServiceId(services.single);
        if (registry.bridges.any(
          (one) => one.bridge.bot == bot && one.bridge.service == id,
        )) {
          return const TypedAddress.not(AddressProblem.known);
        }
        final found = await BridgeSearch(
          _bridges,
          profiles,
          registry,
        ).typed(bot, id, hasOthers: _hasOthers(bot, id));
        if (_client != client || found == null) {
          return const TypedAddress.not(AddressProblem.failed);
        }
        if (_isNobody(found)) {
          return const TypedAddress.not(AddressProblem.notThere);
        }
        _typed = found;
        return TypedAddress(BridgeQuestion.describe(found));
      } on Exception {
        return const TypedAddress.not(AddressProblem.failed);
      }
    }
    return const TypedAddress.not(AddressProblem.notAnAddress);
  }

  /// What [service] was made from. What was typed is only that, also if the
  /// same bot was found.
  BridgeCandidate? _candidateFor(FoundService service) {
    if (service.isTyped) {
      final typed = _typed;
      return typed != null && BridgeQuestion.describe(typed).id == service.id
          ? typed
          : null;
    }
    return _candidates?[service.id] ?? _byName?[service.id];
  }

  @override
  Future<ServiceProblem?> show(FoundService service) => _try(() async {
    final candidate = _candidateFor(service);
    if (candidate == null) return ServiceProblem.changed;
    // Nothing but words of the server speaks for one without a chat, and they
    // can be as old as the session.
    if (service.isTyped || !candidate.evidence.contains(Evidence.markedRoom)) {
      final client = _client;
      final now =
          await BridgeSearch(
            _bridges,
            await _bridged.profiles(),
            await _bridged.registry(),
          ).again(
            candidate,
            hasOthers: _hasOthers(candidate.bot, candidate.service),
          );
      if (client == null || _client != client || now == null) {
        return ServiceProblem.failed;
      }
      // The page shows this from now on, and the next yes is to this.
      if (service.isTyped) {
        _typed = now;
      } else if (_isNobody(now)) {
        _byName?.remove(service.id);
      } else {
        _byName?[service.id] = now;
      }
      if (_isNobody(now) || !_isSeen(service, now)) {
        return ServiceProblem.changed;
      }
    }
    // This one, so that also another key than back then is noticed.
    if (!_isSeen(service, candidate)) return ServiceProblem.changed;
    await (await _bridged.registry()).confirm(
      candidate,
      // The page of a service with doubts names all of them.
      accepted: service.isSure ? const {} : candidate.warnings,
    );
    _candidates?.remove(service.id);
    return null;
  });

  /// Whether [service], which the user has seen, says all that has to be said
  /// about [candidate].
  static bool _isSeen(FoundService service, BridgeCandidate candidate) {
    final now = BridgeQuestion.describe(candidate);
    // Fewer doubts and another number are fine.
    return now.bot == service.bot &&
        now.name == service.name &&
        service.doubts.containsAll(now.doubts) &&
        service.otherNames.containsAll(now.otherNames);
  }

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
