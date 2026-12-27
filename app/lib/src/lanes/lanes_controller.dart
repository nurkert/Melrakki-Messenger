// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/drafts.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../chats/timeline_rows.dart';
import '../media/recording.dart';
import '../scheduled/scheduled_providers.dart';
import '../shared/chat_texts.dart' show saysSomething;
import '../shared/clock.dart';

/// One tab above the field: a lane that a text can go to.
@immutable
final class LaneTab {
  const LaneTab({
    required this.lane,
    required this.threadId,
    required this.column,
    required this.unread,
    this.isLane = true,
    this.isShown = true,
    this.mention,
    this.refused,
    String? key,
  }) : key = key ?? threadId ?? '';

  final LaneId lane;

  /// Stays the same when the first message of the thread gets its final ID.
  final String key;

  /// The first message of the thread. Null for the main lane.
  final String? threadId;

  /// Its colour follows from this. Null if it shares its place with others.
  final int? column;
  final int unread;

  /// False for a thread that somebody has only begun to write into.
  final bool isLane;

  /// Whether its messages can be seen. The next ones say what waits in a hidden
  /// one: the newest unread message that names the user, and the newest own one
  /// that was not sent.
  final bool isShown;
  final String? mention;
  final String? refused;

  @override
  bool operator ==(Object other) =>
      other is LaneTab &&
      other.lane == lane &&
      other.threadId == threadId &&
      other.column == column &&
      other.unread == unread &&
      other.isLane == isLane &&
      other.isShown == isShown &&
      other.mention == mention &&
      other.refused == refused &&
      other.key == key;

  @override
  int get hashCode => Object.hash(lane, threadId, column, unread, isShown, key);
}

/// Why nothing can be sent to the thread of the field. It never goes to the main
/// lane instead: somebody decides.
enum LaneBlock {
  /// The chat takes nothing into threads any more.
  notAllowed,

  /// The first message was taken back before anybody got it, so there is no such
  /// thread.
  isGone,
}

/// The lanes of the open chat, and which of them the field writes to.
@immutable
final class LanesView {
  const LanesView._({
    this.tabs = const [],
    this.selected,
    this.block,
    this.isReady = false,
    this.isFirst = true,
    this.lost = 0,
    this.choice = 0,
    this.columns = const [],
    this.lines = 0,
    this.filter = const LaneFilter.all(),
    this.rows,
    this.reachesFurther = true,
    this._names = const {},
    this._twins = const {},
  });

  static const none = LanesView._();

  /// The main lane first. Empty in a chat without lanes, unless somebody has
  /// just begun to write into a thread: then there is always a way back.
  final List<LaneTab> tabs;

  /// One of [tabs], or null without them. Before the lanes are [isReady] it is
  /// already here if the field writes to a thread.
  final LaneTab? selected;

  /// Null where something can be sent to the chosen lane.
  final LaneBlock? block;

  /// Whether the lanes are known.
  final bool isReady;

  /// What is there from the beginning does not move in.
  final bool isFirst;

  /// Counts up when an empty field leaves a thread that [LaneBlock.isGone].
  final int lost;

  /// Counts up when the field writes to another lane, but not when its thread
  /// only gets the final ID.
  final int choice;

  /// The columns that are in use, one beside the other. Empty without lanes.
  final List<int> columns;

  /// Counts up when what [LanesController.graphOf] says can have changed.
  final int lines;

  /// Which lanes are shown. All again whenever the chat is opened.
  final LaneFilter filter;

  /// Their messages, or null while nothing is hidden.
  final TimelineRows? rows;

  /// Whether older messages can belong to a lane that is shown.
  final bool reachesFurther;

  Iterable<LaneTab> get shown => tabs.where((tab) => tab.isShown);
  Iterable<LaneTab> get hidden => tabs.where((tab) => !tab.isShown);

  /// The only lane that is shown, or null.
  LaneTab? get single {
    if (filter.isAll) return null;
    final shown = this.shown.take(2).toList();
    return shown.length == 1 ? shown.single : null;
  }

  int get unreadHidden => unreadBeside(const {});

  /// What is unread in the hidden lanes and in [others].
  int unreadBeside(Set<LaneId> others) => tabs.fold(
    0,
    (sum, tab) =>
        tab.isShown && !others.contains(tab.lane) ? sum : sum + tab.unread,
  );

  /// Whether there is something else that would go.
  bool canShowOnly(LaneTab tab) =>
      tab.isLane && tabs.where((tab) => tab.isLane).length > 1;

  final Map<String, Message> _names;

  /// The threads that are called the same as another one.
  final Set<String> _twins;

  bool hasTwin(String threadId) => _twins.contains(threadId);

  /// The message that a thread is called after: its first one, or the oldest
  /// that is here. Null if none of them says anything.
  Message? nameOf(String threadId) => _names[threadId];

  LaneTab? tabOf(String? threadId) =>
      tabs.where((tab) => tab.threadId == threadId).firstOrNull;
}

/// How the user's wish to finish a lane ended.
enum LaneEnd {
  done,

  /// Once everything in it is read and sent.
  later,

  /// The field has something for it.
  isInUse,
}

/// How the user's wish to hide a lane ended.
enum LaneHiding {
  done,

  /// It is the last one that is shown.
  isLast,

  /// The field has something for it.
  isInUse,
}

/// The lanes of one chat, as long as somebody looks at it.
///
/// Where the field writes to is only in the draft, see [Drafts.threadOf]. This
/// changes it only when the user says so, and when a thread stops to exist.
final lanesProvider = NotifierProvider.autoDispose
    .family<LanesController, LanesView, String>(LanesController.new);

final class LanesController extends Notifier<LanesView> {
  LanesController(this.chatId);

  final String chatId;
  late final _source = ThreadSource(chatId);
  late Drafts _drafts;

  /// With the main lane. How many there is room for is decided when the chat is
  /// opened: a lane keeps its column while somebody looks at it.
  int maxColumns = 4;

  /// Null until they are read.
  List<LaneNote>? _notes;
  Lanes? _lanes;
  LanesState? _state;

  /// The first message of the chosen thread while the server does not have it.
  String? _unsentRoot;

  /// The thread whose first message was taken back while the field was in use.
  String? _goneRoot;

  /// The thread that was last shown as chosen, to count [LanesView.choice].
  String? _shownThread;
  bool _isUpdating = false;

  /// What the lines were last worked out from, and how often the user finished
  /// a lane.
  (List<Message>, Map<String?, int>, String?, int)? _linesOf;
  int _finished = 0;

  LaneFilter _filter = const LaneFilter.all();
  late final HiddenLanes _hidden = ref.read(hiddenLanesProvider.notifier);

  /// The unread messages by thread, newest first, and what they were read from.
  (List<Message>, Map<String?, int>, Map<String?, List<Message>>)? _unreadIn;

  /// What the names were last read from, and for which chosen thread.
  (List<Message>, String?)? _namesOf;

  @override
  LanesView build() {
    _drafts = ref.read(draftsProvider);
    final changes = _drafts.changes
        .where((id) => id == chatId)
        .listen((_) => _update());
    final hidden = _hidden;
    ref
      // Nothing may change while providers go.
      ..onDispose(() => scheduleMicrotask(() => hidden.leave(chatId)))
      ..onDispose(changes.cancel)
      ..listen(timelineProvider(chatId), (_, _) => _update())
      ..listen(scheduledProvider, (_, _) => _update())
      ..listen(ignoredProvider, (_, _) {
        _namesOf = null;
        _update();
      });
    unawaited(_readNotes());
    return _waiting();
  }

  /// What the field says until the lanes are known: whatever is sent before goes
  /// there already.
  LanesView _waiting() {
    final threadId = _shownThread = _drafts.threadOf(chatId);
    return threadId == null
        ? LanesView.none
        : LanesView._(
            selected: LaneTab(
              lane: _source.laneFrom(threadId),
              threadId: threadId,
              column: null,
              unread: 0,
            ),
          );
  }

  Future<void> _readNotes() async {
    final account = ref.read(accountProvider);
    List<LaneNote> notes;
    try {
      notes = await account.laneNotes(chatId);
    } on AccountException {
      // Then the lanes take the columns that are free.
      notes = const [];
    }
    if (!ref.mounted) return;
    _notes = notes;
    _update();
  }

  /// Whether the field holds something besides the choice of the lane.
  bool get _isInUse {
    final recording = ref.read(recordingProvider);
    return _drafts.hasNew(chatId) ||
        recording.kept.containsKey(chatId) ||
        recording.live?.chatId == chatId ||
        recording.onWay.contains(chatId) ||
        ref.read(waitingFilesProvider).of(ref.read(userIdProvider), chatId) !=
            null;
  }

  void _update() {
    final notes = _notes;
    if (_isUpdating || !ref.mounted) return;
    final view = ref.read(timelineProvider(chatId));
    if (notes == null || !view.isOpen) {
      if (!state.isReady && _shownThread != _drafts.threadOf(chatId)) {
        state = _waiting();
      }
      return;
    }
    _isUpdating = true;
    try {
      final isLost = _followRoot(view);
      final lanes = _lanes ??= Lanes(
        source: _source,
        maxColumns: maxColumns,
        openedAt: clockTime(),
        notes: notes,
      );
      if (_state == null) _begin(lanes, view);
      final threadId = _drafts.threadOf(chatId);
      final account = ref.read(accountProvider);
      LanesState next() {
        final state = _state = lanes.next(
          view.state,
          _filter,
          held: {
            if (threadId != null) _source.laneFrom(threadId),
            for (final message in ref.read(scheduledProvider))
              if (message.chatId == chatId)
                if (message.target.threadId case final id?)
                  _source.laneFrom(id),
          },
        );
        for (final note in state.changedNotes) {
          // The next opening finds a free column without it.
          account.saveLaneNote(chatId, note).ignore();
        }
        _filter = state.filter;
        return state;
      }

      var state = next();
      final wanted = _checked(view, lanes, state, threadId);
      if (wanted != _filter) {
        _filter = wanted;
        state = next();
      }
      _show(view, lanes, state, threadId, isLost: isLost);
    } finally {
      _isUpdating = false;
    }
  }

  LaneId _laneOf(String? threadId) => threadId == null
      ? const LaneId.main()
      : _lanes?.current(_source.laneFrom(threadId)) ??
            _source.laneFrom(threadId);

  /// Something is hidden only as long as a tab says so, and the lane of the
  /// field is always there, unless nothing can be sent into threads.
  LaneFilter _checked(
    TimelineView view,
    Lanes lanes,
    LanesState now,
    String? threadId,
  ) {
    if (_filter.isAll) return _filter;
    const all = LaneFilter.all();
    if (now.open.every((lane) => lane.isShown)) return all;
    final chosen = _laneOf(threadId);
    if (_filter.shows(chosen) || !view.state.rights.sendsThreads) {
      return _filter;
    }
    // The only one that was shown is over.
    return now.open.any((lane) => lane.isShown)
        ? _filter.show(chosen, _all(now, chosen))
        : all;
  }

  static Set<LaneId> _all(LanesState? now, LaneId chosen) => {
    const LaneId.main(),
    chosen,
    for (final lane in now?.open ?? const <OpenLane>[]) lane.lane,
  };

  void _setFilter(LaneFilter filter) {
    if (filter == _filter) return;
    _filter = filter;
    _update();
  }

  void showAll() => _setFilter(const LaneFilter.all());

  /// Shows a lane as well. True if it was hidden.
  bool show(String? threadId) {
    final lane = _laneOf(threadId);
    if (_filter.shows(lane)) return false;
    _setFilter(_filter.show(lane, _all(_state, lane)));
    return true;
  }

  /// Shows the lane in which a message stands as well. True if nobody could see
  /// it before.
  bool showMessage(String messageId) {
    final now = _state;
    final message = ref.read(timelineProvider(chatId)).find(messageId);
    if (now == null || message == null || !now.hides(message)) return false;
    final lane = now.laneOf(message.id)!;
    _setFilter(_filter.show(lane, _all(now, lane)));
    return true;
  }

  /// Shows only this lane, and the field writes to it.
  void showOnly(LaneTab tab) {
    if (!state.canShowOnly(tab)) return;
    _filter = LaneFilter.only(tab.lane);
    final canWrite = ref
        .read(timelineProvider(chatId))
        .state
        .rights
        .sendsThreads;
    if (_drafts.threadOf(chatId) != tab.threadId &&
        (tab.threadId == null || canWrite)) {
      choose(tab.threadId);
    }
    _update();
  }

  /// Hides a lane or shows it again. The field goes to another one if it is
  /// empty: nothing that was begun changes its place by that.
  LaneHiding toggle(LaneTab tab) {
    // It is only there because the field writes to it.
    if (!tab.isLane) return LaneHiding.isInUse;
    final hidden = _filter.toggle(tab.lane, [
      for (final other in state.tabs)
        if (other.isLane) other.lane,
    ]);
    if (hidden == _filter) return LaneHiding.isLast;
    if (tab.isShown && _drafts.threadOf(chatId) == tab.threadId) {
      final edited = _drafts.targetOf(chatId)?.use == DraftUse.edit;
      if (_isInUse || edited) return LaneHiding.isInUse;
      _filter = hidden;
      final next = state.shown.firstWhere((other) => other.lane != tab.lane);
      choose(next.threadId);
      _update();
    } else {
      _setFilter(hidden);
    }
    return LaneHiding.done;
  }

  /// The newest message that can be seen of each lane with something unread, for
  /// a receipt: nothing that is hidden, or that stands in one of the [unseen]
  /// lanes, is read by it. By the thread. With [isMarked] of one lane at least,
  /// also if nothing in it is unread.
  Map<String?, String> readable({
    Set<LaneId> unseen = const {},
    bool isMarked = false,
  }) {
    final now = _state;
    if (now == null) return const {};
    final view = ref.read(timelineProvider(chatId));
    bool canSee(Message message) => switch (now.laneOf(message.id)) {
      // A first message that is shown alone says nothing about its lane.
      final lane? => _filter.shows(lane) && !unseen.contains(lane),
      null => false,
    };
    // Those that a receipt must not pass.
    final hidden = <String?, int>{};
    final open = <String?>{};
    for (final MapEntry(key: thread, value: unread) in _unread(view).entries) {
      final count = unread.where((m) => !canSee(m)).length;
      hidden[thread] = count;
      if (count < unread.length) open.add(thread);
    }
    final unreadIds = {
      for (final unread in _unread(view).values)
        for (final message in unread) message.id,
    };
    final result = <String?, String>{};
    for (final message in view.messages) {
      if (open.isEmpty) break;
      final thread = message.threadId;
      if (!open.contains(thread)) continue;
      if (!canSee(message)) {
        if (unreadIds.contains(message.id)) {
          hidden[thread] = hidden[thread]! - 1;
        }
      } else if (hidden[thread] == 0 && _isSent(message)) {
        result[thread] = message.id;
        open.remove(thread);
      }
    }
    if (result.isEmpty && isMarked) {
      final seen = view.messages
          .where((m) => _isSent(m) && canSee(m))
          .firstOrNull;
      if (seen != null) return {seen.threadId: seen.id};
    }
    return result;
  }

  static bool _isSent(Message message) =>
      (message.delivery ?? Delivery.sent) == Delivery.sent;

  /// The keys of the oldest unread message that is here of each of [lanes].
  Iterable<String> firstUnreadIn(Set<LaneId> lanes) {
    final now = _state;
    if (now == null || lanes.isEmpty) return const [];
    final view = ref.read(timelineProvider(chatId));
    final unread = {
      for (final messages in _unread(view).values)
        for (final message in messages) message.id,
    };
    final first = <LaneId, String>{};
    // A lane can hold messages of several threads: single answers.
    for (final message in view.messages) {
      if (!unread.contains(message.id)) continue;
      final lane = now.laneOf(message.id);
      if (lane != null && lanes.contains(lane)) first[lane] = message.key;
    }
    return first.values;
  }

  /// Those of these messages that are still unread. The next one of its lane
  /// takes the place of one that was deleted.
  List<String> stillUnread(List<String> keys) {
    final view = ref.read(timelineProvider(chatId));
    final unread = {
      for (final messages in _unread(view).values)
        for (final message in messages) message.key,
    };
    return [
      for (final key in keys)
        if (unread.contains(key))
          key
        else if (view.find(key)?.content is RedactedContent)
          ...firstUnreadIn(lanesOf([key])),
    ];
  }

  /// The lanes in which these messages stand.
  Set<LaneId> lanesOf(List<String> keys) {
    final view = ref.read(timelineProvider(chatId));
    return {
      for (final key in keys)
        if (view.find(key)?.id case final id?) ?_state?.laneOf(id),
    };
  }

  /// Those of these messages that are not in the lane of this thread.
  List<String> outside(String? threadId, List<String> keys) {
    final lane = _laneOf(threadId);
    return [
      for (final key in keys)
        if (!lanesOf([key]).contains(lane)) key,
    ];
  }

  /// The newest messages of others, as many as there are unread ones.
  Map<String?, List<Message>> _unread(TimelineView view) {
    final TimelineState(:messages, :unreadOf) = view.state;
    if (_unreadIn case (final last, final counts, final unread)
        when identical(last, messages) && identical(counts, unreadOf)) {
      return unread;
    }
    final left = {...unreadOf}..removeWhere((_, count) => count <= 0);
    final result = <String?, List<Message>>{};
    for (final message in messages) {
      if (left.isEmpty) break;
      final thread = message.threadId;
      final count = left[thread];
      if (count == null ||
          message.isMine ||
          message.content is RedactedContent ||
          !message.content.isNews) {
        continue;
      }
      (result[thread] ??= []).add(message);
      count == 1 ? left.remove(thread) : left[thread] = count - 1;
    }
    _unreadIn = (messages, unreadOf, result);
    return result;
  }

  /// Of each hidden lane the newest message that names the user, and the newest
  /// one that was not sent.
  (Map<LaneId, String>, Map<LaneId, String>) _waitingIn(
    TimelineView view,
    LanesState now,
  ) {
    if (_filter.isAll) return const ({}, {});
    final mentions = <LaneId, String>{}, refused = <LaneId, String>{};
    void add(Map<LaneId, String> to, Message message) {
      if (!now.hides(message)) return;
      to.putIfAbsent(now.laneOf(message.id)!, () => message.id);
    }

    for (final message in _unread(view).values.expand((m) => m)) {
      if (message.mentionsMe) add(mentions, message);
    }
    for (final message in view.messages) {
      if (message.delivery != Delivery.failed && message.pending.isEmpty) {
        continue;
      }
      if (TimelineView.failedOf(message).isNotEmpty) add(refused, message);
    }
    return (mentions, refused);
  }

  /// Somebody who comes back to a chat with an empty field writes to the main
  /// lane, unless the thread is still going on. After a lock or a restart the
  /// field is as it was left.
  void _begin(Lanes lanes, TimelineView view) {
    final wasLeft = _drafts.takeRestored(chatId);
    final threadId = _drafts.threadOf(chatId);
    if (threadId == null) return;
    // Its name is in there.
    if (view.find(threadId) == null) {
      unawaited(
        Future(() {
          if (!ref.mounted) return;
          unawaited(
            ref.read(timelineProvider(chatId).notifier).loadStored(threadId),
          );
        }),
      );
    }
    if (wasLeft || _isInUse) return;
    final state = lanes.next(view.state, const LaneFilter.all());
    final lane = _source.laneFrom(threadId);
    if (state.open.any((open) => open.lane == lane)) return;
    _drafts.setThread(chatId, null, keepsAnswer: false);
  }

  /// What stands beside a message, or null in a chat without lanes. It counts
  /// until the next [LanesView.lines].
  RowGraph? graphOf(String messageId) => _state?.graphOf(messageId);

  /// The first message of a thread. Null for the main lane.
  String? rootOf(LaneId lane) => _source.rootOf(lane);

  /// The thread is called after its first message, whose ID changes once. True
  /// if that one was taken back and the field, which is empty, left the thread.
  /// Something that was begun stays where it is, see [LaneBlock.isGone].
  bool _followRoot(TimelineView view) {
    final threadId = _drafts.threadOf(chatId);
    if (threadId == null) {
      _unsentRoot = null;
      return false;
    }
    final root = view.find(threadId);
    if (root == null) {
      if (_unsentRoot == threadId) _goneRoot = threadId;
      _unsentRoot = null;
      if (_goneRoot != threadId || _isInUse) return false;
      _drafts.setThread(chatId, null, keepsAnswer: false);
      return true;
    }
    if (root.id != threadId) {
      _drafts.moveThread(chatId, root.id);
      if (_shownThread == threadId) _shownThread = root.id;
    }
    final isSent = (root.delivery ?? Delivery.sent) == Delivery.sent;
    _unsentRoot = isSent ? null : root.id;
    return false;
  }

  void _show(
    TimelineView view,
    Lanes lanes,
    LanesState now,
    String? threadId, {
    required bool isLost,
  }) {
    final (mentions, refused) = _waitingIn(view, now);
    final open = [
      for (final lane in now.open)
        LaneTab(
          lane: lane.lane,
          threadId: lane.rootId,
          column: lane.isShared ? null : lane.column,
          unread: lane.unread,
          isShown: lane.isShown,
          mention: mentions[lane.lane],
          refused: refused[lane.lane],
          key: lane.root?.key,
        ),
    ];
    final chosen = threadId == null
        ? const LaneId.main()
        : lanes.current(_source.laneFrom(threadId));
    if (threadId != null && open.every((tab) => tab.lane != chosen)) {
      // A thread that is no lane yet.
      final unread = view.state.unreadOf[threadId] ?? 0;
      if (open.isEmpty) {
        final all = view.state.unreadOf.values.fold(0, (a, b) => a + b);
        open.add(
          LaneTab(
            lane: const LaneId.main(),
            threadId: null,
            column: 0,
            unread: all,
          ),
        );
      }
      open[0] = LaneTab(
        lane: open[0].lane,
        threadId: null,
        column: 0,
        unread: open[0].unread - unread,
        isShown: open[0].isShown,
        mention: open[0].mention,
        refused: open[0].refused,
      );
      final taken = {for (final tab in open) tab.column};
      open.add(
        LaneTab(
          lane: chosen,
          threadId: threadId,
          // The one it will get as a lane.
          column: [
            for (var i = 1; i < maxColumns; i++)
              if (!taken.contains(i)) i,
          ].firstOrNull,
          unread: unread,
          isLane: false,
          key: view.find(threadId)?.key,
        ),
      );
    }
    final names = _namesIn(view.messages);
    final selected = open.where((tab) => tab.lane == chosen).firstOrNull;
    final block = threadId == null
        ? null
        : threadId == _goneRoot
        ? LaneBlock.isGone
        : view.state.rights.canSend && !view.state.rights.sendsThreads
        ? LaneBlock.notAllowed
        : null;
    final filter = now.filter;
    final last = state.rows;
    final rows = filter.isAll
        ? null
        : last != null && filter == state.filter
        ? last.showing(now.shown)
        : TimelineRows(now.shown);
    if (filter.isAll) {
      _hidden.leave(chatId);
    } else {
      _hidden.hide(chatId, now.hides);
    }
    final isOther = _shownThread != threadId;
    _shownThread = threadId;
    final linesOf = (view.messages, view.state.unreadOf, threadId, _finished);
    final hasNewLines = now.columns.isNotEmpty && linesOf != _linesOf;
    _linesOf = linesOf;
    if (state.isReady &&
        !isOther &&
        !hasNewLines &&
        listEquals(now.columns, state.columns) &&
        listEquals(open, state.tabs) &&
        selected == state.selected &&
        block == state.block &&
        filter == state.filter &&
        identical(rows, state.rows) &&
        identical(names, state._names) &&
        !isLost &&
        !state.isFirst) {
      return;
    }
    state = LanesView._(
      tabs: List.unmodifiable(open),
      selected: selected,
      block: block,
      isReady: true,
      isFirst: !state.isReady,
      lost: state.lost + (isLost ? 1 : 0),
      choice: state.choice + (isOther ? 1 : 0),
      columns: listEquals(now.columns, state.columns)
          ? state.columns
          : List.unmodifiable(now.columns),
      lines: state.lines + (hasNewLines || filter != state.filter ? 1 : 0),
      filter: filter,
      rows: rows,
      reachesFurther:
          filter.isAll ||
          filter.showsOthers ||
          filter.shows(const LaneId.main()) ||
          now.open.any((lane) => lane.isShown && lane.root == null),
      names: names,
      twins: identical(names, state._names) ? state._twins : _twinsIn(names),
    );
  }

  static Set<String> _twinsIn(Map<String, Message> names) {
    final alike = <Object, List<String>>{};
    for (final MapEntry(:key, value: Message(:content)) in names.entries) {
      final words = switch (content) {
        TextContent(:final text) => text.trim(),
        // Its votes change all the time.
        PollContent(:final question) => question,
        _ => content,
      };
      (alike[words] ??= []).add(key);
    }
    return {
      for (final threads in alike.values)
        if (threads.length > 1) ...threads,
    };
  }

  /// Letters, digits or signs, so that something is left of it as a name.
  static final _visible = RegExp(r'[\p{L}\p{N}\p{P}\p{S}]', unicode: true);

  /// Asked for thousands of messages with every new one, and the answer is
  /// always the same.
  static final _named = Expando<bool>();

  static bool _canName(Message message) =>
      _named[message] ??= switch (message.content) {
        TextContent(:final text) => _visible.hasMatch(text),
        final content => saysSomething(content),
      };

  Map<String, Message> _namesIn(List<Message> messages) {
    final chosen = _drafts.threadOf(chatId);
    if (_namesOf case (final last, final thread)
        when identical(messages, last) && chosen == thread) {
      return state._names;
    }
    final before = _namesOf;
    _namesOf = (messages, chosen);
    if (before case (final last, final thread)
        when chosen == thread && _bringsNoName(messages, last, chosen)) {
      assert(identical(_allNames(messages, chosen), state._names));
      return state._names;
    }
    return _allNames(messages, chosen);
  }

  /// Whether [messages] are those of [last] with newer ones that no thread is
  /// called after. Then thousands need not be looked through again.
  bool _bringsNoName(
    List<Message> messages,
    List<Message> last,
    String? chosen,
  ) {
    final count = messages.length - last.length;
    if (count <= 0 || last.isEmpty) return false;
    final names = state._names;
    for (var i = 0; i < count; i++) {
      final Message(:id, :key, :threadId) = messages[i];
      if (key != id ||
          id == chosen ||
          names.containsKey(id) ||
          !_canName(messages[i])) {
        return false;
      }
      // Its first message is there, and no answer takes its place.
      if (threadId != null && names[threadId]?.id != threadId) return false;
    }
    for (var i = 0; i < last.length; i++) {
      if (!identical(messages[i + count], last[i])) return false;
    }
    return true;
  }

  Map<String, Message> _allNames(List<Message> messages, String? chosen) {
    // Of whom nothing is shown, no thread is called after either.
    final ignored = ref.read(ignoredProvider);
    bool canName(Message message) =>
        !ignored.contains(message.senderId) && _canName(message);
    final oldest = <String, Message>{};
    final silent = <String>{};

    /// The IDs from before the server had them.
    final former = <String>{};
    for (final message in messages) {
      if (message.key != message.id) former.add(message.key);
      if (!canName(message)) silent.add(message.id);
      final threadId = message.threadId;
      if (threadId != null && canName(message)) {
        oldest[threadId] = message;
      }
    }
    if (oldest.isEmpty && chosen == null && state._names.isEmpty) {
      return state._names;
    }
    final names = {
      ...oldest,
      // A first message that is not loaded any more keeps its name. One that
      // was deleted gives it up.
      for (final MapEntry(:key, :value) in state._names.entries)
        if (!silent.contains(value.id) &&
            !ignored.contains(value.senderId) &&
            !former.contains(key) &&
            (value.id == key || !oldest.containsKey(key)))
          key: value,
    };
    for (final message in messages) {
      final id = message.id;
      if (!names.containsKey(id) && id != chosen) continue;
      if (canName(message)) {
        names[id] = message;
      } else if (oldest[id] case final other?) {
        names[id] = other;
      } else {
        names.remove(id);
      }
    }
    return mapEquals(names, state._names) ? state._names : names;
  }

  /// The field writes to this thread from now on, or to the main lane. Its text
  /// comes along, and what it answers only if that stands there too. A hidden
  /// lane is shown, see [_checked].
  ///
  /// False where nothing can be sent into threads: then the text answers the
  /// last message of the thread instead, in the main lane.
  bool choose(String? threadId) {
    final view = ref.read(timelineProvider(chatId));
    if (threadId != null && !view.state.rights.sendsThreads) {
      answerPlainly(threadId);
      return false;
    }
    final target = _drafts.targetOf(chatId);
    final answered = target?.use == DraftUse.reply
        ? view.find(target!.messageId)
        : null;
    _drafts.setThread(
      chatId,
      threadId,
      keepsAnswer:
          answered != null &&
          (answered.threadId == threadId || answered.id == threadId),
    );
    return true;
  }

  /// Out of a thread that is no more, with everything that was begun.
  void leaveThread() => _drafts.setThread(chatId, null, keepsAnswer: false);

  /// Answers in the main lane what was said last in a thread.
  void answerPlainly(String threadId) {
    final view = ref.read(timelineProvider(chatId));
    final target = _drafts.targetOf(chatId);
    final last =
        (target?.use == DraftUse.reply ? view.find(target!.messageId) : null) ??
        view.messages
            .where(
              (m) =>
                  (m.threadId == threadId || m.id == threadId) &&
                  view.canReply(m),
            )
            .firstOrNull;
    last == null
        ? _drafts.setThread(chatId, null, keepsAnswer: false)
        : _drafts.reply(chatId, last.id, threadId: null);
  }

  /// Answers [message] in its own lane. False where nothing can be sent into
  /// threads and it stands in one: the answer goes to the main lane then.
  bool reply(Message message) {
    final rights = ref.read(timelineProvider(chatId)).state.rights;
    // The first message of the only thread that is shown: the answer goes where
    // somebody looks.
    final isAlone =
        !_filter.isAll &&
        rights.sendsThreads &&
        _filter.shows(_laneOf(message.id)) &&
        !_filter.shows(_laneOf(message.threadId));
    final threadId = isAlone ? message.id : message.threadId;
    final isPlain = threadId != null && !rights.sendsThreads;
    _drafts.reply(chatId, message.id, threadId: isPlain ? null : threadId);
    return !isPlain;
  }

  /// The tab [by] places further, without going round. Null if there is none.
  LaneTab? besides(int by) {
    final tabs = state.tabs;
    final at = tabs.indexWhere((tab) => tab.lane == state.selected?.lane);
    return at < 0 ? null : (at + by < 0 ? null : tabs.elementAtOrNull(at + by));
  }

  /// Only here: nobody else sees it, and a new message opens the lane again.
  LaneEnd finish(LaneTab tab) {
    final isChosen = _drafts.threadOf(chatId) == tab.threadId;
    if (isChosen && _isInUse) return LaneEnd.isInUse;
    _lanes?.finish(tab.lane);
    _finished++;
    isChosen ? _drafts.setThread(chatId, null, keepsAnswer: false) : _update();
    return state.tabs.any((other) => other.lane == tab.lane)
        ? LaneEnd.later
        : LaneEnd.done;
  }
}
