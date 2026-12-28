// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/web_sign_in/web_sign_in.dart';
import 'package:app/src/web_sign_in/web_sign_in_page.dart';
import 'package:app/src/window/window_frame.dart';
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/widgets.dart';

import 'invented_web.dart';

/// The window with the page of the invented service, in the frame of the app.
class WebWindow extends StatelessWidget {
  const WebWindow({
    super.key,
    required this.signIn,
    required this.actions,
    this.settings = const AppearanceSettings(),
  });

  /// Nothing but the frame without one.
  final WebSignIn? signIn;
  final ActionRegistry actions;
  final AppearanceSettings settings;

  @override
  Widget build(BuildContext context) => WidgetsApp(
    color: AppColors.light.accent,
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    debugShowCheckedModeBanner: false,
    builder: (_, _) => AppTheme(
      settings: settings,
      child: ActionScope(
        registry: actions,
        keymap: Keymap.defaults,
        child: WindowFrame(
          child: Stack(
            children: [
              // As a page of the app has it, so that the keys do something.
              if (signIn case final signIn?)
                FocusScope(
                  autofocus: true,
                  child: Overlay.wrap(
                    child: WebSignInPage(
                      signIn: signIn,
                      service: 'Invented Service',
                      isChecked: true,
                    ),
                  ),
                ),
              const _WhatThisIs(),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Somebody may sit at this computer.
class _WhatThisIs extends StatelessWidget {
  const _WhatThisIs();

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.topCenter,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: Text(
          'Automatic test with an invented page. Closes by itself.',
          style: AppTheme.of(context).text(AppTextSizes.caption),
        ),
      ),
    ),
  );
}

/// The same window for real fingers. Whoever moves them is another program,
/// `Hands.swift`: it writes what it wants into the file `ask` in [folder], and
/// reads in `state` what the window and the service have seen.
class WebStage {
  WebStage(this.folder, this.web, this.engineFor);

  final String folder;
  final InventedWeb web;
  final WebEngine Function({required bool keeps}) engineFor;

  final _actions = ActionRegistry();
  WebSignIn? _signIn;

  /// Behind the lock of the app, but not at its end.
  var _isHidden = false;
  var _settings = const AppearanceSettings();
  var _asked = 0;
  var _isBusy = false;
  String _last = '';

  /// What came out of the last window: "nothing", or the names of the values
  /// that were right.
  String? _result;
  Object? _said;
  var _answers = 0;

  void run() {
    WidgetsFlutterBinding.ensureInitialized();
    // For the host, which searches the disk of the simulator for them.
    File('$folder/marks').writeAsStringSync(jsonEncode(web.marks.all));
    _show();
    Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!_isBusy) unawaited(_look());
      _tell();
    });
  }

  void _show() => runApp(
    WebWindow(
      signIn: _isHidden ? null : _signIn,
      actions: _actions,
      settings: _settings,
    ),
  );

  Future<void> _look() async {
    final file = File('$folder/ask');
    if (!file.existsSync()) return;
    final ask = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final number = ask['number']! as int;
    if (number == _asked) return;
    _isBusy = true;
    try {
      await _do(ask);
    } finally {
      _asked = number;
      _isBusy = false;
    }
  }

  Future<void> _do(Map<String, Object?> ask) async {
    final signIn = _signIn;
    switch (ask['do']) {
      case 'open':
        _signIn = null;
        _isHidden = false;
        _show();
        await WidgetsBinding.instance.endOfFrame;
        signIn?.dispose();
        web.seen.clear();
        web.reports.clear();
        web.answered.clear();
        _result = _said = null;
        _answers = 0;
        _settings = AppearanceSettings(
          textScale: (ask['text'] as num? ?? 1).toDouble(),
        );
        final next = _signIn = WebSignIn(
          page: WebPage(
            start: Uri.parse('${InventedWeb.own}${ask['path']}'),
            domains: const {'service.test'},
            finishedAt: SafePattern(
              r'https://www\.service\.test/home(?:\?.*)?',
            ),
            asDesktop: ask['desktop'] == true,
            values: [
              const WebValue(
                id: 'session',
                places: [
                  WebPlace(
                    source: WebSource.cookie,
                    key: 'session',
                    domain: 'service.test',
                  ),
                ],
              ),
            ],
          ),
          engine: engineFor(keeps: ask['keeps'] == true),
        );
        unawaited(
          next.result.then((values) {
            if (next != _signIn) return;
            _result = values == null
                ? 'nothing'
                : [
                    for (final MapEntry(:key, :value) in values.entries)
                      if (value.use((it) => it == web.marks.all[key])) key,
                  ].join(' ');
          }),
        );
        _show();
        unawaited(next.start());
      case 'cancel':
        // Twice at once, as an impatient finger does, and with questions open.
        final visit = signIn!.visit;
        for (var i = 0; i < 3; i++) {
          unawaited(visit?.cookies().whenComplete(() => _answers++));
        }
        await [signIn.cancel(), signIn.cancel()].wait;
      case 'hide' || 'show':
        _isHidden = ask['do'] == 'hide';
        _show();
        await WidgetsBinding.instance.endOfFrame;
      case 'dispose':
        // As the lock of the app does it.
        _signIn = null;
        signIn!.dispose();
        _show();
      case 'run':
        _said = await signIn!.visit!.run(ask['script']! as String);
    }
  }

  void _tell() {
    final signIn = _signIn;
    final state = jsonEncode({
      'number': _asked,
      'phase': signIn?.phase.name ?? 'none',
      'end': signIn?.end?.name ?? '',
      'host': signIn?.host ?? '',
      'refused': signIn?.refusedHost ?? 'none',
      'isDark': signIn?.isDark ?? false,
      'isLoading': signIn?.isLoading ?? false,
      'agent': signIn?.visit?.userAgent ?? '',
      'result': _result ?? '',
      'said': '${_said ?? ''}',
      'answers': _answers,
      'seen': [for (final one in web.seen) '${one.host}${one.path}'],
      'reports': web.reports,
    });
    if (state == _last) return;
    _last = state;
    File('$folder/state.new')
      ..writeAsStringSync(state)
      ..renameSync('$folder/state');
  }
}
