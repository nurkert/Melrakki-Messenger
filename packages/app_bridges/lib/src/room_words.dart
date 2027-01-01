// SPDX-License-Identifier: AGPL-3.0-or-later

/// Everything that a bridge says about a room and in it is read here, and
/// nowhere else: checked, limited, and in types of our own. The names of the
/// events stand beside what they mean, old and new ones together.
library;

import 'package:app_core/app_core.dart';

import 'bridge_registry.dart';
import 'bridge_text.dart';
import 'call_words.dart';
import 'conversation_resolver.dart';
import 'message_words.dart';

/// One event of a room, as the server gave it out: a claim of [sender].
final class RoomWord {
  const RoomWord({
    required this.type,
    required this.sender,
    required this.content,
    this.stateKey,
  });

  final String type;
  final String sender;
  final Map<Object?, Object?> content;

  /// Null for a message. Anybody who may write can send one of any type, also
  /// one that is only believed as state.
  final String? stateKey;
}

/// Reads what the bridges say that the user has confirmed.
///
/// There is one gate: [said]. A new kind of word is its name and a function
/// that reads its content, and gets through here.
final class RoomReader {
  const RoomReader(this._registry);

  final BridgeRegistry _registry;

  /// Every kind of state that is read. Whoever feeds this can leave out the
  /// rest.
  static const stateTypes = {
    ...BridgeMark.types,
    ServiceMembers.type,
    ...AbilityWords.types,
  };

  /// What [word] says, if the bot of [bridge] itself has said it and the bridge
  /// still holds. Null for everybody else, whoever they are, also for the
  /// people that the bridge has made. Whatever [read] cannot use is null too.
  ///
  /// Such events are not encrypted, so the server could invent one. Nothing may
  /// look safer because of them, and nothing may be sent or deleted by them.
  T? said<T extends Object>(
    ConfirmedBridge bridge,
    RoomWord word,
    T? Function(RoomContent content) read,
  ) => word.sender == bridge.bot && _registry.holds(bridge)
      ? read(RoomContent(word.content))
      : null;

  /// What the bot of [bridge] says in [word] about an own message, by the
  /// sentences and codes of its program. With [isCorrection] it is a new version
  /// of an earlier notice, which alone names the message. Null for everything
  /// else that the bot says.
  MessageWord? messageWord(
    ConfirmedBridge bridge,
    RoomWord word, {
    required DateTime time,
    bool isCorrection = false,
  }) {
    final rules = _registry.deliveryOf(bridge);
    if (rules == null || word.stateKey != null) return null;
    final isStatus = MessageWord.statusTypes.contains(word.type);
    if (!isStatus && word.type != MessageWord.noticeType) return null;
    return said(bridge, word, (content) {
      if (isStatus) {
        return isCorrection
            ? null
            : MessageWord.readStatus(content, rules, time);
      }
      final now = isCorrection ? content.part('m.new_content') : content;
      return now == null ? null : MessageWord.readNotice(now, rules, time);
    });
  }

  /// What [word] says about a call at the service of [bridge]. It has to come
  /// from somebody whom the bridge has made, or from the user themself, in whose
  /// name a bridge can write.
  CallWord? callWord(ConfirmedBridge bridge, RoomWord word) =>
      word.stateKey == null &&
          _registry.holds(bridge) &&
          (word.sender == bridge.account ||
              _registry.isGhost(bridge, word.sender))
      ? CallWord.read(
          RoomContent(word.content),
          _registry.profileOf(bridge)?.calls ?? const [],
        )
      : null;

  /// Whether the program of [bridge] takes a message with [text] as a command. It
  /// says of one that it was taken, and passes nothing on.
  bool isCommand(ConfirmedBridge bridge, String text) =>
      switch (_registry.profileOf(bridge)?.prefix) {
        null || '' => false,
        final prefix => text.startsWith(prefix),
      };

  /// That [reader] has read a message at [time]. Of the bot it means that the
  /// service has taken this one, of nobody else anything about the service. It
  /// says nothing about those before it: the programs send one for each message
  /// that has arrived, and often no word about one that has not.
  MessageWord? receiptWord(
    ConfirmedBridge bridge,
    String reader,
    DateTime time,
  ) => said(
    bridge,
    RoomWord(type: 'm.receipt', sender: reader, content: const {}),
    (_) => MessageWord.taken(time),
  );

  /// What can be done in a room that [bridge] has made, by its own word in
  /// [state], and where that is missing by what its profile knows.
  ChatAbilities abilitiesIn(
    ConfirmedBridge bridge,
    Iterable<RoomWord> state, {
    required bool isDirect,
  }) => _abilitiesIn(
    bridge,
    state,
    isDirect: isDirect,
  ).withStanding(_standingIn(bridge, state, isDirect: isDirect));

  /// Only by the word of the bridge about this very room: a table of ours never
  /// offers what counts at the service.
  StandingThere _standingIn(
    ConfirmedBridge bridge,
    Iterable<RoomWord> state, {
    required bool isDirect,
  }) {
    var (isBlocked, isRequest) = (false, false);
    final keys = <String>{};
    for (final word in state) {
      final key = word.stateKey;
      if (key == null || !BridgeMark.types.contains(word.type)) continue;
      final channel = said(bridge, word, (content) {
        keys.add(key);
        return content.part('channel');
      });
      isBlocked |= channel?.flag(BridgeMark.blockedKey) ?? false;
      isRequest |= channel?.flag(BridgeMark.requestKey) ?? false;
    }
    for (final word in state) {
      if (!AbilityWords.types.contains(word.type) ||
          !keys.contains(word.stateKey)) {
        continue;
      }
      final now = said(
        bridge,
        word,
        (content) => StandingThere(
          // The programs refuse it in a group.
          canBlock: isDirect && (content.flag('block_user') ?? false),
          canUnblock:
              isDirect &&
              (content.flag('block_user') ?? false) &&
              !(content.flag('no_unblock') ?? false),
          isBlocked: isDirect && isBlocked,
          isRequest: isRequest,
          canAccept:
              isRequest &&
              (content
                          .part('message_request')
                          ?.whole('accept_with_button', least: -2, most: 2) ??
                      0) >
                  0,
        ),
      );
      if (now != null) return now;
    }
    return StandingThere(
      isBlocked: isDirect && isBlocked,
      isRequest: isRequest,
    );
  }

  ChatAbilities _abilitiesIn(
    ConfirmedBridge bridge,
    Iterable<RoomWord> state, {
    required bool isDirect,
  }) {
    final service =
        _registry[bridge.id]?.shown.serviceName.value ?? bridge.service.value;
    final table = _registry.profileOf(bridge)?.chats;
    final known = table?.abilitiesOf(service, isDirect: isDirect);
    // Of an older bridge there can be another event below another key. The one
    // beside its mark is the present one.
    final keys = {
      for (final word in state)
        if (BridgeMark.types.contains(word.type) && word.sender == bridge.bot)
          word.stateKey,
    };
    ChatAbilities? last;
    for (final word in state) {
      if (!AbilityWords.types.contains(word.type) || word.stateKey == null) {
        continue;
      }
      final now = said(
        bridge,
        word,
        (content) => AbilityWords.read(content, service: service, known: known),
      );
      if (now == null) continue;
      if (keys.contains(word.stateKey)) return now;
      last = now;
    }
    return last ??
        known ??
        ChatAbilities(
          source: AbilitySource.unsaid,
          service: service,
          // A thread would arrive as an answer to a message that nobody chose.
          thread: Support.refused,
        );
  }

  /// What can be done in a room without a confirmed bridge. Null if it has no
  /// mark either: then it is a chat like any other.
  ///
  /// Nobody is believed here. Only a thread is not offered, unless whoever has
  /// written the mark says that threads arrive: whoever may change the state of
  /// a room can win nothing by a lie about that.
  static ChatAbilities? unconfirmedIn(Iterable<RoomWord> state) {
    final marked = {
      for (final word in state)
        if (BridgeMark.types.contains(word.type) && word.content.isNotEmpty)
          word.sender,
    };
    if (marked.isEmpty) return null;
    final hasThreads = state.any(
      (word) =>
          AbilityWords.types.contains(word.type) &&
          marked.contains(word.sender) &&
          (AbilityWords.read(RoomContent(word.content))?.thread ??
                      Support.refused)
                  .index >=
              Support.partly.index,
    );
    return ChatAbilities(
      source: AbilitySource.unsaid,
      thread: hasThreads ? Support.unknown : Support.refused,
    );
  }
}

/// The content of an event, with every part checked. Never fails: what is
/// missing or not as expected is null.
final class RoomContent {
  const RoomContent(this._parts);

  final Map<Object?, Object?> _parts;

  bool get isEmpty => _parts.isEmpty;

  bool has(String key) => _parts[key] != null;

  /// A whole number from [least] to [most]. One with a fraction or outside of
  /// that says nothing.
  int? whole(String key, {required int least, required int most}) =>
      switch (_parts[key]) {
        final int value when value >= least && value <= most => value,
        final double value
            when value.isFinite &&
                value == value.truncateToDouble() &&
                value >= least &&
                value <= most =>
          value.toInt(),
        _ => null,
      };

  bool? flag(String key) => switch (_parts[key]) {
    final bool value => value,
    _ => null,
  };

  /// A line in which everything can be seen.
  String? line(String key, {int most = 200}) => switch (_parts[key]) {
    final String text
        when text.isNotEmpty && text.length <= most && isVisibleLine(text) =>
      text,
    _ => null,
  };

  /// The first [most] characters of a text of any number of lines.
  String? text(String key, {required int most}) => switch (_parts[key]) {
    '' => null,
    final String text => text.length <= most ? text : text.substring(0, most),
    _ => null,
  };

  RoomContent? part(String key) => switch (_parts[key]) {
    final Map<Object?, Object?> value => RoomContent(value),
    _ => null,
  };

  /// The first [most] entries of a list. Null if it is none.
  List<Object?>? list(String key, {required int most}) => switch (_parts[key]) {
    final List<Object?> all => [...all.take(most)],
    _ => null,
  };

  /// The first [most] names of its parts, without those that are too long.
  Iterable<String> names({required int most, int longest = 100}) => _parts.keys
      .take(most)
      .whereType<String>()
      .where((name) => name.length <= longest);
}

/// What a room says about the bridge that made it. A claim of [sender]: anybody
/// who may change a room can write one, also with the name of a real bot in it.
final class BridgeMark {
  const BridgeMark._(
    this.sender,
    this.bot,
    this.protocol,
    this.name, {
    required this.isDirect,
    required this.saysKind,
    this.isAccountSpace = false,
    this.account,
  });

  /// The user who wrote it, by the word of the server.
  final String sender;

  /// The bot that it names.
  final String bot;

  /// How the bridge calls its service.
  final String protocol;

  /// The same for people, from whoever wrote it.
  final BridgeText? name;

  /// Whether it calls the room a chat with one person. The older word for that
  /// also stands at groups, so whoever uses this has to count the people.
  final bool isDirect;

  /// Whether it says what kind of room it is, in whatever word.
  final bool saysKind;

  /// Whether it calls the room a collection of all chats of one account of the
  /// user at the service.
  final bool isAccountSpace;

  /// At a private chat, to which account at the service it belongs. Null where
  /// only the older word calls it private.
  final String? account;

  /// Null if a part that is needed is missing or could hide something.
  static BridgeMark? of({
    required Object? sender,
    required Object? bot,
    required Object? protocol,
    Object? name,
    Object? type,
    Object? olderType,
    Object? account,
  }) {
    if (sender is! String ||
        bot is! String ||
        protocol is! String ||
        protocol.isEmpty ||
        protocol.length > maxProtocol ||
        !isVisibleLine(protocol)) {
      return null;
    }
    final text = name is String ? BridgeText(name, max: 40) : null;
    return BridgeMark._(
      sender,
      bot,
      protocol,
      text == null || text.isEmpty ? null : text,
      // The older word counts only where the newer one is missing altogether.
      isDirect: (type ?? olderType) == 'dm',
      saysKind: type != null || olderType != null,
      isAccountSpace: type == 'personal_filtering_space',
      account:
          type == 'dm' &&
              account is String &&
              account.isNotEmpty &&
              account.length <= maxAccount
          ? account
          : null,
    );
  }

  /// From the [content] of a state event of one of the [types].
  static BridgeMark? read(String sender, Map<Object?, Object?> content) =>
      switch (content) {
        {'bridgebot': final bot, 'protocol': final Map<Object?, Object?> of} =>
          BridgeMark.of(
            sender: sender,
            bot: bot,
            protocol: of['id'],
            name: of['displayname'],
            type: content[typeKey],
            olderType: content[olderTypeKey],
            account: switch (content['channel']) {
              final Map<Object?, Object?> channel => channel[accountKey],
              _ => null,
            },
          ),
        _ => null,
      };

  static const types = {'m.bridge', 'uk.half-shot.bridge'};
  static const typeKey = 'com.beeper.room_type.v2';
  static const olderTypeKey = 'com.beeper.room_type';

  /// Stands in the part about the chat, `channel`.
  static const accountKey = 'fi.mau.receiver';

  /// What the user can send into such a room to change that, see
  /// [ChatAbilities.standing].
  static const blockType = 'com.beeper.block_user';
  static const acceptType = 'com.beeper.accept_message_request';

  /// In the same part, how the user stands with the other side.
  static const blockedKey = 'com.beeper.user_blocked';
  static const requestKey = 'com.beeper.message_request';
  static const maxProtocol = 100;
  static const maxAccount = 200;
}

/// Whom a room calls its service members: a claim of [sender] as well. Alone it
/// hides nobody. See [ConversationResolver.ownIn].
final class ServiceMembers {
  const ServiceMembers(this.sender, this.users);

  final String sender;

  /// In the order in which they stand there. The first two are enough.
  final List<String> users;

  static const type = 'io.element.functional_members';
  static const usersKey = 'service_members';
}

/// The words for what a chat can do.
abstract final class AbilityWords {
  /// Beside the mark, with the same key.
  static const types = {'com.beeper.room_features'};

  static const _mostParts = 200;
  static const _mostSymbols = 500;

  static const _uses = {
    'm.image': FileUse.picture,
    'm.video': FileUse.video,
    'm.audio': FileUse.sound,
    'm.file': FileUse.file,
    'm.sticker': FileUse.sticker,
    'org.matrix.msc3245.voice': FileUse.voice,
    'org.matrix.msc3245.voice.v2': FileUse.voice,
    'm.voice': FileUse.voice,
  };

  static const _state = {
    'm.room.name': GroupChange.name,
    'm.room.avatar': GroupChange.picture,
    'm.room.topic': GroupChange.topic,
  };
  static const _members = {
    'invite': GroupChange.invite,
    'kick': GroupChange.remove,
    'ban': GroupChange.ban,
  };

  /// All that is understood. A table of a profile may have nothing else.
  static const keys = {
    'reaction', 'reaction_count', 'allowed_reactions', 'reply', 'thread', //
    'edit', 'edit_max_count', 'edit_max_age', 'delete', 'delete_max_age',
    'file', 'poll', 'poll_end', 'poll_hidden_votes', 'poll_max_options',
    'poll_option_max_length', 'poll_multiple_choice_only', 'location_message',
    'formatting', 'max_text_length', 'typing_notifications', 'read_receipts',
    'disappearing_timer', 'state', 'member_actions',
  };

  static const _levels = {
    'reaction', 'reply', 'thread', 'edit', 'delete', 'poll', 'poll_end', //
    'poll_hidden_votes', 'location_message',
  };
  static const _flags = {
    'poll_multiple_choice_only', 'typing_notifications', 'read_receipts', //
  };

  /// Whether [value] is of the form that [key] has. Stricter than reading, for
  /// tables of our own.
  static bool isUsable(String key, Object? value) => _levels.contains(key)
      ? _isLevel(value)
      : _flags.contains(key)
      ? value is bool
      : switch (key) {
          'formatting' || 'member_actions' => _areLevels(value),
          'state' => _areAll(
            value,
            (_, part) =>
                part is Map && part.length == 1 && _isLevel(part['level']),
          ),
          'file' => _areAll(
            value,
            (_, part) =>
                part is Map &&
                _areLevels(part['mime_types']) &&
                _areAll(
                  part,
                  (key, value) => switch (key) {
                    'mime_types' => true,
                    'caption' => _isLevel(value),
                    'max_caption_length' ||
                    'max_size' ||
                    'max_duration' => value is int && value > 0,
                    _ => false,
                  },
                ),
          ),
          'disappearing_timer' => value is Map,
          'allowed_reactions' =>
            value is List &&
                value.length <= 400 &&
                value.every((one) => one is String && one.length <= 64),
          _ => value is int && value > 0,
        };

  static bool _isLevel(Object? value) =>
      value is int && value >= -2 && value <= 2;

  static bool _areLevels(Object? value) =>
      value is Map &&
      value.length <= 100 &&
      _areAll(value, (_, level) => _isLevel(level));

  static bool _areAll(
    Object? value,
    bool Function(Object? key, Object? part) test,
  ) => value is Map && value.entries.every((e) => test(e.key, e.value));

  /// Null if [content] says nothing about any ability, as with a bridge whose
  /// service states none.
  ///
  /// A program leaves out what is 0, so what is missing is not taken. That goes
  /// for what everybody states. Where a word makes no sense, or its limit is
  /// one with which nobody could write, [known] counts, which is what this app
  /// knows of the service.
  static ChatAbilities? read(
    RoomContent content, {
    String? service,
    ChatAbilities? known,
  }) => keys.any(content.has)
      ? _read(
          content,
          missing: Support.replaced,
          source: AbilitySource.bridge,
          service: service,
          known: known ?? ChatAbilities.all,
        )
      : null;

  /// The same from a table of our own, where what is missing is not known.
  static ChatAbilities readTable(
    RoomContent content, {
    required String service,
    required String note,
  }) => _read(
    content,
    missing: Support.unknown,
    source: AbilitySource.known,
    service: service,
    note: note,
    known: ChatAbilities.all,
  );

  static ChatAbilities _read(
    RoomContent content, {
    required Support missing,
    required AbilitySource source,
    required String? service,
    required ChatAbilities known,
    String? note,
  }) {
    Support level(String key, Support known) =>
        _level(content, key, missing: missing, known: known);
    int? limit(String key, int? known, {int least = 1, int most = 1 << 40}) =>
        _limit(content, key, known, least: least, most: most);
    bool? flag(String key, bool? known) => content.has(key)
        ? content.flag(key) ?? known
        : missing == Support.unknown
        ? null
        : false;
    return ChatAbilities(
      source: source,
      service: service,
      note: note,
      reaction: level('reaction', known.reaction),
      mostReactions: limit('reaction_count', known.mostReactions, most: 1000),
      symbols: content.has('allowed_reactions')
          ? _symbols(content) ?? known.symbols
          : null,
      reply: level('reply', known.reply),
      // Where nobody says that threads arrive, they arrive as something else.
      thread: _level(
        content,
        'thread',
        missing: Support.refused,
        known: known.thread == Support.unknown ? Support.refused : known.thread,
      ),
      edit: level('edit', known.edit),
      mostEdits: limit('edit_max_count', known.mostEdits, most: 100000),
      editsFor: _seconds(content, 'edit_max_age', known.editsFor),
      delete: level('delete', known.delete),
      deletesFor: _seconds(content, 'delete_max_age', known.deletesFor),
      files: content.has('file')
          ? _files(content, missing) ?? known.files
          : missing == Support.unknown
          ? null
          : const {},
      poll: PollRule(
        start: level('poll', known.poll.start),
        end: level('poll_end', known.poll.end),
        hidden: level('poll_hidden_votes', known.poll.hidden),
        mostOptions: limit(
          'poll_max_options',
          known.poll.mostOptions,
          least: 2,
          most: 1000,
        ),
        longestOption: limit(
          'poll_option_max_length',
          known.poll.longestOption,
          least: 10,
        ),
        isAlwaysSeveral: flag('poll_multiple_choice_only', false) ?? false,
      ),
      place: level('location_message', known.place),
      formatting: _formatting(content) ?? known.formatting,
      mention: switch (content.part('formatting')) {
        final forms? => _level(
          forms,
          'user_link',
          missing: missing,
          known: known.mention,
        ),
        null => known.mention,
      },
      longestText: limit('max_text_length', known.longestText, least: 100),
      showsTyping: flag('typing_notifications', known.showsTyping),
      showsReading: flag('read_receipts', known.showsReading),
      timers: _timers(content) ?? known.timers,
      changes: _changes(content) ?? known.changes,
    );
  }

  static Support _level(
    RoomContent content,
    String key, {
    required Support missing,
    required Support known,
  }) => !content.has(key)
      ? missing
      : switch (content.whole(key, least: -100, most: 100)) {
          null => known,
          <= -2 => Support.refused,
          -1 => Support.lost,
          0 => Support.replaced,
          1 => Support.partly,
          _ => Support.fully,
        };

  /// None at all is written as 0 too. One that is absurdly high is none.
  static int? _limit(
    RoomContent content,
    String key,
    int? known, {
    int least = 1,
    int most = 1 << 40,
  }) {
    if (!content.has(key)) return null;
    // The largest whole number that every platform of ours has.
    final value = content.whole(key, least: 0, most: 0x1FFFFFFFFFFFFF);
    if (value == null) return known;
    if (value == 0 || value > most) return null;
    return value < least ? known : value;
  }

  static Duration? _seconds(RoomContent content, String key, Duration? known) =>
      switch (_limit(
        content,
        key,
        known?.inSeconds,
        least: 10,
        // A hundred years.
        most: 3200000000,
      )) {
        final seconds? => Duration(seconds: seconds),
        null => null,
      };

  /// Null if none of them could be sent from here.
  static Set<String>? _symbols(RoomContent content) {
    final all = content.list('allowed_reactions', most: _mostSymbols);
    if (all == null) return null;
    final symbols = ChatAbilities.plainSymbols([
      for (final symbol in all)
        if (symbol is String && symbol.isNotEmpty && symbol.length <= 64)
          symbol,
    ]);
    return symbols.isEmpty ? null : symbols;
  }

  static Map<FileUse, FileRule>? _files(RoomContent content, Support missing) {
    final all = content.part('file');
    if (all == null) return null;
    final result = <FileUse, FileRule>{};
    for (final MapEntry(key: name, value: use) in _uses.entries) {
      final rule = all.part(name);
      if (rule == null || result.containsKey(use)) continue;
      final types = rule.part('mime_types');
      result[use] = FileRule(
        types: {
          for (final type in types?.names(most: _mostParts) ?? const <String>[])
            type.toLowerCase(): _level(
              types!,
              type,
              missing: Support.refused,
              known: Support.unknown,
            ),
        },
        caption: _level(
          rule,
          'caption',
          missing: missing,
          known: Support.unknown,
        ),
        longestCaption: _limit(rule, 'max_caption_length', null, least: 20),
        // Whoever says that not even a small picture fits says nothing.
        largest: _limit(rule, 'max_size', null, least: 64 * 1024),
        longest: _seconds(rule, 'max_duration', null),
      );
    }
    return result;
  }

  static Map<String, Support>? _formatting(RoomContent content) {
    final all = content.part('formatting');
    return all == null
        ? null
        : {
            for (final name in all.names(most: _mostParts, longest: 40))
              name: _level(
                all,
                name,
                missing: Support.unknown,
                known: Support.unknown,
              ),
          };
  }

  static List<Duration>? _timers(RoomContent content) {
    final timer = content.part('disappearing_timer');
    if (timer == null) return null;
    return [
      for (final time in timer.list('timers', most: 100) ?? const <Object?>[])
        // In milliseconds, up to ten years.
        if (time is int && time > 0 && time < 315360000000)
          Duration(milliseconds: time),
    ];
  }

  /// Older programs have neither word, so then nothing is said.
  static Set<GroupChange>? _changes(RoomContent content) {
    final (state, members) = (
      content.part('state'),
      content.part('member_actions'),
    );
    if (state == null && members == null) return null;
    bool works(Support level) =>
        level != Support.unknown && level.index >= Support.partly.index;
    return {
      for (final MapEntry(:key, :value) in _state.entries)
        if (state?.part(key) case final part?
            when works(
              _level(
                part,
                'level',
                missing: Support.refused,
                known: Support.refused,
              ),
            ))
          value,
      if (members != null)
        for (final MapEntry(:key, :value) in _members.entries)
          if (works(
            _level(
              members,
              key,
              missing: Support.refused,
              known: Support.refused,
            ),
          ))
            value,
    };
  }
}

/// What this app knows of the chats of a service, in the words of a bridge. It
/// stands in a profile, with where and when it was read.
final class KnownChats {
  const KnownChats({
    required this.source,
    required this.readOn,
    this.all = const {},
    this.direct = const {},
    this.group = const {},
  });

  final String source;

  /// The day, as `2026-12-28`.
  final String readOn;

  /// For every chat, and what is different in one with one person and in a
  /// group.
  final Map<String, Object?> all;
  final Map<String, Object?> direct;
  final Map<String, Object?> group;

  ChatAbilities abilitiesOf(String service, {required bool isDirect}) =>
      AbilityWords.readTable(
        RoomContent({...all, ...isDirect ? direct : group}),
        service: service,
        note: '$source, $readOn',
      );
}
