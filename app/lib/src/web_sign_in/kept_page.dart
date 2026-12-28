// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'web_sign_in.dart';

/// What a page of a service was opened for. The only things that are known of
/// the account while the app is out of sight.
typedef PagePurpose = ({
  /// The user of this app.
  String? user,

  /// See `ShownService.id`.
  String bridge,

  /// The account at the service that signs in again, if it does.
  String? login,
});

/// Lets the open page of a service outlive the moment in which a phone closes
/// the vault because somebody has left the app: they fetch the code for which
/// the page asks.
///
/// The page stays in the engine alone, for [patience] at most, by the clock: a
/// phone lets no timer run meanwhile. Everything else of the account ends as
/// always. It goes at once with every lock, with another account and with the
/// app. The way back is a new sign-in at the bridge, which takes the page over
/// only if it asks for exactly the same one.
final class KeptPage {
  KeptPage({required this._uptime, required this._now});

  static const patience = Duration(minutes: 3);

  /// Cannot be set by anybody, and goes on while the device sleeps.
  final Duration Function() _uptime;
  final DateTime Function() _now;

  WebSignIn? _open;
  PagePurpose? _purpose;

  HeldPage? _held;
  ({Duration uptime, DateTime now})? _leftAt;
  Timer? _timer;

  /// [window] is on the screen, for [purpose].
  void opened(WebSignIn window, PagePurpose purpose) {
    // One that [window] goes on with is closed for this already.
    close();
    _open = window;
    _purpose = purpose;
  }

  /// It has ended by itself.
  void ended(WebSignIn window) {
    if (_open != window) return;
    _open = null;
    _purpose = null;
  }

  /// The app has gone out of sight. Has to be called before its content goes.
  void leave() {
    final held = _open?.letGo();
    // Its screen goes only with the next picture, and out of sight there is none.
    if (held == null) unawaited(_open?.cancel());
    _open = null;
    if (held == null) return;
    _held?.close();
    _held = held;
    _leftAt = (uptime: _uptime(), now: _now());
    _timer = Timer(patience, close);
  }

  /// The content of [user] is there again. Null for nobody.
  void comeBack(String? user) {
    if (_held == null) return;
    if (user == null || user != _purpose?.user || _isOver) close();
  }

  bool get _isOver {
    final left = _leftAt;
    if (left == null) return true;
    final byUptime = _uptime() - left.uptime;
    final byClock = _now().difference(left.now);
    // A clock that has gone back says nothing about how long it was.
    return byUptime.isNegative ||
        byClock.isNegative ||
        byUptime >= patience ||
        byClock >= patience;
  }

  /// What waits to be taken up. Null if nothing does, or not any more.
  PagePurpose? get waits {
    if (_held case final held? when _isOver || held.isClosed && !held.isGone) {
      close();
    }
    return _held == null ? null : _purpose;
  }

  /// The page, for whoever is about to show it. It stays here until [taken]: a
  /// phone that is left again at once never builds that screen, and then nobody
  /// else would close the page. It can be gone, see [HeldPage.isGone]: then what
  /// it was for still holds, and it is opened again.
  HeldPage? offer() => waits == null ? null : _held;

  /// Somebody shows [held] now, or opens it again, and closes it from then on.
  void taken(HeldPage held) {
    if (_held != held) return;
    _timer?.cancel();
    _held = null;
    _leftAt = null;
    _purpose = null;
  }

  /// At once, with everything that the page has left, also if it is on the
  /// screen.
  void close() {
    _timer?.cancel();
    _held?.close();
    _held = null;
    _leftAt = null;
    unawaited(_open?.cancel());
    _open = null;
    _purpose = null;
  }
}

/// Belongs to the app and not to the open vault.
final keptPageProvider = Provider<KeptPage>(
  (_) => throw StateError('the vault is locked'),
);
