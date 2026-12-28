// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../web_sign_in/web_sign_in.dart';

/// The ways to sign in that [connection] offers and that this device can go, the
/// easiest one first.
List<SignInMethod> waysOnDevice(
  BridgeConnection connection,
  WebAbilities abilities,
) {
  bool isShown(SignInMethod way) {
    final page = connection.pageOf(way);
    return page != null && webObstacle(page, abilities) == null;
  }

  final hasWindow = connection.ways.any(
    (way) => way.kind == SignInKind.web && isShown(way),
  );
  return [
    for (final way in BridgeAbilities(
      signInMethods: connection.ways,
    ).waysHere(hasWindow: hasWindow))
      if (switch (way.kind) {
        SignInKind.web => isShown(way),
        // No library that draws one has been chosen yet.
        SignInKind.qr => false,
        SignInKind.phone ||
        SignInKind.password ||
        SignInKind.token ||
        SignInKind.other => true,
      })
        way,
  ];
}

/// Why the page of the service cannot be shown here, if the bridge offers one.
(WebPage, WebObstacle)? pageObstacle(
  BridgeConnection connection,
  WebAbilities abilities,
) {
  for (final way in connection.ways) {
    final page = connection.pageOf(way);
    if (page == null) continue;
    if (webObstacle(page, abilities) case final obstacle?) {
      return (page, obstacle);
    }
  }
  return null;
}

extension WaysTexts on AppLocalizations {
  /// What a way to sign in is called, and what to know before choosing it.
  (String, String) signInWay(SignInKind kind, String service) => switch (kind) {
    SignInKind.qr => (serviceWayScan, serviceWayScanText),
    SignInKind.phone => (serviceWayPhone, serviceWayPhoneText),
    SignInKind.password => (serviceWayPassword, serviceWayPasswordText),
    SignInKind.web => (serviceWayPage(service), serviceWayPageText),
    SignInKind.token => (serviceWayToken, serviceWayTokenText),
    SignInKind.other => (serviceWayOther, serviceWayOtherText),
  };
}

/// How long the app goes on waiting while a code is shown. A screen reader hears
/// it when it changes, which is once a minute.
class CodeWait extends StatefulWidget {
  const CodeWait({super.key, required this.until, required this.now});

  final DateTime until;
  final DateTime Function() now;

  @override
  State<CodeWait> createState() => _CodeWaitState();
}

class _CodeWaitState extends State<CodeWait> {
  late Timer _tick;
  late int _minutes = _left;

  int get _left {
    final left = widget.until.difference(widget.now()).inMinutes;
    return left < 0 ? 0 : left;
  }

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 5), (_) => _look());
  }

  @override
  void didUpdateWidget(CodeWait old) {
    super.didUpdateWidget(old);
    _minutes = _left;
  }

  void _look() {
    if (_left != _minutes) setState(() => _minutes = _left);
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(
        AppLocalizations.of(context).serviceShowWaits(_minutes),
        textAlign: TextAlign.center,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}
