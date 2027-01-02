// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/mail_passwords.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/testing_browser.dart';
import 'package:app_vault/app_vault.dart';
import 'package:http/http.dart' as http;
import 'package:sqflite_common/sqlite_api.dart' show Database;

import '../../../packages/app_mail/test/support/older_files.dart';
import '../../../packages/app_matrix/test/support/fake_server.dart';
import 'app_tester.dart';

/// A vault in which a former version of the app has used chats and mail, and
/// what an app of today does with it: with the real account and the real mail,
/// and with servers that look for the copy whenever somebody comes to them.
final class FormerVault {
  FormerVault._(this.app, this._mailServer) {
    _watch = _Watch(this);
  }

  static Future<FormerVault> create(AppTester app) async {
    await app.createVault();
    final former = (await app.tester.runAsync(() async {
      await loadEncryptionLibraryFrom('../packages/app_matrix/build/native/');
      final former = FormerVault._(
        app,
        await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      );
      former._mailServer.listen((socket) {
        former._came('mail');
        socket.destroy();
      });
      await former._fill();
      return former;
    }))!;
    app
      ..withFiles = former._useAccount
      ..openMail = former._useMail;
    return former;
  }

  /// The one that is used now: an app that was ended goes on with a copy.
  AppTester app;
  final ServerSocket _mailServer;
  final _server = FakeServer();
  late final _Watch _watch;

  /// Who asked for something, in order.
  final came = <String>[];

  /// What happened although there was a copy.
  final tooEarly = <String>[];

  bool isOnline = true;

  bool get hasCopy =>
      Directory('${app.vaultFolder.path}.before').existsSync() ||
      Directory('${app.vaultFolder.path}.before.part').existsSync();

  void _look(String what) {
    if (hasCopy) tooEarly.add(what);
  }

  void _came(String who) {
    _look('$who came');
    came.add(who);
  }

  Future<void> _fill() async {
    final vault = await app.vaultAlone();
    var session = await vault.unlockWithPassphrase(testPassphrase);
    final account = await _openAccount(
      const PersonalProfile(),
      session.openDatabase,
    );
    await account.signInTo(_server);
    await account.receiveChat(_server, [text('Who comes along?')]);
    await account.close();
    final files = _Files(session);
    final passwords = await MailPasswords.open(files);
    final store = await MailStore.open(
      databases: files,
      secrets: passwords,
      profile: const PersonalProfile(),
    );
    final server = MailServer(
      host: 'localhost',
      port: _mailServer.port,
      security: TransportSecurity.tls,
    );
    final mail = await store.addAccount(
      MailAccount(
        address: 'anna@example.org',
        name: 'Anna',
        userName: 'anna',
        incoming: server,
        outgoing: server,
      ),
    );
    await passwords.keep(mail.id, 'an invented password');
    await store.box(mail.id);
    await store.close();
    // As a former version has left them. The account has closed its files.
    await session.close();
    session = await vault.unlockWithPassphrase(testPassphrase);
    final matrix = await session.openDatabase('matrix');
    await matrix.execute('PRAGMA user_version = 0');
    await asOfVersion(await session.openDatabase('mail_1'), 14);
    await session.close();
    await vault.release();
    came.clear();
  }

  Future<MatrixAccount> _openAccount(
    DeviceProfile profile,
    Future<Database> Function(String name) open,
  ) => MatrixAccount.open(
    profile: profile,
    openDatabase: open,
    httpClient: _watch,
    loadLibrary: () async {},
  );

  /// Lets [work] take its own time. Ends when it has asked its server.
  Future<void> _untilItAsks(
    String who,
    Future<Future<void> Function()> Function() work,
  ) async {
    // As a value: an error does not come from one zone into the other.
    final problem = await Zone.root.run<Future<Object?>>(() async {
      try {
        _look('$who opens');
        final before = came.where((one) => one == who).length;
        final close = await work();
        while (came.where((one) => one == who).length == before) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        await close();
        return null;
      } on Object catch (error) {
        return error;
      }
    });
    if (problem != null) throw problem; // ignore: only_throw_errors
  }

  Future<void> _useAccount(
    DeviceProfile profile,
    Future<Database> Function(String name) open,
  ) => _untilItAsks('chats', () async {
    final account = await _openAccount(profile, open);
    if (account.identity == null) tooEarly.add('the account is lost');
    return account.close;
  });

  Future<MailDesk?> _useMail(VaultSession session) async {
    await _untilItAsks('mail', () async {
      final desk = await VaultMailDesk.open(
        databases: _Files(session),
        profile: const PersonalProfile(),
      );
      if (desk.accounts.single.problem == MailFailure.unexpected) {
        tooEarly.add('the mail account is lost');
      }
      return desk.close;
    });
    return null;
  }

  /// The number in each file that has to take a step, without changing any.
  Future<List<Object?>> numbers() async => (await app.tester.runAsync(() async {
    final vault = await app.vaultAlone();
    final key = await vault.unlockWithPassphrase(testPassphrase);
    final numbers = <Object?>[];
    try {
      // Nothing but the main file opens before the steps are done.
      await key.bringForward((_, open) async {
        for (final name in const ['matrix', 'mail_1']) {
          final [row] = await (await open(name))
              .rawQuery('PRAGMA user_version');
          numbers.add(row.values.single);
        }
        throw const FormatException('only looked');
      }, isAsked: true);
    } on VaultNotForward {
      // Everything is where it was.
    }
    await key.close();
    await vault.release();
    return numbers;
  }))!;

  Future<void> close() => _mailServer.close();
}

final class _Watch extends http.BaseClient {
  _Watch(this._of);

  final FormerVault _of;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    _of._came('chats');
    if (!_of.isOnline) throw const SocketException('offline');
    return _of._server.send(request);
  }
}

final class _Files implements MailDatabases {
  const _Files(this._session);

  final VaultSession _session;

  @override
  Future<Database> open(String name) => _session.openDatabase(name);

  @override
  int? freeSpace() => _session.freeSpace();

  @override
  Future<SearchIndex> openIndex(String name) => _session.openSearchIndex(name);

  @override
  Future<void> delete(String name) => _session.deleteDatabase(name);
}
