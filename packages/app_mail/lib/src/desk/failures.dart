// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../server/wire.dart';
import '../sync/account_line.dart' show failureOf;

/// Runs [work], and turns whatever it fails with into the words of the
/// interface. No text of an error gets out.
Future<T> asMailFailure<T>(
  Future<T> Function() work, {
  bool Function()? isClosed,
}) async {
  try {
    return await work();
  } on MailException {
    rethrow;
  } on MailFault catch (fault) {
    throw MailException(
      isClosed?.call() ?? false ? MailFailure.closed : failureOf(fault),
      'server-${fault.problem.name}',
    );
  } on AccountException catch (error) {
    throw MailException(switch (error) {
      _ when isClosed?.call() ?? false => MailFailure.closed,
      AccountException(reason: RefusalReason.notFound) => MailFailure.gone,
      AccountException(reason: RefusalReason.tooLong) => MailFailure.tooLarge,
      _ => MailFailure.unexpected,
    }, 'vault-${error.reason?.name ?? error.failure.name}');
  }
}
