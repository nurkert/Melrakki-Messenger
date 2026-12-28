// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'bridge_registry.dart';
import 'telephone_number.dart';
import 'user_id.dart';

/// How somebody at a service is called.
final class ServiceName {
  const ServiceName(this.name, this.service);

  /// Empty if there is none that could be shown. Then [PersonMark] stands there.
  final String name;

  /// What people call the service.
  final String service;
}

/// The one place that decides how people at a service are called.
///
/// Only those whom a confirmed bridge that holds has made are such people.
/// Everybody else is called as anywhere in Matrix, whatever their ID or their
/// name says. In this order:
///
/// 1. The name that the user has given them. Nobody can give one yet.
/// 2. What the bridge calls them, without the ending that it adds itself.
/// 3. Their telephone number, if their ID is one.
/// 4. Their user name, if their ID is one.
///
/// A bridge passes on what people call themselves, so that is hostile. A name
/// that is a telephone number counts only if the ID says the same, because
/// nobody can tell whether the bridge or the person has put it there. One that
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
    final id = rules.ids?.read(first) ?? const <String, String>{};
    final number = switch (id['phone']) {
      null => null,
      final digits => readableNumber(digits),
    };
    for (final one in said) {
      if (one is! String) continue;
      final name = _without(cleanName(one), rules.endings);
      // Some servers write it in another way.
      final raw = name.toLowerCase().replaceFirst('@', '');
      if (name.isEmpty ||
          raw == first.toLowerCase() ||
          posesAsId(name) ||
          isNumberLike(name) ||
          (rules.ids?.matches(raw) ?? false) ||
          (rules.nameless?.matches(name) ?? false)) {
        continue;
      }
      return ServiceName(name, service);
    }
    return ServiceName(
      number ??
          switch (id['username']) {
            null => '',
            final name => '@${cleanName(name)}',
          },
      service,
    );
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
