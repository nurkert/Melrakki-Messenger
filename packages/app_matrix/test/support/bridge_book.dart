// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';

String _file(String path) => File('../app_bridges/$path').readAsStringSync();

/// All profiles that come with the app.
ProfileBook appBook() => ProfileBook.read({
  for (final file in Directory(
    '../app_bridges/profiles',
  ).listSync().whereType<File>())
    if (file.path.endsWith('.json') && !file.path.endsWith('.schema.json'))
      file.uri.pathSegments.last: file.readAsStringSync(),
});

/// The profiles of the app and one for the invented service of the simulated
/// bridge, as if it came with the app or, with [isAdded], from the user.
ProfileBook simulatedBook({bool isAdded = false}) {
  final example = {'example.json': _file('test/data/example.json')};
  return ProfileBook.read({
    for (final name in ['mautrix-bridgev2', 'whatsapp', 'signal'])
      '$name.json': _file('profiles/$name.json'),
    if (!isAdded) ...example,
  }, added: isAdded ? example : const {});
}
