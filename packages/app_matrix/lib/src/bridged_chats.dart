// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';

import 'bot_chat_store.dart';
import 'bridge_sharing.dart';
import 'matrix_bridges.dart';
import 'matrix_client.dart';
import 'quiet.dart';
import 'room_people.dart';
import 'whose_name.dart';

/// Reads the profiles of bridges. Can throw [BridgesUnavailable].
typedef LoadProfiles = Future<ProfileBook> Function();

/// Tells how the rooms of confirmed bridges look, at every moment. The rules
/// stand in [ConversationResolver]; this brings it the facts and asks again
/// whenever one of them changes.
///
/// Whatever is not known shows everybody. So a fault here can make a chat look
/// less native, but hides nobody.
final class BridgedChats implements ServiceChats {
  BridgedChats(
    this._bridges,
    this._botChats,
    this._loadProfiles, {
    required this._onChanged,
    required this._onBridges,
    this._shares = _none,
    this._told = _nobody,
  });

  final MatrixBridges _bridges;
  final BotChatStore _botChats;

  /// Null where nothing about bridges is known, as in most tests.
  final LoadProfiles? _loadProfiles;

  /// Told about the chats that look different now. With [isAll] something about
  /// a bridge itself can have changed, which concerns all of its chats.
  final void Function(Set<String> chatIds, {required bool isAll}) _onChanged;

  /// Told whenever the bridges that the user has confirmed are others, or one of
  /// them has stopped.
  final void Function() _onBridges;

  /// What the user's devices tell each other of their bridges. Null where
  /// nothing is shared.
  final BridgeSharing? Function() _shares;
  static BridgeSharing? _none() => null;

  /// The telephone number that a bridge has said of somebody.
  final String? Function(ConfirmedBridge bridge, String user) _told;
  static String? _nobody(ConfirmedBridge bridge, String user) => null;
  StreamSubscription<void>? _heard;

  final _news = StreamController<void>.broadcast();

  /// Rooms with more people are read only if they were asked for before, which
  /// the others need not wait for.
  static const _mostPeople = 100;

  /// Rooms with more people are asked for once they are opened: the list says
  /// nothing about them that would be worth so many names. The others are known
  /// by then, so that nobody sees one change while they look at it.
  static const _mostUnopened = 1000;

  /// How many people are asked for with one question.
  static const _mostAtOnce = 20000;

  /// So many of the newest chats are asked for before all others: what somebody
  /// opens next is most likely among them, and a large question can take a slow
  /// server many seconds.
  static const _newest = 40;

  /// How many rooms are looked at in one go. In between the interface can draw,
  /// and the SDK can take in a sync.
  static const _atOnce = 50;

  /// How long a room keeps its look after a gap in the sync, until the server
  /// has said who is there now, also if the app was closed in between. It ends at
  /// once if anybody comes or writes who does not belong to the bridge, or if
  /// there are more people than this device knows. What is written meanwhile goes
  /// to nobody unseen: the SDK gives keys only to people whom it knows, and those
  /// this looks at as well.
  @visibleForTesting
  static var patience = const Duration(seconds: 30);

  /// The same where the server does not count the people, so that one more would
  /// not be seen.
  static const _patienceUncounted = Duration(seconds: 3);

  MatrixClient? _client;
  Future<ProfileBook>? _profiles;
  Future<BridgeRegistry>? _opening;
  BridgeRegistry? _registry;
  StreamSubscription<void>? _changes;

  /// The user has confirmed no bridge.
  var _hasNone = false;

  final _looks = <String, ResolvedRoom>{};
  final _people = <String, RoomPeople>{};
  var _byContact = const <String, String>{};
  var _byBot = const <String, String>{};

  /// To which account at the service a private chat belongs.
  final _logins = <String, String>{};

  /// Who came or wrote where somebody else was expected alone, until everybody
  /// is known. The server need not have said who that is.
  final _strangers = <String, Set<String>>{};

  /// Whom the bot calls members of the service in a chat: the user, itself, and
  /// what else writes there and is not the person.
  final _service = <String, Set<String>>{};

  /// Of which rooms the people are to be asked for, and those that were opened.
  final _wanted = <String>{};
  final _opened = <String>{};

  /// How often each was asked for since something happened in it. Some servers
  /// may never give an answer that fits.
  final _tries = <String, int>{};
  static const _mostTries = 3;
  var _isAsking = false;

  /// Opened while a question for many was on its way, and asked for beside it.
  final _beside = <String>{};
  var _failures = 0;
  Timer? _pause;

  /// The rooms after a gap, until when they keep their look.
  final _kept = <String, Timer>{};

  /// Those for which it was over without an answer. Only an answer begins anew.
  final _isOver = <String>{};

  void _keep(String id, Duration time) => _kept[id] ??= Timer(time, () {
    _kept.remove(id);
    // Nobody can answer, and nothing that is written leaves either.
    if (_isOffline) return _keep(id, time);
    _isOver.add(id);
    _look({id});
  });

  bool get _isOffline => switch (_client?.onSyncStatus.value?.status) {
    null || SyncStatus.error => true,
    _ => false,
  };

  /// What has to be looked at again. All of it if null.
  Set<String>? _dirty = {};
  Future<void>? _looking;

  /// Opens the registry if the user has confirmed any bridge, and looks at all
  /// rooms before this completes: the list appears as it stays.
  Future<void> attach(MatrixClient client) async {
    _client = client..bridged = this;
    if (_loadProfiles == null) return;
    try {
      final shares = _shares();
      _heard = shares?.changes.listen((_) {
        // From here on the registry listens itself.
        if (_registry == null && _isAnyShared(shares)) registry().ignore();
      });
      if (_hasNone =
          (await _bridges.readBridges()).isEmpty && !_isAnyShared(shares)) {
        return;
      }
      await registry();
      await _looking;
    } catch (_) {
      // Then no chat has a bridge, and everybody is shown.
    }
  }

  /// Whether another device has said that there is a bridge.
  bool _isAnyShared(BridgeSharing? shares) =>
      shares != null &&
      SharedBridges.read(
        shares.values,
        account: _bridges.account,
      ).yes.values.any((one) => !one.isGone);

  void detach() {
    _client = null;
    unawaited(_heard?.cancel());
    _heard = null;
    _hasNone = false;
    unawaited(_changes?.cancel());
    _changes = null;
    _registry?.close();
    _registry = null;
    _opening = null;
    _pause?.cancel();
    _pause = null;
    for (final timer in _kept.values) {
      timer.cancel();
    }
    _kept.clear();
    _isOver.clear();
    for (final timer in _coming.values) {
      timer?.cancel();
    }
    _coming.clear();
    _hadMoment.clear();
    _looks.clear();
    _names.clear();
    _numbers.clear();
    _logins.clear();
    _people.clear();
    _byContact = const {};
    _byBot = const {};
    _wanted.clear();
    _opened.clear();
    _beside.clear();
    _strangers.clear();
    _service.clear();
    _tries.clear();
    _dirty = {};
    _failures = 0;
  }

  /// The one registry of this session. The profiles are read when it is asked
  /// for the first time. Throws [BridgesUnavailable].
  Future<BridgeRegistry> registry() =>
      _opening ??= _open().onError((Object error, StackTrace trace) {
        _opening = null;
        Error.throwWithStackTrace(error, trace);
      });

  /// The profiles that [registry] uses, read once.
  Future<ProfileBook> profiles() => _profiles ??= switch (_loadProfiles) {
    null => throw const BridgesUnavailable(),
    final load => load().onError((Object error, StackTrace trace) {
      _profiles = null;
      Error.throwWithStackTrace(error, trace);
    }),
  };

  Future<BridgeRegistry> _open() async {
    final client = _client;
    if (client == null) throw const BridgesUnavailable();
    final registry = await BridgeRegistry.open(
      _bridges,
      _bridges,
      await profiles(),
      shares: _shares(),
    );
    if (_client != client) {
      registry.close();
      throw const AccountException(AccountFailure.wrongState);
    }
    _registry = registry;
    _changes = registry.changes.listen((_) {
      _names.clear();
      _numbers.clear();
      _dropStopped(registry);
      _look(null);
      _onBridges();
    });
    _look(null);
    return registry;
  }

  /// Nobody stays hidden for a bridge that does not hold any more, however long
  /// it takes to look at all rooms.
  void _dropStopped(BridgeRegistry registry) {
    final gone = {for (final look in _looks.values) look.bridge}
      ..removeWhere(registry.holds);
    if (gone.isEmpty) return;
    _looks.removeWhere((_, look) => gone.contains(look.bridge));
    _index();
    _onChanged(const {}, isAll: true);
  }

  /// That registry, if it was needed yet. Null while the user has confirmed no
  /// bridge and nobody has looked for one.
  BridgeRegistry? get openRegistry => _registry;

  /// The bridges that the user has confirmed. Null while that is not known.
  Set<BridgeId>? get confirmed => switch (_registry) {
    null => _hasNone ? const {} : null,
    final registry => {for (final known in registry.bridges) known.bridge.id},
  };

  /// The chats in which nobody but the bot of a bridge that holds is.
  Map<String, ConfirmedBridge> get botChats {
    final registry = _registry;
    if (registry == null) return const {};
    return {
      for (final MapEntry(key: id, value: look) in _looks.entries)
        if (look.isBotChat) id: look.bridge,
      for (final known in registry.bridges)
        if (registry.holds(known.bridge))
          for (final id in _botChats.chatsWith(known.bridge.bot))
            id: known.bridge,
    };
  }

  /// To which account at the service the private chat [chatId] belongs. Null
  /// where its bridge does not say so.
  String? loginOf(String chatId) => _logins[chatId];

  /// Chats that a bridge has just brought, until it is known who is there. They
  /// would stand in the list as a room with a bot for a moment. Only for a
  /// moment: with whatever then is not a chat of the bridge everybody is shown.
  final _coming = <String, Timer?>{};
  static const _comingFor = Duration(seconds: 5);

  bool isComing(String chatId) => _coming.containsKey(chatId);

  /// The user is about to be in [chatId], because a bridge has invited them.
  void expect(String chatId) {
    if (_hadMoment.add(chatId)) _coming[chatId] = null;
  }

  /// Nobody can keep a chat out of the list by bringing it again and again.
  final _hadMoment = <String>{};

  /// The user is in [chatId], or will not be there if [isHere] says no.
  void arrived(String chatId, {bool isHere = true}) {
    final wasComing = _coming.containsKey(chatId);
    if (!wasComing && !_hadMoment.add(chatId)) return;
    _coming.remove(chatId)?.cancel();
    if (!isHere) _hadMoment.remove(chatId);
    if (!isHere || _isKnown(chatId)) {
      // The sync can have been faster, and then nothing else shows it.
      if (wasComing) _onChanged({chatId}, isAll: false);
      return;
    }
    _coming[chatId] = Timer(_comingFor, () {
      if (_coming.remove(chatId) != null) _onChanged({chatId}, isAll: false);
    });
  }

  bool _isKnown(String chatId) => switch (_looks[chatId]) {
    ResolvedRoom(:final isResolved, :final isBotChat) =>
      isResolved || isBotChat,
    null => false,
  };

  @override
  List<ServiceChat> of(ConfirmedBridge bridge) {
    final client = _client;
    return [
      if (client != null)
        for (final id in _looks.keys)
          if (madeBy(id)?.id == bridge.id)
            if (client.getRoomById(RoomId(id)) case final room?
                when room.membership == Membership.join)
              ServiceChat(
                id: id,
                contact: _looks[id]!.contact,
                people: _looks[id]!.people,
                login: _logins[id],
                title: cleanName(room.name),
              ),
    ];
  }

  @override
  Stream<void> get changes => _news.stream;

  @override
  Person person(String user, String said) =>
      _client?.personFound(user, said) ?? Person(user, '');

  /// Whether anybody is hidden at all, as the user has chosen it.
  var hides = true;

  /// How the chat looks. Null for one without a bridge that holds.
  ResolvedRoom? operator [](String chatId) =>
      hides ? _looks[chatId] : _looks[chatId]?.inFull;

  /// Whether the chat [room] is only for talking to a bot.
  bool isBotChat(String chatId) => _looks[chatId]?.isBotChat ?? false;

  /// Whether [chatId] was the chat with the bot of a bridge that the user has
  /// removed. It is a chat like any other again. One that has stopped is still
  /// there, and so is the way to its chat.
  bool isLeftOver(String chatId) {
    final bot = _botChats.botIn(chatId);
    return bot != null && (_hasNone || _registry != null) && !isBot(bot);
  }

  /// Whether [user] is the bot of a bridge that the user has confirmed.
  bool isBot(String user) =>
      _registry?.bridges.any(
        (known) => known.bridge.bot == user && !(known.stop?.isNew ?? false),
      ) ??
      false;

  /// Whether [user] is a bot that nobody has to find.
  bool isHiddenBot(String user) =>
      hides && (isBot(user) || _botChats.isBot(user));

  /// The bridge that made [chatId], whatever the user has chosen to see. Null if
  /// the user has not confirmed it, or it has stopped.
  ConfirmedBridge? madeBy(String chatId) => switch (_looks[chatId]) {
    ResolvedRoom(:final bridge, isBotChat: false)
        when _registry?.holds(bridge) ?? false =>
      bridge,
    _ => null,
  };

  /// How [chatId] looks if the bridge that made it still counts, whatever the
  /// user has chosen to see.
  ResolvedRoom? connectionOf(String chatId) =>
      madeBy(chatId) == null ? null : _looks[chatId];

  /// What the bot of a bridge has marked as read, by chat and bot. The server
  /// keeps only the newest one, so this is what was seen since the start.
  final _taken = <(String, String), Map<String, MessageWord>>{};
  static const _mostTaken = 2000;

  Map<String, MessageWord> takenIn(String chatId, String bot) =>
      _taken[(chatId, bot)] ?? const {};

  void addTaken(String chatId, String bot, String id, MessageWord word) {
    final all = _taken[(chatId, bot)] ??= {};
    all[id] = word;
    if (all.length > _mostTaken) all.remove(all.keys.first);
  }

  /// For everything that a bridge says in a room. Null while the user has
  /// confirmed none.
  RoomReader? get reader => switch (_registry) {
    null => null,
    final registry => RoomReader(registry),
  };

  /// Whether [user] is somebody in [chatId] whom its bridge has made for a
  /// person at the service.
  bool isGhostIn(String chatId, String user) => switch (madeBy(chatId)) {
    final bridge? => _registry!.isGhost(bridge, user),
    null => false,
  };

  /// How sure it is that [sender] has written what [key] has opened in
  /// [chatId]. The rule stands in `whoWrote` of `app_bridges`; this brings it
  /// what is the case at this moment.
  WhoWrote proofIn(
    String chatId, {
    required String sender,
    required Protection now,
    required KeyFacts key,
  }) {
    final registry = _registry;
    final bridge = switch (_looks[chatId]) {
      ResolvedRoom(:final bridge, isBotChat: false) => bridge,
      _ => null,
    };
    return whoWrote(
      now: now,
      sender: sender,
      bridge: bridge,
      holds: bridge == null ? null : registry?.holds(bridge),
      profile: bridge == null ? null : registry?.profileOf(bridge),
      key: key,
    );
  }

  /// Whether [user] stands for the user themself in [chatId]. Nobody where
  /// everything is shown as Matrix has it.
  bool isOwnIn(String chatId, String user) => switch (this[chatId]) {
    final look? when hides && madeBy(chatId) != null => ownOf(
      look,
    ).contains(user),
    _ => false,
  };

  /// By chat what [proofIn] and [isOwnIn] rest on beside the messages
  /// themselves: the bridge, those of its devices that [vouched] names, and who
  /// the user is. Two that are equal give the same levels.
  Map<String, String> grounds(Iterable<String> Function(String bot) vouched) {
    final registry = _registry;
    if (registry == null) return const {};
    final byBridge = <ConfirmedBridge, String?>{};
    return {
      for (final MapEntry(key: id, value: look) in _looks.entries)
        if (!look.isBotChat)
          id: ?byBridge.putIfAbsent(
            look.bridge,
            () => registry.holds(look.bridge)
                ? jsonEncode([
                    look.bridge.id.value,
                    [...vouched(look.bridge.bot)]..sort(),
                    [...ownOf(look)]..sort(),
                  ])
                : null,
          ),
    };
  }

  /// What people call the service of [bridge].
  String serviceOf(ConfirmedBridge bridge) =>
      _registry?[bridge.id]?.shown.serviceName.value ?? bridge.service.value;

  /// The private chat with [user], who stands for somebody at a service.
  String? chatWith(String user) => _byContact[user];

  /// The chat with [bot], for "Open the chat with the bot".
  String? botChatWith(String bot) =>
      _botChats.chatsWith(bot).firstOrNull ?? _byBot[bot];

  /// How the user has confirmed the bridge of [room].
  KnownBridge? knownOf(ResolvedRoom room) => _registry?[room.bridge.id];

  Set<String> ownOf(ResolvedRoom room) =>
      hides ? _registry?.ownOf(room.bridge) ?? const {} : const {};

  final _names = <(String, String?, String), ServiceName?>{};

  /// How [user] is called at the service of a confirmed bridge, by whatever is
  /// [said] of them, the best first. Null for everybody else. The same names are
  /// asked for again and again, and only a bridge can change the answer.
  ServiceName? nameOf(String user, List<Object?> said, {String? chatId}) {
    final registry = _registry;
    if (registry == null || registry.bridges.isEmpty) return null;
    final by = chatId == null ? null : madeBy(chatId);
    if (_names.length > 5000) _names.clear();
    return _names.putIfAbsent((
      user,
      by?.id.value,
      said.whereType<String>().join('\n'),
    ), () => PersonNames(registry).of(user, said: said, madeBy: by));
  }

  /// The telephone number of [user], with whom [room] is, see
  /// [PersonNames.numberOf]. Null where no confirmed bridge that holds has made
  /// the chat. With [isSeen] only what the chat itself shows counts, and not what
  /// the bridge was asked for.
  String? numberIn(Room room, String user, {bool isSeen = false}) {
    final registry = _registry;
    final by = madeBy(room.id);
    if (registry == null || by == null) return null;
    final said = registry.ownOf(by).contains(user)
        // That of a private chat names the other one, and never the user.
        ? null
        : room.getState(EventTypes.RoomTopic);
    // The server of whoever invites can put any sender into what comes with an
    // invitation.
    final topic = said is Event
        ? (sender: said.senderId, text: said.content['topic'])
        : null;
    final told = isSeen ? null : _told(by, user);
    if (_numbers.length > 5000) _numbers.clear();
    return _numbers.putIfAbsent(
      (user, by.id.value, topic?.sender, '${topic?.text}', told),
      () =>
          PersonNames(registry)
              .numberOf(user, madeBy: by, topic: topic, told: told),
    );
  }

  final _numbers = <(String, String, String?, String, String?), String?>{};

  /// The names that people of [chatId] chose, as they came.
  Object? nameIn(String chatId, String user) =>
      _people[chatId]?.present[user] ?? _people[chatId]?.seen[user];

  /// Whom [user] stands for in [chatId], if that is somebody else: a bridge can
  /// make a new user for a person and go on with it in the same private chat, as
  /// the one of WhatsApp did when people got other IDs there. The bridge calls
  /// the chat one with one person, so all the users that it made there are that
  /// person, whatever they are called. Null for everybody else: for somebody of
  /// Matrix, the bot, the user at the service, and whoever is there now.
  String? standsFor(String chatId, String user) {
    final look = this[chatId];
    final person = look?.contact ?? look?.likely;
    if (look == null || person == null || user == person) return null;
    return look.hidden.contains(user) ||
            look.expected.contains(user) ||
            ownOf(look).contains(user) ||
            (_service[chatId]?.contains(user) ?? false) ||
            (_strangers[chatId]?.contains(user) ?? false) ||
            (_people[chatId]?.present.containsKey(user) ?? false) ||
            !isGhostIn(chatId, user) ||
            _isAccount(chatId, user)
        ? null
        : person;
  }

  /// Whether [user] has the ID of the account of the user themself. Nobody may
  /// take their words for those of the other one.
  bool _isAccount(String chatId, String user) => switch (_logins[chatId]) {
    null => false,
    final login => RegExp(
      '[^A-Za-z0-9]${RegExp.escape(login)}:',
    ).hasMatch(user),
  };

  /// The users that stood for the person of the private chat [chatId] before.
  /// Empty until everybody is known.
  List<String> formerIn(String chatId) => this[chatId]?.contact == null
      ? const []
      : [
          for (final user in _people[chatId]?.former ?? const <String>{})
            if (standsFor(chatId, user) != null) user,
        ];

  /// Notes whether [user] is the user themself, at the service of [chatId].
  Future<void> setOwn(String chatId, String user, {required bool isOwn}) async {
    final bridge = _looks[chatId]?.bridge;
    if (bridge == null) throw const AccountException(AccountFailure.wrongState);
    try {
      await (await registry()).setOwn(bridge.id, user, isOwn: isOwn);
    } on NotConfirmed {
      throw const AccountException.refused(RefusalReason.notAllowed);
    }
    _look(null);
    await _looking;
  }

  /// Somebody has opened [chatId], so its people are worth a question even if
  /// they are many.
  void onOpened(String chatId) {
    if (_registry == null || !_opened.add(chatId)) return;
    _look({chatId});
  }

  /// Has to be called before anything shows what [update] has brought. With
  /// [isAnswer] it is the answer to a question of this class, which looks at the
  /// rooms itself once it has all of it. With [isHistory] it is of long ago, so
  /// whoever writes or comes there need not be in the room.
  void onSync(
    SyncUpdate update, {
    bool isAnswer = false,
    bool isHistory = false,
  }) {
    final registry = _registry;
    if (registry == null || registry.bridges.isEmpty) return;
    final rooms = update.rooms;
    for (final id in rooms?.leave?.keys ?? const <String>[]) {
      _kept.remove(id)?.cancel();
      _isOver.remove(id);
      _people.remove(id);
      _logins.remove(id);
      _opened.remove(id);
      _strangers.remove(id);
      _service.remove(id);
      _tries.remove(id);
      if (_looks.remove(id) != null) _index();
    }
    final touched = <String>{};
    for (final MapEntry(key: id, value: room)
        in (rooms?.join ?? const <String, JoinedRoomUpdate>{}).entries) {
      final events = [
        for (final event in [...?room.state, ...?room.timeline?.events])
          if (event.stateKey != null &&
              (event.type == EventTypes.RoomMember ||
                  event.type == EventTypes.RoomCreate ||
                  BridgeMark.types.contains(event.type)))
            event,
      ];
      final hasGap = room.timeline?.limited ?? false;
      // Also by a message alone.
      if (_looks[id] case final look?
          when !isHistory && (look.contact ?? look.likely) != null) {
        final others = _othersIn(room, {
          look.bridge.account,
          ?look.contact,
          ...look.hidden,
          ...look.expected,
        });
        if (others.isNotEmpty) {
          (_strangers[id] ??= {}).addAll(others);
          if (look.likely != null) _looks[id] = look.inFull;
        }
      }
      if (events.isEmpty && !hasGap && room.summary == null) continue;
      touched.add(id);
      if (!isAnswer && !isHistory) _tries.remove(id);
      final look = _looks[id];
      if (look == null || isHistory) continue;
      // Whoever does not belong here is seen at once, and not only when the
      // database has answered.
      bool isKnown(String user) =>
          user == look.bridge.account ||
          user == look.bridge.bot ||
          registry.isGhost(look.bridge, user);
      final isStrange =
          events.any(
            (event) =>
                event.type == EventTypes.RoomMember &&
                const {
                  'join',
                  'invite',
                }.contains(event.content['membership']) &&
                !isKnown(event.stateKey!),
          ) ||
          // After a gap the server need not say who came.
          (hasGap || _kept.containsKey(id)) &&
              (room.timeline?.events ?? const <MatrixEvent>[]).any(
                (event) => !isKnown(event.senderId),
              );
      if (isStrange) {
        _kept.remove(id)?.cancel();
        _looks.remove(id);
        _index();
      } else if (hasGap && (look.isResolved || look.isBotChat)) {
        final counted = switch (_client?.getRoomById(RoomId(id))) {
          final known? => _countIn(known) != null,
          null => false,
        };
        _keep(id, counted ? patience : _patienceUncounted);
      }
    }
    if (touched.isNotEmpty && !isAnswer) _look(touched);
  }

  /// Who writes in [room] or comes, and is not one of [expected].
  static Set<String> _othersIn(JoinedRoomUpdate room, Set<String> expected) => {
    for (final event in [...?room.state, ...?room.timeline?.events])
      if (event.type == EventTypes.RoomMember
          ? const {'join', 'invite'}.contains(event.content['membership'])
          : event.stateKey == null)
        if (event.stateKey ?? event.senderId case final user
            when !expected.contains(user))
          user,
  };

  /// The server has answered, [again] if it could not be reached before.
  void onOnline({required bool again}) {
    if (again) {
      // Only now somebody can say who is there.
      for (final id in [..._kept.keys]) {
        _kept.remove(id)!.cancel();
        _keep(id, patience);
      }
      _pause?.cancel();
      _pause = null;
    }
    if (_pause == null) unawaited(_ask());
  }

  /// Looks at [rooms] again, or at all of them. Several calls are one look.
  void _look(Set<String>? rooms) {
    rooms == null ? _dirty = null : _dirty?.addAll(rooms);
    _looking ??= _lookAround().whenComplete(() {
      _looking = null;
      // Asked for while the last look was coming to its end.
      if (_dirty?.isNotEmpty ?? true) _look(const {});
    });
  }

  Future<void> _lookAround() async {
    while (_dirty == null || _dirty!.isNotEmpty) {
      final rooms = _dirty;
      _dirty = {};
      final (client, registry) = (_client, _registry);
      if (client == null || registry == null) return;
      try {
        final (next, renamed, own) = await quietly(
          () => _read(client, registry, rooms),
        );
        if (_client != client) return;
        _take(next, rooms, renamed);
        own.forEach(
          (bridge, users) => unawaited(
            // It will be said again.
            registry.learnOwn(bridge, users).onError((_, _) {}),
          ),
        );
      } catch (_) {
        // The session is over, or the database failed. Nobody stays hidden on
        // the word of something that could not be read.
        if (_client == client) _take(const {}, rooms, const {});
      }
    }
    unawaited(_ask());
  }

  /// The look of each of [rooms] that has one, those in which somebody has
  /// another name than before, and who the bridges say the user is.
  Future<(Map<String, ResolvedRoom>, Set<String>, Map<BridgeId, Set<String>>)>
  _read(
    MatrixClient client,
    BridgeRegistry registry,
    Set<String>? rooms,
  ) async {
    final result = <String, ResolvedRoom>{};
    final renamed = <String>{};
    final own = <BridgeId, Set<String>>{};
    final bots = {for (final known in registry.bridges) known.bridge.bot};
    if (bots.isEmpty) return (result, renamed, own);
    // The SDK tells of a sync before it is stored: this waits for the end.
    late final Map<String, List<BridgeMark>> marks;
    await client.store.transaction(
      () async => marks = await client.store.bridgeMarks.read(rooms),
    );
    final looked = <Room>[
      for (final room in client.rooms)
        if ((rooms == null || rooms.contains(room.id)) &&
            room.membership == Membership.join &&
            !room.isSpace &&
            ((marks[room.id]?.any((mark) => bots.contains(mark.bot)) ??
                    false) ||
                // Perhaps a chat with a bot. A server can have left out the
                // count of an old room.
                (_countIn(room) ?? 1) == 1))
          room,
    ];
    final resolver = ConversationResolver(registry);
    for (var i = 0; i < looked.length; i += _atOnce) {
      final part = looked.sublist(i, min(i + _atOnce, looked.length));
      // Not while the SDK takes in a sync: the count of the people and their
      // names would be from two moments. Whatever a sync changes between two
      // parts is looked at again.
      await client.store.transaction(() async {
        final large = [
          for (final room in part)
            if ((_countIn(room) ?? 0) > _mostPeople) room.id,
        ];
        final noted = large.isEmpty
            ? const <String>{}
            : await client.store.people.noted(large);
        final people = await client.store.people.of([
          for (final room in part)
            if (_opened.contains(room.id) ||
                noted.contains(room.id) ||
                (_countIn(room) ?? 0) <= _mostPeople)
              room.id,
        ]);
        final service = await client.store.bridgeMarks.service([
          for (final room in part)
            if (marks[room.id]?.any((mark) => mark.account != null) ?? false)
              room.id,
        ]);
        for (final room in part) {
          final id = room.id as String;
          final known = people[id];
          final now = _lookOf(
            client,
            resolver,
            room,
            known,
            marks: marks[id] ?? const [],
            service: service[id],
            bots: bots,
            own: own,
          );
          if (now != null) result[id] = now;
          if (known == null) continue;
          if (_people[id] case final before?
              when known.present.keys.any(
                (user) => before.present[user] != known.present[user],
              )) {
            renamed.add(id);
          }
          _people[id] = known;
        }
      });
      if (_client != client) break;
      // The database answers without a pause for drawing if it is quick.
      await Future<void>.delayed(Duration.zero);
    }
    return (result, renamed, own);
  }

  ResolvedRoom? _lookOf(
    MatrixClient client,
    ConversationResolver resolver,
    Room room,
    RoomPeople? known, {
    required List<BridgeMark> marks,
    required ServiceMembers? service,
    required Set<String> bots,
    required Map<BridgeId, Set<String>> own,
  }) {
    final id = room.id as String;
    final isWhole = known?.isWhole ?? false;
    final others = {
      // A room without a name is called after up to five of them. Who left
      // since the server has said that can still be among these.
      if (!isWhole) ...?room.summary.mHeroes,
      ...?known?.present.keys,
    }..remove(client.userID);
    final creator = room.getState(EventTypes.RoomCreate)?.senderId;
    if (marks.isEmpty &&
        (others.length != 1 || !bots.contains(others.single))) {
      // The server names nobody where the room has a name. So it has to be
      // asked, or the chat with a bot would stand in the list until it is opened.
      if (others.isEmpty &&
          (creator == client.userID || bots.contains(creator)) &&
          known != null &&
          !isWhole &&
          (_tries[id] ?? 0) < _mostTries) {
        _wanted.add(id);
      }
      return null;
    }
    final count = _countIn(room);
    final fits = count == null || others.length == count;
    final named = others;
    service != null && bots.contains(service.sender)
        ? _service[id] = {...service.users}
        : _service.remove(id);
    RoomFacts facts(Set<String>? others) => RoomFacts(
      marks: marks,
      others: others,
      known: others == null
          ? {
              ...named,
              if (named.difference(bots).isEmpty) ...?known?.seen.keys,
              ...?_strangers[id],
              // Also after a start.
              if (room.lastEvent?.senderId case final writer?
                  when writer != client.userID)
                writer,
            }
          : const {},
      count: count,
      former: known?.former.difference({client.userID!}) ?? const {},
      creator: creator,
      service: service,
    );
    final isAll = isWhole && fits;
    final now = resolver.resolve(facts(isAll ? others : null));
    if (isAll) {
      _isOver.remove(id);
      _strangers.remove(id);
    }
    final login = marks
        .where((mark) => mark.sender == now?.bridge.bot)
        .map((mark) => mark.account)
        .nonNulls
        .firstOrNull;
    login == null ? _logins.remove(id) : _logins[id] = login;
    if (isAll) {
      if (resolver.ownIn(facts(others)) case (final bridge, final user)?) {
        (own[bridge.id] ??= {}).add(user);
      }
    } else if ((known != null
            ? now != null || marks.isEmpty
            : now != null && (count ?? _mostUnopened) < _mostUnopened) &&
        (_tries[id] ?? 0) < _mostTries) {
      _wanted.add(id);
    }
    if (_kept[id] == null) {
      // The app was closed before the server could answer.
      if (isAll ||
          !(known?.wasWhole ?? false) ||
          count == null ||
          !fits ||
          _looks[id] != null ||
          _isOver.contains(id)) {
        return now;
      }
      final last = resolver.resolve(facts(others));
      if (last == null || !last.isResolved && !last.isBotChat) return now;
      _keep(id, patience);
      return last;
    }
    if (now != null && (now.isResolved || now.isBotChat)) {
      _kept.remove(id)?.cancel();
      return now;
    }
    // Not everybody is known, but nobody has come who would change it.
    final before = _looks[id];
    if (before == null || !fits) return now;
    final whole = resolver.resolve(facts(others));
    final isSame =
        whole != null &&
        identical(whole.bridge, before.bridge) &&
        (before.isBotChat
            ? whole.isBotChat
            : count != null && now != null && whole.isResolved);
    return isSame ? before : now;
  }

  /// How many others are in [room] or invited, by the count of the server.
  static int? _countIn(Room room) => switch (room.summary) {
    RoomSummary(:final mJoinedMemberCount?, :final mInvitedMemberCount) =>
      mJoinedMemberCount + (mInvitedMemberCount ?? 0) - 1,
    _ => null,
  };

  void _take(
    Map<String, ResolvedRoom> next,
    Set<String>? rooms,
    Set<String> renamed,
  ) {
    final dirty = _dirty;
    // A bridge has changed meanwhile: all of it was for nothing.
    if (dirty == null) return;
    final changed = {
      ...renamed,
      for (final id in rooms ?? {..._looks.keys, ...next.keys})
        // Not what is older than the last sync.
        if (_looks[id] != next[id] && !dirty.contains(id)) id,
    };
    for (final id in changed) {
      next[id] == null ? _looks.remove(id) : _looks[id] = next[id]!;
      if (_isKnown(id)) _coming.remove(id)?.cancel();
    }
    if (changed.isEmpty && rooms != null) return;
    final bots = _byBot;
    _index();
    _onChanged(changed, isAll: rooms == null || bots.length != _byBot.length);
    _news.add(null);
  }

  void _index() {
    _byContact = {
      for (final MapEntry(key: id, value: look) in _looks.entries)
        ?look.contact: id,
    };
    _byBot = {
      for (final MapEntry(key: id, value: look) in _looks.entries)
        if (look.isBotChat) look.bridge.bot: id,
    };
  }

  /// Those of [_wanted] that are open, if there are any. Otherwise all of them,
  /// the one with the newest message first.
  List<String> _inOrder(MatrixClient client) {
    final open = _wanted.intersection(_opened);
    if (open.isNotEmpty) return [...open];
    int timeOf(String id) =>
        client
            .getRoomById(RoomId(id))
            ?.lastEvent
            ?.originServerTs
            .millisecondsSinceEpoch ??
        0;
    final times = {for (final id in _wanted) id: timeOf(id)};
    return [..._wanted]..sort((a, b) => times[b]!.compareTo(times[a]!));
  }

  /// Nobody who has opened a chat waits for the answer about many others.
  Future<void> _askBeside(MatrixClient client) async {
    final open = _wanted.intersection(_opened).difference(_beside);
    if (open.isEmpty) return;
    _beside.addAll(open);
    try {
      await quietly(() => client.fetchPeople(open));
      if (_client != client) return;
      _wanted.removeAll(open);
      _look(open);
    } catch (_) {
      // The large question asks for them as well, or the next one does.
    } finally {
      _beside.removeAll(open);
    }
  }

  /// Asks for the people of all rooms where they are missing. If the server
  /// does not answer, everybody is shown and it is asked again later.
  Future<void> _ask() async {
    final client = _client;
    if (_wanted.isEmpty || client == null) return;
    if (client.onSyncStatus.value?.status == SyncStatus.error) return;
    if (_isAsking) return _askBeside(client);
    _isAsking = true;
    var isFirst = true;
    try {
      while (_wanted.isNotEmpty && _client == client) {
        final part = <String>{};
        var people = 0;
        for (final id in _inOrder(client)) {
          final room = client.getRoomById(RoomId(id));
          if (room == null) continue;
          // Without a count it can be any number.
          people += (_countIn(room) ?? _mostPeople) + 1;
          if (part.isNotEmpty && people > _mostAtOnce) break;
          part.add(id);
          if (isFirst && part.length == _newest) break;
        }
        isFirst = false;
        if (part.isEmpty) return _wanted.clear();
        for (final id in part) {
          _tries[id] = (_tries[id] ?? 0) + 1;
        }
        await quietly(() => client.fetchPeople(part));
        if (_client != client) return;
        _failures = 0;
        // Those about which something else has come are wanted again by then.
        _wanted.removeAll(part);
        _look(part);
        await _looking;
      }
    } catch (_) {
      if (_client != client) return;
      // That was no answer at all.
      _wanted.forEach(_tries.remove);
      _pause = Timer(waitAfter(++_failures + 2), () {
        _pause = null;
        unawaited(_ask());
      });
    } finally {
      _isAsking = false;
    }
  }
}

/// Who a private chat is with.
extension BridgedRooms on MatrixClient {
  /// With whom [room] most probably is, while not everybody in it is known. Only
  /// for how its messages look, see `Chat.likelyId`.
  String? likelyIn(Room room) =>
      contactIn(room) == null ? (bridged?[room.id])?.likely : null;

  /// The one person that [room] is a chat with, or null. In a chat of a bridge
  /// that is not the bot, which reads along.
  String? contactIn(Room room) {
    if (bridged?[room.id] case final look? when look.isResolved) {
      return look.contact;
    }
    final contact = room.directChatMatrixID;
    return contact != null && isOnlyWith(room, contact) ? contact : null;
  }
}
