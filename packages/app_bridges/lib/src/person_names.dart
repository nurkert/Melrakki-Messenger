// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'bridge_registry.dart';
import 'telephone_number.dart';
import 'user_id.dart';

/// How somebody at a service is called.
final class ServiceName {
  const ServiceName(this.name, this.service, {this.isByNumber = false});

  /// Empty if there is none that could be shown. Then [PersonMark] stands there.
  final String name;

  /// What people call the service.
  final String service;

  /// Whether their ID is a telephone number. A service that goes over to IDs of
  /// its own leaves such a person behind for each one that it has made anew.
  final bool isByNumber;
}

/// The one place that decides how people at a service are called.
///
/// Only those whom a confirmed bridge that holds has made are such people.
/// Everybody else is called as anywhere in Matrix, whatever their ID or their
/// name says. In this order:
///
/// 1. The name that the user has given them, or the contacts of the device. The
///    app puts these before, see `Chat.givenName` and `Chat.entry`.
/// 2. What the bridge calls them, without the ending that it adds itself.
/// 3. Their telephone number, if their ID is one.
/// 4. Their user name, if their ID is one.
///
/// 5. A telephone number with its country that they are only called, and in
///    quotation marks, see [statedNumber].
///
/// A bridge passes on what people call themselves, so that is hostile. Some
/// programs put a telephone number that they know in place of a missing name,
/// but nobody can tell that from somebody who calls themselves so. A name that
/// is an ID counts never.
final class PersonNames {
  const PersonNames(this._registry);

  final BridgeRegistry _registry;

  /// Null if [user] is nobody at the service of a confirmed bridge. Where two of
  /// them could have made them, only [madeBy], the bridge of the room, decides.
  ///
  /// [said] is what the bridge calls them, from whatever place: the best first,
  /// and the next only if nothing can be shown of it.
  ServiceName? of(
    String user, {
    required List<Object?> said,
    ConfirmedBridge? madeBy,
  }) {
    final bridge = _bridgeOf(user, madeBy);
    if (bridge == null) return null;
    final rules = _registry.profileOf(bridge)!.people;
    final service =
        _registry[bridge.id]?.shown.serviceName.value ?? bridge.service.value;
    final first = partsOfUserId(user)!.name;
    // Somebody of the server can have chosen an ID that only begins like those
    // of the bridge.
    if (!(rules.ids?.matches(first) ?? true)) return null;
    final id = rules.ids?.read(first) ?? const <String, String>{};
    final number = switch (id['phone']) {
      null => null,
      final digits => readableNumber(digits),
    };
    String? stated;
    for (final one in said) {
      if (one is! String) continue;
      final name = _without(cleanName(one), rules.endings);
      final seen = visibleName(name);
      // Some servers write it in another way.
      final raw = seen.toLowerCase().replaceFirst('@', '');
      if (seen.isEmpty ||
          raw == first.toLowerCase() ||
          posesAsId(name) ||
          (rules.ids?.matches(raw) ?? false) ||
          (rules.nameless?.matches(seen) ?? false)) {
        continue;
      }
      if (isNumberLike(name)) {
        stated ??= _statedIn(seen);
        continue;
      }
      return ServiceName(name, service, isByNumber: id['phone'] != null);
    }
    return ServiceName(
      number ??
          switch (id['username']) {
            null => stated ?? '',
            final name => '@${cleanName(name)}',
          },
      service,
      isByNumber: id['phone'] != null,
    );
  }

  /// The telephone number of [user] with its country, as [numberToSend] writes
  /// it. Null where nobody but the person says it, such as in a name.
  ///
  /// Only what the program itself has made counts: the ID, where the profile
  /// knows that it is a number, the [topic] that the bot has given the private
  /// chat with them, and at last what the bridge itself has [told] of them, see
  /// `BridgeNumbers`. An internal number of a service is none.
  String? numberOf(
    String user, {
    ConfirmedBridge? madeBy,
    ({String sender, Object? text})? topic,
    String? told,
  }) {
    final bridge = _bridgeOf(user, madeBy);
    if (bridge == null) return null;
    final rules = _registry.profileOf(bridge)!.people;
    final first = partsOfUserId(user)!.name;
    final digits =
        rules.ids?.read(first)?['phone'] ??
        switch (topic) {
          (:final sender, :final String text)
              when sender == bridge.bot &&
                  (rules.ids?.matches(first) ?? false) =>
            rules.topic?.read(text)?['phone'],
          _ => null,
        };
    if (digits != null) return numberToSend('+$digits');
    return told == null || !(rules.ids?.matches(first) ?? true)
        ? null
        : numberToSend(told);
  }

  static final _separators = RegExp(r'[ ().\-]');

  /// Only a whole one with its country, as the programs write it.
  static String? _statedIn(String name) {
    final digits = name.replaceAll(_separators, '');
    if (!digits.startsWith('+')) return null;
    return switch (readableNumber(digits.substring(1))) {
      null => null,
      final number => statedNumber(number),
    };
  }

  ConfirmedBridge? _bridgeOf(String user, ConfirmedBridge? madeBy) {
    bool isTheirs(ConfirmedBridge bridge) =>
        _registry.holds(bridge) && _registry.isGhost(bridge, user);
    if (madeBy != null && isTheirs(madeBy)) return madeBy;
    final all = [
      for (final known in _registry.bridges)
        if (isTheirs(known.bridge)) known.bridge,
    ];
    return all.length == 1 ? all.single : null;
  }

  /// Once only: whoever calls themselves so too keeps their own.
  static String _without(String name, Set<String> endings) {
    for (final ending in endings) {
      if (name == ending) return '';
      if (name.endsWith(' $ending')) {
        return cleanName(name.substring(0, name.length - ending.length));
      }
    }
    return name;
  }
}
