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
    required this.isChecked,
    this.wasReopened = false,
    this.onOtherWay,
  });

  /// Belongs to whoever shows this, who also starts and disposes it and waits
  /// for its result.
  final WebSignIn signIn;

  /// The name of the service.
  final String service;

  /// Whether a profile of the app itself names the service. One that somebody
  /// added can name any, so nothing here vouches for it.
  final bool isChecked;

  /// Whether the user was at a page before that is gone.
  final bool wasReopened;

  /// Leads to the other ways of signing in. Null if there are none, and then
  /// nothing speaks of them.
  final VoidCallback? onOtherWay;

  @override
  State<WebSignInPage> createState() => _WebSignInPageState();
}

class _WebSignInPageState extends State<WebSignInPage> {
  final _close = FocusNode(
    debugLabel: 'the way out of the page',
    canRequestFocus: false,
    skipTraversal: true,
  );
  var _tellsMore = false;

  WebSignIn get _signIn => widget.signIn;

  @override
  void initState() {
    super.initState();
    _signIn.onLeavePage = _leavePage;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _signIn.isDark = AppTheme.of(context).isDark;
  }

  @override
  void dispose() {
    _signIn.onLeavePage = null;
    _close.dispose();
    super.dispose();
  }

  /// Esc in the page brings the keyboard back, to the button that closes the
  /// window. Another one closes it.
  void _leavePage() {
    if (mounted) _close.traversalDescendants.firstOrNull?.requestFocus();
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
          WebSignInEnd.unreachable => _texts.webUnreachable,
          WebSignInEnd.notSecure => _texts.webNotSecure,
          WebSignInEnd.ledOut => _texts.webLedOut,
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
        autofocus: _signIn.phase == WebSignInPhase.ended,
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
    child: AppServiceQuestion(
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

  /// Whether the server alone has chosen the page, or somebody else than the
  /// app has said which service it is.
  bool get _isUnknown => _signIn.page.needsReview || !widget.isChecked;

  bool get _hasScripts => _signIn.page.scripts != null;

  /// What the page can do, for its question and for the information.
  List<Widget> get _facts => [
    _part(_texts.webReviewDomains, [..._signIn.page.domains]..sort()),
    _part(_texts.webReviewValues, [
      for (final value in _signIn.page.values) _plain(value.id),
    ]),
    if (_hasScripts)
      Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: AppNotice(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          text: _texts.webInfoScript,
        ),
      ),
  ];

  Widget _part(String label, List<String> lines) => Padding(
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
              style: AppTheme.of(context)
                  .text(AppTextSizes.body, weight: FontWeight.w600),
            ),
          ),
      ],
    ),
  );

  Widget _review(BuildContext context) => AppServiceQuestion(
    title: _texts.webReviewTitle,
    text: _texts.webReviewText,
    children: [
      _part(_texts.webReviewStart, ['${_signIn.page.start}']),
      ..._facts,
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
          AppButton(label: _texts.cancel, autofocus: true, onPressed: _cancel),
          AppButton(
            label: _texts.webReviewOpen,
            onPressed: () => unawaited(_signIn.agree()),
          ),
        ],
      ),
    ],
  );

  static const _low = 240.0;

  /// The bridge chose these names.
  static String _plain(String text) => BridgeText(text, max: 200).value;

  void _tellMore() => setState(() => _tellsMore = !_tellsMore);

  Widget _page(BuildContext context) {
    final theme = AppTheme.of(context);
    final media = MediaQuery.of(context);
    final visit = _signIn.visit;
    // The keyboard lies over the page and does not change its size, as in the
    // browser of the system, whose engine brings the field into sight itself.
    // Some pages draw themselves anew with every size: the field that somebody
    // has just pressed is gone then, and the keyboard with it.
    //
    // Only on a phone that lies across the keyboard leaves hardly more than a
    // field, and the page needs all of the room.
    final isLow =
        media.viewInsets.bottom > 0 &&
        media.size.height - media.viewInsets.bottom - media.padding.vertical <
            _low;
    // Of another tone than the surface, in the dark below it.
    final around = theme.isDark ? theme.colors.window : theme.colors.pane;
    return Actions(
      actions: {
        // Esc outside of the page, by the shortcuts of the app.
        DismissIntent: CallbackAction<DismissIntent>(
          onInvoke: (_) => _cancel(),
        ),
      },
      child: ColoredBox(
        color: around,
        child: Padding(
          padding: isLow
              ? media.padding + media.viewInsets
              : media.viewPadding + const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, box) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AppServicePage(
                    host: _signIn.host,
                    hostLabel: _texts.webHost(_signIn.host),
                    loadingLabel: _signIn.isLoading || visit == null
                        ? _texts.webLoading
                        : null,
                    leading: Semantics(
                      expanded: _tellsMore,
                      child: AppIconButton(
                        icon: AppIcon(AppIcons.info),
                        label: _texts.webInfo,
                        touch: isTouchPlatform,
                        onPressed: _tellMore,
                      ),
                    ),
                    // Where every dialog has it, and away from the buttons of a
                    // Mac's window.
                    trailing: Focus(
                      focusNode: _close,
                      child: AppIconButton(
                        icon: AppIcon(AppIcons.close),
                        label: _texts.cancel,
                        touch: isTouchPlatform,
                        onPressed: _cancel,
                      ),
                    ),
                    child:
                        visit?.surface(
                          radius: AppServicePage.radiusOf(context),
                          around: around,
                        ) ??
                        const SizedBox.expand(),
                  ),
                ),
                if (!isLow || _signIn.isMissing)
                  ConstrainedBox(
                    // The address and the page come first.
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * (_tellsMore ? 0.45 : 0.3),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(top: 12),
                      child: _below(theme),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// One quiet line, or what has to be known now.
  Widget _below(AppThemeData theme) {
    final refused = _signIn.refusedHost;
    if (_tellsMore) return _more(refused);
    if (_signIn.isMissing) {
      return AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: _texts.webMissing,
        actions: _exits(canRepeat: true),
      );
    }
    if (refused != null) {
      return Center(
        // One thing for a screen reader, which reads it out at once.
        child: MergeSemantics(
          child: AppNoticeLine(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            text: refused.isEmpty
                ? _texts.webNotAllowed
                : _signIn.isPartRefused
                ? _texts.webNotOpenedPart(_plain(refused))
                : _texts.webNotOpened(_plain(refused)),
            onPressed: _tellMore,
          ),
        ),
      );
    }
    if (widget.wasReopened) {
      return Center(
        child: Semantics(
          liveRegion: true,
          child: AppNoticeLine(
            icon: AppIcon(AppIcons.info),
            text: _texts.webReopened,
            onPressed: null,
          ),
        ),
      );
    }
    return Visibility.maintain(
      // Not true before the page is there. The room stays, so nothing jumps.
      visible: _isUnknown || _signIn.host.isNotEmpty,
      child: Text(
        _isUnknown
            ? _texts.webLineUnknown
            : _hasScripts
            ? _texts.webLineScript(widget.service)
            : _texts.webLineChecked(widget.service),
        textAlign: TextAlign.center,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }

  Widget _more(String? refused) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Semantics(
        container: true,
        explicitChildNodes: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (refused != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: refused.isEmpty
                      ? _texts.webRefusedOther
                      : _signIn.isPartRefused
                      ? _texts.webRefusedPart(_plain(refused), widget.service)
                      : _texts.webRefused(_plain(refused)),
                ),
              ),
            if (_signIn.host.isNotEmpty)
              _part(_texts.webInfoAddress, [_signIn.host]),
            ..._facts,
            AppNotice(
              icon: AppIcon(AppIcons.info),
              text: _texts.webInfoEnd,
              actions: _exits(),
            ),
          ],
        ),
      ),
    ),
  );
}
