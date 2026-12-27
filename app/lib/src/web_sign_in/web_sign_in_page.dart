// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import 'web_sign_in.dart';

/// The window in which somebody signs in on the page of a service, with every
/// way out of it. Takes all the room it gets.
class WebSignInPage extends StatefulWidget {
  const WebSignInPage({
    super.key,
    required this.signIn,
    required this.service,
    this.onOtherWay,
  });

  /// Belongs to whoever shows this, who also starts and disposes it and waits
  /// for its result.
  final WebSignIn signIn;

  /// The name of the service.
  final String service;

  /// Leads to the other ways of signing in. Null if there are none, and then
  /// nothing speaks of them.
  final VoidCallback? onOtherWay;

  @override
  State<WebSignInPage> createState() => _WebSignInPageState();
}

class _WebSignInPageState extends State<WebSignInPage> {
  final _ways = FocusScopeNode(debugLabel: 'ways out of the page');

  WebSignIn get _signIn => widget.signIn;

  @override
  void initState() {
    super.initState();
    _signIn.onLeavePage = _leavePage;
  }

  @override
  void dispose() {
    _signIn.onLeavePage = null;
    _ways.dispose();
    super.dispose();
  }

  /// The keyboard comes back out of the page, to the way that ends it.
  void _leavePage() {
    if (!mounted) return;
    _ways.requestFocus();
    if (_ways.focusedChild == null) _ways.nextFocus();
  }

  void _cancel() => unawaited(_signIn.cancel());
  void _again() => unawaited(_signIn.again());

  void _otherWay() {
    _cancel();
    widget.onOtherWay!();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _signIn,
    builder: (context, _) => switch (_signIn.phase) {
      WebSignInPhase.starting ||
      WebSignInPhase.open ||
      WebSignInPhase.done => _page(context),
      WebSignInPhase.review => _review(context),
      WebSignInPhase.impossible => _over(
        context,
        title: _texts.webElsewhereTitle,
        text: switch (_signIn.obstacle!) {
          WebObstacle.noPages => _texts.webNoPages(widget.service),
          WebObstacle.noEngine => _texts.webNoEngine(widget.service),
          WebObstacle.notReadable => _texts.webNotReadable(widget.service),
        },
        // Once the engine is there it works here too.
        more: _signIn.obstacle == WebObstacle.noEngine
            ? null
            : switch (webElsewhere(_signIn.page)) {
                WebElsewhere.appleOrLinux => _texts.webElsewhere,
                WebElsewhere.linux => _texts.webElsewhereLinux,
                WebElsewhere.nowhere => _texts.webNowhere,
              },
      ),
      WebSignInPhase.ended => _over(
        context,
        title: _texts.webEndedTitle,
        text: switch (_signIn.end!) {
          WebSignInEnd.expired => _texts.webExpired,
          WebSignInEnd.unreachable => _texts.webUnreachable(widget.service),
          WebSignInEnd.notSecure => _texts.webNotSecure,
          WebSignInEnd.ledOut => _texts.webLedOut(widget.service),
          WebSignInEnd.crashed => _texts.webCrashed,
        },
        canRepeat: _signIn.end != WebSignInEnd.expired,
      ),
    },
  );

  AppLocalizations get _texts => AppLocalizations.of(context);

  List<Widget> _exits({bool canRepeat = false}) => [
    if (canRepeat)
      AppButton(
        label: _texts.webAgain,
        kind: AppButtonKind.primary,
        autofocus: true,
        onPressed: _again,
      ),
    if (widget.onOtherWay != null)
      AppButton(label: _texts.webOtherWay, onPressed: _otherWay),
  ];

  Widget _over(
    BuildContext context, {
    required String title,
    required String text,
    String? more,
    bool canRepeat = false,
  }) => Semantics(
    liveRegion: true,
    container: true,
    child: AppPage(
      title: title,
      text: text,
      children: [
        if (more != null) ...[
          AppNotice(icon: AppIcon(AppIcons.info), text: more),
          const SizedBox(height: 18),
        ],
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            ..._exits(canRepeat: canRepeat),
            AppButton(label: _texts.close, onPressed: _cancel),
          ],
        ),
      ],
    ),
  );

  Widget _review(BuildContext context) {
    final theme = AppTheme.of(context);
    final page = _signIn.page;
    final domains = [...page.domains]..sort();
    Widget part(String label, List<String> lines) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSectionLabel(label),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Text(
                line,
                textDirection: TextDirection.ltr,
                style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
    return AppPage(
      title: _texts.webReviewTitle,
      text: _texts.webReviewText,
      children: [
        part(_texts.webReviewStart, ['${page.start}']),
        part(_texts.webReviewDomains, domains),
        part(_texts.webReviewValues, [
          for (final value in page.values) _plain(value.id),
        ]),
        AppNotice(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          text: _texts.webReviewWarning,
        ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 10,
          runSpacing: 10,
          children: [
            AppButton(
              label: _texts.cancel,
              autofocus: true,
              onPressed: _cancel,
            ),
            AppButton(
              label: _texts.webReviewOpen,
              onPressed: () => unawaited(_signIn.agree()),
            ),
          ],
        ),
      ],
    );
  }

  /// The bridge chose these names.
  static String _plain(String text) => BridgeText(text, max: 200).value;

  Widget _page(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final visit = _signIn.visit;
    // The page needs the room while somebody types on a phone.
    final isTyping = media.viewInsets.bottom > 0;
    final refused = _signIn.refusedHost;
    final note = _signIn.isMissing
        ? AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: _texts.webMissing(widget.service),
          )
        : refused != null
        ? AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: refused.isEmpty
                ? _texts.webRefusedOther(widget.service)
                : _texts.webRefused(_plain(refused), widget.service),
          )
        : AppNotice(
            icon: AppIcon(AppIcons.eyeOff),
            text: _texts.webNote(widget.service),
          );
    return ColoredBox(
      color: theme.colors.window,
      child: Padding(
        padding:
            media.padding +
            media.viewInsets +
            const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: LayoutBuilder(
          builder: (context, box) {
            // A small phone with large text: the address and the page come
            // first, and what else there is scrolls below them.
            final isTight = box.maxHeight < 480 * media.textScaler.scale(1);
            final other = widget.onOtherWay == null
                ? null
                : AppButton(label: _texts.webOtherWay, onPressed: _otherWay);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!isTyping && !isTight)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                      header: true,
                      child: Text(
                        _texts.webTitle(widget.service),
                        textAlign: TextAlign.center,
                        style: theme.text(
                          AppTextSizes.title,
                          weight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: AppServicePage(
                    host: _signIn.host,
                    hostLabel: _texts.webHost(_signIn.host),
                    loadingLabel: _signIn.isLoading || visit == null
                        ? _texts.webLoading
                        : null,
                    child: visit?.surface ?? const SizedBox.expand(),
                  ),
                ),
                if (!isTyping || _signIn.isMissing)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * (isTight ? 0.25 : 0.4),
                    ),
                    child: SingleChildScrollView(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [note, if (isTight && !isTyping) ?other],
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 10),
                FocusScope(
                  node: _ways,
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      AppButton(label: _texts.cancel, onPressed: _cancel),
                      if (_signIn.isMissing)
                        AppButton(label: _texts.webAgain, onPressed: _again),
                      if (!isTyping && !isTight) ?other,
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
