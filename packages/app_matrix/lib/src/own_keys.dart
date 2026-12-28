// SPDX-License-Identifier: AGPL-3.0-or-later

/// Whether [entry] has the form of a recovery key: that of a Matrix account or
/// that of this app, also with a slip in it. No service ever asks for one, so
/// it goes to no bridge.
bool looksLikeOwnKey(String entry) {
  final text = entry.trim();
  return _ofMatrix.hasMatch(text.replaceAll(RegExp(r'\s'), '')) ||
      _ofApp.hasMatch(text);
}

/// Base 58, 35 bytes that begin with 8B 01.
final _ofMatrix = RegExp(r'^Es[1-9A-HJ-NP-Za-km-z]{44,48}$');

/// 13 groups of four, see `RecoveryKeyText` in app_vault.
final _ofApp = RegExp(
  r'^[0-9A-Za-z]{4}(?:[\s\-\u2010-\u2015]+[0-9A-Za-z]{4}){12}$',
);
