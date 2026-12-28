// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'account_list.dart';
import 'bot_room.dart';
import 'bot_talk.dart';
import 'bridge_registry.dart' show ConfirmedBridge;
import 'connector.dart';
import 'first_contact.dart';
import 'sign_in.dart';

/// Talks to a bridge in the chat with its bot, after a [Contact] with it.
/// People, groups and links go the same way later.
final class ChatConnector implements BridgeConnector {
  ChatConnector(this.bridge, this._contact, {this._now = DateTime.now})
    : _logins = _contact.accounts {
    _asOf = _now();
    _contact.talk.hints.listen(
      // The list is asked for, whatever the hint says.
      (_) => look().ignore(),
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
  List<BridgeLogin> get logins => _logins.logins;

  /// What still lies in the chat although it should be gone.
  Stream<Leftovers> get leftovers => _contact.room.leftovers;

  @override
  SecretTrail get secretTrail => _contact.room.secretTrail;

  BridgeStatus get _statusNow =>
      BridgeStatus(isReachable: !_isOver, logins: _logins.logins, asOf: _asOf);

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

  @override
  Future<BridgeAbilities> abilities() async =>
      BridgeAbilities(signInMethods: _contact.methods);

  @override
  Future<SignIn> signIn(
    SignInMethod method, {
    LoginId? renew,
    bool takeOver = false,
  }) async => _talk.signIn(method, renew: renew, takeOver: takeOver);

  @override
  Future<void> signOut(LoginId login) => _talk.signOut(login);

  @override
  PeopleSearch? get people => null;
  @override
  GroupCreation? get groups => null;
  @override
  LinkJoining? get links => null;
  @override
  Communities? get communities => null;

  @override
  Future<void> close() async {
    await _talk.close();
    await ended;
  }
}
