// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

void main() {
  test('asks only for the device of a plain ID', () {
    for (final bot in [
      '@whatsappbot:example.org',
      '@_bot=2f+x/y-z:example.org:8448',
      '@Bot:10.0.0.1',
    ]) {
      expect(BridgeSettings.askFingerprint(bot), contains("'$bot'"));
      expect(BridgeSettings.sharesOldKeys(bot), endsWith('"$bot": admin'));
    }
    for (final bot in [
      '',
      'bot:example.org',
      '@bot',
      "@bot';DROP TABLE crypto_account;--:example.org",
      "@b'ot:example.org",
      r'@$(id):example.org',
      '@`id`:example.org',
      '@"bot:example.org',
      r'@bot\:example.org',
      '@bot:example.org\n',
      '@bot\n:example.org',
      '@bot:example.org\n;',
      '@b\u202eot:example.org',
      '@b\u043et:example.org',
      '@b ot:example.org',
    ]) {
      expect(BridgeSettings.askFingerprint(bot), isNull, reason: bot);
      expect(BridgeSettings.sharesOldKeys(bot), isNull, reason: bot);
    }
  });
}
