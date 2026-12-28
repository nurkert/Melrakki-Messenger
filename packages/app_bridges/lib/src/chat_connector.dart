// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'account_list.dart';
import 'bot_command.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_talk.dart';
import 'bridge_registry.dart' show ConfirmedBridge;
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'first_contact.dart';
import 'sign_in.dart';

/// Talks to a bridge in the chat with its bot, after a [Contact] with it.
/// Groups are missing: they need a room of their own.
final class ChatConnector implements BridgeConnector {
  ChatConnector(this.bridge, this._contact, {this._now = DateTime.now})
    : _logins = _contact.accounts {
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
  Set<String> get actions =>
      _profile.abilities.difference(const {BridgeAbility.createGroup});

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
    try {
      return await _talk.run(action, {
        for (final MapEntry(key: name, value: param) in known.params.entries)
          name: _isAccount(param) ? login.value : entry ?? '',
      });
    } on ParamException {
      throw const BridgeFailure(FailReason.wrongInput);
    }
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
  GroupCreation? get groups => null;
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
  Future<void> join(LoginId login, String link) async {
    await _way._act(BridgeAbility.joinByLink, login, link);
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
