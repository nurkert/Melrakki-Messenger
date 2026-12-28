// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import 'web_abilities.dart';

/// Opens pages. One for the whole app; tests have their own.
abstract interface class WebEngine {
  Future<WebAbilities> look();

  /// A window with a fresh profile and nothing in it yet. Throws a
  /// [WebUnavailable] if there cannot be one.
  Future<WebVisit> open(WebWishes wishes, WebWatcher watcher);
}

final class WebUnavailable implements Exception {
  const WebUnavailable();

  @override
  String toString() => 'WebUnavailable';
}

/// A cookie. Never prints itself.
@immutable
final class PageCookie {
  const PageCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.path = '/',
    this.isHttpOnly = false,
    this.isForSubdomains = true,
  });

  final String name;
  final String value;

  /// Without a dot before it.
  final String domain;
  final String path;
  final bool isHttpOnly;

  /// Whether the domains below [domain] get it too.
  final bool isForSubdomains;

  @override
  String toString() => 'PageCookie';
}

/// What a visit begins with.
@immutable
final class WebWishes {
  const WebWishes({
    this.userAgent,
    this.asDesktop = false,
    this.isDark = false,
    this.cookies = const [],
    this.scriptAtStart,
    this.headers = const {},
  });

  /// Null leaves it to the engine.
  final String? userAgent;
  final bool asDesktop;

  /// Whether the page is asked to be dark, as `prefers-color-scheme` says it.
  final bool isDark;

  /// Are there before the first page. For encrypted pages only.
  final List<PageCookie> cookies;

  /// Runs before the scripts of each page, only in its main frame.
  final String? scriptAtStart;

  /// The names of the headers to be told about. No other one leaves the engine.
  final Set<String> headers;
}

enum WebRefusal {
  page,
  frame,

  /// One of the two. Not every engine can say which.
  pageOrFrame,
  window,
  download,

  /// The page asked for a file of this device.
  file,
}

enum WebProblem {
  /// The server could not be reached or did not answer.
  unreachable,

  /// The certificate is not one that the system trusts. There is no way past.
  notSecure,

  /// The engine has ended.
  crashed,
}

/// Decides for one visit, and hears what happens there. All addresses come from
/// the page and are not to be trusted.
abstract interface class WebWatcher {
  /// Asked for every page and every frame before a request leaves, also for
  /// each address that another one leads on to. A frame can also be empty or
  /// written by its page, which are the addresses `about:blank` and
  /// `about:srcdoc`.
  bool mayOpen(String address, {required bool isFrame});

  /// The page wanted a window of its own at [address]. None was opened.
  void onWindow(String address);

  /// Something was refused. [address] is empty if none belongs to it.
  void onRefused(WebRefusal what, String address);

  /// The page at [address] is in the window now, or it has changed its own.
  void onAddress(String address);

  void onLoading({required bool isLoading});

  /// The document at the last address of [onAddress] is complete.
  void onLoaded();

  /// A request with some of [WebWishes.headers], by their names in small
  /// letters. It may still fail.
  void onRequest(String address, Map<String, String> headers);

  void onProblem(WebProblem problem);

  /// Somebody at the keyboard wants to leave the page, with Esc.
  void onLeave();
}

/// One window of the engine with a profile of its own.
abstract interface class WebVisit {
  /// How it names itself to servers.
  String get userAgent;

  /// Where the page is seen. Only once at a time. Nothing is drawn there until
  /// the page has something to show, so what lies below is seen. [radius] is
  /// that of the two lower corners, and [around] the colour outside of them.
  /// Only an engine whose view lies above Flutter needs them; any other one is
  /// clipped by whoever shows it.
  Widget surface({double radius = 0, Color? around});

  /// See [WebWishes.isDark].
  void setDark({required bool isDark});

  void load(String address);

  /// All cookies of this profile.
  Future<List<PageCookie>> cookies();

  /// Runs [script] in the page and waits for what it returns, a promise
  /// included. Null if it fails or returns nothing that JSON can say.
  Future<Object?> run(String script);

  /// Ends it and erases the profile. Done when nothing of it is left.
  Future<void> close();
}
