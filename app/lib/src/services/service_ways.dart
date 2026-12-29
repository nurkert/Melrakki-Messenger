// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../web_sign_in/web_sign_in.dart';

/// The ways to sign in that [connection] offers and that this device can go, the
/// easiest one first. A phone cannot scan its own screen, so there a code to scan
/// comes after every other way.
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
  final ways = [
    for (final way in BridgeAbilities(
      signInMethods: connection.ways,
    ).waysHere(hasWindow: hasWindow))
      if (way.kind != SignInKind.web || isShown(way)) way,
  ];
  bool isLast(SignInMethod way) => isTouchPlatform && way.kind == SignInKind.qr;
  return [...ways.where((way) => !isLast(way)), ...ways.where(isLast)];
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

/// A code while the app is in sight. When a phone shows its open apps, or lays
/// something over this one, only the room of it is left.
class CodeInSight extends StatefulWidget {
  const CodeInSight({super.key, required this.child});

  final Widget child;

  @override
  State<CodeInSight> createState() => _CodeInSightState();
}

class _CodeInSightState extends State<CodeInSight> {
  late final AppLifecycleListener _lifecycle;
  var _isLeft = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) =>
          setState(() => _isLeft = state != AppLifecycleState.resumed),
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  // On a computer another window in front is nothing special, and the phone
  // may be scanning just then.
  @override
  Widget build(BuildContext context) => Visibility(
    visible: !_isLeft || !isTouchPlatform,
    maintainState: true,
    maintainAnimation: true,
    maintainSize: true,
    child: widget.child,
  );
}

/// The code of [step] to scan. Its squares live here alone and go with the step.
class CodeToScan extends StatefulWidget {
  const CodeToScan({super.key, required this.step, required this.service});

  final ShowStep step;
  final String service;

  @override
  State<CodeToScan> createState() => _CodeToScanState();
}

class _CodeToScanState extends State<CodeToScan> {
  late ScanSquares? _squares = widget.step.data.use(ScanSquares.of);

  @override
  void didUpdateWidget(CodeToScan old) {
    super.didUpdateWidget(old);
    if (old.step != widget.step) {
      _squares = widget.step.data.use(ScanSquares.of);
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return switch (_squares) {
      null => AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: texts.serviceScanBad,
      ),
      final squares => CodeInSight(
        child: AppScanCode(
          squares: squares,
          label: texts.serviceScanLabel(widget.service),
        ),
      ),
    };
  }
}

/// What to do one after the other.
class StepsToDo extends StatelessWidget {
  const StepsToDo(this.steps, {super.key});

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            child: MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${i + 1}.',
                    style: theme.text(
                      AppTextSizes.body,
                      color: theme.colors.textMuted,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(step, style: theme.text(AppTextSizes.body)),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
