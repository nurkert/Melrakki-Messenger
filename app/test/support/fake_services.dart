// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_timeline.dart';

FoundService foundService(
  String service,
  String name, {
  String? bot,
  Set<ServiceDoubt> doubts = const {},
  Set<String> otherNames = const {},
  int? chats,
  bool isAtLeast = false,
  bool isReserved = false,
  bool isUsual = false,
  bool isTyped = false,
  List<String> accounts = const [],
}) {
  final id = bot ?? '@${service}bot:example.org';
  return FoundService(
    id: '$id $service',
    service: service,
    name: name,
    bot: id,
    doubts: doubts,
    otherNames: otherNames,
    chats: chats,
    isAtLeast: isAtLeast,
    isReserved: isReserved,
    isUsual: isUsual,
    isTyped: isTyped,
    accounts: accounts,
  );
}

/// The bridges of an account without a server. What is there can be set, and a
/// yes does what it does with a real one.
final class FakeServices with FakeCalls implements ChatServices {
  /// What looking finds.
  List<FoundService> there = [];
  List<FoundService>? _found;
  List<ShownService> _shown = [];
  List<SignedOutService> _out = [];
  List<UnreadableService> _unreadable = [];
  int _arriving = 0;

  /// What looking does not find.
  List<String> missing = const [];
  bool _isLooking = false;

  /// What asking for the usual names finds, and whether the server left
  /// something open.
  List<FoundService> named = const [];
  bool leavesOpen = false;

  /// What a typed one is by now.
  FoundService? typedNow;
  List<FoundService>? _byName;
  bool _isSearching = false;

  /// What comes of each typed ID, also with the service behind a space.
  final addresses = <String, TypedAddress>{};

  /// Whether one can sign in at what the user says yes to.
  bool canSignIn = false;

  /// What the next yes comes to, by the ID of the service.
  final problems = <String, ServiceProblem>{};

  /// What the chats are after each change.
  void Function(List<ShownService> shown)? onShown;

  final _changes = StreamController<ServicesNow>.broadcast();

  @override
  ServicesNow get now => ServicesNow(
    unanswered: {for (final one in there) one.bot},
    found: _found,
    isLooking: _isLooking,
    byName: _byName,
    typed: typedNow,
    isSearching: _isSearching,
    isSearchOpen: _byName != null && leavesOpen,
    shown: _shown,
    signedOut: _out,
    unreadable: _unreadable,
    out: _goneOut,
    signedIn: _signedIn,
    arriving: _arriving,
    missing: _found == null ? const [] : missing,
  );

  @override
  Stream<ServicesNow> get changes => _changes.stream;

  void tell() => _changes.add(now);

  set found(List<FoundService> value) {
    there = value;
    _found = null;
    tell();
  }

  List<ShownService> get shown => _shown;
  set shown(List<ShownService> value) {
    _shown = value;
    tell();
  }

  set signedOut(List<SignedOutService> value) {
    _out = value;
    tell();
  }

  set unreadable(List<UnreadableService> value) {
    _unreadable = value;
    tell();
  }

  Map<String, AccountsOut> _goneOut = const {};
  set out(Map<String, AccountsOut> value) {
    _goneOut = value;
    tell();
  }

  Map<String, Map<String, DateTime>> _signedIn = const {};
  set signedIn(Map<String, Map<String, DateTime>> value) {
    _signedIn = value;
    tell();
  }

  set arriving(int value) {
    _arriving = value;
    tell();
  }

  @override
  Future<void> look() async {
    _isLooking = true;
    await call('look');
    _isLooking = false;
    _found = [...there];
    tell();
  }

  @override
  Future<void> search() async {
    _isSearching = true;
    tell();
    await call('search');
    _isSearching = false;
    _byName = [...named];
    tell();
  }

  @override
  Future<TypedAddress> typed(String address, {String? service}) async {
    final asked = [address, ?service].join(' ');
    await call('typed $asked');
    return addresses[asked] ??
        const TypedAddress.not(AddressProblem.notAnAddress);
  }

  @override
  Future<ServiceProblem?> show(FoundService service) async {
    await call('show ${service.bot}');
    if (problems.remove(service.id) case final problem?) return problem;
    there = [...there]..removeWhere((one) => one.id == service.id);
    _found = [...?_found]..removeWhere((one) => one.id == service.id);
    _byName = _byName?.where((one) => one.id != service.id).toList();
    shown = [
      ..._shown,
      ShownService(
        id: service.id,
        service: service.service,
        name: service.name,
        bot: service.bot,
        canSignIn: canSignIn,
        hasAccounts: canSignIn,
      ),
    ];
    onShown?.call(_shown);
    return null;
  }

  @override
  Future<ServiceProblem?> showAgain(ShownService service) async {
    await call('again ${service.bot}');
    if (problems.remove(service.id) case final problem?) return problem;
    shown = [
      for (final one in _shown)
        one.id == service.id
            ? ShownService(
                id: one.id,
                service: one.service,
                name: one.name,
                bot: one.bot,
              )
            : one,
    ];
    onShown?.call(_shown);
    return null;
  }

  @override
  Future<ServiceProblem?> stopShowing(String id) async {
    await call('stop $id');
    if (problems.remove(id) case final problem?) return problem;
    final gone = _shown.firstWhere((one) => one.id == id);
    _shown = [..._shown]..remove(gone);
    there = [...there, foundService(gone.service, gone.name, bot: gone.bot)];
    onShown?.call(_shown);
    await look();
    return null;
  }

  @override
  Future<void> dismiss(SignedOutService service) async {
    await call('dismiss ${service.login}');
    signedOut = [..._out]..remove(service);
  }

  @override
  Future<void> dismissUnreadable(UnreadableService service) async {
    await call('dismiss ${service.chatId}');
    unreadable = [..._unreadable]..remove(service);
  }

  Future<void> close() => _changes.close();
}
