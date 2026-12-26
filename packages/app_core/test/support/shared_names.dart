// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Prints what this build calls the sharing key on a server of this computer.
void main() {
  final types = SharedTypes.forServer(Uri.parse('http://127.0.0.1:8008'));
  // ignore: avoid_print
  print(types?.key ?? 'nothing');
}
