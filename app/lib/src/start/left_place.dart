// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Where somebody was in the sign-in, without any password.
final class SignInPlace {
  const SignInPlace({
    required this.steps,
    required this.provider,
    required this.address,
    required this.server,
    required this.signUp,
    required this.isNew,
  });

  /// Names of `SignInStep`.
  final List<String> steps;
  final String provider;
  final String address;
  final ServerInfo? server;
  final SignUp? signUp;
  final bool isNew;
}

/// What a phone may forget only later: where somebody was when they left the
/// app for a password manager, a mail or a page.
///
/// A phone closes the vault as soon as the app is left, and with it everything
/// on the screen. This stands beside it, only in memory, and holds nothing that
/// opens anything: no password, no passphrase, no key, no token and no message.
/// It ends with every lock, with the app, and [patience] after the app was left.
final class LeftPlace {
  LeftPlace(this._uptime);

  static const patience = Duration(minutes: 10);

  final Duration Function() _uptime;
  Duration? _leftAt;

  SignInPlace? _signIn;

  /// The page about the identity on which a key is typed or written down.
  String? identityStep;

  /// Whether the pages that protect the vault were open.
  var isProtecting = false;

  /// Whether the dialog that takes the protection away was open.
  var isUnprotecting = false;

  /// Whether the dialog to sign in again was open.
  var isRenewing = false;

  /// What was typed on the way, by the field. Never a password.
  final _typed = <String, String>{};

  /// The app has been left, and its content is gone.
  void leave() => _leftAt ??= _uptime();

  /// The content is there again. What is too old goes.
  void comeBack() {
    final leftAt = _leftAt;
    _leftAt = null;
    // A clock that has gone back says nothing about how long it was.
    final away = leftAt == null ? Duration.zero : _uptime() - leftAt;
    if (away.isNegative || away >= patience) forget();
  }

  void forget() {
    _signIn = null;
    identityStep = null;
    isRenewing = false;
    isProtecting = false;
    isUnprotecting = false;
    _typed.clear();
  }

  SignInPlace? get signIn => _signIn;
  set signIn(SignInPlace? place) {
    _signIn = place;
    if (place == null) _typed.clear();
  }

  String typed(String field) => _typed[field] ?? '';
  void type(String field, String text) => _typed[field] = text;
}

/// Belongs to the app and not to the open vault.
final leftPlaceProvider = Provider<LeftPlace>(
  (_) => throw StateError('the vault is locked'),
);

/// Tells a screen without a vault, such as the set-up, that the app was left on
/// a phone for longer than [LeftPlace.patience]. What was typed there is only
/// in memory and must not wait for somebody else.
class LongAway extends StatefulWidget {
  const LongAway({
    super.key,
    required this.uptime,
    required this.onLongAway,
    required this.child,
  });

  final Duration Function() uptime;
  final VoidCallback onLongAway;
  final Widget child;

  @override
  State<LongAway> createState() => _LongAwayState();
}

class _LongAwayState extends State<LongAway> {
  late final AppLifecycleListener _lifecycle;
  Duration? _leftAt;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onHide: () => _leftAt = widget.uptime(),
      onShow: () {
        final leftAt = _leftAt;
        _leftAt = null;
        if (leftAt == null) return;
        final away = widget.uptime() - leftAt;
        if (away.isNegative || away >= LeftPlace.patience) widget.onLongAway();
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
