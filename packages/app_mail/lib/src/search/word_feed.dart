// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';

import '../store/mail_box.dart';
import '../store/mail_words.dart';
import '../view/mail_view.dart';
import 'found_words.dart';

/// When the files of an account are written anew after mails were deleted, see
/// `SearchIndex.rewrite`. What was deleted is out of all tables at once; copies
/// that are left within a page lie in files that are encrypted. So this can wait
/// until it is in nobody's way: no database of the vault answers meanwhile.
final class WordTimes {
  const WordTimes({
    this.quiet = const Duration(minutes: 1),
    this.often = const Duration(days: 1),
    this.small = 20 << 20,
    this.most,
    this.look = const Duration(seconds: 20),
  });

  /// So long nothing was stored before it. The app says when nobody uses it.
  final Duration quiet;

  /// Not more often where both files together have more than [small] bytes: it
  /// takes about one second for each 100 MB.
  final Duration often;
  final int small;

  /// Larger ones stay as they are: a copy of the file is made in memory, and a
  /// lock would have to wait for longer than two seconds.
  final int? most;
  int get largest =>
      most ?? (Platform.isIOS || Platform.isAndroid ? 60 << 20 : 200 << 20);

  /// How often to see whether it can be done now.
  final Duration look;
}

/// What a [WordFeed] has to know of the world around it.
typedef WordWorld = ({
  DateTime Function() now,

  /// Nobody uses the app, and it is in front.
  bool Function() isQuiet,

  /// Null if nobody knows.
  int? Function() freeSpace,
});

/// Keeps the search index of one account in step with its mails.
///
/// One loop does a few mails at a time, those that changed last first. The index
/// is written first and the notes are taken back afterwards. Whoever is stopped
/// in between does the same again, which changes nothing.
final class WordFeed {
  WordFeed(this._box, this._open, this._tell, this._world, this._times);

  /// So many mails at once. All databases share one isolate, and nobody should
  /// wait for this.
  static const _step = 20;
  static final _pause = Duration(
    milliseconds: Platform.isIOS || Platform.isAndroid ? 20 : 4,
  );

  /// Of an older mail that is larger the words are found once it is opened:
  /// nearly all of its bytes are files.
  static const _small = 8 << 20;

  /// Mails of a folder can change many times in one second.
  static const _bundle = Duration(milliseconds: 200);
  static const _firstRetry = Duration(seconds: 30);
  static const _longestRetry = Duration(minutes: 10);

  final MailBox _box;
  final Future<SearchIndex> Function() _open;
  final void Function() _tell;
  final WordWorld _world;
  final WordTimes _times;

  SearchStatus status = const SearchStatus(SearchReadiness.preparing);

  /// Null until it is open, and when it cannot be.
  SearchIndex? index;
  Future<void>? _running;
  var _isStopped = false;
  var _hasBegun = false;
  var _isRepaired = false;
  var _isDamaged = false;
  var _hasNews = true;
  var _failures = 0;
  var _waiting = 0;
  void Function()? _wakeUp;

  void start() => _running ??= _run();

  /// How many searches are going on. Each of their questions would wait for a
  /// step of this loop.
  var _searches = 0;
  Completer<void>? _calm;

  /// Runs [search], and begins no step meanwhile.
  Future<T> whileWaiting<T>(Future<T> Function() search) async {
    _searches++;
    try {
      return await search();
    } finally {
      if (--_searches == 0) {
        _calm?.complete();
        _calm = null;
      }
    }
  }

  /// Something about a mail was stored.
  void wake() {
    _hasNews = true;
    _changed = _world.now();
    _wakeUp?.call();
  }

  /// A search has found the index damaged.
  void repair() {
    _isDamaged = true;
    _hasNews = true;
    _wakeUp?.call();
  }

  /// A lock does not wait longer: what still runs then finds the files closed,
  /// and is done again the next time.
  static const _longestEnd = Duration(milliseconds: 500);

  /// Ends after the step that is being done, and closes the index.
  Future<void> close({bool isHurried = false}) async {
    _isStopped = true;
    _wakeUp?.call();
    await Future.any([
      ?_running,
      if (isHurried || _running == null)
        Future<void>.delayed(_running == null ? Duration.zero : _longestEnd),
    ]);
    final open = index;
    index = null;
    try {
      await open?.close();
    } on SearchIndexException {
      // The vault has closed it.
    }
  }

  void _show(SearchReadiness readiness) {
    final next = SearchStatus(readiness, waiting: _waiting);
    if (_isStopped || next == status) return;
    status = next;
    _tell();
  }

  Future<void> _run() async {
    while (!_isStopped) {
      if (_searches > 0) await (_calm ??= Completer<void>()).future;
      if (_isStopped) return;
      Duration? rest = _pause;
      try {
        if (_isDamaged) {
          _isDamaged = false;
          throw const SearchIndexException(SearchIndexFailure.damaged);
        }
        final open = index ??= await _open();
        if (!_hasBegun) {
          await _begin(open);
          _hasBegun = true;
        }
        _hasNews = false;
        if (await _slice(open)) {
          if (_failures > 0 || status.readiness != SearchReadiness.ready) {
            _show(SearchReadiness.preparing);
          }
        } else {
          _waiting = 0;
          _show(SearchReadiness.ready);
          rest = await _tidy(open);
        }
        _failures = 0;
      } on SearchIndexException catch (error) {
        switch (error.failure) {
          case SearchIndexFailure.closed:
            return;
          // Not again and again.
          case SearchIndexFailure.damaged when _isRepaired:
            return _show(SearchReadiness.unavailable);
          case SearchIndexFailure.damaged:
            _isRepaired = true;
            _hasBegun = false;
            try {
              await index?.clear();
            } on SearchIndexException {
              rest = _afterFailure();
            }
          case SearchIndexFailure.failed:
            rest = _afterFailure();
        }
      } on AccountException catch (error) {
        // The vault closes, or the account goes.
        if (error.failure == AccountFailure.wrongState ||
            error.reason == RefusalReason.notFound) {
          return;
        }
        rest = _afterFailure();
      } on Exception {
        rest = _afterFailure();
      }
      await _rest(rest);
    }
  }

  /// When something was stored last.
  DateTime? _changed;

  /// Writes the files anew if that is in nobody's way now, or says when to look
  /// again. Null if there is nothing to do.
  Future<Duration?> _tidy(SearchIndex index) async {
    final words = _box.words;
    if (!await words.hasCopies()) return null;
    final now = _world.now();
    final (:last, :size) = await words.written();
    final both = size + await index.size();
    if (both > _times.largest) return null;
    bool isOver(DateTime? since, Duration time) {
      if (since == null) return true;
      final gone = now.difference(since);
      // A clock that was set back does not hold it up.
      return gone >= time || gone.isNegative;
    }

    final free = _world.freeSpace();
    if (_isStopped ||
        !_world.isQuiet() ||
        !isOver(_changed, _times.quiet) ||
        both > _times.small && !isOver(last, _times.often) ||
        // It needs as much again, and others need some too.
        free == null ||
        free < 2 * both + _spare) {
      return _times.look;
    }
    try {
      await index.rewrite();
      if (_isStopped || !_world.isQuiet()) return _times.look;
      await words.rewrite(now);
      return null;
    } on SearchIndexException catch (error) {
      if (error.failure != SearchIndexFailure.failed) rethrow;
      // The files are as they were, and so is the mark. What can be found does
      // not change by it.
      return _longestRetry;
    } on AccountException catch (error) {
      if (error.failure != AccountFailure.unexpected) rethrow;
      return _longestRetry;
    }
  }

  /// Stays free in any case.
  static const _spare = 200 << 20;

  /// A full disk, for example. What is noted stays.
  Duration _afterFailure() {
    _show(SearchReadiness.behind);
    final wait = _firstRetry * (1 << min(_failures++, 5));
    return wait < _longestRetry ? wait : _longestRetry;
  }

  /// Until [time] is over, or without one until something was stored.
  Future<void> _rest(Duration? time) async {
    if (_isStopped) return;
    final done = Completer<void>();
    void end() {
      if (!done.isCompleted) done.complete();
    }

    var timer = time == null ? null : Timer(time, end);
    var isSoon = false;
    final isLong = time == null || status.readiness == SearchReadiness.ready;
    _wakeUp = () {
      if (_isStopped || _isDamaged) return end();
      if (!isLong || isSoon) return;
      isSoon = true;
      timer?.cancel();
      timer = Timer(_bundle, end);
    };
    if (_hasNews && isLong) _wakeUp!();
    await done.future;
    _wakeUp = null;
    timer?.cancel();
  }

  Future<void> _begin(SearchIndex index) async {
    final words = _box.words;
    if (await words.indexId() != index.id) {
      // Also if the notes are lost and the index is not: it could know of mails
      // that are gone.
      await index.clear();
      await words.startOver(index.id);
    }
    _waiting = await words.countDue();
  }

  /// False if there is nothing left to do.
  Future<bool> _slice(SearchIndex index) async {
    final words = _box.words;
    final due = await words.due(_step);
    if (due.isEmpty) return false;
    final said = await words.said(due.values);
    final older = await _readOlder(said);
    if (_isStopped) return true;
    final gone = [
      for (final id in due.values)
        if (!said.containsKey(id)) id,
    ];
    await index.apply(
      [
        for (final MapEntry(key: id, value: one) in said.entries)
          documentOf(one, words: one.words ?? older[id] ?? ''),
      ],
      [for (final id in gone) itemOf(id)],
    );
    if (gone.isNotEmpty) await words.noteGone();
    await words.finish(due.keys);
    _waiting = max(0, _waiting - due.length);
    return true;
  }

  /// The words of mails that were read before anybody kept them, out of the
  /// bytes that are here. Nothing is loaded for it.
  Future<Map<int, String>> _readOlder(Map<int, SaidMail> said) async {
    final found = <int, String>{};
    for (final MapEntry(key: id, value: one) in said.entries) {
      if (!one.isRead || one.words != null) continue;
      if (_isStopped) return found;
      final bytes = await _box.words.bytes(id, most: _small);
      if (bytes == null) continue;
      found[id] = (await viewMail(bytes)).view?.words ?? '';
      // Messages and the mail that somebody opens come first.
      await Future<void>.delayed(_pause);
    }
    if (found.isNotEmpty) await _box.words.keepOlder(found);
    return found;
  }

  /// On a workplace device, after mails were deleted for good: completes when
  /// the index has no trace of them either.
  Future<void> forgetGone() async {
    final open = index;
    if (open == null || _isStopped) return;
    final gone = await _box.words.gone();
    await open.tidy([for (final id in gone.values) itemOf(id)], (_) => true);
    await _box.words.finish(gone.keys);
  }
}
