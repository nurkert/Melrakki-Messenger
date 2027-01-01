// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show numberToCompare;
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../start/local_store.dart';
import 'system_contacts.dart';

/// What the app knows of the contacts of this device.
@immutable
final class BookState {
  const BookState({
    required this.book,
    this.isOn = false,
    this.access,
    this.isReading = false,
    this.chosen = const {},
  });

  /// Whether the user wants it. Off until then.
  final bool isOn;

  /// Null while the system has not said it. It is asked for that only when
  /// somebody looks at it or [isOn].
  final BookAccess? access;
  final bool isReading;
  final AddressBook book;

  /// See [BookedPeople.chosen].
  final Map<String, String> chosen;

  BookState _with({
    bool? isOn,
    BookAccess? access,
    bool? isReading,
    AddressBook? book,
    Map<String, String>? chosen,
  }) => BookState(
    isOn: isOn ?? this.isOn,
    access: access ?? this.access,
    isReading: isReading ?? this.isReading,
    book: book ?? this.book,
    chosen: chosen ?? this.chosen,
  );
}

/// The copy of the contacts in the vault, which goes with the switch. Null where
/// there are none to read, and on a device at work.
final addressBookProvider = NotifierProvider<AddressBookKeeper, BookState?>(
  AddressBookKeeper.new,
);

final class AddressBookKeeper extends Notifier<BookState?> {
  static const _copy = 'contacts';
  static const _chosen = 'contacts_chosen';

  /// More than anybody has. A system that is wrong must not fill the vault.
  static const _most = 20000;

  late LocalStore _store;
  late SystemContacts _system;

  /// What began before the last switch or reading counts no more.
  var _turn = 0;

  @override
  BookState? build() {
    _turn++;
    // The store belongs to one account and is empty for the next.
    final userId = ref.watch(userIdProvider);
    if (!SystemContacts.isHere ||
        userId == null ||
        ref.watch(deviceProfileProvider) is! PersonalProfile) {
      return null;
    }
    _store = ref.watch(localStoreProvider);
    _system = ref.watch(systemContactsProvider);
    final copy = _store[_copy];
    if (copy == null) return BookState(book: AddressBook.none);
    Timer? soon;
    final changes = _system.changes.listen((_) {
      // The system tells of many changes one after the other.
      soon?.cancel();
      soon = Timer(const Duration(seconds: 1), () => unawaited(refresh()));
    });
    ref.onDispose(() {
      soon?.cancel();
      unawaited(changes.cancel());
    });
    scheduleMicrotask(refresh);
    return BookState(
      isOn: true,
      isReading: true,
      book: _bookFrom(copy),
      chosen: _chosenFrom(_store[_chosen]),
    );
  }

  /// Looks what the system allows, without asking anybody.
  Future<void> look() async {
    if (state == null) return;
    final turn = _turn;
    final access = await _system.access();
    if (_isStale(turn)) return;
    state = state!._with(access: access);
  }

  /// After a press, with our own sentence before it: the system asks now, if it
  /// has not yet.
  Future<void> turnOn() async {
    if (state == null || state!.isOn || state!.isReading) return;
    final turn = ++_turn;
    state = state!._with(isReading: true);
    final access = await _system.ask();
    if (_isStale(turn)) return;
    if (!access.mayRead) {
      state = state!._with(access: access, isReading: false);
      return;
    }
    _store[_copy] = _empty;
    ref.invalidateSelf();
  }

  /// Deletes the copy and what the user has said about its entries. Who was
  /// joined stays joined.
  Future<void> turnOff() async {
    if (state == null) return;
    _turn++;
    _store[_copy] = null;
    _store[_chosen] = null;
    state = BookState(book: AddressBook.none, access: state!.access);
    ref.invalidateSelf();
    await _forget();
  }

  /// Not in the free pages of the file either.
  Future<void> _forget() async {
    try {
      await _store.settleForGood();
    } on Object {
      return; // the rows are gone, and the file is encrypted
    }
  }

  /// Reads the contacts anew. If the system does not allow it any more, the copy
  /// goes.
  Future<void> refresh() async {
    if (!ref.mounted || !(state?.isOn ?? false)) return;
    final turn = ++_turn;
    state = state!._with(isReading: true);
    final access = await _system.access();
    if (_isStale(turn)) return;
    if (!access.mayRead) {
      final hadCopy = _store[_copy] != _empty;
      _store[_copy] = _empty;
      state = state!._with(
        access: access,
        isReading: false,
        book: AddressBook.none,
      );
      if (hadCopy) await _forget();
      return;
    }
    final read = await _system.read();
    if (_isStale(turn)) return;
    if (read == null) {
      // The copy from before is better than nothing.
      state = state!._with(access: access, isReading: false);
      return;
    }
    final entries = [
      for (final one in read.entries.take(_most)) _entryOf(one, read.region),
    ];
    final next = _textOf(entries);
    final isSame = _store[_copy] == next;
    _store[_copy] = next;
    state = state!._with(
      access: access,
      isReading: false,
      // Otherwise every row would be made again after each opening.
      book: isSame ? null : AddressBook(entries),
    );
  }

  bool _isStale(int turn) => !ref.mounted || turn != _turn || state == null;

  /// Says that the person of [chat] is [entry], or with null that none is.
  /// Returns what takes that back.
  void Function() choose(Chat chat, BookEntry? entry) =>
      _choose(chat.contactId!, entry?.id ?? '');

  void Function() _choose(String contactId, String? entryId) {
    final before = state?.chosen[contactId];
    if (state case final now? when now.isOn) {
      final next = {...now.chosen}..remove(contactId);
      if (entryId != null) next[contactId] = entryId;
      _store[_chosen] = next.isEmpty ? null : jsonEncode(next);
      state = now._with(chosen: next);
    }
    return () {
      if (ref.mounted) _choose(contactId, before);
    };
  }

  Future<void> openSettings() => _system.openSettings();

  // The copy

  static const _empty = '[]';

  static BookEntry _entryOf(SystemEntry entry, String region) => BookEntry(
    id: entry.id,
    name: cleanName(entry.name),
    numbers: [
      for (final number in entry.numbers)
        ?numberToCompare(number, region: region),
    ],
    addresses: entry.addresses,
    picture: entry.picture,
  );

  static String _textOf(List<BookEntry> entries) => jsonEncode([
    for (final entry in entries)
      [
        entry.id,
        entry.name,
        [...entry.numbers],
        [...entry.addresses],
        entry.picture,
      ],
  ]);

  static AddressBook _bookFrom(String copy) {
    try {
      return AddressBook([
        for (final one in jsonDecode(copy) as List)
          if (one case [
            final String id,
            final String name,
            final List<Object?> numbers,
            final List<Object?> addresses,
            final String? picture,
          ])
            BookEntry(
              id: id,
              name: name,
              numbers: numbers.whereType(),
              addresses: addresses.whereType(),
              picture: picture,
            ),
      ]);
    } on FormatException {
      return AddressBook.none; // it is read anew in a moment
    }
  }

  static Map<String, String> _chosenFrom(String? text) => text == null
      ? const {}
      : (jsonDecode(text) as Map).cast<String, String>();
}

/// Who of the chats stands in the address book.
final bookedPeopleProvider = Provider<BookedPeople>((ref) {
  final (book, chosen) = ref.watch(
    addressBookProvider.select(
      (state) => (state?.book ?? AddressBook.none, state?.chosen ?? const {}),
    ),
  );
  return BookedPeople(
    book,
    chosen: chosen,
    // Without entries it is the same, whoever was joined.
    joined: book.isEmpty ? JoinedPeople.none : ref.watch(joinedPeopleProvider),
  );
});
