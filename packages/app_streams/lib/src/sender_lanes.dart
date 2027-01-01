// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'lane_filter.dart';

/// A mail, as far as the lanes of its conversation need it. [sender] is the
/// address it belongs to: of an own one that of the mail it answers. Null if
/// that is nobody who has a lane.
typedef SenderRow = ({String id, String? sender, bool isUnread});

/// One address of a conversation: one tab.
final class SenderTab {
  const SenderTab({
    required this.lane,
    required this.sender,
    required this.column,
    required this.isShared,
    required this.unread,
    required this.isShown,
  });

  final LaneId lane;
  final String sender;
  final int column;

  /// Whether [column] is the one of all lanes that found no other place.
  final bool isShared;

  /// The main lane counts what has no tab of its own as well.
  final int unread;
  final bool isShown;

  @override
  bool operator ==(Object other) =>
      other is SenderTab &&
      other.lane == lane &&
      other.sender == sender &&
      other.column == column &&
      other.isShared == isShared &&
      other.unread == unread &&
      other.isShown == isShown;

  @override
  int get hashCode => Object.hash(lane, sender, column, unread, isShown);
}

/// The lanes of somebody who writes from several addresses, such as a company.
///
/// They follow other rules than threads, see `Lanes`: none ever ends or rests,
/// no message begins one, and the main lane is itself an address. What they
/// have in common is that nothing changes for the rows that are there when
/// older ones come.
///
/// Decided when the conversation is opened, and then kept while it is: which
/// address is the main lane, and the column of each.
final class SenderLanes {
  /// [places] are the columns there is room for. If there are more lanes, the
  /// last one belongs to all that are left.
  SenderLanes({required this.places}) : assert(places > 1);

  final int places;

  /// Fewer mails stand in the main lane: one address that wrote once must not
  /// take room from all the others.
  static const least = 2;

  /// The main lane is the address with the most of so many mails, the newest
  /// ones.
  static const newest = 30;

  String? _main;
  final _lanes = <String, _Lane>{};

  /// The column of those without one of their own.
  late int _shared;

  /// The sender of every mail that was seen, as it was worked out first: what an
  /// older page says about an own mail must not move it.
  final _senders = <String, String?>{};
  LaneFilter _filter = const LaneFilter.all();

  static LaneId _idOf(String sender) => LaneId(LaneKind.sender, sender);

  /// Follows [rows], the newest first.
  SenderLanesState next(
    List<SenderRow> rows,
    LaneFilter filter, {
    required bool hasOlder,
  }) {
    final senders = [
      for (final row in rows)
        // Before there is a main lane nothing was worked out.
        _main != null && _senders.containsKey(row.id)
            ? _senders[row.id]
            : row.sender,
    ];
    final count = <String, int>{};
    for (final sender in senders.nonNulls) {
      count[sender] = (count[sender] ?? 0) + 1;
    }
    if (!count.containsKey(_main)) {
      _begin(senders, count);
    } else {
      _follow(rows, senders, count);
    }
    for (final (i, row) in rows.indexed) {
      _senders[row.id] = senders[i];
    }
    if (filter != _filter) {
      // Who changes what is shown sees everything in its lane.
      for (final lane in _lanes.values) {
        lane.join();
      }
    }
    return _show(rows, senders, count, filter, hasOlder: hasOlder);
  }

  /// As if it was opened now: also once the main lane has no mail any more.
  void _begin(List<String?> senders, Map<String, int> count) {
    _senders.clear();
    _lanes.clear();
    final lately = <String, int>{};
    for (final sender in senders.take(newest).nonNulls) {
      lately[sender] = (lately[sender] ?? 0) + 1;
    }
    final first = <String, int>{}, last = <String, int>{};
    for (final (i, sender) in senders.indexed) {
      if (sender == null) continue;
      first[sender] ??= i;
      last[sender] = i;
    }
    final order = count.keys.toList()
      ..sort((a, b) {
        final byCount = (lately[b] ?? 0) - (lately[a] ?? 0);
        return byCount != 0 ? byCount : first[a]! - first[b]!;
      });
    _main = order.firstOrNull;
    final others = [
      for (final sender in order.skip(1))
        if (count[sender]! >= least) sender,
    ];
    _shared = others.length < places ? places : places - 1;
    final own = others.take(_shared - 1).toList()
      // Who begins later branches off inside of the others, and crosses none.
      ..sort((a, b) => last[a]! - last[b]!);
    for (final (i, sender) in [...own, ...others.skip(own.length)].indexed) {
      _lanes[sender] = _Lane(i < own.length ? i + 1 : _shared);
    }
  }

  void _follow(
    List<SenderRow> rows,
    List<String?> senders,
    Map<String, int> count,
  ) {
    final oldest = rows.lastIndexWhere((row) => _senders.containsKey(row.id));
    bool isKnown(int i) => _senders.containsKey(rows[i].id);
    // All that are not from an older page.
    final arrived = {
      for (var i = 0; i < rows.length; i++)
        if (!isKnown(i) && (i < oldest || oldest < 0)) ?senders[i],
    };
    final stayed = {
      for (var i = 0; i <= oldest; i++)
        if (isKnown(i)) ?senders[i],
    };
    for (final sender in count.keys) {
      if (sender == _main) continue;
      if (_lanes[sender] case final lane?) {
        if (arrived.contains(sender)) {
          lane.join();
        } else if (!stayed.contains(sender)) {
          // All its mails were gone, and older ones come.
          lane.isFound = true;
        }
        continue;
      }
      if (count[sender]! < least) continue;
      final taken = {for (final lane in _lanes.values) lane.column};
      var column = 1;
      while (column < _shared && taken.contains(column)) {
        column++;
      }
      final lane = _lanes[sender] = _Lane(column);
      if (arrived.contains(sender)) continue;
      // Found in older mails. Its rows that are there stay where they are.
      lane.isFound = true;
      lane.left.addAll([
        for (final (i, one) in senders.indexed)
          if (one == sender && isKnown(i)) rows[i].id,
      ]);
    }
  }

  SenderLanesState _show(
    List<SenderRow> rows,
    List<String?> senders,
    Map<String, int> count,
    LaneFilter wanted, {
    required bool hasOlder,
  }) {
    final main = _main;
    // A lane without any mail is none, until one comes again.
    final open = [
      for (final MapEntry(:key, :value) in _lanes.entries)
        if (count.containsKey(key)) (key, value),
    ]..sort((a, b) => a.$2.column - b.$2.column);
    if (main == null || open.isEmpty) {
      _filter = const LaneFilter.all();
      return SenderLanesState._(
        ids: [for (final row in rows) row.id],
        sender: main,
        tabs: const [],
        columns: const [],
        filter: _filter,
        standing: const {},
        lines: const [],
        hasOlder: hasOlder,
      );
    }
    final all = [const LaneId.main(), for (final (key, _) in open) _idOf(key)];
    final filter = _filter = all.any(wanted.shows) && !all.every(wanted.shows)
        ? wanted
        : const LaneFilter.all();
    LaneId standing(int i) {
      final sender = senders[i];
      final lane = _lanes[sender];
      return lane == null || lane.left.contains(rows[i].id)
          ? const LaneId.main()
          : _idOf(sender!);
    }

    final ids = <String>[];
    final stands = <String, (int, LaneId)>{};
    final first = <LaneId, int>{}, last = <LaneId, int>{};
    for (final (i, row) in rows.indexed) {
      final lane = standing(i);
      if (!filter.shows(lane)) continue;
      first[lane] ??= ids.length;
      last[lane] = ids.length;
      stands[row.id] = (ids.length, lane);
      ids.add(row.id);
    }

    /// The row of the main lane at which another one branches off.
    int? forkOf(int start) {
      for (var i = start + 1; i < ids.length; i++) {
        if (stands[ids[i]]!.$2.isMain) return i;
      }
      return null;
    }

    final unread = <String, int>{};
    var rest = 0;
    for (final (i, row) in rows.indexed) {
      if (!row.isUnread) continue;
      _lanes.containsKey(senders[i])
          ? unread[senders[i]!] = (unread[senders[i]!] ?? 0) + 1
          : rest++;
    }
    SenderTab tab(LaneId id, String sender, int column, int unread) =>
        SenderTab(
          lane: id,
          sender: sender,
          column: column,
          isShared: column == _shared,
          unread: unread,
          isShown: filter.shows(id),
        );
    final lines = <_Line>[
      if (filter.shows(const LaneId.main()))
        const _Line(LaneId.main(), 0, isShared: false),
      for (final (key, lane) in open)
        if (_idOf(key) case final id
            when filter.shows(id) && last.containsKey(id))
          _Line(
            id,
            lane.column,
            isShared: lane.column == _shared,
            start: hasOlder ? null : last[id],
            fork: hasOlder ? null : forkOf(last[id]!),
            end: lane.isFound ? first[id] : null,
          ),
    ];
    return SenderLanesState._(
      ids: ids,
      sender: main,
      tabs: List.unmodifiable([
        tab(const LaneId.main(), main, 0, rest),
        for (final (key, lane) in open)
          tab(_idOf(key), key, lane.column, unread[key] ?? 0),
      ]),
      columns: {for (final line in lines) line.column}.toList()..sort(),
      filter: filter,
      standing: stands,
      lines: lines,
      hasOlder: hasOlder,
    );
  }
}

final class _Lane {
  _Lane(this.column);

  final int column;

  /// It was found in older mails, so it has a line only beside those.
  bool isFound = false;

  /// The mails that stay in the main lane for that reason.
  final left = <String>{};

  void join() {
    isFound = false;
    left.clear();
  }
}

/// The lane between two of the shown rows. Row 0 is the newest.
final class _Line {
  const _Line(
    this.lane,
    this.column, {
    required this.isShared,
    this.start,
    this.fork,
    this.end,
  });

  final LaneId lane;
  final int column;
  final bool isShared;

  /// Its oldest mail. Null while there can be older ones: the line runs up to
  /// the oldest row, so these change none that is there.
  final int? start;

  /// Where it branches off, further up than [start].
  final int? fork;

  /// Null for one that leads on to its tab.
  final int? end;

  RowLane? at(
    int row,
    int oldest, {
    required bool isNode,
    required bool hasOlder,
  }) {
    final from = fork ?? start;
    if (from != null && row > from || end != null && row < end!) return null;
    final above = from == null ? row < oldest || hasOlder : row < from;
    return RowLane(
      lane: lane,
      column: column,
      above: above,
      below: end == null || row > end!,
      isNode: isNode,
      isStart: !above && fork == null,
      forkFrom: row == fork ? 0 : null,
    );
  }
}

/// The lanes as they are now. The same rows always give the same answers.
final class SenderLanesState {
  const SenderLanesState._({
    required this.ids,
    required this.sender,
    required this.tabs,
    required this.columns,
    required this.filter,
    required this._standing,
    required this._lines,
    required this._hasOlder,
  });

  /// Before anything is known.
  static const empty = SenderLanesState._(
    ids: [],
    sender: null,
    tabs: [],
    columns: [],
    filter: LaneFilter.all(),
    standing: {},
    lines: [],
    hasOlder: false,
  );

  /// Of the rows that are shown, the newest first.
  final List<String> ids;

  /// The address of the main lane. Null without any.
  final String? sender;

  /// The main lane first, then by column. Empty where only one address has a
  /// lane: then there is nothing to see of all this.
  final List<SenderTab> tabs;

  /// Those that shown lanes use, in order.
  final List<int> columns;

  /// The one that was asked for, or all if that would show none.
  final LaneFilter filter;

  final Map<String, (int, LaneId)> _standing;
  final List<_Line> _lines;
  final bool _hasOlder;

  /// The only lane that is shown, or null.
  SenderTab? get single => filter.isAll
      ? null
      : switch (tabs.where((tab) => tab.isShown).take(2).toList()) {
          [final one] => one,
          _ => null,
        };

  /// The lane in which a shown mail stands. Null without lanes.
  LaneId? laneOf(String id) => _standing[id]?.$2;

  /// What the row of a shown mail draws. Null without lanes.
  RowGraph? graphOf(String id) {
    final stands = _standing[id];
    if (stands == null) return null;
    final (row, own) = stands;
    final lanes = <RowLane>[];
    final shared = <RowLane>[];
    for (final line in _lines) {
      final lane = line.at(
        row,
        ids.length - 1,
        isNode: line.lane == own,
        hasOlder: _hasOlder,
      );
      if (lane != null) (line.isShared ? shared : lanes).add(lane);
    }
    return RowGraph([
      ...lanes,
      if (shared.isNotEmpty)
        RowLane(
          lane: null,
          column: shared.first.column,
          above: shared.any((lane) => lane.above),
          below: shared.any((lane) => lane.below),
          isNode: shared.any((lane) => lane.isNode),
          isStart: shared.any((lane) => lane.isStart),
          forkFrom: shared.map((lane) => lane.forkFrom).nonNulls.firstOrNull,
        ),
    ], own: own);
  }
}
