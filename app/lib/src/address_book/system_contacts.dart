// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart' show cleanName;
import 'package:app_mail/app_mail.dart' show runApart;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// What the system allows.
enum BookAccess {
  /// Nobody was asked yet.
  unknown,
  granted,

  /// The user has shared only some entries, as on iOS from version 18.
  limited,
  denied,

  /// A rule of the device forbids it, and the user cannot change that here.
  restricted;

  bool get mayRead => this == granted || this == limited;
}

/// One entry as the system has it. Nobody has checked anything in it.
typedef SystemEntry = ({
  String id,
  String name,
  List<String> numbers,
  List<String> addresses,
});

/// The contacts of the system, read only. The one place that uses the package
/// for them, which could write as well. Nothing is asked, read or even looked up
/// before somebody wants it.
final class SystemContacts {
  /// Where the app can read them. Elsewhere nothing of it is shown.
  static bool get isHere => switch (defaultTargetPlatform) {
    TargetPlatform.iOS ||
    TargetPlatform.macOS ||
    TargetPlatform.android => true,
    _ => false,
  };

  /// Where a file with contacts takes their place, because the system has none
  /// that an app could read.
  static bool get takesFile => switch (defaultTargetPlatform) {
    TargetPlatform.linux || TargetPlatform.windows => true,
    _ => false,
  };

  /// The contacts in a vCard file. Null if it is none. Somebody else may have
  /// made it, so it is read beside the screen, and no part of it is trusted. What
  /// takes longer than [limit] is given up: an ordinary file is read in a moment.
  static Future<List<SystemEntry>?> inFile(
    Uint8List file, {
    Duration limit = const Duration(seconds: 20),
  }) async {
    try {
      return (await runApart(file, _readFile, limit)).answer;
    } on Object {
      return null;
    }
  }

  /// More than anybody has. Who makes a file to do harm can put any number into
  /// one entry, and each as long as they like.
  static const _mostEntries = 20000, _mostOfOne = 100, _longest = 320;

  static List<String> _some(List<String> all) => [
    ...all.where((one) => one.length <= _longest).take(_mostOfOne),
  ];

  static List<SystemEntry> _readFile(Uint8List file) => [
    for (final one
        in FlutterContacts.vCard
            .import(utf8.decode(file, allowMalformed: true))
            .take(_mostEntries))
      if (_entryOf(one, '') case final entry)
        if ((
              name: cleanName(entry.name),
              numbers: _some(entry.numbers),
              addresses: _some(entry.addresses),
            )
            case (:final name, :final numbers, :final addresses))
          (
            // It has no ID that stays. The same entry is the same in the next
            // file, and one that has changed is found by what it still has.
            id: [name, ...numbers, ...addresses].join('|'),
            name: name,
            numbers: numbers,
            addresses: addresses,
          ),
  ];

  /// The system says that some entry is another one now. Only to be heard once
  /// it may be read: Android refuses it before. Never what has changed, for
  /// which the package would read everything of every entry.
  Stream<void> get changes =>
      FlutterContacts.onDatabaseChange.handleError((_) {});

  Future<BookAccess> access() =>
      _access(() => FlutterContacts.permissions.check(PermissionType.read));

  /// Lets the system ask the user. After one or two times it does not do so any
  /// more, and says no by itself.
  Future<BookAccess> ask() =>
      _access(() => FlutterContacts.permissions.request(PermissionType.read));

  static const _fields = {
    ContactProperty.phone,
    ContactProperty.email,
    // Only for its name, where an entry has no other.
    ContactProperty.organization,
  };

  /// All entries without their pictures. Null if they could not be read.
  Future<List<SystemEntry>?> read() => _try(() async {
    final all = await FlutterContacts.getAll(properties: _fields);
    return [
      for (final one in all)
        if (one.id case final id? when id.isNotEmpty) _entryOf(one, id),
    ];
  });

  static SystemEntry _entryOf(Contact one, String id) => (
    id: id,
    name: _nameOf(one),
    numbers: [for (final phone in one.phones) phone.number],
    addresses: [for (final email in one.emails) email.address],
  );

  static String _nameOf(Contact one) =>
      [
        one.displayName,
        for (final work in one.organizations) work.name,
      ].nonNulls.where((name) => name.trim().isNotEmpty).firstOrNull ??
      '';

  /// The small pictures of [ids], of those that have one. Asked for a few at a
  /// time: each comes as a text that is read on the way to the screen.
  Future<Map<String, Uint8List>> pictures(Iterable<String> ids) async {
    final all = [...ids];
    final found = <String, Uint8List>{};
    for (var at = 0; at < all.length; at += _together) {
      final some = await _try(
        () => FlutterContacts.getAll(
          properties: const {ContactProperty.photoThumbnail},
          filter: ContactFilter.ids([...all.skip(at).take(_together)]),
        ),
      );
      for (final one in some ?? const <Contact>[]) {
        if ((one.id, one.photo?.thumbnail) case (final id?, final bytes?)
            when bytes.isNotEmpty) {
          found[id] = bytes;
        }
      }
    }
    return found;
  }

  static const _together = 20;

  /// Where the user can allow it after a no.
  Future<void> openSettings() => _try(FlutterContacts.permissions.openSettings);

  static Future<BookAccess> _access(
    Future<PermissionStatus> Function() ask,
  ) async => switch (await _try(ask)) {
    PermissionStatus.granted => BookAccess.granted,
    PermissionStatus.limited => BookAccess.limited,
    PermissionStatus.restricted => BookAccess.restricted,
    PermissionStatus.notDetermined => BookAccess.unknown,
    PermissionStatus.denied ||
    PermissionStatus.permanentlyDenied ||
    null => BookAccess.denied,
  };

  /// What goes wrong is not passed on: it could name an entry.
  static Future<T?> _try<T>(Future<T> Function() ask) async {
    try {
      return await ask();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

final systemContactsProvider = Provider<SystemContacts>(
  (_) => SystemContacts(),
);
