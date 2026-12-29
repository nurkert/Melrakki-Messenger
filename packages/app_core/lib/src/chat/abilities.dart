// SPDX-License-Identifier: AGPL-3.0-or-later
import 'message.dart';
import 'values.dart';

/// How far the other side of a chat goes along with something.
enum Support {
  /// Nobody has said it. It is offered, as in every chat.
  unknown,

  /// It is not taken at all.
  refused,

  /// It arrives without this, and nobody there learns that something is
  /// missing.
  lost,

  /// It is not known there. Something simpler may arrive instead.
  replaced,

  /// It arrives in another form.
  partly,
  fully;

  /// Whether it can be offered as it is.
  bool get works => this == unknown || index >= partly.index;
}

/// Who says what a chat can do.
enum AbilitySource {
  /// No bridge: nothing but the rules of Matrix.
  chat,

  /// A bridge that says nothing, and of whose service nothing is known here.
  unsaid,

  /// This app knows it of the service, see [ChatAbilities.note]. The bridge has
  /// not said it.
  known,

  /// The confirmed bridge itself.
  bridge,
}

/// The ways in which a file can go out.
enum FileUse {
  picture,
  video,
  sound,
  voice,
  sticker,
  file;

  static FileUse of(AttachmentKind kind) => switch (kind) {
    AttachmentKind.picture => picture,
    AttachmentKind.video => video,
    AttachmentKind.sound => sound,
    AttachmentKind.voice => voice,
    AttachmentKind.file => file,
  };

  /// What is tried in its place, one after the other.
  List<FileUse> get _instead => switch (this) {
    voice => const [sound, file],
    sticker => const [picture, file],
    file => const [],
    _ => const [file],
  };
}

/// What is taken of files that go out in one way.
final class FileRule {
  const FileRule({
    this.types = const {},
    this.caption = Support.unknown,
    this.longestCaption,
    this.largest,
    this.longest,
  });

  /// By MIME type in lower case, also `image/*` and `*/*`. Empty if nothing is
  /// said about them. Otherwise one that is missing is not taken.
  final Map<String, Support> types;
  final Support caption;
  final int? longestCaption;

  /// In bytes.
  final int? largest;
  final Duration? longest;

  Support supportOf(String? type) {
    if (types.isEmpty || type == null) return Support.unknown;
    final whole = type.toLowerCase();
    final plain = whole.split(';').first.trim();
    return types[whole] ??
        types[plain] ??
        types['${plain.split('/').first}/*'] ??
        types['*/*'] ??
        Support.refused;
  }

  @override
  bool operator ==(Object other) =>
      other is FileRule &&
      sameEntries(other.types, types) &&
      other.caption == caption &&
      other.longestCaption == longestCaption &&
      other.largest == largest &&
      other.longest == longest;

  @override
  int get hashCode => Object.hash(types.length, caption, largest, longest);
}

enum FileBarrier {
  /// Larger than [FilePlan.largest].
  tooLarge,

  /// Longer than [FilePlan.longest].
  tooLong,

  /// Neither as it is nor as a plain file.
  notTaken,
}

/// How a file goes to the other side.
final class FilePlan {
  const FilePlan(
    this.use, {
    this.isCaptionApart = false,
    this.barrier,
    this.largest,
    this.longest,
  });

  /// In which way. Not always the one that was asked for: a long voice message
  /// can go as a file.
  final FileUse use;

  /// The words go as a message of their own, after the files.
  final bool isCaptionApart;

  /// Why it cannot go at all.
  final FileBarrier? barrier;
  final int? largest;
  final Duration? longest;
}

/// Why an own message cannot be changed at the other side any more.
enum EditBarrier { never, tooOld, tooOften }

/// What can be done with the people of a group, and with what it says of itself,
/// from here.
enum GroupChange { invite, remove, ban, name, picture, topic }

/// What polls may be like.
final class PollRule {
  const PollRule({
    this.start = Support.unknown,
    this.end = Support.unknown,
    this.hidden = Support.unknown,
    this.mostOptions,
    this.longestOption,
    this.isAlwaysSeveral = false,
  });

  final Support start;
  final Support end;

  /// Results that nobody sees before the end.
  final Support hidden;
  final int? mostOptions;
  final int? longestOption;

  /// Everybody can choose as many answers as they like.
  final bool isAlwaysSeveral;

  /// Whether a poll can be started. Otherwise its words go as a text.
  bool get works => start.works;

  int get most => switch (mostOptions) {
    final most? when most < NewPoll.mostOptions => most,
    _ => NewPoll.mostOptions,
  };

  int get longest => switch (longestOption) {
    final longest? when longest < NewPoll.longestOption => longest,
    _ => NewPoll.longestOption,
  };

  /// [poll] with the choices that the other side has.
  NewPoll fit(NewPoll poll) => NewPoll(
    question: poll.question,
    options: poll.options,
    most: isAlwaysSeveral ? null : poll.most,
    results: hidden.works ? poll.results : PollResults.visible,
  );

  @override
  bool operator ==(Object other) =>
      other is PollRule &&
      other.start == start &&
      other.end == end &&
      other.hidden == hidden &&
      other.mostOptions == mostOptions &&
      other.longestOption == longestOption &&
      other.isAlwaysSeveral == isAlwaysSeveral;

  @override
  int get hashCode => Object.hash(start, end, hidden, mostOptions);
}

/// How the user stands with the other side of a chat at its service, and what
/// can be done about it there. All of it in the words of the bridge: where it
/// says nothing, nothing is offered.
final class StandingThere {
  const StandingThere({
    this.canBlock = false,
    this.canUnblock = false,
    this.isBlocked = false,
    this.isRequest = false,
    this.canAccept = false,
  });

  static const unsaid = StandingThere();

  /// Whether the one other person can be blocked there from here.
  final bool canBlock;

  /// Whether that can be taken back from here too.
  final bool canUnblock;
  final bool isBlocked;

  /// Somebody whom the user has not let in there yet wrote this.
  final bool isRequest;

  /// Whether they can be let in from here without an answer.
  final bool canAccept;

  @override
  bool operator ==(Object other) =>
      other is StandingThere &&
      other.canBlock == canBlock &&
      other.canUnblock == canUnblock &&
      other.isBlocked == isBlocked &&
      other.isRequest == isRequest &&
      other.canAccept == canAccept;

  @override
  int get hashCode =>
      Object.hash(canBlock, canUnblock, isBlocked, isRequest, canAccept);
}

/// What the other side of a chat takes. In a chat without a bridge that is
/// everything, and none of this shows.
///
/// It only says what to offer and what happens instead. That something was
/// taken is said by nobody here, and deleting is never kept from anybody.
final class ChatAbilities {
  const ChatAbilities({
    this.source = AbilitySource.chat,
    this.service,
    this.note,
    this.reaction = Support.unknown,
    this.mostReactions,
    this.symbols,
    this.reply = Support.unknown,
    this.thread = Support.unknown,
    this.edit = Support.unknown,
    this.mostEdits,
    this.editsFor,
    this.delete = Support.unknown,
    this.deletesFor,
    this.files,
    this.poll = const PollRule(),
    this.place = Support.unknown,
    this.formatting = const {},
    this.longestText,
    this.mention = Support.unknown,
    this.showsTyping,
    this.showsReading,
    this.timers,
    this.changes,
    this.standing = StandingThere.unsaid,
  });

  /// A chat without a bridge.
  static const all = ChatAbilities();

  final AbilitySource source;

  /// What people call the service. Null without a confirmed bridge.
  final String? service;

  /// Where [AbilitySource.known] comes from, and as of which day.
  final String? note;

  final Support reaction;

  /// How many of one person a message keeps.
  final int? mostReactions;

  /// The only ones that are taken, without the sign that asks for a coloured
  /// picture. Null if any is.
  final Set<String>? symbols;

  final Support reply;
  final Support thread;

  final Support edit;
  final int? mostEdits;

  /// So long after a message was sent it can be changed.
  final Duration? editsFor;

  final Support delete;
  final Duration? deletesFor;

  /// Null if nothing is said about files. Otherwise a way that is missing is
  /// not taken.
  final Map<FileUse, FileRule>? files;

  final PollRule poll;
  final Support place;

  /// By the name of the form, such as `bold`. Only those of which something is
  /// said.
  final Map<String, Support> formatting;

  /// In UTF-16 units, as a field counts.
  final int? longestText;
  final Support mention;

  /// Null if it is not said.
  final bool? showsTyping;
  final bool? showsReading;

  /// After which times messages can disappear. Empty for any time, null if they
  /// cannot or nothing is said.
  final List<Duration>? timers;

  /// What of a group can be changed from here. Null if it is not said.
  final Set<GroupChange>? changes;

  final StandingThere standing;

  ChatAbilities withStanding(StandingThere standing) => ChatAbilities(
    source: source,
    service: service,
    note: note,
    reaction: reaction,
    mostReactions: mostReactions,
    symbols: symbols,
    reply: reply,
    thread: thread,
    edit: edit,
    mostEdits: mostEdits,
    editsFor: editsFor,
    delete: delete,
    deletesFor: deletesFor,
    files: files,
    poll: poll,
    place: place,
    formatting: formatting,
    longestText: longestText,
    mention: mention,
    showsTyping: showsTyping,
    showsReading: showsReading,
    timers: timers,
    changes: changes,
    standing: standing,
  );

  bool get isBridged => source != AbilitySource.chat;

  static String _plain(String symbol) => symbol.replaceAll('\uFE0F', '');

  /// For [symbols].
  static Set<String> plainSymbols(Iterable<String> symbols) => {
    for (final symbol in symbols) _plain(symbol),
  };

  bool takesReaction(String symbol) =>
      reaction.works && (symbols?.contains(_plain(symbol)) ?? true);

  bool allows(GroupChange change) => changes?.contains(change) ?? true;

  /// Whether an answer arrives as one. Where there are only threads it opens
  /// one.
  bool get takesReplies =>
      reply.works || thread.works && thread != Support.unknown;

  /// Until when an own [message] can be changed. Null for ever.
  DateTime? editsUntil(Message message) =>
      _isOut(message) ? editsUntilFor(message.time) : null;

  /// The same for one that the server has from the time [sent].
  DateTime? editsUntilFor(DateTime sent) =>
      editsFor == null ? null : sent.add(editsFor! - _travel);

  /// It takes a moment until a change is there.
  static const _travel = Duration(seconds: 5);

  /// What is not out can still become anything.
  static bool _isOut(Message message) => message.delivery == Delivery.sent;

  EditBarrier? editBarrier(Message message, DateTime now) {
    if (!_isOut(message)) return null;
    if (!edit.works) return EditBarrier.never;
    if (message.content case AttachmentContent(:final kind, :final type)) {
      final plan = planFor(FileUse.of(kind), type: type, caption: ' ');
      if (plan.isCaptionApart) return EditBarrier.never;
    }
    if (editsUntil(message) case final end? when !now.isBefore(end)) {
      return EditBarrier.tooOld;
    }
    return mostEdits != null && (message.edit?.count ?? 0) >= mostEdits!
        ? EditBarrier.tooOften
        : null;
  }

  /// Whether [message] stays at the other side, though it is deleted here.
  bool keepsDeleted(Message message, DateTime now) =>
      _isOut(message) &&
      (!delete.works ||
          deletesFor != null && !now.isBefore(message.time.add(deletesFor!)));

  /// How long a text may be, or the words about the file [changed].
  int? longestFor(MessageContent? changed) => switch (changed) {
    AttachmentContent(:final kind, :final type) =>
      files?[planFor(FileUse.of(kind), type: type).use]?.longestCaption ??
          longestText,
    _ => longestText,
  };

  /// How many signs of [text] are too many.
  int excessOf(String text, {MessageContent? changed}) =>
      switch (longestFor(changed)) {
        final most? when text.length > most => text.length - most,
        _ => 0,
      };

  /// How a file goes out that is meant as [use]. Whatever is not known of it
  /// speaks against nothing.
  FilePlan planFor(
    FileUse use, {
    String? type,
    int? size,
    Duration? duration,
    String caption = '',
  }) {
    final files = this.files;
    if (files == null) return FilePlan(use);
    FilePlan? failed;
    for (final way in [use, ...use._instead]) {
      final rule = files[way];
      if (rule == null) continue;
      if (rule.supportOf(type) case Support.refused || Support.lost) continue;
      final FileRule(:largest, :longest) = rule;
      final barrier = largest != null && (size ?? 0) > largest
          ? FileBarrier.tooLarge
          : longest != null && (duration ?? Duration.zero) > longest
          ? FileBarrier.tooLong
          : null;
      if (barrier == null) {
        final words = caption.trim();
        return FilePlan(
          way,
          isCaptionApart:
              caption.isNotEmpty &&
              (!rule.caption.works ||
                  rule.longestCaption != null &&
                      words.length > rule.longestCaption!),
          largest: largest,
          longest: longest,
        );
      }
      // The widest limit is the one to name.
      if (failed == null || (largest ?? 0) > (failed.largest ?? 0)) {
        failed = FilePlan(
          way,
          barrier: barrier,
          largest: largest,
          longest: longest,
        );
      }
    }
    return failed ?? FilePlan(use, barrier: FileBarrier.notTaken);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatAbilities &&
          other.source == source &&
          other.service == service &&
          other.note == note &&
          other.reaction == reaction &&
          other.mostReactions == mostReactions &&
          _sameSet(other.symbols, symbols) &&
          other.reply == reply &&
          other.thread == thread &&
          other.edit == edit &&
          other.mostEdits == mostEdits &&
          other.editsFor == editsFor &&
          other.delete == delete &&
          other.deletesFor == deletesFor &&
          _sameMap(other.files, files) &&
          other.poll == poll &&
          other.place == place &&
          sameEntries(other.formatting, formatting) &&
          other.longestText == longestText &&
          other.mention == mention &&
          other.showsTyping == showsTyping &&
          other.showsReading == showsReading &&
          (identical(other.timers, timers) ||
              other.timers != null &&
                  timers != null &&
                  sameItems(other.timers!, timers!)) &&
          _sameSet(other.changes, changes) &&
          other.standing == standing;

  @override
  int get hashCode =>
      Object.hash(source, service, reaction, edit, longestText, poll, place);

  static bool _sameSet<T>(Set<T>? a, Set<T>? b) =>
      identical(a, b) ||
      a != null && b != null && a.length == b.length && a.containsAll(b);

  static bool _sameMap<K, V>(Map<K, V>? a, Map<K, V>? b) =>
      identical(a, b) || a != null && b != null && sameEntries(a, b);
}

/// What leaves in place of [poll], where nobody can vote in one. Without words
/// of ours, whose language the others need not read.
String pollAsText(NewPoll poll) => [
  poll.question,
  for (final (i, option) in poll.options.indexed) '${i + 1}. $option',
].join('\n');
