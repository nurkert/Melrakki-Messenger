// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'server_names.dart';

/// How a large provider is reached, from its own help pages.
final class KnownProvider {
  const KnownProvider(
    this.domains,
    this._incoming,
    this._outgoing, {
    this.needsAppPassword = false,
    this.help,
    this.takesPassword = true,
    this.keepsCopy = false,
    this.startsSwitchedOff = false,
    this.receivers = const [],
    this.hidesAddresses = false,
  });

  final List<String> domains;
  final (String host, int port, TransportSecurity security) _incoming;
  final (String host, int port, TransportSecurity security) _outgoing;
  final bool needsAppPassword;
  final String? help;

  /// Some take only a sign-in on their own page, which needs an ID of ours.
  final bool takesPassword;

  /// The server puts what it sends into the folder for sent mails by itself.
  final bool keepsCopy;

  /// IMAP has to be switched on by the user first, which [help] shows.
  final bool startsSwitchedOff;

  /// How the servers are called that take mail for the domains of others here:
  /// the end of their name.
  final List<String> receivers;

  /// Gives out addresses by chance that lead here, and from which one can write.
  final bool hidesAddresses;

  Uri? get helpPage => help == null ? null : Uri.parse(help!);

  MailSettings settingsFor(String address) {
    MailServer server((String, int, TransportSecurity) at) =>
        MailServer(host: at.$1, port: at.$2, security: at.$3);
    return MailSettings(
      userName: address,
      incoming: server(_incoming),
      outgoing: server(_outgoing),
    );
  }

  static KnownProvider? of(String domain) {
    final small = domain.toLowerCase();
    for (final provider in _all) {
      if (provider.domains.contains(small)) return provider;
    }
    return null;
  }

  /// Whose server for receiving this is, for a domain of one's own at a large
  /// provider.
  static KnownProvider? ofServer(String host) {
    for (final provider in _all) {
      if (provider._incoming.$1 == host.toLowerCase()) return provider;
    }
    return null;
  }

  /// The provider whose server [host] takes mail from others, as an MX record
  /// says it.
  static KnownProvider? ofReceiver(String host) {
    final small = '.${host.toLowerCase()}';
    for (final provider in _all) {
      if (provider.receivers.any((end) => small.endsWith('.$end'))) {
        return provider;
      }
    }
    return null;
  }

  /// Whether the list has [host], for receiving or for sending.
  static bool hasServer(String host) => _all.any(
    (one) => [one._incoming.$1, one._outgoing.$1].contains(host.toLowerCase()),
  );

  /// The domain of a provider that [domain] misses by one letter. Short names are
  /// too much alike: `mx.de` is no slip of `gmx.de`.
  static String? nearlyNamed(String domain) {
    final small = domain.toLowerCase();
    if (of(small) != null) return null;
    for (final provider in _all) {
      for (final one in provider.domains) {
        if (one.indexOf('.') >= 5 && isOneSlipAway(small, one)) return one;
      }
    }
    return null;
  }

  static const _tls = TransportSecurity.tls;
  static const _startTls = TransportSecurity.startTls;

  static const _all = [
    KnownProvider(
      ['gmail.com', 'googlemail.com'],
      ('imap.gmail.com', 993, _tls),
      ('smtp.gmail.com', 465, _tls),
      needsAppPassword: true,
      help: 'https://support.google.com/accounts/answer/185833',
      receivers: ['google.com', 'googlemail.com'],
      keepsCopy: true,
    ),
    KnownProvider(
      ['icloud.com', 'me.com', 'mac.com'],
      ('imap.mail.me.com', 993, _tls),
      ('smtp.mail.me.com', 587, _startTls),
      needsAppPassword: true,
      help: 'https://support.apple.com/102654',
      receivers: ['mail.icloud.com'],
      hidesAddresses: true,
    ),
    KnownProvider(
      ['gmx.de', 'gmx.net', 'gmx.at', 'gmx.ch', 'gmx.eu', 'gmx.info'],
      ('imap.gmx.net', 993, _tls),
      ('mail.gmx.net', 465, _tls),
      help: 'https://hilfe.gmx.net/pop-imap/einschalten.html',
      startsSwitchedOff: true,
    ),
    KnownProvider(
      ['gmx.com', 'gmx.us', 'gmx.co.uk', 'gmx.fr', 'gmx.es', 'gmx.it'],
      ('imap.gmx.com', 993, _tls),
      ('mail.gmx.com', 465, _tls),
      help: 'https://support.gmx.com/pop-imap/toggle.html',
      startsSwitchedOff: true,
    ),
    KnownProvider(
      ['web.de'],
      ('imap.web.de', 993, _tls),
      ('smtp.web.de', 587, _startTls),
      help: 'https://hilfe.web.de/pop-imap/einschalten.html',
      startsSwitchedOff: true,
    ),
    KnownProvider(
      ['t-online.de', 'magenta.de'],
      ('secureimap.t-online.de', 993, _tls),
      ('securesmtp.t-online.de', 465, _tls),
      needsAppPassword: true,
      help: 'https://www.telekom.de/hilfe/',
    ),
    KnownProvider(['freenet.de'], ('mx.freenet.de', 993, _tls), (
      'mx.freenet.de',
      465,
      _tls,
    )),
    KnownProvider(
      ['posteo.de', 'posteo.net', 'posteo.eu'],
      ('posteo.de', 993, _tls),
      ('posteo.de', 465, _tls),
    ),
    KnownProvider(
      ['mailbox.org'],
      ('imap.mailbox.org', 993, _tls),
      ('smtp.mailbox.org', 465, _tls),
      receivers: ['mailbox.org'],
    ),
    KnownProvider(
      ['yahoo.com', 'yahoo.de', 'yahoo.co.uk', 'yahoo.fr', 'ymail.com'],
      ('imap.mail.yahoo.com', 993, _tls),
      ('smtp.mail.yahoo.com', 465, _tls),
      needsAppPassword: true,
      help: 'https://help.yahoo.com/kb/SLN15241.html',
    ),
    KnownProvider(
      ['aol.com', 'aol.de'],
      ('imap.aol.com', 993, _tls),
      ('smtp.aol.com', 465, _tls),
      needsAppPassword: true,
      help: 'https://help.aol.com/articles/Create-and-manage-app-password',
    ),
    KnownProvider(
      ['fastmail.com', 'fastmail.fm'],
      ('imap.fastmail.com', 993, _tls),
      ('smtp.fastmail.com', 465, _tls),
      needsAppPassword: true,
      help: 'https://www.fastmail.help/hc/en-us/articles/360058752854',
      receivers: ['messagingengine.com'],
    ),
    // They ended passwords for other programs in 2024.
    KnownProvider(
      [
        'outlook.com', 'outlook.de', 'hotmail.com', 'hotmail.de', //
        'live.com', 'live.de', 'msn.com',
      ],
      ('outlook.office365.com', 993, _tls),
      ('smtp-mail.outlook.com', 587, _startTls),
      takesPassword: false,
      keepsCopy: true,
      receivers: ['mail.protection.outlook.com', 'mx.microsoft'],
    ),
  ];
}
