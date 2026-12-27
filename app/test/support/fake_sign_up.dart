// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'fake_account.dart';

/// A provider that lets the app make accounts. What it wants can be set.
final class FakeSignUp implements SignUp {
  FakeSignUp([this.needs = const []]);

  late FakeAccount account;

  @override
  late ServerInfo server;

  @override
  final List<SignUpNeed> needs;

  /// Names that nobody can have any more.
  final taken = <String>{'mira'};

  /// Whether the link in the mail was pressed.
  bool isConfirmed = true;

  @override
  bool acceptsTerms = false;

  @override
  String? code;

  @override
  String? mail;

  @override
  List<SignUpTerms> terms(String language) => [
    SignUpTerms(
      name: language == 'de' ? 'Nutzungsbedingungen' : 'Terms of use',
      page: Uri.https('example.org', '/$language/terms'),
    ),
  ];

  @override
  Future<void> takeCode(String code) async {
    await account.call('takeCode $code');
    this.code = code;
  }

  @override
  Future<void> sendMail(String address) async {
    await account.call('sendMail $address');
    mail = address;
  }

  @override
  Future<void> checkName(String name) async {
    await account.call('checkName $name');
    if (taken.contains(name)) {
      throw const AccountException.refused(RefusalReason.nameTaken);
    }
  }

  @override
  Future<void> create({
    required String name,
    required String password,
    required String deviceName,
  }) async {
    await account.call('create $name $password');
    if (needs.contains(SignUpNeed.mail) && !isConfirmed) {
      throw const AccountException.refused(RefusalReason.mailNotConfirmed);
    }
    if (taken.contains(name)) {
      throw const AccountException.refused(RefusalReason.nameTaken);
    }
    account
      ..begunSignUp = null
      ..ownIdentity.status = const IdentityStatus(isNewAccount: true)
      ..state = AccountState.online;
    // The chats are there before the last step is done, as with a real one.
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}
