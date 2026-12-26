// SPDX-License-Identifier: AGPL-3.0-or-later
import '../ids.g.dart';
import 'shared_record.dart';

/// What the server calls the things that the devices of an account share. The
/// names are made here and nowhere else, so that the neutral domain is set by
/// one change in `ids.yaml`.
final class SharedTypes {
  const SharedTypes(this.prefix);

  static const standard = SharedTypes(PermanentIds.matrixTypePrefix);

  final String prefix;

  /// The entry with the sharing key, encrypted for the recovery key.
  String get key => '$prefix.shared_key';

  /// How the public description of a sharing key is called.
  String get keyName => '$prefix.shared';

  /// The entry with everything of one kind, encrypted with the sharing key.
  String of(SharedKind kind) => '$prefix.shared.${kind.name}';

  /// Says in a question for the key which one is meant.
  String get wanted => '$prefix.wanted';

  bool isOurs(String type) => type.startsWith('$prefix.');

  /// The names for an account on [server], or null if nothing may be shared
  /// there. What has a name on a server once can be emptied, but never deleted.
  /// So as long as the names are provisional, only a development build uses
  /// them, and only with a server on this computer, where all accounts are
  /// invented.
  static SharedTypes? forServer(
    Uri server, {
    bool isFinal = PermanentIds.isFinal,
    bool isDevelopment = _isDevelopment,
  }) => isFinal || isDevelopment && _isHere(server) ? standard : null;

  /// Neither a release nor a profile build.
  static const _isDevelopment =
      !bool.fromEnvironment('dart.vm.product') &&
      !bool.fromEnvironment('dart.vm.profile');

  static bool _isHere(Uri server) =>
      const {'127.0.0.1', '::1', 'localhost'}.contains(server.host);
}
