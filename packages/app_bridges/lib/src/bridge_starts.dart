// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart' show Person;

import 'bot_command.dart';
import 'bot_profile.dart';
import 'bridge_registry.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'group_check.dart';
import 'telephone_number.dart';
import 'user_id.dart';

/// What somebody can want of a service with one line of text.
enum StartKind {
  /// Somebody by their number, their user name or a link to them.
  person,

  /// Everybody whose name fits.
  search,

  /// To join what a link leads to.
  link,

  /// The same, but the bridge cannot: only the app of the service can.
  elsewhere,
}

/// The address of the web that [text] is, also without its scheme. Null for
/// everything else: it goes to the system, whatever a profile says.
Uri? webLink(String text) =>
    switch (Uri.tryParse(text.contains('://') ? text : 'https://$text')) {
      final Uri uri
          when uri.scheme == 'https' &&
              uri.host.isNotEmpty &&
              uri.userInfo.isEmpty =>
        uri,
      _ => null,
    };

/// Something that a service can be asked for. Made without asking anybody.
final class StartWish {
  const StartWish(this.kind, this.text, {this.user});

  final StartKind kind;

  /// As the bridge gets it: a number has its plus sign and digits alone.
  final String text;

  /// The one Matrix user who may come out of it, if that is known before.
  final String? user;

  @override
  bool operator ==(Object other) =>
      other is StartWish &&
      other.kind == kind &&
      other.text == text &&
      other.user == user;

  @override
  int get hashCode => Object.hash(kind, text, user);
}

/// A chat that a bridge has made, as the account has it now.
final class ServiceChat {
  const ServiceChat({
    required this.id,
    this.contact,
    this.people = const {},
    this.login,
    this.title = '',
  });

  final String id;

  /// The other one of a private chat, by the word of `ConversationResolver`.
  final String? contact;

  /// Empty as long as somebody there is not known.
  final Set<String> people;

  /// To which account at the service it belongs, if the bridge has said so.
  final String? login;
  final String title;
}

/// What the account knows. Whoever implements it knows Matrix.
abstract interface class ServiceChats {
  /// The chats of [bridge] in which the user is. Nothing that a bridge only
  /// claims to have made.
  List<ServiceChat> of(ConfirmedBridge bridge);

  /// Something about them can be different now.
  Stream<void> get changes;

  /// How [user] is called whom a bridge calls [said].
  Person person(String user, String said);
}

/// Somebody at the service who can be written to.
final class FoundThere {
  const FoundThere(this.person, this.shown);

  /// Its user is always one that this bridge has made, or null.
  final BridgePerson person;

  /// Null if the bridge names no user for them. Then there is no more to show
  /// than what was asked for.
  final Person? shown;
}

/// What came of a wish. Whatever failed for certain is a [BridgeFailure].
sealed class StartResult {
  const StartResult();
}

/// The chat is there, and it is one of this bridge.
final class StartedChat extends StartResult {
  const StartedChat(this.chat, {this.notAdded = const {}});

  final String chat;

  /// Those of the chosen people who are not in it.
  final Set<String> notAdded;
}

/// The bridge says that it has worked. No chat that could be opened is there
/// yet; it stands in the list as soon as it is.
final class StartedLater extends StartResult {
  const StartedLater({this.notAdded = const {}});

  final Set<String> notAdded;
}

/// Nobody can tell whether it has happened. The same wish only looks from now
/// on, until somebody wants it `again`.
final class StartUnsure extends StartResult {
  const StartUnsure();
}

/// Begins chats at the service of one confirmed bridge.
///
/// Nothing is sent twice because an answer was lost: first it looks whether it
/// has happened. And what the bridge says about a chat or a person is only its
/// word: a chat counts once [ServiceChats] has it as one of this bridge, with
/// the person who was asked for.
final class BridgeStarts {
  BridgeStarts({
    required this._registry,
    required this._bridge,
    required this._way,
    required this._chats,
    required this._makesGroups,
    required this._hasOneAccount,
  });

  final BridgeRegistry? Function() _registry;

  /// Null once the user has taken their yes back, or if it has stopped.
  final ConfirmedBridge? Function() _bridge;

  /// The connection, opened if it was not. Null if there is none.
  final Future<BridgeConnector?> Function() _way;
  final ServiceChats _chats;

  /// Whether a room for a group can be made here.
  final bool _makesGroups;

  /// Whether the user has a single account there, signed out ones included.
  final bool Function() _hasOneAccount;

  /// How long a chat may take to come after the bridge has named it, and after
  /// an answer that was lost.
  static const arrival = Duration(seconds: 25);

  static const _mostFound = 50;

  final _running = <String, Future<StartResult>>{};

  /// What may have happened, with what could be known of it.
  final _unsure = <String, _Unsure>{};

  BotProfile? get _profile => switch ((_registry(), _bridge())) {
    (final registry?, final bridge?) => registry.profileOf(bridge),
    _ => null,
  };

  // What can be asked for

  /// All that this bridge could be asked for with [typed]. Asks nobody.
  List<StartWish> wishesFor(String typed) {
    final text = typed.trim();
    final profile = _profile;
    if (profile == null || text.isEmpty || text.contains(_notALine)) {
      return const [];
    }
    final can = profile.abilities;
    final finds =
        can.contains(BridgeAbility.resolveIdentifier) &&
        can.contains(BridgeAbility.createDm);
    final param = profile
        .actions[BridgeAbility.resolveIdentifier]
        ?.params
        .values
        .where((one) => one.kind == ParamKind.person)
        .firstOrNull;
    final accepts = param?.accepts ?? const <PersonKind>{};
    if (isLikeNumber(text)) {
      final number = numberToSend(text);
      return [
        if (number != null && finds && accepts.contains(PersonKind.phone))
          StartWish(StartKind.person, number),
      ];
    }
    if (_looksLikeLink(text)) {
      return [
        if (finds &&
            accepts.contains(PersonKind.link) &&
            (param!.pattern?.matches(text) ?? false))
          StartWish(StartKind.person, text),
        if (can.contains(BridgeAbility.joinByLink) &&
            _fits(profile, BridgeAbility.joinByLink, text))
          StartWish(StartKind.link, text)
        else if (webLink(text) != null &&
            (profile.elsewhere?.matches(text) ?? false))
          StartWish(StartKind.elsewhere, text),
      ];
    }
    final searches =
        can.contains(BridgeAbility.search) &&
        can.contains(BridgeAbility.createDm);
    final isNamed = text.startsWith('@');
    final isUserName =
        finds &&
        accepts.contains(PersonKind.username) &&
        (isNamed || !searches) &&
        _fits(profile, BridgeAbility.resolveIdentifier, text);
    return [
      if (isUserName) StartWish(StartKind.person, text),
      if (searches &&
          !isNamed &&
          !text.contains('://') &&
          text.length > 1 &&
          text.length <= 200)
        StartWish(StartKind.search, text),
    ];
  }

  static final _notALine = RegExp(r'[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

  static bool _looksLikeLink(String text) =>
      !text.contains(RegExp(r'\s')) &&
      (text.contains('://') ||
          RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+/').hasMatch(text));

  static bool _fits(BotProfile profile, String action, String text) {
    final known = profile.actions[action];
    if (known == null) return false;
    try {
      known.command({
        for (final MapEntry(key: name, value: param) in known.params.entries)
          name: param.kind == ParamKind.account ? 'x' : text,
      });
      return true;
    } on ParamException {
      return false;
    }
  }

  /// Whether [user] stands for somebody at this service.
  bool isPerson(String user) => switch ((_registry(), _bridge())) {
    (final registry?, final bridge?) => registry.isGhost(bridge, user),
    _ => false,
  };

  /// The wish for exactly [user], whom this bridge has made. Null if it cannot
  /// look for them. That the ID holds the one of the service is a guess, so only
  /// [user] themself counts as the answer.
  StartWish? wishOf(String user) {
    final profile = _profile;
    if (profile == null || !isPerson(user)) return null;
    final name = partsOfUserId(user)!.name;
    final id = name.substring(name.indexOf('_') + 1);
    return profile.abilities.containsAll(const {
              BridgeAbility.resolveIdentifier,
              BridgeAbility.createDm,
            }) &&
            _fits(profile, BridgeAbility.resolveIdentifier, id)
        ? StartWish(StartKind.person, id, user: user)
        : null;
  }

  /// What a new group needs. Null if none can be made.
  GroupNeeds? get groups =>
      _makesGroups &&
          (_profile?.abilities.contains(BridgeAbility.createGroup) ?? false)
      ? _profile!.actions[BridgeAbility.createGroup]!.group ??
            const GroupNeeds()
      : null;

  /// Whether the bridge says what a link leads to before anybody joins.
  bool canPreview(String link) =>
      _profile != null && _fits(_profile!, 'previewLink', link);

  /// Whether one of several accounts can be meant. Some bots join with the one
  /// they like, and then nothing is sent.
  bool namesAccount(StartKind kind) {
    final action = switch (kind) {
      StartKind.person || StartKind.search => BridgeAbility.createDm,
      StartKind.link => BridgeAbility.joinByLink,
      StartKind.elsewhere => null,
    };
    return _profile?.actions[action]?.params.values.any(
          (param) => param.kind == ParamKind.account,
        ) ??
        false;
  }

  /// The private chat with [user] through [login] that is there already.
  String? chatWith(String user, {LoginId? login}) => _among(
    (chat) => chat.contact == user && (login == null || _isOf(chat, login)),
  )?.id;

  /// Whether [chat] belongs to [login]. Of several accounts another one can be
  /// meant where the bridge does not say so.
  bool _isOf(ServiceChat chat, LoginId login) =>
      chat.login == login.value || chat.login == null && _hasOneAccount();

  List<ServiceChat> get _all => switch (_bridge()) {
    null => const [],
    final bridge => _chats.of(bridge),
  };

  ServiceChat? _among(bool Function(ServiceChat chat) test) =>
      _all.where(test).firstOrNull;

  // Asking

  Future<BridgeConnector> _connector() async {
    final way = await _way();
    if (way == null) throw const BridgeFailure(FailReason.unreachable);
    if (_bridge() == null) throw const BridgeFailure(FailReason.notConfirmed);
    return way;
  }

  T _part<T extends Object>(T? part) =>
      part ?? (throw const BridgeFailure(FailReason.notSupported));

  /// Asks the service, which learns with that whom the user looks for. Empty if
  /// nobody was found.
  Future<List<FoundThere>> find(LoginId login, StartWish wish) async {
    final people = _part((await _connector()).people);
    final found = switch (wish.kind) {
      StartKind.person => [?await people.resolve(login, wish.text)],
      StartKind.search => await people.search(login, wish.text),
      _ => throw const BridgeFailure(FailReason.notSupported),
    };
    final result = <String, FoundThere>{};
    for (final one in found) {
      final user = one.user;
      final isOurs = user != null && isPerson(user);
      if (wish.user != null && user != wish.user) continue;
      // Without a user nobody can be told apart in a list.
      if (!isOurs && wish.kind == StartKind.search) continue;
      result[one.id] ??= FoundThere(
        isOurs ? one : BridgePerson(id: one.id, name: one.name, chat: one.chat),
        isOurs ? _chats.person(user, one.name.value) : null,
      );
      if (result.length == _mostFound) break;
    }
    return List.unmodifiable(result.values);
  }

  /// What [link] leads to. Null if the bridge does not say so.
  Future<BridgeText?> preview(LoginId login, String link) async =>
      _part((await _connector()).links).preview(login, link);

  // Beginning

  /// One wish at a time: a second tap waits for the first.
  Future<StartResult> _once(
    String key, {
    required bool again,
    required _Unsure Function() begin,
    required Future<StartResult> Function(_Unsure before) act,
  }) => _running[key] ??= () async {
    final before = _unsure[key];
    if (before != null) {
      if (await _look(before, Duration.zero) case final chat?) {
        _unsure.remove(key);
        return StartedChat(chat.id, notAdded: before.missingIn(chat));
      }
      if (!again) {
        return before.hasWorked ? const StartedLater() : const StartUnsure();
      }
    }
    final now = begin();
    try {
      final result = await act(now);
      now.hasWorked ? _unsure[key] = now : _unsure.remove(key);
      return result;
    } on BridgeFailure catch (failure) {
      if (!_mayHaveHappened(failure.reason)) rethrow;
      now.chat ??= failure.chat;
      if (await _look(now, arrival) case final chat?) {
        _unsure.remove(key);
        return StartedChat(chat.id, notAdded: now.missingIn(chat));
      }
      _unsure[key] = now;
      return const StartUnsure();
    }
  }().whenComplete(() => unawaited(_running.remove(key)));

  /// Whether something can have come of it all the same. An answer that nobody
  /// understands can be one that says so.
  static bool _mayHaveHappened(FailReason reason) =>
      reason == FailReason.noAnswer ||
      reason == FailReason.notUnderstood ||
      reason == FailReason.lost;

  /// Waits for the chat that [wish] can have made.
  Future<ServiceChat?> _look(_Unsure wish, Duration patience) =>
      _comes(wish.isMadeBy, patience);

  Future<ServiceChat?> _comes(
    bool Function(ServiceChat chat) test,
    Duration patience,
  ) async {
    if (_among(test) case final chat?) return chat;
    if (patience == Duration.zero) return null;
    final came = Completer<ServiceChat?>();
    void look() {
      if (came.isCompleted) return;
      if (_among(test) case final chat?) came.complete(chat);
    }

    final news = _chats.changes.listen((_) => look(), onDone: look);
    final end = Timer(patience, () {
      if (!came.isCompleted) came.complete(null);
    });
    try {
      return await came.future;
    } finally {
      end.cancel();
      unawaited(news.cancel());
    }
  }

  Set<String> get _ids => {for (final chat in _all) chat.id};

  /// The private chat with [person]: the one that is there, or a new one.
  Future<StartResult> startChat(
    LoginId login,
    BridgePerson person, {
    bool again = false,
  }) {
    final user = person.user;
    final before = _ids;
    bool isTheirs(ServiceChat chat) =>
        chat.contact != null &&
        (user == null || chat.contact == user) &&
        (chat.login == null || chat.login == login.value);
    return _once(
      'chat ${login.value} ${person.id}',
      again: again,
      begin: () => _Unsure(
        (chat, _) =>
            user != null &&
            isTheirs(chat) &&
            (_isOf(chat, login) || !before.contains(chat.id)),
      ),
      act: (_) async {
        if (user != null && !isPerson(user)) {
          throw const BridgeFailure(FailReason.wrongInput);
        }
        final there = _among(
          (chat) =>
              isTheirs(chat) &&
              (user != null && _isOf(chat, login) || chat.id == person.chat),
        );
        if (there != null) return StartedChat(there.id);
        final people = _part((await _connector()).people);
        final id = await people.startChat(login, person.id);
        final chat = await _comes(
          (chat) => chat.id == id && isTheirs(chat),
          arrival,
        );
        return chat == null ? const StartedLater() : StartedChat(chat.id);
      },
    );
  }

  /// Joins what [link] leads to. [name] is what [preview] has said.
  Future<StartResult> join(
    LoginId login,
    String link, {
    BridgeText? name,
    bool again = false,
  }) {
    final before = _ids;
    bool isCalled(ServiceChat chat, BridgeText? name) =>
        name != null &&
        !name.isEmpty &&
        !before.contains(chat.id) &&
        chat.contact == null &&
        chat.title == name.value &&
        (chat.login == null || chat.login == login.value);
    return _once(
      'link ${login.value} $link',
      again: again,
      begin: () => _Unsure((chat, _) => isCalled(chat, name)),
      act: (_) async {
        final links = _part((await _connector()).links);
        if (!links.accepts(link)) {
          throw const BridgeFailure(FailReason.wrongInput);
        }
        final said = await links.join(login, link) ?? name;
        // Which chat it is, the bridge does not say. One that only came at the
        // same time is not taken for it.
        final chat = await _comes((chat) => isCalled(chat, said), arrival);
        return chat == null ? const StartedLater() : StartedChat(chat.id);
      },
    );
  }

  /// Makes a group with exactly [people], who are users of this bridge.
  Future<StartResult> createGroup(
    LoginId login,
    Set<String> people, {
    String? name,
    bool again = false,
  }) {
    final before = _ids;
    final title = name?.trim() ?? '';
    final sorted = [...people]..sort();
    return _once(
      'group ${login.value} ${sorted.join(' ')} $title',
      again: again,
      begin: () => _Unsure(
        (chat, id) =>
            chat.id == id ||
            id == null &&
                title.isNotEmpty &&
                !before.contains(chat.id) &&
                chat.contact == null &&
                chat.title == title &&
                chat.people.isNotEmpty &&
                chat.people.every(people.contains),
        people: people,
      ),
      act: (wish) async {
        final groups = _part((await _connector()).groups);
        if (!people.every(isPerson)) {
          throw const BridgeFailure(FailReason.wrongInput);
        }
        checkGroup(groups.needs, people, title, bot: _bridge()?.bot ?? '');
        // After a restart nobody remembers that it may have been made.
        final there = _among(
          (chat) =>
              title.isNotEmpty &&
              chat.contact == null &&
              chat.title == title &&
              (chat.login == null || chat.login == login.value) &&
              chat.people.length == people.length &&
              chat.people.containsAll(people),
        );
        if (there != null && !again) return StartedChat(there.id);
        final made = await groups.create(
          login,
          sorted,
          name: title.isEmpty ? null : title,
        );
        final notAdded = made.notAdded.intersection(people);
        final chat = await _comes(
          (chat) => chat.id == made.chat && chat.people.isNotEmpty,
          arrival,
        );
        if (chat == null) {
          // The same once more would be a second group.
          wish
            ..chat = made.chat
            ..hasWorked = true;
          return StartedLater(notAdded: notAdded);
        }
        return StartedChat(
          chat.id,
          notAdded: {...notAdded, ...wish.missingIn(chat)},
        );
      },
    );
  }
}

/// A wish of which nobody knows what came of it.
final class _Unsure {
  _Unsure(this._test, {this.people = const {}});

  final bool Function(ServiceChat chat, String? id) _test;
  final Set<String> people;

  /// The room in which it may have happened, if one was made for it.
  String? chat;

  /// Whether the bridge has said that it has happened.
  var hasWorked = false;

  bool isMadeBy(ServiceChat other) => _test(other, chat);

  Set<String> missingIn(ServiceChat chat) =>
      chat.people.isEmpty ? const {} : people.difference(chat.people);
}
