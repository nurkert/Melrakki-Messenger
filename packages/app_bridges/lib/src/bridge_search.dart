// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'bot_profile.dart';
import 'bridge_registry.dart';
import 'bridge_sources.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'profile_book.dart';
import 'room_words.dart';
import 'user_id.dart';

/// A reason to believe that a bot is there and what it is. None is a proof.
enum Evidence {
  /// The server keeps its name for an application service. The only strong one,
  /// and as good as the word of whoever runs the server.
  reservedName,

  /// It marked a room that the user is in as its own. Anybody can do that who
  /// may change a room.
  markedRoom,

  /// A usual name of such a bot exists on the user's own server.
  usualName,

  /// The user is alone with it in a room already.
  existingChat,

  /// The user typed its ID.
  typedByUser,
}

/// What the user has to know before they choose a bot.
enum CandidateWarning {
  /// Another server runs it. Whoever runs that can read its chats.
  otherServer,

  /// The server says that it is an account like any other.
  ordinaryAccount,

  /// It calls itself the bridge of another service, or was confirmed as such,
  /// see [BridgeCandidate.otherNames].
  otherService,

  /// This device knew another encryption identity of it, or the user has
  /// confirmed it with another one.
  identityChanged,

  /// Its own server says that there is nobody of that name.
  notFound,

  /// There are others for the same service, so the user has to choose.
  severalForService(needsYes: false);

  const CandidateWarning({this.needsYes = true});

  /// Whether the user has to say yes to it once more.
  final bool needsYes;
}

/// How much a bot is used, in rooms that this user is in.
final class BridgeUse {
  const BridgeUse({this.chats = 0, this.people = 0, this.isAtLeast = false});

  /// Rooms that its bridge has made.
  final int chats;

  /// People one is alone with there.
  final int people;

  /// Whether there are more rooms in which somebody else is too, or of which
  /// nobody knows here who is in them. With 0 [chats] it is not "never used".
  final bool isAtLeast;
}

/// A bot that may speak for a bridge. Only [BridgeSearch] makes one, and it
/// stays a guess until the user has confirmed it, see [BridgeRegistry.confirm].
final class BridgeCandidate {
  const BridgeCandidate._({
    required this.account,
    required this.bot,
    required this.service,
    required this.serviceName,
    required this.profile,
    required this.displayName,
    required this.evidence,
    required this.warnings,
    required this.otherNames,
    required this.isUsual,
    required this.use,
    required this.identity,
    required this.confirmed,
    required this.nameState,
    required this.accounts,
  });

  /// Of the user for whom it was found.
  final String account;

  /// The full Matrix ID.
  final String bot;
  final ServiceId service;

  /// From the profile. Without one it is what the bot says, see
  /// [isKnownService].
  final BridgeText serviceName;

  /// What describes such a bot. Null for a service that no profile knows.
  final BotProfile? profile;

  /// How it calls itself. Everybody chooses that for themselves, so it is never
  /// a reason to suggest it.
  final BridgeText? displayName;
  final Set<Evidence> evidence;
  final Set<CandidateWarning> warnings;

  /// Other services of which it calls itself the bridge, in its own words.
  final Set<String> otherNames;

  /// Whether it has exactly a usual name from a profile of the app, on the
  /// user's own server. Otherwise its full ID has to be on the page.
  final bool isUsual;

  /// Null means "not proven", which is not the same as "never used".
  final BridgeUse? use;

  /// Its encryption identity, null if it has none or nobody said.
  final String? identity;

  /// The bridge that the user has confirmed with this bot already.
  final BridgeId? confirmed;

  /// To whom its name belongs, by the word of the server. Null if that was not
  /// asked, or not yet.
  final NameState? nameState;

  /// What the accounts of the user there are called, as far as the bot has
  /// written it into a room, see [accountIn].
  final List<BridgeText> accounts;

  /// Whether [serviceName] comes from a profile and not from a stranger.
  bool get isKnownService => profile != null;

  /// Whether what describes it did not come with the app. Then the user has to
  /// know that before they choose it.
  bool get isAdded => profile?.isAdded ?? false;

  /// Whether more than a claim speaks for it.
  bool get isStrong => evidence.contains(Evidence.reservedName);

  bool get needsSecondYes => warnings.any((one) => one.needsYes);
}

/// A way in which a bot is looked for.
enum BridgeFinder { rooms, usualNames, reservedNames, identities }

/// What is found so far.
final class FoundBridges {
  const FoundBridges(
    this.candidates, {
    this.isComplete = false,
    this.unanswered = const {},
  });

  /// Confirmed ones first, then those for which most speaks.
  final List<BridgeCandidate> candidates;

  /// Whether the search is over. Nothing comes after that.
  final bool isComplete;

  /// The ways that did not get an answer to everything. If one is named here,
  /// a bot that is missing may exist all the same.
  final Set<BridgeFinder> unanswered;

  Iterable<BridgeCandidate> of(ServiceId service) =>
      candidates.where((one) => one.service == service);
}

/// Looks for bots of bridges without writing to anybody. Everything that it
/// reads is a claim. No way of looking can stop another one, and all of them
/// end in time.
///
/// What it never suggests: a match by display name, a bot on another server, or
/// one that has invited the user.
final class BridgeSearch {
  const BridgeSearch(this._sources, this._book, this._registry);

  /// Together, for everything.
  static const longest = Duration(seconds: 40);

  /// For one answer.
  static const patience = Duration(seconds: 10);

  /// For all names of one kind. Synapse answers about one question for a
  /// reserved name in a second, and refuses several at once.
  static const _patienceForNames = Duration(seconds: 20);

  /// As many profiles at once. Synapse allows hundreds before it slows down.
  static const _atOnce = 4;

  /// How often a search waits because the server asks for it, and how long at
  /// most. After that it ends with what it has.
  static const _mostRests = 2;
  static const longestRest = Duration(seconds: 8);

  /// Limits for what strangers write, and for profiles that were added.
  static const _mostNames = 40;
  static const mostCandidates = 30;
  static const _mostServices = 3;

  final BridgeSources _sources;
  final ProfileBook _book;
  final BridgeRegistry _registry;

  /// Begins when somebody listens, and asks nothing more once they stop. Tells
  /// what is found as it comes, never carries an error, and ends.
  Stream<FoundBridges> find() {
    _Finding? finding;
    // Closed by the search when it ends.
    // ignore: close_sinks
    late final StreamController<FoundBridges> found;
    found = StreamController(
      onListen: () {
        finding = _Finding(this, found);
        unawaited(finding!.run());
      },
      onCancel: () => finding?.end(),
    );
    return found.stream;
  }

  /// The same, but only the bots that have marked a room of the user or are
  /// alone with them in one, so no profile is asked for. Never fails, and ends
  /// in time.
  Future<FoundBridges> inRooms() async {
    final facts = _Facts.of(this);
    if (facts == null) {
      return const FoundBridges(
        [],
        isComplete: true,
        unanswered: {...BridgeFinder.values},
      );
    }
    await facts.readRooms();
    final bots = {
      for (final one in facts.candidates())
        if (facts.isHere(one.bot)) one.bot,
    };
    await Future.wait([facts.askIdentities(bots), facts.askNames(bots)]);
    return FoundBridges(
      facts.candidates(),
      isComplete: true,
      unanswered: {...facts.unanswered},
    );
  }

  /// The bot with the full ID [id], which the user has typed for [service].
  /// With [hasOthers] there are more for the same, which this does not look for.
  /// Null if that is no ID, or their own. Never fails, and ends in time.
  Future<BridgeCandidate?> typed(
    String id,
    ServiceId service, {
    bool hasOthers = false,
  }) => _lookAt(id.trim(), service, Evidence.typedByUser, hasOthers: hasOthers);

  /// Looks at [one] anew, right before the user says yes to it: what the server
  /// has said of it can be old. The same way as [typed].
  Future<BridgeCandidate?> again(
    BridgeCandidate one, {
    bool hasOthers = false,
  }) => _lookAt(
    one.bot,
    one.service,
    one.evidence.contains(Evidence.typedByUser) ? Evidence.typedByUser : null,
    hasOthers:
        hasOthers || one.warnings.contains(CandidateWarning.severalForService),
  );

  Future<BridgeCandidate?> _lookAt(
    String bot,
    ServiceId service,
    Evidence? evidence, {
    required bool hasOthers,
  }) async {
    final facts = _Facts.of(this);
    if (facts == null || partsOfUserId(bot) == null || bot == facts.account) {
      return null;
    }
    facts.wanted = (
      bot: bot,
      service: service,
      evidence: evidence,
      hasOthers: hasOthers,
    );
    await Future.wait([
      facts.readRooms(),
      facts.askProfile(bot),
      if (facts.isHere(bot)) facts.askName(bot),
      facts.askIdentities({bot}),
    ]);
    return facts
        .candidates()
        .where((one) => one.bot == bot && one.service == service)
        .firstOrNull;
  }
}

/// The answer to [question], or null if there is none in time.
Future<T?> _ask<T extends Object>(Future<T> Function() question) async {
  try {
    return await question().timeout(BridgeSearch.patience);
  } catch (_) {
    return null;
  }
}

/// Runs [question] for each of [bots] until one says that there is no use in
/// going on, the time is over, or [isOver].
Future<void> _askEach(
  Iterable<String> bots,
  int atOnce,
  Future<bool> Function(String bot, bool Function() isOver) question, {
  required bool Function() isOver,
}) async {
  final left = bots.toList().iterator;
  var hasEnded = false;
  Future<void> work() async {
    while (!hasEnded && !isOver() && left.moveNext()) {
      if (!await question(left.current, () => hasEnded || isOver())) {
        hasEnded = true;
      }
    }
  }

  await Future.wait([for (var i = 0; i < atOnce; i++) work()]).timeout(
    BridgeSearch._patienceForNames,
    onTimeout: () {
      hasEnded = true;
      return const [];
    },
  );
}

/// One search that is running.
final class _Finding {
  _Finding(this._search, this._found);

  final BridgeSearch _search;
  final StreamController<FoundBridges> _found;
  _Facts? _facts;
  Timer? _limit;
  var _isOver = false;

  Future<void> run() async {
    _limit = Timer(BridgeSearch.longest, _finish);
    final facts = _facts = _Facts.of(_search);
    if (facts == null) return _finish();
    final usual = facts.usualNames.keys;
    await Future.wait([
      facts.readRooms().then((_) => _tell()),
      _askEach(
        usual,
        BridgeSearch._atOnce,
        facts.askProfile,
        isOver: () => _isOver,
      ).then((_) {
        if (usual.any((bot) => facts.isOpen(bot))) {
          facts.unanswered.add(BridgeFinder.usualNames);
        }
        _tell();
      }),
    ]);
    if (_isOver) return;
    final bots = {
      for (final one in facts.candidates())
        if (facts.isHere(one.bot)) one.bot,
    };
    // The server may keep a name of which it does not want to say more.
    // But not of a server that has just had enough.
    final names = {...bots, if (!facts.isLimited) ...usual.where(facts.isOpen)};
    await Future.wait([
      facts.askIdentities(bots),
      facts.askNames(names, isOver: () => _isOver).then((_) {
        // That also says who is there.
        if (!facts.isLimited && names.every(facts.isNameClear)) {
          facts.unanswered.remove(BridgeFinder.usualNames);
        }
      }),
    ]);
    _finish();
  }

  void _tell({bool isComplete = false}) {
    if (_isOver) return;
    final facts = _facts;
    _found.add(
      FoundBridges(
        facts?.candidates() ?? const [],
        isComplete: isComplete,
        unanswered: {
          ...?facts?.unanswered,
          if (facts == null) ...BridgeFinder.values,
        },
      ),
    );
  }

  void _finish() {
    if (_isOver) return;
    _tell(isComplete: true);
    end();
    unawaited(_found.close());
  }

  void end() {
    _isOver = true;
    _limit?.cancel();
  }
}

/// All that was learned so far, and what follows from it.
final class _Facts {
  _Facts._(
    this._sources,
    this._book,
    this._registry,
    this.account,
    this._server,
  );

  /// Null while nobody is signed in.
  static _Facts? of(BridgeSearch search) {
    try {
      final account = search._sources.account;
      final server = partsOfUserId(account)?.server;
      return server == null
          ? null
          : _Facts._(
              search._sources,
              search._book,
              search._registry,
              account,
              server,
            );
    } catch (_) {
      return null;
    }
  }

  final BridgeSources _sources;
  final ProfileBook _book;
  final BridgeRegistry _registry;
  final String account;
  final String _server;

  /// The one that is looked at alone.
  ({String bot, ServiceId service, Evidence? evidence, bool hasOthers})? wanted;
  final unanswered = <BridgeFinder>{};

  var _rooms = const <MarkedRoom>[];
  var _contacts = const <String>{};
  final _profiles = <String, BotProfileAnswer>{};
  final _names = <String, NameState>{};
  final _identities = <String, BotIdentity>{};

  /// What the bots of the marked rooms call their services. Only by themselves:
  /// what others say about them counts for nothing.
  final _named = <String, Map<String, BridgeText?>>{};

  /// By full ID: the profiles that give a bot this name, one for each service.
  /// Those of the app come first and are never replaced by an added one.
  late final Map<String, List<BotProfile>> usualNames = () {
    final all = <String, List<BotProfile>>{};
    for (final profile in _book.profiles) {
      if (profile.service == null) continue;
      for (final name in profile.signs.bots) {
        final bot = '@$name:$_server';
        if (partsOfUserId(bot)?.name != name || bot == account) continue;
        if (!all.containsKey(bot) && all.length == BridgeSearch._mostNames) {
          continue;
        }
        final known = all[bot] ??= [];
        if (known.every((one) => one.service != profile.service)) {
          known.add(profile);
        }
      }
    }
    return all;
  }();

  bool isHere(String bot) => partsOfUserId(bot)?.server == _server;

  Future<void> readRooms() async {
    final (rooms, contacts) = await (
      _ask(_sources.markedRooms),
      _ask(_sources.privateContacts),
    ).wait;
    if (rooms == null || contacts == null) unanswered.add(BridgeFinder.rooms);
    _contacts = contacts ?? const {};
    _rooms = rooms ?? const [];
    for (final room in _rooms) {
      for (final mark in room.marks) {
        if (mark.sender != mark.bot ||
            mark.bot == account ||
            partsOfUserId(mark.bot) == null) {
          continue;
        }
        final names = _named[mark.bot] ??= {};
        if (names.length < _mostNamesOfOne) names[mark.protocol] ??= mark.name;
      }
    }
  }

  static const _mostNamesOfOne = 16;
  static const _mostAccounts = 5;

  /// One pause for all questions that are on their way.
  Future<void> _rest = Future.value();
  var _rests = 0;

  /// Whether the server wants no more questions about profiles.
  bool get isLimited =>
      _profiles.values.any((one) => one.existence == Existence.limited);

  /// False if there is no use in asking for others.
  Future<bool> askProfile(String bot, [bool Function()? isOver]) async {
    while (true) {
      final rest = _rest;
      await rest;
      if (isOver?.call() ?? false) return false;
      final answer =
          await _ask(() => _sources.profileOf(bot)) ??
          const BotProfileAnswer(Existence.unknown);
      if (answer
          case BotProfileAnswer(existence: Existence.limited, :final wait?)
          when wait <= BridgeSearch.longestRest) {
        // Another question was told the same, and waits already.
        if (!identical(rest, _rest)) continue;
        if (_rests < BridgeSearch._mostRests) {
          _rests++;
          _rest = Future.delayed(wait);
          continue;
        }
      }
      _profiles[bot] = answer;
      return answer.existence != Existence.limited;
    }
  }

  /// The same.
  Future<bool> askName(String bot, [bool Function()? _]) async {
    final name = partsOfUserId(bot)!.name;
    final state =
        await _ask(() => _sources.nameState(name)) ?? NameState.unknown;
    _names[bot] = state;
    return state != NameState.refused && state != NameState.limited;
  }

  /// Asks for the names of [bots], one after the other.
  Future<void> askNames(Set<String> bots, {bool Function()? isOver}) async {
    await _askEach(bots, 1, askName, isOver: isOver ?? () => false);
    if (!bots.every(isNameClear)) unanswered.add(BridgeFinder.reservedNames);
    // Where one is refused, so are all.
    if (_names.containsValue(NameState.refused)) {
      for (final bot in bots) {
        _names[bot] ??= NameState.refused;
      }
    }
  }

  Future<void> askIdentities(Set<String> bots) async {
    if (bots.isEmpty) return;
    final all = await _ask(() => _sources.askIdentities(bots));
    if (all == null) unanswered.add(BridgeFinder.identities);
    _identities.addAll(all ?? const {});
  }

  /// Whether nobody has said if [bot] exists.
  bool isOpen(String bot) => switch (_profiles[bot]?.existence) {
    Existence.there || Existence.missing => false,
    _ => !_isSeen(bot),
  };

  bool isNameClear(String bot) => switch (_names[bot]) {
    NameState.reserved || NameState.ordinary || NameState.free => true,
    _ => false,
  };

  /// Whether it is in a room with the user, whatever its profile says.
  bool _isSeen(String bot) =>
      _contacts.contains(bot) || _named.containsKey(bot);

  List<BridgeCandidate> candidates() {
    final found = <(String, ServiceId), _Guess>{};
    void add(
      String bot,
      ServiceId service,
      BotProfile? profile,
      BridgeText name, [
      Evidence? evidence,
    ]) {
      final guess = found[(bot, service)] ??= _Guess(profile, name);
      if (evidence != null) guess.evidence.add(evidence);
    }

    for (final MapEntry(key: bot, value: profiles) in usualNames.entries) {
      final isThere =
          _isSeen(bot) ||
          _profiles[bot]?.existence == Existence.there ||
          _names[bot] == NameState.ordinary;
      if (!isThere && _names[bot] != NameState.reserved) continue;
      // Two services share some names. If the bot has written one of them into
      // its own rooms, it is that one, and the name says nothing beyond it.
      final own = {
        for (final name in _named[bot]?.keys ?? const <String>[])
          for (final profile in _profilesFor(name)) profile.service,
      };
      final said = [
        for (final profile in profiles)
          if (own.contains(profile.service)) profile,
      ];
      for (final profile in said.isEmpty ? profiles : said) {
        add(
          bot,
          profile.service!,
          profile,
          _nameIn(profile),
          isThere ? Evidence.usualName : null,
        );
      }
    }
    for (final MapEntry(key: bot, value: names) in _named.entries) {
      if (!isHere(bot)) continue;
      for (final MapEntry(key: name, value: text) in names.entries.take(
        BridgeSearch._mostServices,
      )) {
        final profiles = _profilesFor(name);
        if (profiles.isEmpty) {
          // Not even by capitals or a sign that nobody sees.
          if (_isLikeKnown(name)) continue;
          add(
            bot,
            ServiceId(name),
            null,
            _strangeName(name, text),
            Evidence.markedRoom,
          );
        }
        for (final profile in profiles) {
          add(
            bot,
            profile.service!,
            profile,
            _nameIn(profile),
            Evidence.markedRoom,
          );
        }
      }
    }
    if (wanted case (
      :final bot,
      :final service,
      :final evidence,
      hasOthers: _,
    )) {
      final profile = _book.profiles
          .where((one) => one.service == service)
          .firstOrNull;
      add(
        bot,
        service,
        profile,
        profile == null ? BridgeText(service.value, max: 40) : _nameIn(profile),
        evidence,
      );
    }
    final services = <ServiceId, int>{
      if (wanted case (:final service, hasOthers: true, bot: _, evidence: _))
        service: 1,
    };
    for (final (_, service) in found.keys) {
      services[service] = (services[service] ?? 0) + 1;
    }
    // Also one that was confirmed before it has made a chat.
    for (final KnownBridge(:bridge) in _registry.bridges) {
      if (!found.containsKey((bridge.bot, bridge.service))) {
        services[bridge.service] = (services[bridge.service] ?? 0) + 1;
      }
    }
    final all = [
      for (final MapEntry(key: (bot, service), value: guess) in found.entries)
        _candidate(bot, service, guess, isOne: services[service] == 1),
    ];
    final places = {for (final (i, one) in all.indexed) one: i};
    all.sort((a, b) {
      final byWeight = _weight(b).compareTo(_weight(a));
      return byWeight != 0 ? byWeight : places[a]!.compareTo(places[b]!);
    });
    return List.unmodifiable(all.take(BridgeSearch.mostCandidates));
  }

  static int _weight(BridgeCandidate one) => [
    if (one.confirmed != null) 32,
    if (one.evidence.contains(Evidence.typedByUser)) 16,
    if (one.evidence.contains(Evidence.reservedName)) 8,
    if (one.evidence.contains(Evidence.usualName)) 4,
    if (one.evidence.contains(Evidence.existingChat)) 2,
    if (one.evidence.contains(Evidence.markedRoom)) 1,
  ].fold(0, (sum, weight) => sum + weight);

  static BridgeText _nameIn(BotProfile profile) =>
      BridgeText(profile.serviceName ?? profile.service!.value, max: 40);

  /// One profile for each service that goes by [name], those of the app first.
  List<BotProfile> _profilesFor(String name) {
    final result = <BotProfile>[];
    for (final profile in _book.profiles) {
      if (profile.service case final service?
          when isNameOf(profile, service, name) &&
              result.every((one) => one.service != service)) {
        result.add(profile);
      }
    }
    return result;
  }

  /// For a service that no profile knows. Nobody gets the name of a known one
  /// by calling it so.
  BridgeText _strangeName(String name, BridgeText? text) =>
      text == null || _isLikeKnown(text.value)
      ? BridgeText(name, max: 40)
      : text;

  bool _isLikeKnown(String name) => _knownNames.contains(_folded(name));

  late final _knownNames = {
    for (final profile in _book.profiles)
      for (final name in [
        profile.service?.value,
        profile.serviceName,
        ...profile.signs.called,
        ...profile.signs.protocols,
      ])
        if (name != null) _folded(name),
  };

  /// Only its letters and digits, without the letters that show nothing.
  static String _folded(String name) =>
      name.toLowerCase().replaceAll(_noLetter, '');

  static final _noLetter = RegExp(
    r'[^\p{L}\p{N}]|[\u115F\u1160\u3164\uFFA0]',
    unicode: true,
  );

  BridgeCandidate _candidate(
    String bot,
    ServiceId service,
    _Guess guess, {
    required bool isOne,
  }) {
    final known = _registry.bridges.where((one) => one.bridge.bot == bot);
    final confirmed = known
        .where((one) => one.bridge.service == service)
        .firstOrNull;
    // Once confirmed, that profile counts, whatever was added since.
    final profile = confirmed == null
        ? guess.profile
        : _registry.profileOf(confirmed.bridge);
    final others =
        {
          ...?_named[bot]?.keys,
          for (final one in known) ...[
            one.bridge.service.value,
            ...?one.stop?.announced,
          ],
        }..removeWhere(
          (name) =>
              isNameOf(profile, service, name) ||
              (confirmed?.shown.announced.contains(name) ?? false),
        );
    final isReserved = _names[bot] == NameState.reserved;
    final answer = _profiles[bot];
    final display = answer?.name == null
        ? null
        : BridgeText(answer!.name!, max: 80);
    final parts = partsOfUserId(bot)!;
    return BridgeCandidate._(
      account: account,
      bot: bot,
      service: service,
      serviceName: guess.name,
      profile: profile,
      displayName: display == null || display.isEmpty ? null : display,
      evidence: Set.unmodifiable({
        if (isReserved) Evidence.reservedName,
        ...guess.evidence,
        if (_contacts.contains(bot)) Evidence.existingChat,
      }),
      warnings: Set.unmodifiable({
        if (!isHere(bot)) CandidateWarning.otherServer,
        if (_names[bot] == NameState.ordinary) CandidateWarning.ordinaryAccount,
        if (others.isNotEmpty) CandidateWarning.otherService,
        if ((_identities[bot]?.isChanged ?? false) ||
            known.any((one) => one.knewOther(_identities[bot])))
          CandidateWarning.identityChanged,
        if (answer?.existence == Existence.missing) CandidateWarning.notFound,
        if (!isOne) CandidateWarning.severalForService,
      }),
      otherNames: Set.unmodifiable(others),
      isUsual:
          isHere(bot) &&
          profile != null &&
          !profile.isAdded &&
          profile.signs.bots.contains(parts.name),
      use: confirmed != null
          ? _use(
              (mark) => _registry.madeBy(mark)?.id == confirmed.bridge.id,
              profile,
              bot,
              countsUnclear: true,
            )
          : isReserved && profile != null && !profile.isAdded
          ? _use(
              (mark) =>
                  mark.bot == bot &&
                  (mark.sender == bot ||
                      isGhostOf(profile, bot, mark.sender)) &&
                  isNameOf(profile, service, mark.protocol),
              profile,
              bot,
            )
          : null,
      identity: _identities[bot]?.key,
      confirmed: confirmed?.bridge.id,
      nameState: _names[bot],
      accounts: List.unmodifiable(
        {
          for (final room in _rooms.where((room) => room.isSpace))
            ?accountIn(room, bot),
        }.take(_mostAccounts),
      ),
    );
  }

  /// Counts the rooms with a mark that [isOwn]. Those in which somebody is who
  /// is neither the bot nor a ghost, or where nobody knows who is there, count
  /// only with [countsUnclear]. Anybody could make the bot look used otherwise.
  BridgeUse _use(
    bool Function(BridgeMark mark) isOwn,
    BotProfile? profile,
    String bot, {
    bool countsUnclear = false,
  }) {
    var chats = 0;
    var isAtLeast = false;
    final people = <String>{};
    for (final room in _rooms) {
      if (room.isSpace || !room.marks.any(isOwn)) continue;
      final others = room.others?.difference({bot});
      final isClear =
          others != null &&
          others.isNotEmpty &&
          others.every((user) => isGhostOf(profile, bot, user));
      if (isClear || countsUnclear) chats++;
      if (isClear && others.length == 1) people.add(others.single);
      if (!isClear && !countsUnclear) isAtLeast = true;
    }
    return BridgeUse(chats: chats, people: people.length, isAtLeast: isAtLeast);
  }
}

final class _Guess {
  _Guess(this.profile, this.name);

  final BotProfile? profile;
  final BridgeText name;
  final evidence = <Evidence>{};
}
