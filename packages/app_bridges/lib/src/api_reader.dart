// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'account_list.dart';
import 'bot_profile.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'reply_reader.dart' show isPlainId;
import 'safe_pattern.dart';
import 'sign_in.dart';
import 'telephone_number.dart' show numberToSend;
import 'web_page.dart';

typedef Json = Map<String, Object?>;

/// The bridge has refused something, in its own words.
final class ApiRefusal implements Exception {
  const ApiRefusal(this.status, {this.code, this.kind, this.known, this.text});

  final int status;

  /// `M_NOT_FOUND` and the like.
  final String? code;

  /// Who or what is to blame for the end of a sign-in, since v4.
  final String? kind;

  /// What the profile says about [code].
  final FailReason? known;
  final BridgeText? text;

  bool get isUnknownCall => code == 'M_UNRECOGNIZED';

  /// Whether the bridge does not take the token.
  bool get isAboutToken =>
      status == 401 && (code == 'M_UNKNOWN_TOKEN' || code == 'M_MISSING_TOKEN');

  /// Whether the bridge does not know this sign-in, or not any more.
  bool get isLostSignIn =>
      code == 'M_NOT_FOUND' ||
      code == 'FI.MAU.BRIDGE.LOGIN_LOST' ||
      code == 'FI.MAU.BRIDGE.LOGIN_ALREADY_FINISHED';

  FailReason get reason => known ?? _general;

  FailReason get _general => switch (code) {
    'M_NOT_FOUND' => FailReason.notFound,
    'M_FORBIDDEN' when kind != 'user_account' => FailReason.notAllowed,
    'M_UNRECOGNIZED' ||
    'FI.MAU.BRIDGE.MISSING_CLIENT_CAPABILITY' ||
    'COM.BEEPER.WEBAUTHN_UNSUPPORTED' => FailReason.notSupported,
    'M_INVALID_PARAM' => FailReason.wrongInput,
    'M_LIMIT_EXCEEDED' => FailReason.limitedByService,
    'M_BAD_STATE' => FailReason.notUnderstood,
    'FI.MAU.NOT_LOGGED_IN' => FailReason.notSignedIn,
    'FI.MAU.BRIDGE.CANNOT_MESSAGE_USER' => FailReason.declined,
    'FI.MAU.BRIDGE.TOO_MANY_LOGINS' => FailReason.tooManyAccounts,
    'FI.MAU.BRIDGE.LOGIN_CANCELLED' => FailReason.cancelled,
    'FI.MAU.BRIDGE.LOGIN_TIMED_OUT' => FailReason.expired,
    'FI.MAU.BRIDGE.LOGIN_LOST' => FailReason.lost,
    'FI.MAU.BRIDGE.NO_PENDING_CHALLENGE' => FailReason.notFound,
    _ => switch (kind) {
      'user_input' => FailReason.wrongInput,
      'user_account' => FailReason.finishInApp,
      'abandoned' => FailReason.expired,
      'remote_limit' => FailReason.limitedByService,
      'unsupported' => FailReason.notSupported,
      _ => switch (status) {
        401 || 403 => FailReason.notAllowed,
        429 => FailReason.limitedByService,
        _ => FailReason.bridgeError,
      },
    },
  };

  @override
  String toString() => 'ApiRefusal($status)';
}

/// What the bridge says about itself and about this user.
final class ApiSelf {
  const ApiSelf({
    required this.bot,
    required this.networks,
    required this.flows,
    required this.accounts,
    this.managementChat,
  });

  final String bot;

  /// How the program names its service.
  final Set<String> networks;
  final Map<String, BridgeText?> flows;
  final AccountList accounts;
  final String? managementChat;
}

/// What the bridge offers beyond signing in.
final class ApiOffer {
  const ApiOffer({this.actions = const {}, this.groupType, this.groupNeeds});

  final Set<String> actions;

  /// The kind of group that is made, as the bridge calls it.
  final String? groupType;
  final GroupNeeds? groupNeeds;
}

/// One step of a sign-in as the bridge has sent it.
final class ApiStep {
  const ApiStep({
    required this.signIn,
    required this.name,
    required this.turn,
    required this.type,
    required this.content,
    this.canGoBack = false,
    this.instructions,
  });

  /// The bridge's ID of the whole sign-in.
  final String signIn;

  /// The same for this question in every sign-in.
  final String name;

  /// New for each step, so that the bridge takes a repeated answer only once.
  /// Null if the bridge has none.
  final String? turn;

  /// How the bridge calls this kind of step.
  final String type;
  final ApiStepContent content;

  /// Whether the bridge can return from here to the step before.
  final bool canGoBack;
  final BridgeText? instructions;
}

sealed class ApiStepContent {
  const ApiStepContent();
}

final class ApiAsks extends ApiStepContent {
  const ApiAsks(this.fields, this.pictures);
  final List<SignInField> fields;
  final List<SignInPicture> pictures;
}

final class ApiShows extends ApiStepContent {
  const ApiShows(this.kind, this.data);
  final ShowKind kind;
  final Secret data;
}

/// Waits for something that happens elsewhere.
final class ApiWaits extends ApiStepContent {
  const ApiWaits();
}

final class ApiWeb extends ApiStepContent {
  const ApiWeb(this.page);
  final WebPage page;
}

final class ApiPasskey extends ApiStepContent {
  const ApiPasskey({
    required this.origin,
    required this.relyingParty,
    required this.options,
    required this.needsReview,
  });
  final Uri origin;
  final String relyingParty;
  final Secret options;
  final bool needsReview;
}

/// The bridge says that it has worked, with this account.
final class ApiClaim extends ApiStepContent {
  const ApiClaim(this.login);
  final LoginId? login;
}

/// Something that this version cannot do, or that is not allowed.
final class ApiCannot extends ApiStepContent {
  const ApiCannot(this.reason);
  final FailReason reason;
}

/// Reads what the API of a bridge answers. Everything in it is untrusted:
/// limited in length and number, and null or left out if it is not understood.
final class ApiReader {
  const ApiReader(
    this.profile, {
    required this.server,
    required this.clean,
    required this.cleanName,
    required this.hasPasskeys,
  });

  final BotProfile profile;

  /// That of the bot, on which its people have their Matrix IDs too.
  final String server;

  /// Covers what the user has entered, wherever a bridge repeats it.
  final String Function(String text) clean;

  /// The same for the names of accounts and people.
  final String Function(String text) cleanName;

  /// Whether the app can ask the system for a passkey on this device.
  final bool hasPasskeys;

  static const _maxLogins = 200;
  static const _maxFlows = 50;
  static const _maxFields = 30;
  static const _maxOptions = 500;
  static const _maxPeople = 20000;
  static const _maxIdentifiers = 20;
  static const _maxNumbers = 3;
  static const _maxPictures = 4;
  static const _maxScript = 256 * 1024;

  /// What stands in [body], or null if it is no JSON object.
  static Json? object(String body) {
    try {
      final json = jsonDecode(body);
      return json is Json ? json : null;
    } on Exception {
      return null;
    }
  }

  ApiRefusal refusal(int status, Json? json) => ApiRefusal(
    status,
    code: _short(json?['errcode']),
    kind: _short(json?['com.beeper.login_error_kind']),
    known: profile.errors[_short(json?['errcode'])],
    text: _text(json?['error']),
  );

  ApiSelf? self(Json json) {
    final bot = json['bridge_bot'];
    if (bot is! String) return null;
    final network = _map(json['network']);
    return ApiSelf(
      bot: bot,
      networks: {
        ?_short(network?['network_id']),
        ?_short(network?['beeper_bridge_type']),
      },
      flows: _flows(json['login_flows']),
      accounts: _accounts(json['logins']),
      managementChat: _room(json['management_room']),
    );
  }

  Map<String, BridgeText?> _flows(Object? list) => {
    for (final flow in _maps(list, _maxFlows))
      if (_id(flow['id']) case final id?)
        if (_canRun(flow['required_client_capabilities']))
          id: _text(flow['description']) ?? _text(flow['name']),
  };

  /// Whether the app has all abilities that a way to sign in names as needed.
  bool _canRun(Object? needed) =>
      needed is! List ||
      needed.every((ability) => ability == 'webauthn' && hasPasskeys);

  AccountList _accounts(Object? list) {
    // Without any the older ones write null.
    if (list != null && list is! List) {
      return const AccountList([], isComplete: false);
    }
    final all = list as List? ?? const [];
    final logins = <LoginId, BridgeLogin>{};
    var isComplete = all.length <= _maxLogins;
    for (final login in all.take(_maxLogins)) {
      final id = login is Json ? _id(login['id']) : null;
      if (id == null || logins.containsKey(LoginId(id))) {
        isComplete = false;
        continue;
      }
      login as Json;
      final about = _map(login['state']);
      final state = profile.stateOf(
        _short(about?['state_event'] ?? login['state_event']),
      );
      logins[LoginId(id)] = BridgeLogin(
        id: LoginId(id),
        name: _name(login['name']) ?? BridgeText(''),
        state: state,
        help: profile.helpIn(
          state,
          code: _short(about?['error']),
          action: _short(about?['user_action']),
        ),
      );
    }
    return AccountList([...logins.values], isComplete: isComplete);
  }

  ApiOffer offer(Json json) {
    final people = _map(json['resolve_identifier']) ?? const {};
    bool can(String name) => people[name] == true;
    final groups = _map(json['group_creation']) ?? const {};
    // A bridge can have several kinds; "group" is the plain one.
    final types = [
      for (final name in {'group', ...groups.keys})
        if (_id(name) != null)
          if (_map(groups[name]) case final type? when _canCreate(type))
            (name, type),
    ];
    final (String, Json)? group = types.firstOrNull;
    return ApiOffer(
      actions: {
        if (can('contact_list')) BridgeAbility.contacts,
        if (can('search')) BridgeAbility.search,
        if (can('lookup_phone') ||
            can('lookup_email') ||
            can('lookup_username') ||
            can('any_phone'))
          BridgeAbility.resolveIdentifier,
        if (can('create_dm')) BridgeAbility.createDm,
        if (group != null) BridgeAbility.createGroup,
      },
      groupType: group?.$1,
      groupNeeds: group == null ? null : _needs(group.$2),
    );
  }

  /// Whether a group of this kind needs nothing that the app cannot give.
  static bool _canCreate(Json type) => const [
    'username',
    'avatar',
    'topic',
    'disappear',
    'parent',
  ].every((field) => _map(type[field])?['required'] != true);

  static GroupNeeds _needs(Json type) {
    final name = _map(type['name']) ?? const {};
    final people = _map(type['participants']) ?? const {};
    final min = _number(people['min_length']);
    return GroupNeeds(
      minPeople: min == null || min < 1 ? 1 : min,
      name: name['required'] == true
          ? GroupName.required
          : name['allowed'] == true
          ? GroupName.optional
          : GroupName.none,
      maxName: _number(name['max_length']),
    );
  }

  /// The people in [list], without those that were not understood.
  List<BridgePerson> people(Object? list) => [
    for (final json in _maps(list, _maxPeople)) ?person(json),
  ];

  BridgePerson? person(Json json) {
    final id = _id(json['id']);
    if (id == null) return null;
    final others = json['identifiers'];
    final other = others is List ? others.firstOrNull : null;
    return BridgePerson(
      id: id,
      name: _name(json['name']) ?? _name(other) ?? BridgeText(id),
      user: _person(json['mxid']),
      chat: _room(json['dm_room_mxid']),
      numbers: _numbers(others),
    );
  }

  /// Of what a bridge knows somebody by only the telephone numbers with their
  /// country. The framework writes each as an address, such as
  /// `tel:+4915550100200`, beside those of mail and user names.
  static List<String> _numbers(Object? list) {
    if (list is! List) return const [];
    final numbers = <String>{
      for (final one in list.take(_maxIdentifiers))
        if (one is String && one.length <= 40 && one.startsWith('tel:+'))
          ?numberToSend(one.substring('tel:'.length)),
    };
    return List.unmodifiable(numbers.take(_maxNumbers));
  }

  CreatedGroup? group(Json json) {
    final chat = _room(json['mxid']);
    if (chat == null) return null;
    final failed = _map(json['failed_participants']) ?? const {};
    return CreatedGroup(
      chat,
      notAdded: {
        for (final MapEntry(:key, :value) in failed.entries.take(_maxOptions))
          _person(_map(value)?['user_mxid']) ?? BridgeText(key, max: 200).value,
      },
    );
  }

  // Sign-in

  /// The ID of the sign-in alone, for ending one whose step nobody understands.
  static String? signInOf(Json json) => _id(json['login_id']);

  ApiStep? step(Json json) {
    final signIn = signInOf(json);
    final name = _id(json['step_id']);
    final type = _short(json['type']);
    if (signIn == null || name == null || type == null) return null;
    final part = _map(json[type]);
    final content = switch (type) {
      'user_input' when part != null => _asks(part),
      'display_and_wait' when part != null => _shows(part),
      'cookies' when part != null => _web(part),
      'webauthn' when part != null => _passkey(part),
      'complete' => ApiClaim(switch (_id(part?['user_login_id'])) {
        final id? => LoginId(id),
        null => null,
      }),
      'user_input' || 'display_and_wait' || 'cookies' || 'webauthn' => null,
      _ => const ApiCannot(FailReason.notSupported),
    };
    if (content == null) return null;
    return ApiStep(
      signIn: signIn,
      name: name,
      turn: _id(json['txn_id']),
      type: type,
      content: content,
      canGoBack:
          (type == 'user_input' || type == 'display_and_wait') &&
          part?['can_cancel'] == true,
      instructions: _text(json['instructions']),
    );
  }

  ApiStepContent? _asks(Json part) {
    final list = part['fields'];
    if (list is! List || list.isEmpty || list.length > _maxFields) return null;
    final fields = <SignInField>[];
    for (final json in list) {
      final field = json is Json ? _field(json) : null;
      if (field == null || fields.any((other) => other.id == field.id)) {
        return null;
      }
      fields.add(field);
    }
    final pictures = <SignInPicture>[];
    final attached = part['attachments'];
    for (final json in _maps(attached, _maxPictures)) {
      if (_picture(json) case final picture?) pictures.add(picture);
    }
    // Something that belongs to the question and cannot be shown.
    if (attached is List && attached.length > pictures.length) {
      return const ApiCannot(FailReason.captcha);
    }
    return ApiAsks(fields, pictures);
  }

  SignInField? _field(Json json) {
    final id = _id(json['id']);
    if (id == null) return null;
    final label = _text(json['name'], max: 200) ?? BridgeText(id);
    final kind = switch (json['type']) {
      'username' => FieldKind.username,
      'password' => FieldKind.password,
      'phone_number' => FieldKind.phone,
      'email' => FieldKind.email,
      '2fa_code' => FieldKind.code,
      'token' => FieldKind.token,
      'select' => FieldKind.choice,
      'url' || 'domain' || 'captcha_code' => FieldKind.text,
      _ => profile.fields[label.value] ?? FieldKind.unknown,
    };
    final options = _options(json['options']);
    if (options == null || kind == FieldKind.choice && options.isEmpty) {
      return null;
    }
    return SignInField(
      id: id,
      kind: kind,
      label: label,
      hint: _text(json['description']),
      isOptional: json['optional'] == true,
      options: options,
      initial: _initial(json['default_value']),
      // A pattern that cannot run is left to the bridge, which checks as well.
      pattern: options.isEmpty ? _pattern(json['pattern']) : null,
    );
  }

  /// Only if nothing of it had to be covered or cut: it would be sent like that.
  BridgeText? _initial(Object? json) {
    final text = _text(json, max: 500);
    return text?.value == json ? text : null;
  }

  /// v3 has values only, v4 a label for each. Null if one is not understood:
  /// without it the choice would be another.
  List<FieldOption>? _options(Object? list) {
    if (list == null) return const [];
    if (list is! List || list.length > _maxOptions) return null;
    final options = <FieldOption>[];
    for (final json in list) {
      final value = json is Json ? json['value'] : json;
      if (value is! String || value.isEmpty || value.length > 500) return null;
      final label = json is Json ? _text(json['label'], max: 200) : null;
      options.add(
        FieldOption(value, label ?? _text(value, max: 200) ?? BridgeText('')),
      );
    }
    return options;
  }

  static SignInPicture? _picture(Json json) {
    final type = _map(json['info'])?['mimetype'];
    final content = json['content'];
    const known = {'image/png', 'image/jpeg', 'image/gif', 'image/webp'};
    if (type is! String || !known.contains(type) || content is! String) {
      return null;
    }
    try {
      final bytes = base64Decode(content);
      return bytes.isEmpty || bytes.length > 1024 * 1024
          ? null
          : SignInPicture(bytes, type: type);
    } on FormatException {
      return null;
    }
  }

  ApiStepContent? _shows(Json part) {
    final type = part['type'];
    if (type == 'nothing') return const ApiWaits();
    final (kind, max) = switch (type) {
      'qr' => (ShowKind.qr, 4096),
      'code' => (ShowKind.code, 200),
      'emoji' => (ShowKind.emoji, 100),
      _ => (null, 0),
    };
    if (kind == null) return const ApiCannot(FailReason.notSupported);
    final data = part['data'];
    if (data is! String || data.isEmpty || data.length > max) return null;
    if (kind != ShowKind.qr && !isVisibleLine(data.replaceAll('\u200D', ''))) {
      return null;
    }
    return ApiShows(kind, Secret(data));
  }

  /// The domains of the one page in the profile to which [host] belongs. Null
  /// if the profile has no such page.
  Set<String>? _limitFor(String host) {
    for (final page in profile.web.values) {
      if (page.domains.any((domain) => isWithin(host, domain))) {
        return page.domains;
      }
    }
    return null;
  }

  /// Whether nothing is known about this service, so that the user has to look
  /// at the page first.
  bool get _hasNoLimit => profile.service == null;

  ApiStepContent? _web(Json part) {
    final url = part['url'];
    final host = url is String ? secureHost(url) : null;
    final fields = part['fields'];
    if (host == null || fields is! List || fields.length > _maxFields) {
      return const ApiCannot(FailReason.notSupported);
    }
    final cookies = _cookies(part['initial_cookies']);
    if (cookies == null) return null;
    final domains = _hasNoLimit
        ? _namedDomains(host, fields, cookies)
        : _limitFor(host);
    bool isAllowed(String domain) =>
        domains!.any((own) => isWithin(domain, own));
    if (domains == null ||
        !cookies.every((cookie) => isAllowed(cookie.domain))) {
      return const ApiCannot(FailReason.notSupported);
    }
    final scripts = _scripts(part);
    if (scripts == null) return const ApiCannot(FailReason.notSupported);
    final values = <WebValue>[];
    for (final json in fields) {
      final id = json is Json ? _id(json['id']) : null;
      if (id == null || values.any((other) => other.id == id)) return null;
      final value = _value(id, json as Json, isAllowed);
      // A script can bring what has no place.
      if (!value.isOptional &&
          value.places.isEmpty &&
          scripts.collect == null) {
        return const ApiCannot(FailReason.notSupported);
      }
      values.add(value);
    }
    final finishedAt = part['wait_for_url_pattern'];
    final pattern = _pattern(finishedAt);
    if (finishedAt is String && finishedAt.isNotEmpty && pattern == null) {
      return const ApiCannot(FailReason.notSupported);
    }
    final hints = part['user_agent_hints'];
    bool isHinted(String hint) => hints is List && hints.contains(hint);
    final userAgent = part['user_agent'];
    return ApiWeb(
      WebPage(
        start: Uri.parse(url! as String),
        domains: domains,
        values: values,
        finishedAt: pattern,
        asDesktop: isHinted('desktop'),
        asItself: isHinted('native'),
        userAgent: userAgent is String && _headerLine.hasMatch(userAgent)
            ? userAgent
            : null,
        cookies: cookies,
        scripts: scripts.atStart == null && scripts.collect == null
            ? null
            : scripts,
        isBackground: part['hidden'] == true,
        needsReview: _hasNoLimit,
      ),
    );
  }

  static final _headerLine = RegExp(r'^[ -~]{1,500}$');

  /// All that the bridge names itself, for showing it.
  static Set<String> _namedDomains(
    String host,
    List<Object?> fields,
    List<WebCookie> cookies,
  ) => {
    host,
    for (final field in fields)
      if (field is Json)
        for (final source in _maps(field['sources'], _maxFields))
          ?_domain(source['cookie_domain']),
    for (final cookie in cookies) cookie.domain,
  };

  static String? _domain(Object? text) {
    if (text is! String) return null;
    final domain = text.startsWith('.') ? text.substring(1) : text;
    return isDomain(domain) ? domain : null;
  }

  static final _cookieName = RegExp(r"^[!#$%&'*+.^_`|~0-9A-Za-z-]{1,200}$");
  static final _cookieValue = RegExp(r'^[ -:<-~]{0,8192}$');
  static final _cookiePath = RegExp(r'^/[!-:<-~]{0,500}$');

  static List<WebCookie>? _cookies(Object? list) {
    if (list == null) return const [];
    if (list is! List || list.length > 100) return null;
    final cookies = <WebCookie>[];
    for (final json in list) {
      if (json is! Json) return null;
      final name = json['name'];
      final value = json['value'];
      final domain = _domain(json['domain']);
      final path = json['path'] ?? '/';
      if (name is! String ||
          !_cookieName.hasMatch(name) ||
          value is! String ||
          !_cookieValue.hasMatch(value) ||
          domain == null ||
          path is! String ||
          !_cookiePath.hasMatch(path)) {
        return null;
      }
      cookies.add(
        WebCookie(
          name: name,
          value: Secret(value),
          domain: domain,
          path: path,
          isHttpOnly: json['http_only'] == true,
        ),
      );
    }
    return cookies;
  }

  /// Null if one is needed that is not there or too long.
  static WebScripts? _scripts(Json part) {
    String? read(String name) => switch (part[name]) {
      final String script when script.trim().isNotEmpty => script,
      _ => null,
    };
    final atStart = read('init_js');
    final collect = read('extract_js');
    final isNeeded = part['js_required'] == true;
    if ((atStart?.length ?? 0) > _maxScript ||
        (collect?.length ?? 0) > _maxScript ||
        isNeeded && collect == null) {
      return null;
    }
    return WebScripts(atStart: atStart, collect: collect, isNeeded: isNeeded);
  }

  WebValue _value(String id, Json json, bool Function(String) isAllowed) =>
      WebValue(
        id: id,
        places: [
          for (final source in _maps(json['sources'], _maxFields))
            ?_place(source, isAllowed),
        ],
        pattern: _pattern(json['pattern']),
        isOptional: json['required'] != true,
      );

  /// Null for a place that is not allowed or that nobody can look into.
  static WebPlace? _place(Json json, bool Function(String) isAllowed) {
    final name = json['name'];
    if (name is! String || name.length > 200) return null;
    final small = name.toLowerCase();
    final source = switch (json['type']) {
      'cookie' => WebSource.cookie,
      'local_storage' => WebSource.storage,
      'request_header' when small == 'cookie' => WebSource.cookieHeader,
      'request_header' when small == 'user-agent' => WebSource.userAgent,
      'request_header' => WebSource.header,
      'request_body' => WebSource.requestBody,
      'redirect_url' => WebSource.redirectUrl,
      'special' => WebSource.special,
      _ => null,
    };
    if (source == null) return null;
    if (name.isEmpty && source != WebSource.redirectUrl) return null;
    final domain = _domain(json['cookie_domain']);
    final hasDomain = (json['cookie_domain'] ?? '') != '';
    if (hasDomain && (domain == null || !isAllowed(domain))) return null;
    final address = json['request_url_regex'];
    final url = _pattern(address);
    if (address is String && address.isNotEmpty && url == null) return null;
    return WebPlace(source: source, key: name, domain: domain, url: url);
  }

  ApiStepContent? _passkey(Json part) {
    final url = part['url'];
    final options = _map(part['publicKey']);
    final host = url is String ? secureHost(url) : null;
    if (host == null || options == null || !_isShallow(options)) return null;
    final party = options['rpId'] ?? host;
    if (party is! String || !isDomain(party) || !isWithin(host, party)) {
      return const ApiCannot(FailReason.notSupported);
    }
    if (!hasPasskeys || !_hasNoLimit && _limitFor(host) == null) {
      return const ApiCannot(FailReason.notSupported);
    }
    return ApiPasskey(
      origin: Uri.parse(url! as String),
      relyingParty: party,
      options: Secret(jsonEncode(options)),
      needsReview: _hasNoLimit,
    );
  }

  // Small things

  /// Whether [json] can be written again. Reading has no limit, writing would
  /// run out of stack.
  static bool _isShallow(Object? json, [int depth = 0]) => switch (json) {
    Json(:final values) =>
      depth < 20 && values.every((one) => _isShallow(one, depth + 1)),
    List<Object?>() =>
      depth < 20 && json.every((one) => _isShallow(one, depth + 1)),
    _ => true,
  };

  /// Bridges look for their pattern anywhere in the text.
  static SafePattern? _pattern(Object? source) {
    if (source is! String || source.isEmpty) return null;
    try {
      // Alone first, or a bracket too many could leave those around it.
      SafePattern(source);
      return SafePattern('(?s:.*?)(?:$source)(?s:.*)');
    } on FormatException {
      return null;
    }
  }

  BridgeText? _name(Object? json) => _text(json, max: 200, isName: true);

  /// A text, or since v4 one with a key for its translation.
  BridgeText? _text(Object? json, {int max = 2000, bool isName = false}) {
    final text = json is Json ? json['text'] : json;
    if (text is! String) return null;
    // Longer ones are not searched for entries, so nothing of them is shown.
    if (text.length > 64 * 1024) return null;
    final result = BridgeText(
      (isName ? cleanName : clean)(withoutInvisible(text)),
      max: max,
    );
    return result.isEmpty ? null : result;
  }

  static String? _short(Object? json) =>
      json is String && json.length <= 100 ? json : null;

  static String? _id(Object? json) =>
      json is String && isPlainId(json) ? json : null;

  static int? _number(Object? json) =>
      json is int && json > 0 && json < 1000000 ? json : null;

  static Json? _map(Object? json) => json is Json ? json : null;

  static Iterable<Json> _maps(Object? json, int max) =>
      json is List ? json.take(max).whereType<Json>() : const [];

  static final _roomId = RegExp(
    r'^![A-Za-z0-9_-]{1,100}(?::[A-Za-z0-9.:\[\]-]{1,150})?$',
  );

  static String? _room(Object? json) =>
      json is String && _roomId.hasMatch(json) ? json : null;

  /// The Matrix ID of somebody at the service. It has to lie on the server of
  /// the bot and to have the form that the profile names, if it does.
  String? _person(Object? json) {
    if (json is! String || json.length > 255) return null;
    if (!json.startsWith('@') || !json.endsWith(':$server')) return null;
    final name = json.substring(1, json.length - server.length - 1);
    return profile.signs.ghosts == null || profile.isGhost(name) ? json : null;
  }
}
