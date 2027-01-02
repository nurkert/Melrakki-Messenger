// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart'
    show BridgeNumbers, HasNumbers, countryAmong, numberToCompare;
import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import '../mail/mail_providers.dart';
import '../start/local_store.dart';
import 'book_shelf.dart';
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

  /// That the user has said no. Android says afterwards that nobody was asked.
  static const _refused = 'contacts_refused';

  /// What bridges have said of people whose ID is no number.
  static const _said = 'bridge_numbers';

  /// More than anybody has. A system that is wrong must not fill the vault.
  static const _most = 20000;

  late LocalStore _store;
  late SystemContacts _system;
  late BookShelf _shelf;

  /// Null where the account asks no bridge.
  BridgeNumbers? _numbers;
  var _hasNumbers = false;

  /// What began before the last switch or reading counts no more.
  var _turn = 0;

  /// Hears from now on that something has changed.
  void Function() _listen = () {};

  /// Entries of whom it is known whether they have a picture.
  final _looked = <String>{};

  @override
  BookState? build() {
    _turn++;
    _numbers = switch (ref.watch(accountProvider)) {
      HasNumbers(:final numbers) => numbers,
      _ => null,
    };
    // The store belongs to one account and is empty for the next.
    final userId = ref.watch(userIdProvider);
    if (!(SystemContacts.isHere || SystemContacts.takesFile) ||
        userId == null ||
        ref.watch(deviceProfileProvider) is! PersonalProfile) {
      _numbers?.forget();
      return null;
    }
    _store = ref.watch(localStoreProvider);
    _system = ref.watch(systemContactsProvider);
    _shelf = ref.watch(bookShelfProvider);
    _looked.clear();
    final copy = _store[_copy];
    if (copy == null) {
      _forgetNumbers();
      // Of an account that was here before.
      unawaited(_shelf.clear());
      return BookState(book: AddressBook.none);
    }
    _useNumbers();
    if (SystemContacts.takesFile) {
      _numbers?.ask();
      return BookState(
        isOn: true,
        access: BookAccess.granted,
        book: _bookFrom(copy),
        chosen: _chosenFrom(_store[_chosen]),
      );
    }
    Timer? soon;
    StreamSubscription<void>? changes;
    _listen = () => changes ??= _system.changes.listen((_) {
      // The system tells of many changes one after the other.
      soon?.cancel();
      soon = Timer(const Duration(seconds: 1), () => unawaited(refresh()));
    });
    ref.onDispose(() {
      soon?.cancel();
      unawaited(changes?.cancel());
    });
    // Whoever has just come into the chats has a picture too.
    ref.listen(serviceChatsProvider, (_, _) => scheduleMicrotask(_lookForNew));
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
    if (state == null || SystemContacts.takesFile) return;
    final turn = _turn;
    final access = await _system.access();
    if (_isStale(turn)) return;
    state = state!._with(
      access: access == BookAccess.unknown && _store[_refused] != null
          ? BookAccess.denied
          : access,
    );
  }

  /// After a press, with our own sentence before it: the system asks now, if it
  /// has not yet.
  Future<void> turnOn() async {
    if (state == null || state!.isOn || state!.isReading) return;
    final turn = ++_turn;
    state = state!._with(isReading: true);
    final access = await _system.ask();
    if (_isStale(turn)) return;
    _store[_refused] = access.mayRead ? null : 'yes';
    if (!access.mayRead) {
      state = state!._with(
        // Whoever closes the question of the system has said no for now.
        access: access == BookAccess.unknown ? BookAccess.denied : access,
        isReading: false,
      );
      return;
    }
    _store[_copy] = _empty;
    ref.invalidateSelf();
  }

  /// Takes the contacts out of a file, in place of those from an earlier one.
  /// False if there are none in it.
  Future<bool> takeFile(Uint8List file) async {
    if (state == null || state!.isReading) return true;
    final turn = ++_turn;
    state = state!._with(isReading: true);
    final read = await SystemContacts.inFile(file);
    if (_isStale(turn)) return true;
    state = state!._with(isReading: false);
    final entries = _entriesOf(read ?? const []);
    if (!entries.any((entry) => entry.name.isNotEmpty)) return false;
    if (!state!.isOn) _useNumbers();
    _numbers?.ask();
    final before = state!.book;
    state = state!._with(isOn: true, access: BookAccess.granted);
    _take(entries);
    _follow(before);
    return true;
  }

  /// An entry in a file has no ID that stays: with one number more it is another
  /// one. What the user has said of those in [before] goes on with the entry of
  /// the same name that has a number or an address of it, or else with the only
  /// one of that name. Where that is not sure nothing is guessed, and it waits
  /// for a file with the entry as it was.
  void _follow(AddressBook before) {
    final now = state!.book;
    final next = <String, String?>{};
    List<BookEntry> called(AddressBook book, BookEntry entry) => [
      for (final one in book.entries)
        if (comparableName(one.name) == comparableName(entry.name)) one,
    ];
    for (final MapEntry(key: contact, value: id) in state!.chosen.entries) {
      final old = before[id];
      if (old == null || now[id] != null) continue;
      final same = called(now, old);
      final alike = [
        for (final one in same)
          if (one.numbers.any(old.numbers.contains) ||
              one.addresses.any(old.addresses.contains))
            one,
      ];
      if (alike.length == 1) {
        next[contact] = alike.single.id;
      } else if (same.length == 1 && called(before, old).length == 1) {
        next[contact] = same.single.id;
      }
    }
    if (next.isNotEmpty) _note(next);
  }

  /// Deletes the copy and what the user has said about its entries. Who was
  /// joined stays joined.
  Future<void> turnOff() async {
    if (state == null) return;
    _turn++;
    _forgetNumbers();
    _store[_copy] = null;
    _store[_chosen] = null;
    state = BookState(book: AddressBook.none, access: state!.access);
    ref.invalidateSelf();
    await _shelf.clear();
    await _forget();
  }

  /// Only the contacts need the numbers that bridges know, so they come and go
  /// with them. They stay on this device.
  void _useNumbers() {
    _hasNumbers = true;
    final store = _store;
    _numbers?.use(store[_said], keep: (text) => store[_said] = text);
  }

  void _forgetNumbers() {
    _hasNumbers = false;
    _numbers?.forget();
    _store[_said] = null;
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
      final hadCopy = _store[_copy] != _empty || _store[_said] != null;
      _forgetNumbers();
      _store[_copy] = _empty;
      state = state!._with(
        access: access == BookAccess.unknown ? BookAccess.denied : access,
        isReading: false,
        book: AddressBook.none,
      );
      await _shelf.clear();
      if (hadCopy) await _forget();
      return;
    }
    _listen();
    // Access can have come back.
    if (!_hasNumbers) _useNumbers();
    _numbers?.ask();
    final read = await _system.read();
    if (_isStale(turn)) return;
    if (read == null) {
      // The copy from before is better than nothing.
      state = state!._with(access: access, isReading: false);
      return;
    }
    _take(_entriesOf(read));
    state = state!._with(access: access, isReading: false);
    _looked.clear();
    await _lookForPictures();
  }

  /// The IDs of the entries that stand for somebody in a chat or a mail.
  Set<String> get _used {
    final people = BookedPeople(
      state!.book,
      chosen: state!.chosen,
      joined: JoinedPeople.none,
    );
    return {
      for (final chat in ref.read(serviceChatsProvider))
        ?people.ownOf(chat)?.id,
      for (final talk in ref.read(mailNowProvider).talks)
        ?talk.inBook(people.book).entry?.id,
    };
  }

  List<BookEntry> _entriesOf(List<SystemEntry> read) {
    final country = countryAmong(
      [for (final one in read) ...one.numbers],
      own: {
        for (final chat in ref.read(serviceChatsProvider))
          ?chat.bridge?.ownNumber,
      },
    );
    final before = state!.book;
    return [
      for (final one in read.take(_most))
        _entryOf(one, country, before[one.id]?.picture),
    ];
  }

  void _take(List<BookEntry> all) {
    // One without a name says nothing.
    final entries = [
      for (final entry in all)
        if (entry.name.isNotEmpty) entry,
    ];
    final next = _textOf(entries);
    // Otherwise every row would be made again after each opening.
    if (_store[_copy] == next) return;
    _store[_copy] = next;
    state = state!._with(book: AddressBook(entries));
  }

  void _lookForNew() {
    if (!ref.mounted || (state?.isReading ?? true)) return;
    unawaited(_lookForPictures());
  }

  /// Gets the pictures of those who stand in a chat now and did not before, and
  /// notes which they are. Those of everybody else go.
  Future<void> _lookForPictures() async {
    final now = state;
    if (now == null || !now.isOn || SystemContacts.takesFile) return;
    final turn = _turn;
    final people = _used;
    final ids = people.difference(_looked);
    if (ids.isEmpty && _looked.isNotEmpty) return;
    _looked.addAll(ids);
    final found = await _system.pictures(ids);
    if (_isStale(turn)) return;
    final here = await _shelf.keep(found, looked: ids, people: people);
    if (_isStale(turn) || !state!.isOn) return;
    _take([
      for (final entry in state!.book.entries)
        entry.withPicture(here[entry.id]),
    ]);
  }

  /// The small picture of an entry, or with [isLarge] the one that the system
  /// has. Null without one.
  Future<Uint8List?> pictureOf(String id, {bool isLarge = false}) async {
    if (state?.book[id] == null) return null;
    return (isLarge ? null : await _shelf.read(id)) ??
        (await _system.pictures([id]))[id];
  }

  bool _isStale(int turn) => !ref.mounted || turn != _turn || state == null;

  /// Says that the person of [chat] is [entry], or with null that none is.
  /// Returns what takes that back.
  void Function() choose(Chat chat, BookEntry? entry) =>
      _choose(chat.contactId!, entry?.id ?? '');

  void Function() _choose(String contactId, String? entryId) {
    final before = state?.chosen[contactId];
    _note({contactId: entryId});
    return () {
      if (ref.mounted) _note({contactId: before});
    };
  }

  /// The same for several at once.
  void chooseAll(Iterable<({BookEntry entry, Chat chat})> all) =>
      _note({for (final (:entry, :chat) in all) chat.contactId!: entry.id});

  /// By the ID of a contact the ID of an entry. Null forgets what was said.
  void _note(Map<String, String?> said) {
    final now = state;
    if (now == null || !now.isOn) return;
    final next = {...now.chosen};
    for (final MapEntry(key: contact, value: entry) in said.entries) {
      entry == null ? next.remove(contact) : next[contact] = entry;
    }
    _store[_chosen] = next.isEmpty ? null : jsonEncode(next);
    state = now._with(chosen: next);
    unawaited(_lookForPictures());
  }

  Future<void> openSettings() => _system.openSettings();

  // The copy

  static const _empty = '[]';

  static BookEntry _entryOf(
    SystemEntry entry,
    String? country,
    String? picture,
  ) => BookEntry(
    id: entry.id,
    name: cleanName(entry.name),
    numbers: [
      for (final number in entry.numbers)
        ?numberToCompare(number, country: country),
    ],
    addresses: entry.addresses,
    picture: picture,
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

/// Who is only called like an entry, see [BookedPeople.alikeIn], by the ID of
/// the chat.
final alikeProvider = Provider<Map<String, ({BookEntry entry, Chat chat})>>(
  (ref) => {
    for (final one
        in ref.watch(bookedPeopleProvider).alikeIn(ref.watch(chatsProvider)))
      one.chat.id: one,
  },
);
