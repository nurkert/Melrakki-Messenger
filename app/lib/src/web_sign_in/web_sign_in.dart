// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/foundation.dart';

/// Why a page cannot be used on this device at all. The sign-in goes on on
/// another one: the bridge keeps the account for all of them.
enum WebObstacle {
  /// This system shows no pages, or not within the limits.
  noPages,

  /// The engine that Linux needs is not installed.
  noEngine,

  /// The page opens, but a value that the bridge needs cannot be read here.
  notReadable,
}

/// Whether [page] can be used where [abilities] are given. Asked before the way
/// is offered, so that nobody signs in for nothing.
WebObstacle? webObstacle(WebPage page, WebAbilities abilities) {
  if (abilities.lack case final lack?) {
    return lack == WebLack.noEngine
        ? WebObstacle.noEngine
        : WebObstacle.noPages;
  }
  final canRun = abilities.reads.contains(WebReading.scripts);
  final scripts = page.scripts;
  final byScript = canRun && scripts?.collect != null;
  if (scripts != null && scripts.isNeeded && !byScript) {
    return WebObstacle.notReadable;
  }
  final isThere = page.values.every(
    (value) =>
        value.isOptional ||
        byScript ||
        value.places.any(
          (place) => switch (place.source) {
            WebSource.cookie || WebSource.cookieHeader =>
              abilities.reads.contains(WebReading.cookies),
            WebSource.header => abilities.reads.contains(WebReading.headers),
            WebSource.userAgent => abilities.reads.contains(
              WebReading.userAgent,
            ),
            WebSource.redirectUrl => true,
            WebSource.storage ||
            WebSource.requestBody ||
            WebSource.special => false,
          },
        ),
  );
  return isThere ? null : WebObstacle.notReadable;
}

/// Where else the same page can be used, so that nobody is sent to a device on
/// which it does not work either.
enum WebElsewhere { appleOrLinux, linux, nowhere }

WebElsewhere webElsewhere(WebPage page) =>
    webObstacle(page, WebAbilities.onLinux) != null
    ? WebElsewhere.nowhere
    : webObstacle(page, WebAbilities.onApple) != null
    ? WebElsewhere.linux
    : WebElsewhere.appleOrLinux;

enum WebSignInPhase {
  /// Finding out what this device can do.
  starting,

  /// No profile limits the page. The user has to see where it leads and what is
  /// taken from it, and agree.
  review,

  /// See [WebSignIn.obstacle].
  impossible,

  /// The page is there to be used.
  open,

  /// It is over without a result, see [WebSignIn.end].
  ended,

  /// All values are there and the window is gone.
  done,
}

enum WebSignInEnd {
  /// The bridge does not wait any longer.
  expired,
  unreachable,

  /// The system does not trust the certificate of the server.
  notSecure,

  /// The page shows an address that is not allowed. The engine asks before, so
  /// this is a fault of it.
  ledOut,
  crashed,
}

/// One sign-in on the page of a service. Watches over where the page goes,
/// takes the values the bridge has asked for and nothing else, and erases
/// everything at its end. Never prints anything.
final class WebSignIn extends ChangeNotifier implements WebWatcher {
  WebSignIn({
    required this.page,
    required this._engine,
    this.expiresAt,
    this._now = DateTime.now,
  }) : isFromBefore = false,
       _isHeld = false;

  /// Goes on with a page that has outlived its owner. It can be seen and used as
  /// soon as [start] has found it, but nothing is taken from it before [adopt].
  /// If the system has ended the engine meanwhile, this ends as
  /// [WebSignInEnd.crashed].
  WebSignIn.from(
    HeldPage held, {
    required this._engine,
    this._now = DateTime.now,
  }) : page = held.page,
       expiresAt = null,
       isFromBefore = true,
       _isHeld = true {
    if (held._isClosed) {
      _phase = WebSignInPhase.ended;
      _end = WebSignInEnd.crashed;
      return;
    }
    held._isClosed = true;
    _visit = held._visit;
    _line = held._line..to = this;
    _address = held._address;
    _isLoading = held._isLoading;
    _phase = WebSignInPhase.open;
  }

  final WebPage page;
  DateTime? expiresAt;

  /// Whether the page was open before somebody left the app.
  final bool isFromBefore;
  final WebEngine _engine;
  final DateTime Function() _now;

  /// How often it looks whether the page has set a cookie by itself, and whether
  /// the time is over.
  static const lookEvery = Duration(seconds: 1);

  /// How long a page that says "signed in" may take until all values are there.
  static const patience = Duration(seconds: 10);

  /// How long the engine may take to close a window. One that never answers must
  /// hold up neither a new beginning nor the way out.
  static const closing = Duration(seconds: 5);

  /// Longer than any cookie or header a browser would send.
  static const maxValue = 16 * 1024;

  WebSignInPhase get phase => _phase;
  var _phase = WebSignInPhase.starting;

  WebObstacle? get obstacle => _obstacle;
  WebObstacle? _obstacle;

  WebSignInEnd? get end => _end;
  WebSignInEnd? _end;

  /// The window of the engine, while [phase] is [WebSignInPhase.open].
  /// Null too as long as nobody knows whether one from before is still there.
  WebVisit? get visit =>
      _phase == WebSignInPhase.open && (!isFromBefore || _isFound)
      ? _visit
      : null;
  var _isFound = false;
  WebVisit? _visit;

  /// Whether the app is dark. The page is asked to be so too.
  bool get isDark => _isDark;
  var _isDark = false;
  set isDark(bool isDark) {
    if (isDark == _isDark) return;
    _isDark = isDark;
    _visit?.setDark(isDark: isDark);
  }

  /// Whether no bridge waits for the page yet, see [adopt].
  bool _isHeld;

  /// What the engine speaks to, so that the page can get another owner.
  _Line? _line;

  /// Where the page is: the whole host, since nobody but the user knows
  /// whether it is the right one. Empty until the first page is there.
  String get host => _hostOf(_address);
  var _address = '';

  bool get isLoading => _isLoading;
  var _isLoading = true;

  /// The host that the page last wanted to open and may not, until the page
  /// goes on. Empty for an address that has none.
  String? get refusedHost => _refusedHost;
  String? _refusedHost;

  /// Whether that was only a part of the page, such as a security check, or can
  /// have been one. What is said then has to be true of a whole page too.
  bool get isPartRefused => _isPartRefused;
  var _isPartRefused = false;

  /// Whether the page says that it is done, but something is missing that the
  /// bridge needs.
  bool get isMissing => _isMissing;
  var _isMissing = false;

  /// Somebody at the keyboard wants to leave the page.
  VoidCallback? onLeavePage;

  /// The values by their IDs, or null if it was cancelled or cannot be. Comes
  /// once, after everything on the page was erased, or after [closing] if the
  /// engine does not say so.
  Future<Map<String, Secret>?> get result => _result.future;
  final _result = Completer<Map<String, Secret>?>();

  /// Each beginning has a number of its own, so that nothing of an earlier one
  /// counts.
  var _round = 0;
  Timer? _looking;
  Timer? _patience;
  var _fromRequests = <String, String>{};
  var _fromScript = <String, String>{};

  /// The round in which it looks for the values. An engine that never answers
  /// must hold up neither the end of the time nor a new beginning.
  int? _lookingIn;
  var _lookAgain = false;
  var _isDisposed = false;

  /// A bridge has asked for exactly this page, until [expiresAt]. From now on
  /// what it gives is looked for.
  void adopt({DateTime? expiresAt}) {
    if (!_isHeld || _isOver) return;
    _isHeld = false;
    this.expiresAt = expiresAt;
    if (_phase != WebSignInPhase.open) return;
    _watch();
    unawaited(_look());
    if (page.scripts?.collect != null) unawaited(_runScript());
  }

  /// Gives the open page away and ends this, without a result. What the page has
  /// given so far is dropped. Null if there is none.
  HeldPage? letGo() {
    final visit = _phase == WebSignInPhase.open ? _visit : null;
    final line = _line;
    if (_isOver || visit == null || line == null) return null;
    final held = HeldPage._(page, visit, line, _address, _isLoading);
    _visit = null;
    _line = null;
    unawaited(_closeVisit());
    _phase = WebSignInPhase.done;
    _finish(null);
    return held;
  }

  Future<void> start() async {
    if (isFromBefore) return _seek();
    _obstacle = webObstacle(page, await _engine.look());
    if (_isOver) return;
    if (_obstacle != null) return _go(WebSignInPhase.impossible);
    if (page.needsReview) return _go(WebSignInPhase.review);
    await _open();
  }

  /// How long a page from before may take to say where it is, and how often it is
  /// asked: one that is just going on to the next cannot answer.
  static const _finding = Duration(seconds: 2);
  static const _mostTries = 3;

  /// A system that needs memory ends the engine of an app out of sight, and says
  /// so late or never: the page is then empty. So it is asked for its address,
  /// and for nothing else, before anybody sees it.
  Future<void> _seek() async {
    final visit = _visit;
    for (var i = 0; i < _mostTries; i++) {
      if (visit == null || visit != _visit || _isOver) return;
      final at = await visit
          .run('location.href')
          .timeout(_finding, onTimeout: () => null)
          // An engine that is gone can refuse in any way.
          .onError((_, _) => null);
      if (visit != _visit || _isOver) return;
      if (at is String && page.allows(at)) {
        _isFound = true;
        return _changed();
      }
      if (i + 1 < _mostTries) await Future<void>.delayed(lookEvery);
    }
    if (visit == _visit && !_isOver) _stop(WebSignInEnd.crashed);
  }

  /// The user has seen where the page leads, and what is taken from it.
  Future<void> agree() async {
    if (_phase == WebSignInPhase.review) await _open();
  }

  /// From the beginning, with a fresh profile.
  Future<void> again() async {
    if (_phase != WebSignInPhase.open && _phase != WebSignInPhase.ended) return;
    await _open();
  }

  /// Ends it here. Everything the page has left is erased.
  Future<void> cancel() async {
    if (_isOver) return;
    await _closeVisit();
    _finish(null);
  }

  @override
  void dispose() {
    _isDisposed = true;
    unawaited(_closeVisit());
    _finish(null);
    super.dispose();
  }

  bool get _isOver => _isDisposed || _result.isCompleted;

  bool get _isExpired => expiresAt != null && !_now().isBefore(expiresAt!);

  void _go(WebSignInPhase phase) {
    if (_isDisposed) return;
    _phase = phase;
    notifyListeners();
  }

  void _changed() {
    if (!_isDisposed) notifyListeners();
  }

  void _finish(Map<String, Secret>? values) {
    if (!_result.isCompleted) _result.complete(values);
  }

  Future<void> _open() async {
    _go(WebSignInPhase.starting);
    await _closeVisit();
    if (_isOver) return;
    if (_isExpired) return _stop(WebSignInEnd.expired);
    final round = _round;
    _address = '';
    _isLoading = true;
    _refusedHost = null;
    _isMissing = false;
    _end = null;
    _watch();
    final WebVisit visit;
    try {
      visit = await _engine.open(_wishes, _line = _Line()..to = this);
    } on WebUnavailable {
      if (round == _round) _stop(WebSignInEnd.crashed);
      return;
    }
    // Cancelled or expired meanwhile.
    if (round != _round || _isOver) return visit.close();
    _visit = visit;
    // It may have changed while the window opened.
    visit.setDark(isDark: _isDark);
    _go(WebSignInPhase.open);
    if (mayOpen('${page.start}', isFrame: false)) {
      visit.load('${page.start}');
    } else {
      _stop(WebSignInEnd.unreachable);
    }
  }

  void _watch() => _looking = Timer.periodic(lookEvery, (_) {
    if (_isExpired) return _stop(WebSignInEnd.expired);
    unawaited(_look());
  });

  static bool get _isTouch => switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.android => true,
    _ => false,
  };

  WebWishes get _wishes => WebWishes(
    // A service that turns away a browser with another name gets none.
    userAgent: page.asItself ? null : page.userAgent,
    // On a touch screen a page that takes the window for one of a computer can
    // refuse its form. A bridge that knows of that brings a script along, which
    // the way through the chat does not have.
    asDesktop:
        page.asDesktop &&
        !page.asItself &&
        (!_isTouch || page.scripts?.atStart != null),
    isDark: _isDark,
    scriptAtStart: page.scripts?.atStart,
    headers: {
      for (final value in page.values)
        for (final place in value.places)
          if (place.source == WebSource.header) place.key.toLowerCase(),
    },
    cookies: [
      for (final cookie in page.cookies)
        if (page.allows('https://${cookie.domain}/'))
          PageCookie(
            name: cookie.name,
            value: cookie.value.use((value) => value),
            domain: cookie.domain,
            path: cookie.path,
            isHttpOnly: cookie.isHttpOnly,
          ),
    ],
  );

  Future<void> _closeVisit() async {
    _round++;
    _looking?.cancel();
    _patience?.cancel();
    _patience = null;
    _fromRequests = {};
    _fromScript = {};
    final visit = _visit;
    _visit = null;
    await visit?.close().timeout(closing, onTimeout: () {});
  }

  void _stop(WebSignInEnd end) {
    if (_isOver) return;
    unawaited(_closeVisit());
    _end = end;
    _go(WebSignInPhase.ended);
  }

  // What the page does.

  @override
  bool mayOpen(String address, {required bool isFrame}) =>
      _mayOpen(page, address, isFrame: isFrame);

  static bool _mayOpen(WebPage page, String address, {required bool isFrame}) =>
      page.allows(address) ||
      // Empty, or written by a page that was allowed. Never the page itself.
      isFrame && (address == 'about:blank' || address == 'about:srcdoc');

  @override
  void onWindow(String address) {
    // Nothing opens beside the window. A page of the service opens in it.
    if (page.allows(address)) return _visit?.load(address);
    onRefused(WebRefusal.window, address);
  }

  @override
  void onRefused(WebRefusal what, String address) {
    _refusedHost = _hostOf(address);
    _isPartRefused = what == WebRefusal.frame || what == WebRefusal.pageOrFrame;
    _changed();
  }

  @override
  void onAddress(String address) {
    if (_visit == null) return;
    if (!page.allows(address)) {
      return _stop(WebSignInEnd.ledOut);
    }
    if (address == _address) return;
    _address = address;
    _refusedHost = null;
    if (page.finishedAt == null || page.isFinishedAt(address)) {
      unawaited(_look());
    } else {
      _patience?.cancel();
      _patience = null;
      _isMissing = false;
    }
    _changed();
  }

  @override
  void onLoading({required bool isLoading}) {
    _isLoading = isLoading;
    _changed();
  }

  @override
  void onLoaded() => unawaited(_runScript());

  @override
  void onRequest(String address, Map<String, String> headers) {
    if (_visit == null || _isHeld) return;
    var isNew = false;
    for (final value in page.values) {
      for (final place in value.places) {
        final found = headers[place.key.toLowerCase()];
        if (place.source == WebSource.header &&
            found != null &&
            page.mayRead(place, address) &&
            _isGood(value, found)) {
          // The last one counts: the first ones are often from before.
          _fromRequests[value.id] = found;
          isNew = true;
        }
      }
    }
    if (isNew) unawaited(_look());
  }

  @override
  void onProblem(WebProblem problem) {
    if (_visit == null) return;
    _stop(switch (problem) {
      WebProblem.unreachable => WebSignInEnd.unreachable,
      WebProblem.notSecure => WebSignInEnd.notSecure,
      WebProblem.crashed => WebSignInEnd.crashed,
    });
  }

  @override
  void onLeave() => onLeavePage?.call();

  // The values.

  static bool _isGood(WebValue value, String found) =>
      found.length <= maxValue && value.accepts(found);

  Future<void> _runScript() async {
    final script = page.scripts?.collect;
    final visit = _visit;
    final address = _address;
    if (_isHeld || script == null || visit == null) return;
    if (!page.allows(address)) return;
    final said = await visit.run(script);
    // The answer of a page that has gone since counts only within the limits.
    if (visit != _visit || !page.allows(_address)) return;
    if (said is! Map<String, Object?>) return;
    for (final value in page.values) {
      if (said[value.id] case final String found when _isGood(value, found)) {
        _fromScript[value.id] = found;
      }
    }
    await _look();
  }

  /// Takes what is there. Ends the sign-in if that is everything.
  Future<void> _look() async {
    if (_isHeld) return;
    if (_lookingIn == _round) {
      _lookAgain = true;
      return;
    }
    final round = _lookingIn = _round;
    try {
      do {
        _lookAgain = false;
        await _lookOnce();
      } while (_lookAgain && round == _round);
    } finally {
      if (_lookingIn == round) _lookingIn = null;
    }
  }

  Future<void> _lookOnce() async {
    final visit = _visit;
    if (visit == null) return;
    if (_isExpired) return _stop(WebSignInEnd.expired);
    if (page.finishedAt != null && !page.isFinishedAt(_address)) return;
    if (!page.allows(_address)) return;
    final cookies = await visit.cookies();
    final address = _address;
    if (visit != _visit || !page.allows(address)) return;
    if (page.finishedAt != null && !page.isFinishedAt(address)) return;
    final values = <String, Secret>{};
    var isAll = true;
    for (final value in page.values) {
      final found = _find(value, visit, address, cookies);
      if (found != null) {
        values[value.id] = Secret(found);
      } else if (!value.isOptional) {
        isAll = false;
      }
    }
    if (isAll) {
      await _closeVisit();
      if (_isOver) return;
      _go(WebSignInPhase.done);
      return _finish(values);
    }
    if (page.finishedAt != null) {
      _patience ??= Timer(patience, () {
        _isMissing = true;
        _changed();
      });
    }
  }

  String? _find(
    WebValue value,
    WebVisit visit,
    String address,
    List<PageCookie> cookies,
  ) {
    for (final place in value.places) {
      final found = switch (place.source) {
        WebSource.cookie => _cookie(place, address, cookies),
        WebSource.cookieHeader when page.mayRead(place, address) => cookieLine(
          address,
          cookies,
        ),
        WebSource.userAgent when page.mayRead(place, address) =>
          visit.userAgent,
        WebSource.redirectUrl when page.mayRead(place, address) => address,
        // These have come with the requests.
        _ => null,
      };
      if (found != null && _isGood(value, found)) return found;
    }
    return _fromRequests[value.id] ?? _fromScript[value.id];
  }

  String? _cookie(WebPlace place, String address, List<PageCookie> cookies) {
    // The one that the page would send now goes before one of another part of
    // the service.
    for (final (list, at) in [
      (_sentTo(address, cookies), (PageCookie _) => address),
      (cookies, (PageCookie cookie) => 'https://${cookie.domain}/'),
    ]) {
      for (final cookie in list) {
        if (cookie.name == place.key && page.mayRead(place, at(cookie))) {
          return cookie.value;
        }
      }
    }
    return null;
  }

  /// What a browser would send to [address] in one line. Null without any.
  @visibleForTesting
  static String? cookieLine(String address, List<PageCookie> cookies) {
    final sent = _sentTo(address, cookies);
    return sent.isEmpty
        ? null
        : sent.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
  }

  /// Longer paths first, as RFC 6265 says.
  static List<PageCookie> _sentTo(String address, List<PageCookie> cookies) {
    final uri = Uri.parse(address);
    final path = uri.path.isEmpty ? '/' : uri.path;
    return [
      for (final cookie in cookies)
        if ((uri.host == cookie.domain ||
                cookie.isForSubdomains &&
                    uri.host.endsWith('.${cookie.domain}')) &&
            (path == cookie.path ||
                path.startsWith(
                  cookie.path.endsWith('/') ? cookie.path : '${cookie.path}/',
                )))
          cookie,
    ]..sort((a, b) => b.path.length.compareTo(a.path.length));
  }

  /// What a link into another app has in that place is no host.
  static String _hostOf(String address) => switch (Uri.tryParse(address)) {
    final uri? when uri.isScheme('https') || uri.isScheme('http') => uri.host,
    _ => '',
  };
}

/// Hands everything on to whoever owns the page now. Nothing opens for a page
/// without an owner.
final class _Line implements WebWatcher {
  WebWatcher? to;

  @override
  bool mayOpen(String address, {required bool isFrame}) =>
      to?.mayOpen(address, isFrame: isFrame) ?? false;
  @override
  void onWindow(String address) => to?.onWindow(address);
  @override
  void onRefused(WebRefusal what, String address) =>
      to?.onRefused(what, address);
  @override
  void onAddress(String address) => to?.onAddress(address);
  @override
  void onLoading({required bool isLoading}) =>
      to?.onLoading(isLoading: isLoading);
  @override
  void onLoaded() => to?.onLoaded();
  @override
  void onRequest(String address, Map<String, String> headers) =>
      to?.onRequest(address, headers);
  @override
  void onProblem(WebProblem problem) => to?.onProblem(problem);
  @override
  void onLeave() => to?.onLeave();
}

/// A page that is open in the engine while nobody sees it. Holds its limits and
/// its address, and nothing of whoever had opened it. It takes nothing from the
/// page: no cookie, no header and no result of a script.
final class HeldPage implements WebWatcher {
  HeldPage._(
    this.page,
    this._visit,
    this._line,
    this._address,
    this._isLoading,
  ) {
    _line.to = this;
  }

  final WebPage page;
  final WebVisit _visit;
  final _Line _line;
  String _address;
  bool _isLoading;

  /// Closed, or handed on to a [WebSignIn].
  var _isClosed = false;
  bool get isClosed => _isClosed;

  /// Whether it is closed because the system has ended the engine or the line to
  /// the page. Then the same page can be opened again.
  var _isGone = false;
  bool get isGone => _isGone;

  /// Erases everything that the page has left.
  void close() {
    if (_isClosed) return;
    _isClosed = true;
    _line.to = null;
    unawaited(_visit.close());
  }

  @override
  bool mayOpen(String address, {required bool isFrame}) =>
      WebSignIn._mayOpen(page, address, isFrame: isFrame);

  @override
  void onAddress(String address) =>
      page.allows(address) ? _address = address : close();

  @override
  void onLoading({required bool isLoading}) => _isLoading = isLoading;

  @override
  void onProblem(WebProblem problem) {
    if (_isClosed) return;
    _isGone = problem != WebProblem.notSecure;
    close();
  }

  // Nobody is there who could want or see it.
  @override
  void onWindow(String address) {}
  @override
  void onRefused(WebRefusal what, String address) {}
  @override
  void onLoaded() {}
  @override
  void onRequest(String address, Map<String, String> headers) {}
  @override
  void onLeave() {}
}
