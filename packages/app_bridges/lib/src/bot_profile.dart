// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bridge_text.dart';
import 'call_words.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'message_words.dart';
import 'room_words.dart';
import 'safe_pattern.dart';
import 'sign_in.dart';
import 'web_page.dart';

/// What a reply means.
enum ReplyKind {
  done,
  fail,
  retry,
  ask,
  qr,
  code,
  emoji,
  web,
  items,
  note,
  aside,
  unsupported,
}

/// One kind of sentence of a bot and what it means.
final class ReplyRule {
  const ReplyRule({
    required this.when,
    required this.then,
    this.isImage = false,
    this.each,
    this.reason,
    this.state,
  });

  /// Has to describe the whole message.
  final SafePattern when;
  final ReplyKind then;

  /// Whether it is about a picture instead of a text.
  final bool isImage;

  /// Describes one line of a list, or one of the options of a question.
  final SafePattern? each;
  final FailReason? reason;

  /// The state of listed accounts, where the bot does not name one.
  final String? state;
}

enum ParamKind {
  account,
  flow,
  id,
  phone,
  username,
  person,
  link,
  text,
  secret,
}

/// What names a person at a service.
enum PersonKind { phone, username, link, id }

/// A gap in a command.
final class CommandParam {
  const CommandParam({
    required this.kind,
    this.pattern,
    this.accepts = const {},
    this.web,
  });

  final ParamKind kind;
  final SafePattern? pattern;

  /// For a person: what the service can look for.
  final Set<PersonKind> accepts;

  /// The page of the profile that yields this value before the command is sent.
  final String? web;
}

enum CommandPlace {
  /// The chat with the bot.
  bot,

  /// A new room with the people in it, which becomes the chat of the group.
  newRoom,
}

/// A command and the answers that belong to it alone.
final class BotAction {
  const BotAction({
    required this.name,
    required this.send,
    this.place = CommandPlace.bot,
    this.params = const {},
    this.timeout = const Duration(seconds: 30),
    this.replies = const [],
    this.group,
  });

  final String name;

  /// The command, with `{name}` for each of [params].
  final String send;
  final CommandPlace place;
  final Map<String, CommandParam> params;
  final Duration timeout;
  final List<ReplyRule> replies;

  /// For creating a group: what the service asks of it.
  final GroupNeeds? group;
}

/// A way to sign in that the profile knows more about than the bot tells.
final class BotLogin {
  const BotLogin({
    required this.flow,
    required this.kind,
    this.isRecommended = false,
    this.isForExperts = false,
    this.isWithoutWindow = false,
    this.action,
  });

  /// What the bot calls this way.
  final String flow;
  final SignInKind kind;
  final bool isRecommended;
  final bool isForExperts;

  /// See [SignInMethod.isWithoutWindow].
  final bool isWithoutWindow;

  /// Its own command. Null where the general one fits.
  final BotAction? action;
}

/// By what a bot of this kind can be recognised. Hints, never a proof.
final class BotSigns {
  const BotSigns({
    this.bots = const {},
    this.protocols = const {},
    this.programs = const {},
    this.called = const {},
    this.welcome,
    this.ghosts,
  });

  /// Usual names of the bot on a server, without `@` and server.
  final Set<String> bots;

  /// How the bridge names its service in the rooms it makes.
  final Set<String> protocols;

  /// How the program names itself when asked for its version.
  final Set<String> programs;

  /// How the greeting names the service.
  final Set<String> called;

  /// Describes the whole greeting; its part `service` names the service.
  final SafePattern? welcome;

  /// Describes the names of the users that stand for people of the service.
  final SafePattern? ghosts;
}

/// How a bridge calls the people of its service, see `PersonNames`.
final class PeopleRules {
  const PeopleRules({
    this.ids,
    this.endings = const {},
    this.nameless,
    this.topic,
  });

  /// Describes the first part of the Matrix ID of one of them. Its part `phone`
  /// is a telephone number with the country code, without a sign, and
  /// `username` what people at the service call a user name. A part that is only
  /// perhaps such a thing must not be named.
  final SafePattern? ids;

  /// What the program puts behind every name, such as "(WA)".
  final Set<String> endings;

  /// Describes what it says of somebody without a name.
  final SafePattern? nameless;

  /// Describes the topic that the bot gives a private chat. Its part `phone` is
  /// the telephone number of the person there, as in [ids].
  final SafePattern? topic;
}

enum RiskLevel { low, normal, raised, high }

/// All that is known about one kind of bot. Data from a file, no code.
final class BotProfile {
  const BotProfile({
    required this.id,
    required this.service,
    required this.serviceName,
    required this.signs,
    required this.prefix,
    required this.prefixPattern,
    required this.reserved,
    required this.logins,
    required this.actions,
    required this.replies,
    required this.fields,
    required this.states,
    required this.web,
    required this.risk,
    this.people = const PeopleRules(),
    this.helps = const {},
    this.errors = const {},
    this.isAlonePrivate = false,
    this.chats,
    this.delivery,
    this.calls = const [],
    this.elsewhere,
    this.isAdded = false,
  });

  final String id;

  /// Null for a profile that fits several services.
  final ServiceId? service;
  final String? serviceName;
  final BotSigns signs;

  /// The usual word in front of every command.
  final String prefix;

  /// Finds the actual one in the help of the bot, as its part `prefix`.
  final SafePattern? prefixPattern;

  /// First words, in lower case, that the bot takes as a command even while it
  /// waits for an answer.
  final Set<String> reserved;
  final List<BotLogin> logins;
  final Map<String, BotAction> actions;

  /// Tried in this order after those of the action; the first that fits counts.
  final List<ReplyRule> replies;
  final Map<String, FieldKind> fields;
  final Map<String, LoginState> states;
  final Map<String, WebPage> web;
  final RiskLevel risk;
  final PeopleRules people;

  /// What helps, by the code that the bridge gives beside the state of an
  /// account, or by what it says that the user should do.
  final Map<String, LoginHelp> helps;

  /// Why a sign-in failed, by the code of the program.
  final Map<String, FailReason> errors;

  /// Whether a room is a chat with one person if somebody of the service is
  /// alone with the user there. Only for a program that marks its rooms and
  /// does not say which of them are such chats.
  final bool isAlonePrivate;

  /// What can be done in the chats of the service, where its bridge does not say
  /// so itself. Null if nothing is known.
  final KnownChats? chats;

  /// How the bot says that a message did not get through. Null if that is not
  /// known.
  final DeliveryRules? delivery;

  /// How the program says that there is or was a call. The first that fits
  /// counts.
  final List<CallRule> calls;

  /// Describes the links of the service that only its own app can follow.
  final SafePattern? elsewhere;

  /// Whether the user added it. It can name any service, also one of the app,
  /// so whoever offers it has to say that it did not come with the app.
  final bool isAdded;

  /// What this bot offers beyond signing in.
  Set<String> get abilities => _abilities.intersection({...actions.keys});

  static const _abilities = {
    BridgeAbility.search,
    BridgeAbility.resolveIdentifier,
    BridgeAbility.createDm,
    BridgeAbility.createGroup,
    BridgeAbility.joinByLink,
    BridgeAbility.communities,
  };

  /// The ways to sign in that a bridge offers, by its name for each and its
  /// text about it, the best one first.
  List<SignInMethod> methodsFor(Map<String, BridgeText?> offered) {
    final known = {for (final login in logins) login.flow: login};
    int rank(SignInMethod method) => method.isRecommended
        ? 0
        : method.isForExperts
        ? 2
        : 1;
    final methods = [
      for (final MapEntry(key: flow, value: text) in offered.entries)
        SignInMethod(
          id: flow,
          kind: known[flow]?.kind ?? SignInKind.other,
          isRecommended: known[flow]?.isRecommended ?? false,
          isForExperts: known[flow]?.isForExperts ?? false,
          isWithoutWindow: known[flow]?.isWithoutWindow ?? false,
          text: text,
        ),
    ];
    return [
      for (var i = 0; i < 3; i++) ...methods.where((way) => rank(way) == i),
    ];
  }

  /// The way to sign in on a page of the service that comes first, by the name
  /// that the bot gives it, with that page. Null where another way does, or
  /// where nobody can tell which page belongs to it.
  (String, WebPage)? get recommendedPage {
    for (final login in logins) {
      if (login.kind != SignInKind.web || !login.isRecommended) continue;
      if (pageOf(login.flow) case final page?) return (login.flow, page);
    }
    return null;
  }

  /// The page to which the way [flow] leads. Null if it leads to none, or if
  /// nobody can tell which one it is.
  WebPage? pageOf(String flow) =>
      logins.any((one) => one.flow == flow && one.kind == SignInKind.web)
      ? web[flow] ?? (web.length == 1 ? web.values.single : null)
      : null;

  /// Whether a way to sign in is known here.
  bool get hasWayHere => logins.isNotEmpty;

  LoginState stateOf(String? word) => states[word] ?? LoginState.unknown;

  /// What helps in [state]. The [code] says most. What the bridge wants the
  /// user to do, its [action], comes second: some write "sign in" beside every
  /// account that does not work.
  LoginHelp helpIn(LoginState state, {String? code, String? action}) =>
      switch (state) {
        LoginState.connected ||
        LoginState.connecting ||
        LoginState.importing => state.help,
        _ => helps[code] ?? helps[action] ?? state.help,
      };

  /// The word in front of commands that [help] of the bot names, or null.
  String? prefixIn(String help) {
    final found = prefixPattern?.read(help)?['prefix'];
    return found != null && isPrefix(found) ? found : null;
  }

  /// Whether [localpart] is the name of a user that stands for somebody.
  bool isGhost(String localpart) => signs.ghosts?.matches(localpart) ?? false;
}

final _prefix = RegExp(r'^[!-~]{1,24}$');

bool isPrefix(String text) => _prefix.hasMatch(text);
