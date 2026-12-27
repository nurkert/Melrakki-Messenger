// SPDX-License-Identifier: AGPL-3.0-or-later
import 'fake_server.dart';

/// Lets a [FakeServer] answer what a real one knows of its threads.
final class ThreadServer {
  ThreadServer(this.server) {
    final room = '/rooms/${Uri.encodeComponent(roomId)}';
    server.overrides
      ..['$room/relations/'] = _relations
      ..['$room/threads'] = _threads
      ..['$room/event/'] = _event
      ..['$room/messages'] = _messages;
  }

  final FakeServer server;

  /// Everything it has, the oldest first.
  final events = <Map<String, Object?>>[];

  /// What a server without the questions for threads and relations does.
  var knowsRelations = true;

  /// Whether it goes deeper than one step, and says so.
  var knowsRecursion = true;

  /// Before each answer about threads.
  Future<void>? wait;
  var pageSize = 50;

  Iterable<Call> get asked => server.calls.where(
    (c) =>
        c.path.contains('/relations/') ||
        c.path.contains('/threads') ||
        c.path.contains('/event/') ||
        c.path.contains('/messages'),
  );

  static Object? _relation(Map<String, Object?> event, String key) =>
      switch (event['content']) {
        {'m.relates_to': final Map<Object?, Object?> relation} => relation[key],
        _ => null,
      };

  /// With the newest edit beside it, as servers do.
  Map<String, Object?> _bundled(Map<String, Object?> event) {
    final edit = events
        .where(
          (e) =>
              _relation(e, 'rel_type') == 'm.replace' &&
              _relation(e, 'event_id') == event['event_id'],
        )
        .lastOrNull;
    return {
      ...event,
      'room_id': roomId,
      if (edit != null)
        'unsigned': {
          'm.relations': {'m.replace': edit},
        },
    };
  }

  static const _unknown = (404, {'errcode': 'M_UNRECOGNIZED'});

  (int, Object) _page(
    List<Map<String, Object?>> found,
    Map<String, String> query, {
    bool saysDepth = false,
  }) {
    final from = int.parse(query['from']?.substring(1) ?? '0');
    final end = from + pageSize;
    return (
      200,
      {
        'chunk': found.skip(from).take(pageSize).toList(),
        if (end < found.length) 'next_batch': 'p$end',
        if (saysDepth) 'recursion_depth': 3,
      },
    );
  }

  Future<(int, Object)> _relations(Call call) async {
    await wait;
    if (!knowsRelations) return _unknown;
    final parts = call.url.pathSegments;
    final root = parts[parts.length - 2];
    final type = parts.last;
    final query = call.url.queryParameters;
    final recurses = knowsRecursion && query['recurse'] == 'true';
    final near = {root};
    if (recurses) {
      for (final event in events) {
        if (near.contains(_relation(event, 'event_id'))) {
          near.add(event['event_id']! as String);
        }
      }
    }
    return _page(
      [
        for (final event in events.reversed)
          if (_relation(event, 'rel_type') == type &&
              near.contains(_relation(event, 'event_id')))
            _bundled(event),
      ],
      query,
      saysDepth: recurses,
    );
  }

  Future<(int, Object)> _threads(Call call) async {
    await wait;
    if (!knowsRelations) return _unknown;
    final last = <Object, Map<String, Object?>>{};
    final counts = <Object, int>{};
    for (final event in events) {
      if (_relation(event, 'rel_type') != 'm.thread') continue;
      final root = _relation(event, 'event_id')!;
      last
        ..remove(root)
        ..[root] = event;
      counts[root] = (counts[root] ?? 0) + 1;
    }
    return _page([
      for (final MapEntry(key: root, value: event)
          in last.entries.toList().reversed)
        for (final first in events.where((e) => e['event_id'] == root))
          {
            ..._bundled(first),
            'unsigned': {
              ...?(_bundled(first)['unsigned'] as Map<String, Object?>?),
              'm.relations': {
                ...?((_bundled(first)['unsigned'] as Map?)?['m.relations']
                    as Map<String, Object?>?),
                'm.thread': {
                  'count': counts[root],
                  'latest_event': _bundled(event),
                  'current_user_participated': false,
                },
              },
            },
          },
    ], call.url.queryParameters);
  }

  Future<(int, Object)?> _event(Call call) async {
    final id = call.url.pathSegments.last;
    final event = events.where((e) => e['event_id'] == id).firstOrNull;
    return event == null
        ? (404, {'errcode': 'M_NOT_FOUND'})
        : (200, _bundled(event));
  }

  /// The chat backwards from the token `before`, which stands for its end.
  Future<(int, Object)> _messages(Call call) async {
    final query = call.url.queryParameters;
    final from = switch (query['from']) {
      final token? when token.startsWith('m') => int.parse(token.substring(1)),
      _ => 0,
    };
    final limit = int.parse(query['limit'] ?? '30');
    final chunk = events.reversed.skip(from).take(limit).toList();
    return (
      200,
      {
        'chunk': [
          for (final event in chunk) {...event, 'room_id': roomId},
        ],
        'start': query['from'] ?? 'm0',
        if (from + limit < events.length) 'end': 'm${from + limit}',
      },
    );
  }

  /// Takes the words of an event away, with what it says about others.
  Map<String, Object?> delete(Object? id) {
    final gone = redaction(id);
    final at = events.indexWhere((e) => e['event_id'] == id);
    events[at] = {
      ...events[at],
      'content': <String, Object?>{},
      'unsigned': {
        'redacted_because': {...gone, 'room_id': roomId},
      },
    };
    return gone;
  }
}
