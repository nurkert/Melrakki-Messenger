// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart';

import '../server/wire.dart';
import '../store/known_servers.dart';
import '../sync/account_line.dart' show failureOf;
import '../sync/mail_lines.dart' show MailLines;
import 'in_order.dart';
import 'known_providers.dart';
import 'published_settings.dart';
import 'server_names.dart';

/// Asks the name server which servers a domain has.
typedef AskForServers = Future<ServerAnswer> Function(
  String name,
  RecordKind kind, {
  required Duration limit,
});

/// Whether a server is there, with a certificate that holds, and takes passwords.
/// See [MailLines.takesPasswords].
typedef TryServer = Future<bool> Function(
  MailServer server,
  MailProtocol protocol, {
  required Duration limit,
  Ending? ending,
  void Function(X509Certificate certificate)? refused,
});

/// How long the parts of a search may take.
final class SearchTimes {
  const SearchTimes({
    this.server = const Duration(seconds: 8),
    this.records = const Duration(seconds: 5),
    this.website = const Duration(seconds: 6),
    this.known = const Duration(seconds: 3),
    this.patience = const Duration(milliseconds: 1500),
    this.whole = const Duration(seconds: 15),
  });

  /// From the connection to what a server can do.
  final Duration server;
  final Duration records;
  final Duration website;

  /// How long what has worked before is asked alone.
  final Duration known;

  /// How long a better answer is waited for once there is one.
  final Duration patience;
  final Duration whole;
}

/// What a search has found, and which servers the domain has named on its own
/// website.
typedef SearchEnd = ({MailServersFound found, Set<String> named});

/// Looks for the servers of a domain. It knows the domain only: no address and no
/// password can get out of here.
final class ServerSearch {
  ServerSearch(
    this.domain, {
    required this.tryServer,
    required this.fetch,
    required this.records,
    this.known,
    this.listed,
    this.isMailReachable = false,
    this.times = const SearchTimes(),
    Ending? ending,
  }) : _ending = ending ?? Ending();

  final String domain;
  final TryServer tryServer;
  final FetchSettings fetch;
  final AskForServers records;
  final KnownServer? known;

  /// The provider of the domain, if the app knows it.
  final KnownProvider? listed;

  /// Another account has a connection right now, so nothing blocks mail here.
  final bool isMailReachable;
  final SearchTimes times;
  final Ending _ending;

  final _named = <String>{};
  final _tried = <(MailServer, MailProtocol), Future<_Outcome>>{};
  final _ended = <_Outcome>[];

  /// The domain itself, and the one that its owner has registered: many a
  /// department has its mail with the whole house.
  late final _domains = {domain, ?MailDomain.of(domain).registrable};

  /// Once for each object. With [incoming] and [outgoing] only these are looked
  /// at, and an empty one is looked for. [MailServersFound.userName] still has
  /// the words of the website for the address, see [filledIn].
  Future<SearchEnd> run({String? incoming, String? outgoing}) async {
    final end = Timer(times.whole, _ending.ask);
    try {
      final found = incoming == null && outgoing == null
          ? await _search()
          : await _look(incoming ?? '', outgoing ?? '');
      return (found: found, named: _named);
    } finally {
      end.cancel();
      // Nobody waits for the others any more.
      _ending.ask();
    }
  }

  // The whole search

  Future<MailServersFound> _search() async {
    final known = this.known;
    final (knownIn, knownOut) = known == null
        ? (null, null)
        : (
            _hit(
              known.incoming,
              MailProtocol.imap,
              MailSettingsSource.remembered,
            ),
            _hit(
              known.outgoing,
              MailProtocol.smtp,
              MailSettingsSource.remembered,
            ),
          );
    if (knownIn != null && knownOut != null) {
      final both = await Future.wait([knownIn, knownOut])
          .timeout(times.known, onTimeout: () => const [null, null]);
      if (both case [final incoming?, final outgoing?]) {
        return _result(incoming, outgoing);
      }
    }
    final receives = _receivers();
    final provider = receives.then(_providerOf);
    final published = _published();
    _Hit? of(
      KnownProvider? provider,
      MailProtocol protocol,
      MailSettingsSource source,
    ) {
      if (provider == null || !provider.takesPassword) return null;
      final settings = provider.settingsFor('');
      return _Hit(
        protocol == MailProtocol.imap ? settings.incoming : settings.outgoing,
        source,
      );
    }

    Future<_Hit?> ofWebsite(MailProtocol protocol) async {
      final settings = await published;
      if (settings == null) return null;
      return _hit(
        protocol == MailProtocol.imap ? settings.incoming : settings.outgoing,
        protocol,
        MailSettingsSource.provider,
        userName: settings.userName,
      );
    }

    Future<_Hit?> best(MailProtocol protocol, Future<_Hit?>? known) =>
        firstInOrder([
          ?known,
          if (of(listed, protocol, MailSettingsSource.builtIn) case final hit?)
            Future.value(hit),
          provider.then(
            (found) => of(found, protocol, MailSettingsSource.nameServer),
          ),
          _service(protocol),
          ofWebsite(protocol),
          ..._guesses(protocol),
        ], patience: times.patience);
    final [incoming, outgoing] = await Future.wait([
      best(MailProtocol.imap, knownIn),
      best(MailProtocol.smtp, knownOut),
    ]);
    final (isWhole, isNothing) = (
      incoming != null && outgoing != null,
      incoming == null && outgoing == null,
    );
    final failure = isWhole
        ? null
        : !((await provider)?.takesPassword ?? true)
        ? MailFailure.passwordNotTaken
        : isNothing
        ? _whyNothing(await receives)
        : null;
    return _result(incoming, outgoing, failure: failure);
  }

  static const ServerAnswer _noAnswer = (state: TxtState.noAnswer, servers: []);

  Future<ServerAnswer> _receivers() => records(
    '$domain.',
    RecordKind.mx,
    limit: times.records,
  ).onError((_, _) => _noAnswer);

  /// Who takes the mail of the domain, if that is a provider the app knows.
  static KnownProvider? _providerOf(ServerAnswer answer) {
    final servers = [...answer.servers]
      ..sort((a, b) => a.order.compareTo(b.order));
    final first = servers.firstOrNull?.host;
    return first == null ? null : KnownProvider.ofReceiver(first);
  }

  Future<MailSettings?> _published() async {
    final settings = await publishedSettings(
      domain,
      fetch: fetch,
    ).timeout(times.website, onTimeout: () => null);
    if (settings != null) {
      _named.addAll([settings.incoming.host, settings.outgoing.host]);
    }
    return settings;
  }

  /// RFC 6186 and RFC 8314: the records `_imaps._tcp` and the like.
  Future<_Hit?> _service(MailProtocol protocol) async {
    final (encrypted, startTls) = switch (protocol) {
      MailProtocol.imap => ('_imaps', '_imap'),
      MailProtocol.smtp => ('_submissions', '_submission'),
    };
    final answers = await Future.wait([
      for (final name in [encrypted, startTls])
        records(
          '$name._tcp.$domain.',
          RecordKind.srv,
          limit: times.records,
        ).onError((_, _) => _noAnswer),
    ]);
    final servers = [
      for (final (i, answer) in answers.indexed)
        for (final one in [...answer.servers]..sort(_byOrder))
          ?_serverIn(
            one.host,
            one.port,
            i == 0 ? TransportSecurity.tls : TransportSecurity.startTls,
          ),
    ];
    return firstInOrder([
      for (final server in servers.take(4))
        _hit(server, protocol, MailSettingsSource.nameServer),
    ], patience: times.patience);
  }

  static int _byOrder(NamedServer a, NamedServer b) => a.order != b.order
      ? a.order.compareTo(b.order)
      : b.weight.compareTo(a.weight);

  /// Null unless it is the name of somebody's server.
  static MailServer? _serverIn(
    String host,
    int port,
    TransportSecurity security,
  ) {
    final name = MailDomain.of(host);
    if (name.registrable == null) return null;
    try {
      return MailServer(host: name.ascii!, port: port, security: security);
    } on AccountException {
      return null;
    }
  }

  static const _tls = TransportSecurity.tls;
  static const _startTls = TransportSecurity.startTls;

  static List<(int, TransportSecurity)> _portsOf(MailProtocol protocol) =>
      switch (protocol) {
        MailProtocol.imap => const [(993, _tls), (143, _startTls)],
        MailProtocol.smtp => const [(465, _tls), (587, _startTls)],
      };

  /// What servers for mail are mostly called, the likeliest first.
  static List<String> _usualNames(MailProtocol protocol) => switch (protocol) {
    MailProtocol.imap => const ['imap.', 'mail.', '', 'smtp.', 'pop.', 'pop3.'],
    MailProtocol.smtp => const ['smtp.', 'mail.', '', 'imap.', 'pop.', 'pop3.'],
  };

  /// Encryption from the first byte on comes before every STARTTLS.
  List<Future<_Hit?>> _guesses(MailProtocol protocol) => [
    for (final (port, security) in _portsOf(protocol))
      for (final domain in _domains)
        for (final name in _usualNames(protocol))
          if (_serverIn('$name$domain', port, security) case final server?)
            _hit(server, protocol, MailSettingsSource.guess),
  ];

  // What was typed in

  Future<MailServersFound> _look(String incoming, String outgoing) async {
    final [receives, sends] = await Future.wait([
      _typed(incoming, outgoing, MailProtocol.imap),
      _typed(outgoing, incoming, MailProtocol.smtp),
    ]);
    final strangers = _strangersOf([
      for (final one in [receives, sends]) ?one.server?.host,
    ]);
    final why = receives.server == null && sends.server == null
        ? _whyNothing(await _receivers())
        : null;
    return MailServersFound(
      incoming: receives,
      outgoing: sends,
      source: MailSettingsSource.hand,
      strangers: [
        for (final host in strangers)
          if (![incoming, outgoing].any((text) {
            final typed = _partsOf(text)?.host;
            return typed != null && (typed == host || isSameOwner(typed, host));
          }))
            host,
      ],
      needsAppPassword: _providerAt(receives)?.needsAppPassword ?? false,
      help: _providerAt(receives)?.helpPage,
      // That a name is wrong stands at its field.
      failure:
          const {
            MailFailure.noConnection, MailFailure.portsBlocked, //
          }.contains(why)
          ? why
          : null,
    );
  }

  static KnownProvider? _providerAt(MailServerFinding finding) =>
      KnownProvider.ofServer(finding.host);

  /// A name with or without a port, also where somebody has copied more.
  static ({String host, int? port})? _partsOf(String text) {
    final found = RegExp(
      r'^(?:[a-z]+://)?([^\s:/@]+?)\.?(?::(\d{1,5}))?/?$',
      caseSensitive: false,
    ).firstMatch(text.trim());
    if (found == null) return null;
    final host = MailDomain.of(found[1]!).ascii;
    return host == null
        ? null
        : (host: host, port: int.tryParse('${found[2]}'));
  }

  Future<MailServerFinding> _typed(
    String text,
    String other,
    MailProtocol protocol,
  ) async {
    final typed = _partsOf(text);
    if (typed == null) {
      if (text.trim().isNotEmpty) {
        return MailServerFinding(
          host: text.trim(),
          failure: MailFailure.serverNotFound,
        );
      }
      final beside = _partsOf(other)?.host;
      final hit = await firstInOrder([
        if (beside != null) ..._at(beside, null, protocol),
        ..._guesses(protocol),
      ], patience: times.patience);
      return hit == null
          ? _missing(protocol)
          : MailServerFinding(host: hit.server.host, server: hit.server);
    }
    final hit = await firstInOrder(
      _at(typed.host, typed.port, protocol),
      patience: times.patience,
    );
    if (hit != null) {
      return MailServerFinding(host: hit.server.host, server: hit.server);
    }
    final worst = _worst([
      for (final one in _ended)
        if (one.protocol == protocol && one.server.host == typed.host) one,
    ]);
    final better = await firstInOrder(
      _guesses(protocol),
      patience: times.patience,
    );
    final usual = better?.server.host;
    return MailServerFinding(
      host: text.trim(),
      failure: worst?.failure ?? MailFailure.serverNotFound,
      otherName: worst?.otherName,
      didYouMean: usual == null || usual == typed.host
          ? worst == null
                ? null
                : _otherServer(worst)
          : usual,
    );
  }

  /// Small domains have a name of their own for the server of a large house, and
  /// its certificate has only the name of the house. The user can choose that one:
  /// it is another server then, which is checked from the beginning.
  static String? _otherServer(_Outcome outcome) {
    final name = outcome.otherName;
    return name == null || name.startsWith('*') ? null : name;
  }

  List<Future<_Hit?>> _at(String host, int? port, MailProtocol protocol) => [
    for (final (number, security) in switch (port) {
      null => _portsOf(protocol),
      993 || 465 => [(port, _tls)],
      143 || 587 || 25 => [(port, _startTls)],
      _ => [(port, _tls), (port, _startTls)],
    })
      if (_serverAt(host, number, security) case final server?)
        _hit(server, protocol, MailSettingsSource.hand),
  ];

  /// The user may know a server that no list does, such as one at home.
  static MailServer? _serverAt(
    String host,
    int port,
    TransportSecurity security,
  ) {
    try {
      return MailServer(host: host, port: port, security: security);
    } on AccountException {
      return null;
    }
  }

  // Trying one

  /// [server] if it is a good one, or the one for which its certificate is, if
  /// that belongs to the same owner and is good itself.
  Future<_Hit?> _hit(
    MailServer server,
    MailProtocol protocol,
    MailSettingsSource source, {
    String? userName,
  }) async {
    final first = await _try(server, protocol);
    if (first.isGood) return _Hit(server, source, userName);
    if (first.names.isEmpty) return null;
    final usual = _usualNames(protocol);
    int rank(String host) {
      final at = usual.indexWhere(
        (name) => name.isNotEmpty && host.startsWith(name),
      );
      return at < 0 ? usual.length : at;
    }

    final names = [...first.names]..sort((a, b) => rank(a) - rank(b));
    return firstInOrder([
      for (final name in names.take(4))
        if (_serverIn(name, server.port, server.security) case final other?)
          _try(
            other,
            protocol,
          ).then((one) => one.isGood ? _Hit(other, source, userName) : null),
    ], patience: times.patience);
  }

  Future<_Outcome> _try(MailServer server, MailProtocol protocol) =>
      _tried[(server, protocol)] ??= _tryNow(server, protocol).then((outcome) {
        _ended.add(outcome);
        return outcome;
      });

  Future<_Outcome> _tryNow(MailServer server, MailProtocol protocol) async {
    X509Certificate? refused;
    _Outcome outcome(
      MailFailure? failure, {
      String? otherName,
      Set<String> names = const {},
      bool hasAnswered = true,
    }) => _Outcome(
      server,
      protocol,
      failure: failure,
      otherName: otherName,
      names: names,
      hasAnswered: hasAnswered,
    );
    try {
      final takes = await tryServer(
        server,
        protocol,
        limit: times.server,
        ending: _ending,
        refused: (certificate) => refused = certificate,
      );
      return outcome(takes ? null : MailFailure.passwordNotTaken);
    } on MailFault catch (fault) {
      final certificate = refused;
      if (fault.problem == MailProblem.untrusted && certificate != null) {
        final names = ownNamesIn(certificate, server.host);
        final now = DateTime.now();
        final isInTime =
            now.isAfter(certificate.startValidity) &&
            now.isBefore(certificate.endValidity);
        if (isInTime && !areFor(names, server.host)) {
          return outcome(
            MailFailure.wrongName,
            otherName: nameOn(certificate),
            names: {
              for (final name in names)
                if (!name.startsWith('*')) name,
            },
          );
        }
      }
      return outcome(
        failureOf(fault),
        hasAnswered: !const {
          MailProblem.silent, MailProblem.unreachable, //
          MailProblem.notFound, MailProblem.cancelled,
        }.contains(fault.problem),
      );
    } on Object {
      return outcome(MailFailure.unexpected, hasAnswered: false);
    }
  }

  // What to say

  MailServersFound _result(
    _Hit? incoming,
    _Hit? outgoing, {
    MailFailure? failure,
  }) {
    MailServerFinding finding(_Hit? hit, MailProtocol protocol) => hit == null
        ? _missing(protocol)
        : MailServerFinding(host: hit.server.host, server: hit.server);
    final receives = finding(incoming, MailProtocol.imap);
    final provider = incoming == null ? null : _providerAt(receives);
    final sources = [?incoming?.source, ?outgoing?.source]
      ..sort((a, b) => a.index - b.index);
    return MailServersFound(
      incoming: receives,
      outgoing: finding(outgoing, MailProtocol.smtp),
      source: sources.lastOrNull ?? MailSettingsSource.guess,
      userName: incoming?.userName,
      strangers: _strangersOf([
        for (final one in [incoming, outgoing])
          if (one != null && one.source != MailSettingsSource.remembered)
            one.server.host,
      ]),
      needsAppPassword: provider?.needsAppPassword ?? false,
      help: provider?.helpPage,
      failure: provider != null && !provider.takesPassword
          ? MailFailure.passwordNotTaken
          : failure,
    );
  }

  List<String> _strangersOf(List<String> hosts) => [
    for (final host in {...hosts})
      if (!isSameOwner(host, domain) &&
          !KnownProvider.hasServer(host) &&
          !_named.contains(host))
        host,
  ];

  /// The guess that came closest, and why it is none.
  MailServerFinding _missing(MailProtocol protocol) {
    final worst = _worst([
      for (final one in _ended)
        // That the website does not take mail says nothing.
        if (one.protocol == protocol &&
            (one.hasAnswered || !_domains.contains(one.server.host)))
          one,
    ]);
    return worst == null || worst.failure == MailFailure.serverNotFound
        ? MailServerFinding(
            host: '${_usualNames(protocol).first}$domain',
            failure: MailFailure.unknownSettings,
          )
        : MailServerFinding(
            host: worst.server.host,
            failure: worst.failure,
            otherName: worst.otherName,
            didYouMean: _otherServer(worst),
          );
  }

  /// Of several failures the one that says most.
  static const _telling = [
    MailFailure.passwordNotTaken, MailFailure.wrongName, //
    MailFailure.badCertificate, MailFailure.notEncrypted,
    MailFailure.refused, MailFailure.unexpected, MailFailure.noConnection,
    MailFailure.serverNotFound,
  ];

  static _Outcome? _worst(List<_Outcome> all) {
    int rank(_Outcome one) {
      final names = _usualNames(one.protocol);
      final name = names.indexWhere(
        (name) => name.isNotEmpty && one.server.host.startsWith(name),
      );
      return 100 * _telling.indexOf(one.failure ?? MailFailure.unexpected) +
          (name < 0 ? names.length : name);
    }

    final bad = [
      for (final one in all)
        if (!one.isGood) one,
    ]..sort((a, b) => rank(a) - rank(b));
    return bad.firstOrNull;
  }

  /// Why neither server was found, if that has one reason. [receives] says who
  /// takes the mail of the domain, and whether there is a name server at all.
  MailFailure? _whyNothing(ServerAnswer receives) {
    if (_ended.any((one) => one.hasAnswered)) return null;
    if (receives.state == TxtState.noAnswer) return MailFailure.noConnection;
    final exist = {
      for (final one in _ended)
        if (one.failure != MailFailure.serverNotFound) one.server.host,
    };
    if (exist.isEmpty && receives.servers.isEmpty) {
      return MailFailure.domainNotFound;
    }
    return !isMailReachable && exist.difference(_domains).isNotEmpty
        ? MailFailure.portsBlocked
        : MailFailure.unknownSettings;
  }
}

/// A server that is good.
final class _Hit {
  _Hit(this.server, this.source, [this.userName]);

  final MailServer server;
  final MailSettingsSource source;
  final String? userName;
}

/// What came of one try.
final class _Outcome {
  _Outcome(
    this.server,
    this.protocol, {
    required this.failure,
    required this.otherName,
    required this.names,
    required this.hasAnswered,
  });

  final MailServer server;
  final MailProtocol protocol;
  final MailFailure? failure;
  final String? otherName;

  /// Others of the same owner that its certificate has.
  final Set<String> names;

  /// A mail server, or whatever is there, has said something.
  final bool hasAnswered;

  bool get isGood => failure == null;
}
