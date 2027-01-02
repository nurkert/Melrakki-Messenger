// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show BridgeNumbers;

import 'fake_account.dart';

/// A bridge that knows the numbers of people and answers at once. When a real
/// one is asked is tested in `app_bridges`.
final class FakeNumbers implements BridgeNumbers {
  FakeNumbers(this._account);

  final FakeAccount _account;

  /// What the bridge would say, by Matrix ID.
  var said = <String, String>{};

  /// How often it was asked.
  var asked = 0;
  var _known = const <String, String>{};
  void Function(String? text)? _keep;

  String? of(String? user) => _known[user];

  void _learn(Map<String, String> next) {
    _known = next;
    _account.tellChats();
  }

  @override
  void use(String? kept, {required void Function(String? text) keep}) {
    _keep = keep;
    _learn(kept == null ? const {} : (jsonDecode(kept) as Map).cast());
  }

  @override
  void ask() {
    if (_keep == null) return;
    asked++;
    _learn({...said});
    _keep?.call(said.isEmpty ? null : jsonEncode(said));
  }

  @override
  void forget() {
    _keep = null;
    if (_known.isNotEmpty) _learn(const {});
  }
}
