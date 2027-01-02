// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../address_book/address_book.dart';
import '../commands/recent_commands.dart';
import '../mail/mail_providers.dart';
import '../media/chosen_files.dart';
import '../media/file_drops.dart';
import '../media/system_files.dart';
import '../people/person_mail.dart';
import '../polls/poll_drafts.dart';
import '../shared/apart.dart';
import '../shared/chat_names.dart';
import '../start/local_store.dart';
import '../start/system_links.dart';
import '../start/waiting_picture.dart';
import 'deletions.dart';
import 'drafts.dart';
import 'partings.dart';
import 'used_ways.dart';

// These exist only in the container of an open vault, see AppController.

final accountProvider = Provider<ChatAccount>(
  (_) => throw StateError('the vault is locked'),
);

final localStoreProvider = Provider<LocalStore>(
  (_) => throw StateError('the vault is locked'),
);

final accountStateProvider = NotifierProvider<_AccountState, AccountState>(
  _AccountState.new,
);

final class _AccountState extends Notifier<AccountState> {
  @override
  AccountState build() {
    final account = ref.watch(accountProvider);
    final updates = account.states.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return account.state;
  }
}

/// What this device may keep. It never changes while the vault exists.
final deviceProfileProvider = Provider<DeviceProfile>(
  (_) => throw StateError('the vault is locked'),
);

/// The clock of this device.
final clockProvider = Provider<DateTime Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Opens an address in the browser of the system. False if that fails.
final openLinkProvider = Provider<Future<bool> Function(Uri)>(
  (_) => throw StateError('the vault is locked'),
);

/// Lets somebody choose a picture. Null if they did not.
final pickPictureProvider = Provider<Future<Uint8List?> Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Plays and records. It belongs to no chat, so sound goes on when another one
/// is opened, and ends with the lock.
final playerProvider = Provider<AppPlayer>(
  (_) => throw StateError('the vault is locked'),
);

/// Matrix links that the system gives to the app.
final systemLinksProvider = Provider<SystemLinks>(
  (_) => throw StateError('the vault is locked'),
);

/// Whether everything here is closed as soon as the app is left, as on phones.
final closesWhenLeftProvider = Provider<bool>(
  (_) => throw StateError('the vault is locked'),
);

/// Says whether the app goes on when its window is closed.
final goesOnWithoutWindowProvider = Provider<bool Function()>(
  (_) => throw StateError('the vault is locked'),
);

/// Who is signed in. What a person typed or opened ends with the account.
final userIdProvider = Provider<String?>((ref) {
  ref.watch(accountStateProvider);
  return ref.watch(accountProvider).identity?.userId;
});

/// Newest activity first. Whoever stands in the address book of this device is
/// called and looks as there.
final chatsProvider = NotifierProvider<_Chats, List<Chat>>(
  () => _Chats(isBooked: true),
);

/// The same without the address book, for what leaves the app, such as notices.
final serviceChatsProvider = NotifierProvider<_Chats, List<Chat>>(
  () => _Chats(isBooked: false),
);

final class _Chats extends Notifier<List<Chat>> {
  _Chats({required this.isBooked});

  final bool isBooked;

  @override
  List<Chat> build() {
    final account = ref.watch(accountProvider);
    final people = isBooked ? ref.watch(bookedPeopleProvider) : null;
    final joined = ref.watch(joinedPeopleProvider);
    List<Chat> named(List<Chat> all) {
      final chats = joined.called(all);
      return people?.nameIn(chats) ?? chats;
    }

    final updates = account.chatUpdates.listen((next) => state = named(next));
    ref.onDispose(updates.cancel);
    return named(account.chats);
  }
}

/// The chats with the bots of bridges. Only who goes to one of them sees it.
final chatsWithBotsProvider = NotifierProvider<_ChatsWithBots, List<Chat>>(
  _ChatsWithBots.new,
);

final class _ChatsWithBots extends Notifier<List<Chat>> {
  @override
  List<Chat> build() {
    final account = ref.watch(accountProvider);
    final updates = account.chatUpdates.listen(
      (_) => state = account.chatsWithBots,
    );
    ref.onDispose(updates.cancel);
    return account.chatsWithBots;
  }
}

/// Who is the same person, as the user has said.
final joinedPeopleProvider = NotifierProvider<_JoinedPeople, JoinedPeople>(
  _JoinedPeople.new,
);

final class _JoinedPeople extends Notifier<JoinedPeople> {
  @override
  JoinedPeople build() {
    ref.watch(accountStateProvider);
    final joins = ref.watch(accountProvider).joins;
    final updates = joins.changes.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return joins.now;
  }
}

/// The conversation that is open, with all ways to the person. See [OpenWays].
final openWaysProvider = NotifierProvider<OpenWaysKeeper, OpenWays?>(
  OpenWaysKeeper.new,
);

/// An open conversation is that with a person and not one of its chats.
final class OpenWays {
  const OpenWays(this.page, this.ways, [this.mails = const []]);

  /// The same for as long as it is open. It says nothing else.
  final String page;

  /// In an order that does not change. A new one comes last.
  final List<Chat> ways;

  /// The conversations by mail with the same person.
  final List<MailTalk> mails;

  bool holds(String chatId) => ways.any((way) => way.id == chatId);
}

/// Keeps what is open together until the user leaves it or says that these are
/// different people. Whatever is not known for a moment stays as it was: while
/// the members of a chat are loaded it can look like a group, have no bridge or
/// be out of the list, and the conversation may not fall apart for that.
///
/// So somebody else who comes into one of the chats does not end it either.
/// What they write has their name, and the next time that chat stands alone.
final class OpenWaysKeeper extends Notifier<OpenWays?> {
  OpenWays? _now;
  String? _userId;

  /// Who each way was with when it came, by the ID of the chat.
  final _contacts = <String, String>{};

  @override
  OpenWays? build() {
    final userId = ref.watch(userIdProvider);
    final id = ref.watch(openChatProvider);
    final people = ref.watch(joinedPeopleProvider);
    final chats = ref.watch(chatsProvider);
    // For a moment nobody is signed in, as while a session is renewed.
    if (userId != null && userId != _userId) {
      _userId = userId;
      _now = null;
    }
    if (id == null || MailTalk.isIdOf(id)) return _now = null;
    final now = _now;
    final next = now == null || !_goesOnWith(now, id, people, chats)
        ? _begin(id, people, chats)
        : _next(now, id, people, chats);
    return _now = _withMails(next, now?.page == next.page ? now : null, people);
  }

  /// With the mails of the same person. Those that were there stay, unless the
  /// user has taken them apart or removed their account: one can be out of the
  /// list while mails are filed anew.
  OpenWays _withMails(OpenWays next, OpenWays? last, JoinedPeople people) {
    final person = next.ways
        .map((way) => people.of(_contacts[way.id]))
        .nonNulls
        .firstOrNull;
    final now = person == null
        ? const <MailTalk>[]
        : people.mailsWith(person, ref.watch(personMailsProvider));
    final byId = {for (final talk in now) talk.id: talk};
    final accounts = ref
        .watch(
          mailNowProvider.select(
            (now) => now.accounts.map((account) => account.id).join(' '),
          ),
        )
        .split(' ');
    final before = last?.mails ?? const <MailTalk>[];
    final mails = [
      for (final talk in before)
        if (byId.remove(talk.id) case final newer?)
          newer
        else if (person != null &&
            accounts.contains(talk.accountId) &&
            identical(people.ofMail(talk), person))
          talk,
      ...byId.values,
    ];
    final isSame =
        mails.length == before.length &&
        mails.indexed.every((one) => identical(one.$2, before[one.$1]));
    if (isSame && identical(next, last)) return next;
    return OpenWays(next.page, next.ways, isSame ? before : mails);
  }

  /// Whether [id] belongs to what is open already.
  bool _goesOnWith(
    OpenWays now,
    String id,
    JoinedPeople people,
    List<Chat> chats,
  ) {
    if (now.holds(id)) return true;
    final chat = chats.where((chat) => chat.id == id).firstOrNull;
    final person = people.of(chat?.personId);
    return person != null &&
        now.ways.any((way) => identical(people.of(_contacts[way.id]), person));
  }

  OpenWays _begin(String id, JoinedPeople people, List<Chat> chats) {
    _contacts.clear();
    final chat = chats.where((chat) => chat.id == id).firstOrNull;
    final ways = chat == null ? const <Chat>[] : people.chatsWith(chat, chats);
    for (final way in ways) {
      if (way.personId case final contact?) _contacts[way.id] = contact;
    }
    return OpenWays(id, ways);
  }

  OpenWays _next(
    OpenWays now,
    String id,
    JoinedPeople people,
    List<Chat> chats,
  ) {
    final byId = {for (final chat in chats) chat.id: chat};
    // It can have been opened before it was known with whom it is.
    final contact = _contacts[id] ?? byId[id]?.personId;
    final person = people.of(contact);
    final ways = <Chat>[
      for (final way in now.ways)
        if (way.id == id ||
            person != null && identical(people.of(_contacts[way.id]), person))
          _newer(way, byId[way.id], isAlone: person == null),
    ];
    final here = {for (final way in ways) way.id};
    if (person != null) {
      for (final chat in chats) {
        if (here.contains(chat.id) ||
            !identical(people.of(chat.personId), person) ||
            people.chatsWith(chat, chats).length < 2) {
          continue;
        }
        ways.add(chat);
      }
    } else if (ways.isEmpty) {
      if (byId[id] case final chat?) ways.add(chat);
    }
    for (final way in ways) {
      if (way.personId case final contact?) _contacts[way.id] = contact;
    }
    final isSame =
        ways.length == now.ways.length &&
        ways.indexed.every((way) => identical(way.$2, now.ways[way.$1]));
    return isSame ? now : OpenWays(now.page, ways, now.mails);
  }

  /// What is known of [way] now, unless less is known than before.
  Chat _newer(Chat way, Chat? next, {required bool isAlone}) {
    if (next == null) return way;
    if (isAlone) return next;
    final isLess =
        !next.looksDirect ||
        next.personId != _contacts[way.id] ||
        next.bridge == null && way.bridge != null;
    return isLess ? way : next;
  }

  @override
  bool updateShouldNotify(OpenWays? previous, OpenWays? next) =>
      !identical(previous, next);
}

/// The chats with the person of a chat, by the ID of that, in the order in which
/// the user has joined them. Empty if there is only this one, and no mail of the
/// person either. Of what is open nothing goes, see [OpenWaysKeeper].
final waysProvider = Provider.family<List<Chat>, String>((ref, chatId) {
  final open = ref.watch(openWaysProvider);
  if (open != null && open.holds(chatId)) {
    return open.ways.length > 1 || open.mails.isNotEmpty ? open.ways : const [];
  }
  final chats = ref.watch(chatsProvider);
  final chat = chats.where((chat) => chat.id == chatId).firstOrNull;
  if (chat == null) return const [];
  final ways = ref.watch(joinedPeopleProvider).chatsWith(chat, chats);
  return ways.length > 1 || ref.watch(mailsBesideProvider(chatId)).isNotEmpty
      ? ways
      : const [];
});

/// The conversations by mail with the person of a chat, by the ID of that.
final mailsBesideProvider = Provider.family<List<MailTalk>, String>((
  ref,
  chatId,
) {
  final open = ref.watch(openWaysProvider);
  if (open != null && open.holds(chatId)) return open.mails;
  return ref
          .watch(linesOfMailProvider)
          .values
          .where((line) => line.holds(chatId))
          .firstOrNull
          ?.mails ??
      const [];
});

/// The one line for the person of a chat, as at the top of their conversation.
/// Null if they are here in no other way.
final personLineProvider = Provider.family<Chat?, String>((ref, chatId) {
  final ways = ref.watch(waysProvider(chatId));
  return ref
      .watch(joinedPeopleProvider)
      .join(ways, mails: ref.watch(mailsBesideProvider(chatId)))
      .firstOrNull;
});

/// The chats whose messages stand in the open conversation as well, because they
/// are with the same person. Null without any.
final waysBesideProvider =
    NotifierProvider<WaysBeside, ({String chatId, Set<String> ids})?>(
      WaysBeside.new,
    );

final class WaysBeside extends Notifier<({String chatId, Set<String> ids})?> {
  @override
  ({String chatId, Set<String> ids})? build() => null;

  void show(String chatId, Set<String> ids) {
    if (!ref.mounted ||
        state?.chatId == chatId &&
            state!.ids.length == ids.length &&
            state!.ids.containsAll(ids)) {
      return;
    }
    if (ids.isNotEmpty) {
      state = (chatId: chatId, ids: ids);
    } else if (state?.chatId == chatId) {
      state = null;
    }
  }
}

/// The ways to the person of the open chat whose messages are hidden: the IDs of
/// chats and of conversations by mail. Empty shows all. Whatever hides one does
/// it here, a switch as well as a line.
final hiddenWaysProvider = NotifierProvider<HiddenWays, Set<String>>(
  HiddenWays.new,
);

final class HiddenWays extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.listen(openChatProvider, (_, open) {
      if (state.isEmpty) return;
      // Somebody else is open, or nobody.
      if (open == null || !_all.containsAll(state)) {
        state = const {};
      } else {
        show(open);
      }
    });
    // The way that the field writes to is never hidden.
    ref.listen(mailWayProvider, (_, mail) {
      if (mail ?? ref.read(openChatProvider) case final way?) show(way);
    });
    return const {};
  }

  @override
  bool updateShouldNotify(Set<String> previous, Set<String> next) =>
      previous.length != next.length || !previous.containsAll(next);

  /// All ways to the person of the open chat.
  Set<String> get _all => switch (ref.read(openChatProvider)) {
    null => const {},
    final open => {
      for (final chat in ref.read(waysProvider(open))) chat.id,
      for (final talk in ref.read(mailsBesideProvider(open))) talk.id,
    },
  };

  void showAll() => state = const {};
  void showOnly(String id) => state = _all.difference({id});

  /// Something leads into [id], so it is shown from now on.
  void show(String id) {
    if (state.contains(id)) state = state.difference({id});
  }

  /// False if it is the last one: that stays.
  bool hide(String id) {
    final next = {...state, id};
    if (next.containsAll(_all)) return false;
    state = next;
    return true;
  }
}

/// Whether the ways of the open chat lie open below their button, as switches.
final openSwitchesProvider = NotifierProvider<OpenSwitches, bool>(
  OpenSwitches.new,
);

final class OpenSwitches extends Notifier<bool> {
  @override
  bool build() {
    ref.listen(openChatProvider, (last, open) {
      // To hide the way that the field writes to opens another one.
      if (open == null ||
          !ref.read(waysProvider(open)).any((chat) => chat.id == last)) {
        state = false;
      }
    });
    return false;
  }

  void toggle() => state = !state;
  void close() {
    if (ref.mounted) state = false;
  }
}

/// The conversation by mail to which the field of the open chat writes, because
/// the user has chosen it: then what is typed goes out as a mail, and never as a
/// message. Null while it writes messages.
///
/// The open chat is always a chat. Whoever opens a mail of somebody with chats
/// gets one of those and this.
final mailWayProvider = NotifierProvider<MailWay, String?>(MailWay.new);

final class MailWay extends Notifier<String?> {
  static const _name = 'mail_way';

  @override
  String? build() {
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name];
  }

  /// Only ever after a press of the user, or null when the mail is gone.
  void choose(String? talkId) {
    if (talkId == state) return;
    state = talkId;
    ref.read(localStoreProvider)[_name] = talkId;
  }
}

/// A chat of a line that the list has to show and light up once, such as after
/// two were joined: it can stand somewhere else then, and be called otherwise.
final soughtChatProvider = NotifierProvider<SoughtChat, String?>(
  SoughtChat.new,
);

final class SoughtChat extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(userIdProvider);
    return null;
  }

  void seek(String chatId) => state = chatId;
  void found() => state = null;
}

/// All but those that the user has put out of the list, see
/// [awayChatsProvider], with one line for each person.
final _presentChatsProvider = Provider<List<Chat>>((ref) {
  final away = ref.watch(awayChatsProvider);
  final chats = ref.watch(chatsProvider);
  return ref
      .watch(joinedPeopleProvider)
      .join(
        away.isEmpty
            ? chats
            : [
                for (final chat in chats)
                  if (!away.contains(chat.id)) chat,
              ],
        mails: ref.watch(personMailsProvider),
      );
});

/// The conversations by mail that stand in the line of a person, by their IDs,
/// with that line. They have none of their own.
final linesOfMailProvider = Provider<Map<String, Chat>>(
  (ref) => {
    for (final line in ref.watch(_presentChatsProvider))
      for (final talk in line.mails) talk.id: line,
  },
);

/// A conversation that the user keeps at a place of the list.
final class KeptRow {
  const KeptRow(this.row, {required this.keptAs, required this.number});

  /// A [Chat] or a [MailTalk].
  final Object row;

  /// What is kept there: of a person with several chats one of those, otherwise
  /// the same as [id].
  final String keptAs;

  /// See [Chat.pinOrder].
  final int number;

  String get id => rowId(row);

  /// When something was last said in it.
  DateTime? get time => switch (row) {
    final Chat chat => chat.lastTime,
    final MailTalk talk => talk.newest.time,
    _ => null,
  };

  /// Whether it is or stands for the conversation [id].
  bool holds(String? id) => switch (row) {
    final Chat chat => chat.holds(id),
    _ => this.id == id,
  };
}

/// The ID of a chat or of a conversation by mail.
String rowId(Object row) => switch (row) {
  Chat(:final id) || MailTalk(:final id) => id,
  _ => throw ArgumentError.value(row),
};

/// What the user keeps at a place, chats and mail in one order: at the top the
/// one with the newest message first, at the end that of the user.
final keptRowsProvider = Provider.family<List<KeptRow>, KeptPlace>((
  ref,
  place,
) {
  KeptRow rowOf(Chat line) {
    final (number, id) = [
      for (final chat in line.all)
        if (chat.orderAt(place) case final number?) (number, chat.id),
      for (final talk in line.mails)
        if (talk.orderAt(place) case final number?) (number, talk.id),
    ].reduce((a, b) => compareKept(a, b) <= 0 ? a : b);
    return KeptRow(line, keptAs: id, number: number);
  }

  final rows = [
    for (final chat in ref.watch(_presentChatsProvider))
      if (chat.kept == place) rowOf(chat),
    for (final talk in ref.watch(mailTalksProvider))
      if (talk.kept == place &&
          !ref.watch(linesOfMailProvider).containsKey(talk.id))
        KeptRow(talk, keptAs: talk.id, number: talk.orderAt(place)!),
  ];
  int byNumber(KeptRow a, KeptRow b) =>
      compareKept((a.number, a.keptAs), (b.number, b.keptAs));
  return rows..sort(
    (a, b) => switch ((place, a.time, b.time)) {
      (KeptPlace.end, _, _) || (_, null, null) => byNumber(a, b),
      (_, null, _) => 1,
      (_, _, null) => -1,
      (_, final one?, final other?) => switch (other.compareTo(one)) {
        0 => byNumber(a, b),
        final newer => newer,
      },
    },
  );
});

/// The conversations by mail that stand between the ordinary chats.
final listedMailProvider = Provider<List<MailTalk>>(
  (ref) => [
    for (final talk in ref.watch(mailTalksProvider))
      if (talk.kept == null &&
          !ref.watch(linesOfMailProvider).containsKey(talk.id))
        talk,
  ],
);

/// The chats that the user keeps at the top, the newest first.
final pinnedChatsProvider = Provider<List<Chat>>(
  (ref) => _keptChats(ref, KeptPlace.top),
);

List<Chat> _keptChats(Ref ref, KeptPlace place) => [
  for (final kept in ref.watch(keptRowsProvider(place)))
    if (kept.row case final Chat chat) chat,
];

/// The chats that are folded away at the end of the list, see [Chat.isFolded].
final quietChatsProvider = Provider<List<Chat>>(
  (ref) => [
    for (final chat in ref.watch(_presentChatsProvider))
      if (chat.isFolded) chat,
  ],
);

/// Whether the list shows [quietChatsProvider] too.
final quietOpenProvider = NotifierProvider<QuietOpen, bool>(QuietOpen.new);

final class QuietOpen extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(userIdProvider);
    return false;
  }

  void toggle() => state = !state;
}

/// As the list shows them: first those at the top, then the ordinary ones, the
/// quiet ones if they are unfolded, and last those that are kept at the end. The
/// open one is always there, or it would go in the moment in which it is read,
/// and the keyboard would start again at the top.
final listedChatsProvider = Provider<List<Chat>>(
  (ref) => [
    ...ref.watch(pinnedChatsProvider),
    for (final chat in ref.watch(_presentChatsProvider))
      if (chat.kept == null && !chat.isFolded) chat,
    ...ref.watch(quietOpenProvider)
        ? ref.watch(quietChatsProvider)
        : ref
              .watch(quietChatsProvider)
              .where((chat) => chat.holds(ref.watch(openChatProvider))),
    ..._keptChats(ref, KeptPlace.end),
  ],
);

/// The IDs of all conversations of the list, from its beginning to its end.
final listedIdsProvider = Provider<List<String>>((ref) {
  final chats = ref.watch(listedChatsProvider);
  return [
    for (final kept in ref.watch(keptRowsProvider(KeptPlace.top))) kept.id,
    for (final row in mixMail(
      [
        for (final chat in chats)
          if (chat.kept == null && !chat.isFolded) chat,
      ],
      ref.watch(listedMailProvider),
      (row) => row is Chat ? row.lastTime : null,
    ))
      rowId(row),
    for (final chat in chats)
      if (chat.isFolded) chat.id,
    for (final kept in ref.watch(keptRowsProvider(KeptPlace.end))) kept.id,
  ];
});

/// What was typed into the search field above the list.
final chatSearchProvider = NotifierProvider<ChatSearch, String>(ChatSearch.new);

final class ChatSearch extends Notifier<String> {
  @override
  String build() {
    ref.watch(userIdProvider);
    return '';
  }

  void search(String text) => state = text;
}

/// The chats whose name or people match the search, with or without the points
/// and accents of their letters. They come by their activity, pinned or not:
/// without a search all of them, as the list shows them. One that is hidden can
/// be found here, one that is being left cannot.
final shownChatsProvider = Provider<List<Chat>>((ref) {
  final text = ref.watch(chatSearchProvider);
  final query = SearchQuery(text);
  final words = SearchText.fold(text)
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return ref.watch(listedChatsProvider);
  final leaving = ref.watch(partingsProvider);
  return [
    for (final chat in ref.watch(joinedPeopleProvider).join([
      for (final chat in ref.watch(chatsProvider))
        if (!leaving.containsKey(chat.id)) chat,
    ], mails: ref.watch(personMailsProvider)))
      // Each way has its own name for the person.
      if ([
            for (final one in chat.all) ...one.allNames,
            for (final talk in chat.mails) ...[
              ?talk.ownName,
              ?talk.name,
              ...talk.addresses,
              talk.address,
            ],
          ].join(' ')
          case final names
          when words.every(SearchText.fold(names).contains) ||
              query.matches(names))
        chat,
  ];
});

/// The ID of the open chat. It can be ahead of the list for a new chat.
final openChatProvider = NotifierProvider<OpenChat, String?>(OpenChat.new);

final class OpenChat extends Notifier<String?> {
  static const _name = 'open_chat';

  @override
  String? build() {
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name];
  }

  /// Ends the search in the list, unless it [keepsSearch].
  ///
  /// The mails of a person with chats open one of these, and the field writes a
  /// mail then.
  void open(String? id, {bool keepsSearch = false}) {
    String? mailId;
    final line = id != null && MailTalk.isIdOf(id)
        ? _list.read(linesOfMailProvider)[id]
        : null;
    if (line != null) {
      mailId = id;
      id = line.joined.any((chat) => chat.id == state)
          ? state
          : _list.read(usedWaysProvider.notifier).sorted(line.joined).first.id;
    }
    if (id != null) {
      ref.read(recentUseProvider).addChat(id);
      if (!keepsSearch) ref.read(chatSearchProvider.notifier).search('');
    }
    state = id;
    ref.read(localStoreProvider)[_name] = id;
    ref.read(mailWayProvider.notifier).choose(mailId);
    if (id != null) {
      // Whoever goes to a chat wants it in the list.
      ref.read(partingsProvider.notifier).takeBack(id);
      ref.read(hiddenChatsProvider.notifier).show(id);
    }
    // Whoever comes back to a chat reads it. Last, so that the one that is
    // left is not taken for open.
    ref.read(heldUnreadProvider.notifier).releaseAny();
  }

  /// In the order of the list. What a search finds has no mail yet.
  List<String> _shownIds() {
    if (ref.read(chatSearchProvider).trim().isEmpty) {
      return _list.read(listedIdsProvider);
    }
    return [for (final chat in _list.read(shownChatsProvider)) chat.id];
  }

  /// For reading the list. A quiet chat can be in it only because it is open,
  /// which `ref` would take for a circle.
  ProviderContainer get _list => ref.container;

  /// Opens the chat [by] places further down the list, without going round.
  void move(int by) {
    final ids = _shownIds();
    if (ids.isEmpty) return;
    // A person with several chats is one line, whichever of them is open.
    final open = _list
        .read(shownChatsProvider)
        .where((chat) => chat.holds(state))
        .firstOrNull;
    final at = ids.indexOf(open?.id ?? state ?? '');
    final next = at < 0
        ? (by > 0 ? 0 : ids.length - 1)
        : (at + by).clamp(0, ids.length - 1);
    openLine(ids[next]);
  }

  /// Opens the line [id] of the list: of a person with several chats the one to
  /// write to, see [UsedWays.toOpen].
  void openLine(String id) {
    final line = _list
        .read(shownChatsProvider)
        .where((chat) => chat.id == id)
        .firstOrNull;
    open(
      line == null ? id : _list.read(usedWaysProvider.notifier).toOpen(line),
    );
  }
}

/// The open chat, if it was marked as unread while it was open. It is not read
/// by itself then, until somebody goes to it again.
final heldUnreadProvider = NotifierProvider<HeldUnread, String?>(
  HeldUnread.new,
);

final class HeldUnread extends Notifier<String?> {
  static const _name = 'held_unread';

  @override
  String? build() {
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name];
  }

  void hold(String chatId) => _set(chatId);

  void release(String chatId) {
    if (ref.mounted && state == chatId) _set(null);
  }

  void releaseAny() => _set(null);

  void _set(String? chatId) {
    state = chatId;
    // Locking the app is no reason to read it.
    ref.read(localStoreProvider)[_name] = chatId;
  }
}

final draftsProvider = Provider((ref) {
  final drafts = Drafts(
    ref.watch(accountProvider),
    ref.watch(localStoreProvider),
  );
  ref
    ..onDispose(drafts.close)
    ..listen(chatsProvider, (last, next) {
      final now = {for (final chat in next) chat.id};
      // One that is open can be missing for a moment.
      final open = ref.read(openChatProvider);
      for (final Chat(:id) in last ?? const <Chat>[]) {
        if (id != open && !now.contains(id)) {
          drafts.leaveChat(id);
          ref.read(pollDraftsProvider).leaveChat(id);
        }
      }
    });
  return drafts;
});

/// The forms of polls that are not finished.
final pollDraftsProvider = Provider(
  (ref) => PollDrafts(ref.watch(localStoreProvider)),
);

/// The unsent text of a chat for the list, on one line. Follows what changes
/// while the chat is not open.
final draftPreviewProvider = NotifierProvider.autoDispose
    .family<DraftPreview, String, String>(DraftPreview.new);

final class DraftPreview extends Notifier<String> {
  DraftPreview(this.chatId);

  final String chatId;

  @override
  String build() {
    final drafts = ref.watch(draftsProvider);
    // The open one shows its text in the field.
    if (ref.watch(openChatProvider.select((id) => id == chatId))) return '';
    String read() => drafts.of(chatId).replaceAll(RegExp(r'\s+'), ' ').trim();
    final updates = drafts.changes
        .where((id) => id == chatId)
        .listen((_) => state = read());
    ref.onDispose(updates.cancel);
    return read();
  }
}

final deletionsProvider = Provider(
  (ref) => Deletions(ref.watch(localStoreProvider)),
);

/// Invitations, requests, and what others have ended.
final entriesProvider = NotifierProvider<_CurrentEntries, Entries>(
  _CurrentEntries.new,
);

/// The invitations that ask the user something. The one place that decides it:
/// the list, the dialog with all of them, and the notices of the system ask
/// here and never count [Entries.invitations] themselves.
final requestsProvider = Provider<List<Invitation>>(
  (ref) => ref.watch(entriesProvider.select((e) => e.invitations)),
);

final class _CurrentEntries extends Notifier<Entries> {
  @override
  Entries build() {
    final directory = ref.watch(accountProvider).directory;
    final updates = directory.entryUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return directory.entries;
  }
}

/// The chat whose newest message somebody is looking at right now, with what is
/// unread there all the same because it is hidden. Everything else counts as
/// read, even before the server knows.
final watchedChatProvider =
    NotifierProvider<WatchedChat, ({String id, int unread})?>(WatchedChat.new);

final class WatchedChat extends Notifier<({String id, int unread})?> {
  @override
  ({String id, int unread})? build() => null;

  void watch(String chatId, {int unread = 0}) =>
      state = (id: chatId, unread: unread);

  void leave(String chatId) {
    if (ref.mounted && state?.id == chatId) state = null;
  }

  /// What the list shows as unread in [chat] now.
  static int unreadIn(Chat chat, ({String id, int unread})? watched) =>
      chat.all.fold(
        0,
        (sum, one) =>
            sum + (watched?.id == one.id ? watched!.unread : one.unread),
      );
}

/// The chats whose lanes have grown since the app was unlocked. Only in memory.
final grownChatsProvider = Provider<Set<String>>((ref) {
  ref.watch(userIdProvider);
  return {};
});

/// Which messages of the open chat nobody can see, because their lane is hidden.
/// Null while all are shown.
final hiddenLanesProvider = NotifierProvider<HiddenLanes, HiddenIn?>(
  HiddenLanes.new,
);

/// The answer of [hides] holds until the next one of these comes.
typedef HiddenIn = ({String chatId, bool Function(Message message) hides});

final class HiddenLanes extends Notifier<HiddenIn?> {
  @override
  HiddenIn? build() => null;

  void hide(String chatId, bool Function(Message message) hides) =>
      state = (chatId: chatId, hides: hides);

  void leave(String chatId) {
    if (ref.mounted && state?.chatId == chatId) state = null;
  }
}

/// IDs of the people of whom nothing is shown.
final ignoredProvider = NotifierProvider<_Ignored, Set<String>>(_Ignored.new);

final class _Ignored extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final account = ref.watch(accountProvider);
    final updates = account.ignoredUpdates.listen((next) => state = next);
    ref.onDispose(updates.cancel);
    return account.ignoredPeople;
  }
}

/// How a chat is called in the list, to compare it with others.
String _nameToCompare(Chat chat) {
  final name = comparableName(chat.shownName);
  return name.isNotEmpty
      ? name
      : comparableName(
          [
            ...chat.shownPeople,
            for (final mark in chat.nameless) '${mark.service} ${mark.tail}',
          ].join(', '),
        );
}

/// For chats that are called the same as another one: what tells them apart,
/// by the ID of the chat.
final namesakesProvider = Provider<Map<String, Apart>>(
  (ref) => _namesakesAmong(ref.watch(chatsProvider)),
);

/// The same for notices, which know nothing of the address book.
final serviceNamesakesProvider = Provider<Map<String, Apart>>(
  (ref) => _namesakesAmong(ref.watch(serviceChatsProvider)),
);

/// The same for the lines of the list, where the ways of one person need no
/// telling apart.
final lineNamesakesProvider = Provider<Map<String, Apart>>(
  (ref) => _namesakesAmong(
    ref
        .watch(joinedPeopleProvider)
        .join(ref.watch(chatsProvider), mails: ref.watch(personMailsProvider)),
  ),
);

bool _isInUse(Chat chat) => !chat.isBlank && chat.goesOnIn == null;

Map<String, Apart> _namesakesAmong(List<Chat> all) {
  final byName = <String, List<Chat>>{};
  for (final chat in all) {
    (byName[_nameToCompare(chat)] ??= []).add(chat);
  }
  return {
    for (final chats in byName.values)
      if (chats.length > 1)
        for (final MapEntry(key: id, value: apart) in tellApart(chats).entries)
          // Nobody takes it for one in which nobody has ever written, or that
          // has gone on elsewhere. Those say what they are themselves.
          if (chats.where(_isInUse).length > 1 ||
              chats.any((chat) => chat.id == id && !_isInUse(chat)))
            id: apart,
  };
}

/// The chat in the list that the keyboard is at.
final focusedChatProvider = NotifierProvider<FocusedChat, String?>(
  FocusedChat.new,
);

final class FocusedChat extends Notifier<String?> {
  @override
  String? build() => null;

  void focus(String chatId) => state = chatId;

  void leave(String chatId) {
    if (ref.mounted && state == chatId) state = null;
  }
}

/// The people the user has a chat with, by their ID.
final contactsProvider = Provider<Map<String, Person>>(
  (ref) => {
    for (final chat in ref.watch(chatsProvider).reversed)
      if (chat.contact case final person?) person.id: person,
  },
);

/// The message to go to in a chat that is being opened.
final jumpProvider = NotifierProvider<Jump, ({String chatId, String id})?>(
  Jump.new,
);

final class Jump extends Notifier<({String chatId, String id})?> {
  @override
  ({String chatId, String id})? build() {
    ref.watch(userIdProvider);
    return null;
  }

  /// Opens the chat, at a message if one is named.
  void open(String chatId, {String? messageId, bool keepsSearch = false}) {
    state = messageId == null ? null : (chatId: chatId, id: messageId);
    ref.read(openChatProvider.notifier).open(chatId, keepsSearch: keepsSearch);
  }

  /// Only one view goes there, and only once.
  String? take(String chatId) {
    if (state?.chatId != chatId) return null;
    final id = state!.id;
    state = null;
    return id;
  }
}

/// The chat whose threads somebody wants to see, until its view shows them.
final threadsAskedProvider = NotifierProvider<ThreadsAsked, String?>(
  ThreadsAsked.new,
);

final class ThreadsAsked extends Notifier<String?> {
  @override
  String? build() {
    ref.watch(userIdProvider);
    return null;
  }

  /// Opens the chat if it is not open.
  void ask(String chatId) {
    state = chatId;
    if (ref.read(openChatProvider) != chatId) {
      ref.read(openChatProvider.notifier).open(chatId);
    }
  }

  /// Whether [chatId] was asked for. Only one view answers, and only once.
  bool take(String chatId) {
    if (state != chatId) return false;
    state = null;
    return true;
  }
}

/// The reactions that the user has chosen last, the newest first.
final recentEmojiProvider = Provider(
  (ref) => RecentEmoji(ref.watch(localStoreProvider)),
);

final class RecentEmoji {
  RecentEmoji(this._store);

  static const _name = 'recent_emoji';
  static const _most = 24;
  final LocalStore _store;

  List<String> get all => _store[_name]?.split(' ') ?? const [];

  void add(String symbol) => _store[_name] = [
    symbol,
    ...all.where((other) => other != symbol).take(_most - 1),
  ].join(' ');
}

/// A picture that was chosen for a chat while the app was covered: on a phone
/// the system's chooser can lie on it like another app.
final waitingPictureProvider = Provider<WaitingPicture>(
  (_) => throw StateError('the vault is locked'),
);

/// Files that come from the system or go to it.
final systemFilesProvider = Provider<SystemFiles>(
  (_) => throw StateError('the vault is locked'),
);

/// Files that somebody drags over the window.
final fileDropsProvider = Provider<FileDrops>(
  (_) => throw StateError('the vault is locked'),
);

/// Chosen files that are not sent yet.
final waitingFilesProvider = Provider<WaitingFiles>(
  (_) => throw StateError('the vault is locked'),
);

/// What was typed about a chat and not saved, as long as the app is unlocked.
final chatEditsProvider = Provider<Map<String, ChatEdit>>((ref) {
  ref.watch(userIdProvider);
  return {};
});

final class ChatEdit {
  final name = EditedText();
  final topic = EditedText();

  /// Why somebody is put out, by their ID.
  final reasons = <String, String>{};
}

/// One text that the server has too.
final class EditedText {
  /// Null while the user has not changed it.
  String? text;

  /// What the server had when the user began.
  String? _before;

  void type(String next, {required String now}) {
    if (text == null) {
      if (next == now) return;
      _before = now;
    }
    text = next == now || next == _before ? null : next;
  }

  /// Whether somebody else has changed it since.
  bool isOvertaken(String now) =>
      text != null && now != _before && now.trim() != text!.trim();
}

/// Waits for [action] and returns why it failed, or null.
Future<AccountFailure?> failureIn(Future<void> Function() action) async =>
    (await problemIn(action))?.failure;

/// The same with the reason, where one is known.
Future<AccountException?> problemIn(Future<void> Function() action) async {
  try {
    await action();
    return null;
  } on AccountException catch (e) {
    return e;
  }
}
