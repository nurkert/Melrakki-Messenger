// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'account_list.dart';
import 'bot_chats.dart' show GroupRooms;
import 'bot_command.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_talk.dart';
import 'bridge_registry.dart' show ConfirmedBridge, isGhostOf;
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'first_contact.dart';
import 'group_check.dart';
import 'reply_reader.dart';
import 'sign_in.dart';
import 'user_id.dart';

/// Talks to a bridge in the chat with its bot, after a [Contact] with it.
final class ChatConnector implements BridgeConnector {
  /// Without [groups], which makes rooms, there are no groups.
  ChatConnector(
    this.bridge,
    this._contact, {
    this._now = DateTime.now,
    this._rooms,
  }) : _logins = _contact.accounts {
    _asOf = _now();
    _contact.talk.hints.listen(
      (hint) {
        if (hint != null) {
          _helps[hint.id] = (hint.state, hint.help);
          if (_helps.length > _mostHelps) _helps.remove(_helps.keys.first);
        }
        // The list is asked for, whatever the hint says.
        look().ignore();
      },
      onDone: () {
        _isOver = true;
        _tell();
        unawaited(_status.close());
        _ended.complete();
      },
    );
  }

  @override
  final ConfirmedBridge bridge;
  final Contact _contact;
  final GroupRooms? _rooms;
  final DateTime Function() _now;

  AccountList _logins;

  /// What the bot has said last about an account, beside its state. The list has
  /// the word for the state alone.
  final _helps = <LoginId, (LoginState, LoginHelp)>{};
  static const _mostHelps = 200;
  late DateTime _asOf;
  var _isOver = false;
  Future<void>? _looking;
  Future<void>? _again;
  final _status = StreamController<BridgeStatus>.broadcast(sync: true);
  final _ended = Completer<void>();

  BotTalk get _talk => _contact.talk;

  /// Completes when the chat cannot be used any more, also without [close].
  Future<void> get ended => _ended.future;

  /// As the bridge has listed them last.
  List<BridgeLogin> get logins => [
    for (final login in _logins.logins)
      if (_helps[login.id] case (final state, final help)
          when state == login.state)
        BridgeLogin(id: login.id, name: login.name, state: state, help: help)
      else
        login,
  ];

  /// Whether the last list was understood in full.
  bool get isComplete => _logins.isComplete;

  /// Whether the last list was understood in full and does not name [login].
  bool isGone(LoginId login) => _logins.isComplete && _logins[login] == null;

  /// The ways to sign in that the bot has named.
  List<SignInMethod> get methods => _contact.methods;

  /// What still lies in the chat although it should be gone.
  Stream<Leftovers> get leftovers => _contact.room.leftovers;

  @override
  SecretTrail get secretTrail => _contact.room.secretTrail;

  BridgeStatus get _statusNow =>
      BridgeStatus(isReachable: !_isOver, logins: logins, asOf: _asOf);

  void _tell() {
    if (!_status.isClosed) _status.add(_statusNow);
  }

  @override
  Stream<BridgeStatus> get status => Stream.multi((listener) {
    listener.add(_statusNow);
    if (_isOver) {
      unawaited(listener.close());
      return;
    }
    final news = _status.stream.listen(listener.add, onDone: listener.close);
    listener.onCancel = () => unawaited(news.cancel());
  });

  /// Asks the bridge for its accounts now. Fails with `BridgeFailure`, also
  /// while a sign-in runs.
  /// An answer that is on its way already can be older than the wish, so then
  /// it is asked once more.
  Future<void> look() {
    final running = _looking;
    if (running == null) {
      return _looking = _look().whenComplete(() => _looking = null);
    }
    return _again ??= running.then((_) {}, onError: (_) {}).then((_) {
      _again = null;
      return look();
    });
  }

  Future<void> _look() async {
    _logins = await _talk.accounts();
    _asOf = _now();
    _tell();
  }

  BotProfile get _profile => _talk.profile;

  @override
  Set<String> get actions => _rooms == null
      ? _profile.abilities.difference(const {BridgeAbility.createGroup})
      : _profile.abilities;

  @override
  Future<BridgeAbilities> abilities() async => BridgeAbilities(
    signInMethods: _contact.methods,
    actions: actions,
    accountNeeded: {
      for (final name in actions)
        if (_profile.actions[name]!.params.values.any(_isAccount)) name,
    },
  );

  static bool _isAccount(CommandParam param) => param.kind == ParamKind.account;

  /// Runs [action] of the profile for [login], with [entry] in the gap that is
  /// left.
  Future<BotReply> _act(String action, LoginId login, [String? entry]) async {
    final known = await _ready(action, login);
    try {
      return await _talk.run(action, _valuesFor(known, login, entry));
    } on ParamException {
      throw const BridgeFailure(FailReason.wrongInput);
    }
  }

  static Map<String, String> _valuesFor(
    BotAction action,
    LoginId login, [
    String? entry,
  ]) => {
    for (final MapEntry(key: name, value: param) in action.params.entries)
      name: _isAccount(param) ? login.value : entry ?? '',
  };

  /// The [action] of the profile, if it can be meant for [login] alone.
  Future<BotAction> _ready(String action, LoginId login) async {
    final known = _profile.actions[action];
    if (known == null) throw const BridgeFailure(FailReason.notSupported);
    // Nobody has agreed that the server reads it.
    if (secretTrail == SecretTrail.readableChat) {
      throw const BridgeFailure(FailReason.chatNotSafe);
    }
    // A bot that is not told the account takes the one it likes, and some do so
    // too if they do not know the one that they are told.
    final isNamed = known.params.values.any(_isAccount);
    if (!isNamed || _logins[login] == null) await _lookBefore();
    if (_logins[login] == null) {
      throw const BridgeFailure(FailReason.notSignedIn);
    }
    final isOnly = _logins.isComplete && _logins.logins.length == 1;
    if (!isNamed && !isOnly) {
      throw const BridgeFailure(FailReason.notSupported);
    }
    return known;
  }

  /// Another device can have added an account or signed one out.
  Future<void> _lookBefore() async {
    try {
      await look();
    } on BridgeFailure catch (failure) {
      if (failure.reason != FailReason.noAnswer) rethrow;
      // That was the question. What was wanted has not left.
      throw const BridgeFailure(FailReason.unreachable);
    }
  }

  static BridgeText _nameOf(BridgeText? name, String id) =>
      name == null || name.isEmpty ? BridgeText(id) : name;

  @override
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  }) async => _talk.signIn(method, renew: renew, takeOver: takeOver);

  @override
  Future<void> signOut(LoginId login) => _talk.signOut(login);

  /// What a check asks for comes from a script of the bridge, and none comes
  /// through a chat.
  @override
  Future<SignIn> check(LoginId login) =>
      Future.error(const BridgeFailure(FailReason.notSupported));

  @override
  PeopleSearch? get people =>
      actions.any(BridgeAbility.ofPeople.contains) ? _People(this) : null;
  @override
  GroupCreation? get groups =>
      actions.contains(BridgeAbility.createGroup) ? _Groups(this) : null;
  @override
  LinkJoining? get links =>
      actions.contains(BridgeAbility.joinByLink) ? _Links(this) : null;
  @override
  Communities? get communities =>
      actions.contains(BridgeAbility.communities) ? _Communities(this) : null;

  @override
  Future<void> close() async {
    await _talk.close();
    await ended;
  }
}

final class _People implements PeopleSearch {
  const _People(this._way);

  final ChatConnector _way;

  @override
  Future<List<BridgePerson>> contacts(LoginId login) =>
      Future.error(const BridgeFailure(FailReason.notSupported));

  @override
  Future<List<BridgePerson>> search(LoginId login, String query) async =>
      switch (await _way._act(BridgeAbility.search, login, query)) {
        ItemsReply(:final items) => [
          for (final item in items)
            BridgePerson(
              id: item.id,
              name: ChatConnector._nameOf(item.name, item.id),
              user: item.user,
              chat: item.room,
            ),
        ],
        _ => throw const BridgeFailure(FailReason.notUnderstood),
      };

  @override
  Future<BridgePerson?> resolve(LoginId login, String identifier) async {
    try {
      return switch (await _way._act(
        BridgeAbility.resolveIdentifier,
        login,
        identifier,
      )) {
        DoneReply(:final id?, :final name, :final user, :final room) =>
          BridgePerson(
            id: id,
            name: ChatConnector._nameOf(name, id),
            user: user,
            chat: room,
          ),
        _ => throw const BridgeFailure(FailReason.notUnderstood),
      };
    } on BridgeFailure catch (failure) {
      if (failure.reason == FailReason.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<String> startChat(LoginId login, String person) async =>
      switch (await _way._act(BridgeAbility.createDm, login, person)) {
        DoneReply(:final room?) => room,
        // It says that it has worked, but not where.
        _ => throw const BridgeFailure(FailReason.noAnswer),
      };
}

final class _Links implements LinkJoining {
  const _Links(this._way);

  static const _preview = 'previewLink';

  final ChatConnector _way;

  bool _takes(String action, String link) {
    final known = _way._profile.actions[action];
    if (known == null) return false;
    try {
      known.command({
        for (final MapEntry(key: name, value: param) in known.params.entries)
          name: ChatConnector._isAccount(param) ? 'x' : link,
      });
      return true;
    } on ParamException {
      return false;
    }
  }

  @override
  bool accepts(String link) => _takes(BridgeAbility.joinByLink, link);

  @override
  Future<BridgeText?> preview(LoginId login, String link) async {
    if (!_takes(_preview, link)) return null;
    return switch (await _way._act(_preview, login, link)) {
      DoneReply(:final name) => name,
      _ => null,
    };
  }

  @override
  Future<BridgeText?> join(LoginId login, String link) async =>
      switch (await _way._act(BridgeAbility.joinByLink, login, link)) {
        DoneReply(:final name) => name,
        _ => null,
      };
}

final class _Groups implements GroupCreation {
  const _Groups(this._way);

  final ChatConnector _way;

  @override
  GroupNeeds get needs =>
      _way._profile.actions[BridgeAbility.createGroup]!.group ??
      const GroupNeeds();

  @override
  Future<CreatedGroup> create(
    LoginId login,
    List<String> people, {
    String? name,
  }) async {
    final bot = _way.bridge.bot;
    final profile = _way._profile;
    final chosen = {...people};
    final title = name?.trim() ?? '';
    checkGroup(needs, chosen, title, bot: bot);
    // Whoever is in the room is taken into the group, so nobody else may be.
    if (!chosen.every((user) => isGhostOf(profile, bot, user))) {
      throw const BridgeFailure(FailReason.wrongInput);
    }
    final action = await _way._ready(BridgeAbility.createGroup, login);
    final before = _way._talk;
    final reader = ReplyReader(profile, server: partsOfUserId(bot)!.server);
    final room = await _way._rooms!.makeGroupRoom(
      bot,
      chosen,
      name: title.isEmpty ? null : title,
      isComplaint: (message) => FirstContact.isComplaint(reader, message),
      holds: before.holds,
    );
    final talk = BotTalk(
      profile: profile,
      room: room.talk,
      bot: bot,
      holds: before.holds,
      looksLikeOwnKey: before.looksLikeOwnKey,
      prefix: before.prefix,
      now: before.now,
      isNewRoom: true,
    );
    try {
      final reply = await talk.run(
        BridgeAbility.createGroup,
        ChatConnector._valuesFor(action, login),
      );
      room.keep();
      return CreatedGroup(
        room.chat,
        notAdded: switch (reply) {
          DoneReply(:final remark?) => _namedIn(remark.value, chosen),
          _ => const {},
        },
      );
    } on BridgeFailure catch (failure) {
      if (failure.reason == FailReason.noAnswer ||
          failure.reason == FailReason.notUnderstood ||
          failure.reason == FailReason.lost) {
        room.leaveOpen();
        throw BridgeFailure(failure.reason, failure.text, room.chat);
      }
      await room.giveUp();
      rethrow;
    } on ParamException {
      await room.giveUp();
      throw const BridgeFailure(FailReason.wrongInput);
    } finally {
      await talk.close();
    }
  }

  static final _quoted = RegExp(r'`([^`\n]{1,255})`');

  /// Those of [people] whom [remark] names, by their Matrix ID or by the one at
  /// the service, with which the first part of the other ends.
  static Set<String> _namedIn(String remark, Set<String> people) {
    final named = {
      for (final match in _quoted.allMatches(remark)) match[1]!.toLowerCase(),
    };
    return {
      for (final user in people)
        if (named.contains(user) ||
            named.any(
              (id) => partsOfUserId(user)!.name.toLowerCase().endsWith('_$id'),
            ))
          user,
    };
  }
}

final class _Communities implements Communities {
  const _Communities(this._way);

  final ChatConnector _way;

  @override
  Future<List<BridgeCommunity>> list(LoginId login) async =>
      switch (await _way._act(BridgeAbility.communities, login)) {
        ItemsReply(:final items) => [
          for (final item in items)
            BridgeCommunity(
              id: item.id,
              name: ChatConnector._nameOf(item.name, item.id),
              isConnected:
                  _way._profile.stateOf(item.state) == LoginState.connected,
            ),
        ],
        _ => throw const BridgeFailure(FailReason.notUnderstood),
      };

  @override
  Future<void> connect(LoginId login, String community) async {
    await _way._act('addCommunity', login, community);
  }

  @override
  Future<void> disconnect(LoginId login, String community) async {
    await _way._act('removeCommunity', login, community);
  }
}
