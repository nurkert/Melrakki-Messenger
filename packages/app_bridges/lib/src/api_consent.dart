// SPDX-License-Identifier: AGPL-3.0-or-later
import 'api_address.dart';
import 'bridge_registry.dart' show ConfirmedBridge;
import 'connector.dart';

/// What the user has to know and agree to before something is sent to the API
/// of a bridge. The app has a sentence of its own for each.
enum ApiRisk {
  /// The address is new. Whoever runs it gets what is entered, and reads the
  /// chats that go through the bridge. The bot was confirmed, not the address.
  newAddress,

  /// The bridge is not certain to belong to the user's own server, and gets an
  /// OpenID token. It proves who the user is and gives no access to the Matrix
  /// account. But it is not bound to this bridge: for up to
  /// [ApiQuestion.tokenReach] whoever holds it can use it at the other bridges
  /// of the user, and a bridge may write it into its log.
  identityTokenOutside,

  /// The bridge on the user's own server has refused the OpenID token, and gets
  /// the access token instead. Whoever holds that one is signed in to the
  /// Matrix account as the user. Never asked for any other bridge.
  accessToken,
}

/// What the user has agreed to, for one bridge at one address. It means nothing
/// for any other, so it can be kept with the bridge.
final class ApiConsent {
  const ApiConsent({
    required this.bridge,
    required this.bot,
    required this.address,
    required this.risks,
  });

  final BridgeId bridge;
  final String bot;

  /// The value of the [ApiAddress].
  final String address;
  final Set<ApiRisk> risks;

  /// Whether the user has agreed to [risk] for [bridge] at [address].
  bool covers(ConfirmedBridge bridge, ApiAddress address, ApiRisk risk) =>
      this.bridge == bridge.id &&
      bot == bridge.bot &&
      this.address == address.value &&
      risks.contains(risk);
}

/// A question that has to be answered before anything goes on.
final class ApiQuestion {
  const ApiQuestion({
    required this.bridge,
    required this.address,
    required this.risks,
    required this.agreed,
  });

  /// How long an OpenID token can be used at most: as long as it is valid, and
  /// up to an hour longer at a bridge that has seen it.
  static const tokenReach = Duration(hours: 2);

  final ConfirmedBridge bridge;
  final ApiAddress address;

  /// Everything that is open, to be shown on one page.
  final Set<ApiRisk> risks;

  /// What was agreed to before.
  final Set<ApiRisk> agreed;

  /// Only for the tap of the user on a page that names all [risks].
  ApiConsent agree() => ApiConsent(
    bridge: bridge.id,
    bot: bridge.bot,
    address: address.value,
    risks: {...agreed, ...risks},
  );
}
