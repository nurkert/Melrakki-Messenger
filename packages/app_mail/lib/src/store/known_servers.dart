// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_ports.dart';

/// How the name for signing in follows from the address. The names are in the
/// database.
enum UserNameForm {
  address,

  /// The part before the `@`.
  localPart;

  String of(String address) => switch (this) {
    UserNameForm.address => address,
    UserNameForm.localPart => address.substring(0, address.lastIndexOf('@')),
  };

  /// Null for a name that has nothing to do with the address.
  static UserNameForm? from(String userName, String address) => values
      .where((form) => form.of(address).toLowerCase() == userName.toLowerCase())
      .firstOrNull;
}

/// Where somebody has signed in for a domain.
typedef KnownServer = ({
  MailServer incoming,
  MailServer outgoing,
  UserNameForm? incomingUser,
  UserNameForm? outgoingUser,
});

/// What has worked for each domain, so that the next account there is easy. It
/// stays when an account is removed, and knows nobody: no address, no name and no
/// password.
final class KnownServers {
  KnownServers(this._db);

  final Database _db;

  /// Of more domains the oldest go.
  static const most = 100;

  Future<KnownServer?> of(String domain) => guarded(() async {
    final row = (await _db.query(
      'known_servers',
      where: 'domain = ?',
      whereArgs: [domain.toLowerCase()],
    )).firstOrNull;
    if (row == null) return null;
    MailServer server(String place) => MailServer(
      host: row['${place}_host']! as String,
      port: row['${place}_port']! as int,
      security: TransportSecurity.values.byName(
        row['${place}_security']! as String,
      ),
    );
    UserNameForm? form(String place) =>
        UserNameForm.values.asNameMap()[row['${place}_user']];
    return (
      incoming: server('in'),
      outgoing: server('out'),
      incomingUser: form('in'),
      outgoingUser: form('out'),
    );
  });

  Future<List<String>> domains() => guarded(
    () async => [
      for (final row in await _db.query('known_servers', columns: ['domain']))
        row['domain']! as String,
    ],
  );

  Future<void> keep(String domain, KnownServer servers) => guarded(
    () => _db.transaction((t) async {
      // The newest has the highest number, also when it was there before.
      await t.insert('known_servers', {
        'domain': domain.toLowerCase(),
        for (final (place, server, user) in [
          ('in', servers.incoming, servers.incomingUser),
          ('out', servers.outgoing, servers.outgoingUser),
        ]) ...{
          '${place}_host': server.host,
          '${place}_port': server.port,
          '${place}_security': server.security.name,
          '${place}_user': user?.name,
        },
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await t.execute(
        'DELETE FROM known_servers WHERE number NOT IN '
        '(SELECT number FROM known_servers ORDER BY number DESC LIMIT $most)',
      );
    }),
  );
}
