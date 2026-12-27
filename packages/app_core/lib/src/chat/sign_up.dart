// SPDX-License-Identifier: AGPL-3.0-or-later
import 'account.dart';

/// What a server wants for a new account beside a name and a password.
enum SignUpNeed {
  /// Somebody who has an account there has to give one.
  code,

  /// To be accepted.
  terms,

  /// An address that is confirmed by a link in a mail.
  mail,
}

/// A page that has to be accepted. Always with TLS.
final class SignUpTerms {
  const SignUpTerms({required this.name, required this.page});

  /// As the server calls it, cleaned.
  final String name;
  final Uri page;
}

/// A new account that is being made in the app. Nothing exists on the server
/// before [create].
///
/// What the user has given for [SignUpNeed.code] and [SignUpNeed.mail] is kept
/// for a day, so that a lock in between does not begin it anew: on a phone
/// somebody has to leave the app to read the mail. The password is never kept.
abstract interface class SignUp {
  ServerInfo get server;

  /// In the order in which to ask. Empty if a name and a password are enough.
  List<SignUpNeed> get needs;

  /// In [language] such as `de` where the server has it.
  List<SignUpTerms> terms(String language);

  /// The user has read the [terms], or takes it back.
  bool acceptsTerms = false;

  /// The code that was taken by [takeCode].
  String? get code;

  /// Fails with [RefusalReason.wrongCode] if the server does not know [code].
  Future<void> takeCode(String code);

  /// Where the last mail went.
  String? get mail;

  /// Sends a mail with a link to [address]. Once more to the same one, too.
  Future<void> sendMail(String address);

  /// Asks whether [name] is free. Only for names without a [nameProblem].
  /// Fails with [RefusalReason.nameTaken] or [RefusalReason.nameNotAllowed].
  /// The server learns the name.
  Future<void> checkName(String name);

  /// Makes the account and signs in to it.
  ///
  /// If the answer gets lost, the same call again finds out whether the
  /// account is there: there is never a second one, and
  /// [ChatAccount.begunSignUp] remembers the name.
  Future<void> create({
    required String name,
    required String password,
    required String deviceName,
  });
}

/// What is known about an account that was not finished.
final class BegunSignUp {
  const BegunSignUp({required this.server, this.mail, this.name});

  /// As [ServerInfo.name].
  final String server;

  /// Where a mail went that has to be confirmed.
  final String? mail;

  /// Set if the server was asked to make the account and nobody knows whether
  /// it did.
  final String? name;
}

/// Why a server would not take a user name. These rules are a little stricter
/// than those of Matrix, so that a name can be said and typed everywhere.
enum NameProblem {
  /// Something else than `a` to `z`, digits, `.`, `_` and `-`.
  letters,

  /// Begins with something else than a letter or a digit.
  start,

  /// Servers keep numbers for guests.
  onlyDigits,
  tooLong,
}

const longestUserName = 64;

/// Below that, servers call a password too short.
const shortestAccountPassword = 8;

/// Null if [name] can be asked for. An empty one has no problem yet.
NameProblem? nameProblem(String name) {
  if (name.isEmpty) return null;
  if (!RegExp(r'^[a-z0-9._-]*$').hasMatch(name)) return NameProblem.letters;
  if (!RegExp('^[a-z0-9]').hasMatch(name)) return NameProblem.start;
  if (RegExp(r'^\d+$').hasMatch(name)) return NameProblem.onlyDigits;
  return name.length > longestUserName ? NameProblem.tooLong : null;
}

/// The server in a whole ID such as `@anna:example.org`, also where somebody
/// has left out the first sign: no user name and no email address has a colon.
/// Null for anything else.
String? serverOfId(String text) {
  final id = text.trim();
  final split = id.indexOf(':');
  if (split < (id.startsWith('@') ? 2 : 1)) return null;
  final server = id.substring(split + 1);
  return server.isEmpty || server.contains(RegExp(r'[@/\s]')) ? null : server;
}
