// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_web/app_web.dart';
import 'package:flutter/widgets.dart';

/// An engine without pages: the test says what happens.
class FakeWebEngine implements WebEngine {
  FakeWebEngine([this.abilities = WebAbilities.onLinux]);

  WebAbilities abilities;

  /// Every window that was opened, the last one at the end.
  final visits = <FakeVisit>[];
  var fails = false;

  /// Holds the next opening back.
  Completer<void>? holds;

  FakeVisit get visit => visits.last;

  @override
  Future<WebAbilities> look() async => abilities;

  @override
  Future<WebVisit> open(WebWishes wishes, WebWatcher watcher) async {
    await holds?.future;
    if (fails) throw const WebUnavailable();
    final visit = FakeVisit(wishes, watcher);
    visits.add(visit);
    return visit;
  }
}

class FakeVisit implements WebVisit {
  FakeVisit(this.wishes, this.watcher);

  final WebWishes wishes;
  final WebWatcher watcher;
  final loaded = <String>[];
  final jar = <PageCookie>[];
  final scripts = <String>[];
  Object? says;
  Completer<void>? holdsCookies;
  Completer<void>? holdsClosing;
  var isClosed = false;

  /// Where the page is. Empty if the system has ended the engine, which then
  /// says nothing.
  var address = '';
  var asked = 0;

  @override
  String get userAgent => 'Engine/1';

  @override
  Widget surface({double radius = 0, Color? around}) =>
      const SizedBox.expand(key: ValueKey('page'));

  late var isDark = wishes.isDark;

  @override
  void setDark({required bool isDark}) => this.isDark = isDark;

  @override
  void load(String address) => loaded.add(this.address = address);

  @override
  Future<List<PageCookie>> cookies() async {
    asked++;
    await holdsCookies?.future;
    return [...jar];
  }

  @override
  Future<Object?> run(String script) async {
    if (script == 'location.href') return address.isEmpty ? null : address;
    scripts.add(script);
    return says;
  }

  @override
  Future<void> close() async {
    isClosed = true;
    await holdsClosing?.future;
  }

  void set(String name, String value, {String domain = 'service.test'}) => jar
    ..removeWhere((cookie) => cookie.name == name && cookie.domain == domain)
    ..add(PageCookie(name: name, value: value, domain: domain));

  /// As an engine does it: asked first, then there.
  bool go(String address, {bool isFrame = false}) {
    final may = watcher.mayOpen(address, isFrame: isFrame);
    if (!may) {
      watcher.onRefused(isFrame ? WebRefusal.frame : WebRefusal.page, address);
    } else if (!isFrame) {
      this.address = address;
      watcher
        ..onLoading(isLoading: true)
        ..onAddress(address)
        ..onLoading(isLoading: false)
        ..onLoaded();
    }
    return may;
  }
}
