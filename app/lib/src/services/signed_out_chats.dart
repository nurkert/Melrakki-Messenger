// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/partings.dart';
import '../chats/session_providers.dart';
import '../shared/clock.dart';
import 'services_providers.dart';

/// A chat that is out of the list because nothing comes through [account] at
/// the connection [service]. The account is null where nobody can tell it.
typedef SetAside = ({String service, String? account, HiddenSince since});

/// Accounts by the connection, with the time at which it was heard last that
/// they are signed out.
typedef GoneAccounts = Map<String, Map<String, DateTime>>;

/// What the user has decided about the chats of accounts that are signed out.
@immutable
final class SignedOutDecision {
  const SignedOutDecision({
    this.accounts = const {},
    this.chats = const {},
    this.asked = const {},
  });

  /// Reads what [write] has made. Whatever is odd is left out: then the chats
  /// are in the list.
  factory SignedOutDecision.read(String? text) {
    try {
      final json = jsonDecode(text ?? '{}') as Map<String, Object?>;
      GoneAccounts accounts(String name) => {
        for (final MapEntry(:key, :value)
            in (json[name] as Map<String, Object?>? ?? const {}).entries)
          key: {
            for (final MapEntry(key: login, value: time)
                in (value! as Map<String, Object?>).entries)
              login: _time(time),
          },
      };
      return SignedOutDecision(
        accounts: accounts('accounts'),
        asked: accounts('asked'),
        chats: {
          for (final MapEntry(:key, :value)
              in (json['chats'] as Map<String, Object?>? ?? const {}).entries)
            if (value case [
              final String service,
              final String? account,
              final int time,
              final String? message,
            ])
              key: (
                service: service,
                account: account,
                since: (time: _time(time), message: message),
              ),
        },
      );
    } on Object {
      return const SignedOutDecision();
    }
  }

  /// Those whose chats are to be out of the list.
  final GoneAccounts accounts;

  /// By their ID.
  final Map<String, SetAside> chats;

  /// Those of which the user has heard the question.
  final GoneAccounts asked;

  static DateTime _time(Object? value) =>
      DateTime.fromMillisecondsSinceEpoch(value! as int, isUtc: true);

  /// Null if there is nothing to keep.
  String? write() {
    Map<String, Object?> plain(GoneAccounts all) => {
      for (final MapEntry(:key, :value) in all.entries)
        key: {
          for (final MapEntry(key: login, value: time) in value.entries)
            login: time.millisecondsSinceEpoch,
        },
    };
    if (accounts.isEmpty && chats.isEmpty && asked.isEmpty) return null;
    return jsonEncode({
      'accounts': plain(accounts),
      'asked': plain(asked),
      'chats': {
        for (final MapEntry(:key, value: one) in chats.entries)
          key: [
            one.service,
            one.account,
            one.since.time.millisecondsSinceEpoch,
            one.since.message,
          ],
      },
    });
  }

  SignedOutDecision _with({
    GoneAccounts? accounts,
    Map<String, SetAside>? chats,
    GoneAccounts? asked,
  }) => SignedOutDecision(
    accounts: accounts ?? this.accounts,
    chats: chats ?? this.chats,
    asked: asked ?? this.asked,
  );
}

/// The chats of accounts that are signed out, which the user has put out of the
/// list until they are signed in there again. Only on this device, and nobody
/// hears of it. All are there again once the account is, and a single one with
/// its next message.
final signedOutChatsProvider =
    NotifierProvider<SignedOutChats, SignedOutDecision>(SignedOutChats.new);

final class SignedOutChats extends Notifier<SignedOutDecision> {
  static const _name = 'signed_out_chats';

  @override
  SignedOutDecision build() {
    ref
      ..watch(userIdProvider)
      // A provider may not change while another one does.
      ..listen(servicesProvider, (_, _) => scheduleMicrotask(_review))
      ..listen(chatsProvider, (_, _) => scheduleMicrotask(_review));
    scheduleMicrotask(_review);
    return SignedOutDecision.read(ref.read(localStoreProvider)[_name]);
  }

  void _set(SignedOutDecision next) {
    state = next;
    ref.read(localStoreProvider)[_name] = next.write();
  }

  /// Whether [chat] has something new since it was put out of the list.
  static bool isOver(Chat chat, SetAside aside) => aside.since.message == null
      // What was the last message was not known, so an old one can come.
      ? chat.lastMessage?.time.isAfter(aside.since.time) ?? false
      : HiddenChats.isOver(chat, aside.since);

  /// Takes the chats of [service] whose account is signed out out of the list.
  void hide(String service) {
    final gone = ref.read(servicesProvider).out[service];
    if (gone == null) return;
    final since = _timesOf(service, gone);
    final newest = since.values.fold(
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      (a, b) => b.isAfter(a) ? b : a,
    );
    _set(
      state._with(
        accounts: _adding(state.accounts, service, since),
        asked: _adding(state.asked, service, since),
        chats: {
          ...state.chats,
          for (final chat in _deadIn(
            service,
            ref.read(servicesProvider),
            ref.read(chatsProvider),
            aside: _asideIn(state.chats, ref.read(chatsProvider)),
            hidden: ref.read(hiddenChatsProvider).keys,
          ))
            chat.id: (
              service: service,
              account: chat.bridge!.account,
              since: switch (chat.lastMessage) {
                final last? when !chat.isLastUnknown => (
                  time: last.time,
                  message: last.key,
                ),
                final last => (
                  time: last != null && last.time.isAfter(newest)
                      ? last.time
                      : newest,
                  message: null,
                ),
              },
            ),
        },
      ),
    );
  }

  /// Brings all chats of [service] back into the list. Nobody is asked about
  /// them again.
  void show(String service) => _set(
    state._with(
      accounts: {...state.accounts}..remove(service),
      chats: {
        for (final MapEntry(:key, :value) in state.chats.entries)
          if (value.service != service) key: value,
      },
    ),
  );

  /// The user has heard the question about what is signed out at [service] now,
  /// so it does not come again before an account was there in between.
  void answered(String service) {
    // As the account says it: [servicesProvider] hears of it a little later.
    final gone = ref.read(accountProvider).services.now.out[service];
    if (gone == null) return;
    _set(
      state._with(
        asked: _adding(state.asked, service, _timesOf(service, gone)),
      ),
    );
  }

  static Map<String, DateTime> _timesOf(String service, AccountsOut gone) => {
    for (final login in gone.accounts)
      login: gone.since[login] ?? clockTime().toUtc(),
  };

  static GoneAccounts _adding(
    GoneAccounts all,
    String service,
    Map<String, DateTime> since,
  ) => {
    ...all,
    service: {...?all[service], ...since},
  };

  /// Only what is heard after the decision counts: right after a start not
  /// everything that the bots have said is known yet.
  static Map<String, DateTime> _stillGone(
    Map<String, DateTime> gone,
    Map<String, DateTime> signedIn,
  ) => {
    for (final MapEntry(key: login, value: since) in gone.entries)
      if (login.isEmpty
          ? signedIn.isEmpty
          : !(signedIn[login]?.isAfter(since) ?? false))
        login: since,
  };

  /// What is over comes back, and stays.
  void _review() {
    if (!ref.mounted) return;
    final SignedOutDecision(:accounts, :chats, :asked) = state;
    if (accounts.isEmpty && chats.isEmpty && asked.isEmpty) return;
    final now = ref.read(servicesProvider);
    final shown = {for (final one in now.shown) one.id};
    bool isThere(String service) => !now.isSure || shown.contains(service);
    GoneAccounts left(GoneAccounts all) => {
      for (final MapEntry(key: service, value: gone) in all.entries)
        if (isThere(service))
          if (_stillGone(gone, now.signedIn[service] ?? const {})
              case final still when still.isNotEmpty)
            service: still,
    };
    final gone = left(accounts);
    bool isGone(SetAside one) {
      final before = accounts[one.service] ?? const {};
      final still = gone[one.service] ?? const {};
      return one.account == null
          // Any account that works could be the one of this chat.
          ? still.length == before.length &&
                still.isNotEmpty &&
                !(now.signedIn[one.service]?.keys.any(
                      (login) => !before.containsKey(login),
                    ) ??
                    false)
          : still.containsKey(one.account);
    }

    final all = {for (final chat in ref.read(chatsProvider)) chat.id: chat};
    final next = state._with(
      accounts: gone,
      asked: left(asked),
      chats: {
        for (final MapEntry(key: id, value: one) in chats.entries)
          if (isGone(one) && !(all[id] != null && isOver(all[id]!, one)))
            id: one,
      },
    );
    if (next.write() != state.write()) _set(next);
  }
}

/// The IDs of the chats that are out of the list for that reason.
final asideChatsProvider = Provider<Set<String>>((ref) {
  final aside = ref.watch(signedOutChatsProvider.select((now) => now.chats));
  if (aside.isEmpty) return const {};
  return _asideIn(aside, ref.watch(chatsProvider));
});

Set<String> _asideIn(Map<String, SetAside> aside, List<Chat> chats) => {
  for (final chat in chats)
    if (aside[chat.id] case final one? when !SignedOutChats.isOver(chat, one))
      chat.id,
};

/// How many of them belong to the connection with this ID.
final asideCountProvider = Provider.family<int, String>((ref, service) {
  final aside = ref.watch(signedOutChatsProvider.select((now) => now.chats));
  return ref
      .watch(asideChatsProvider)
      .where((id) => aside[id]?.service == service)
      .length;
});

/// The chats in the list into which nothing comes any more, because the account
/// at the connection with this ID is signed out.
final deadChatsProvider = Provider.family<List<Chat>, String>((ref, service) {
  final now = ref.watch(servicesProvider);
  if (!now.out.containsKey(service)) return const [];
  return _deadIn(
    service,
    now,
    ref.watch(chatsProvider),
    aside: ref.watch(asideChatsProvider),
    hidden: ref.watch(hiddenChatsProvider).keys,
  );
});

List<Chat> _deadIn(
  String service,
  ServicesNow now,
  List<Chat> chats, {
  required Set<String> aside,
  required Iterable<String> hidden,
}) => [
  for (final chat in chats)
    if (chat.bridge case final bridge?
        when bridge.id == service &&
            !chat.isWithBot &&
            now.isOut(bridge) &&
            !aside.contains(chat.id) &&
            !hidden.contains(chat.id))
      chat,
];

/// The chats to which something can be sent on, so all but those.
final reachableChatsProvider = Provider<List<Chat>>((ref) {
  final aside = ref.watch(asideChatsProvider);
  final chats = ref.watch(chatsProvider);
  return aside.isEmpty
      ? chats
      : [
          for (final chat in chats)
            if (!aside.contains(chat.id)) chat,
        ];
});
