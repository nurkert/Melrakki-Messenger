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
/// `SearchIndex.rewrite`.
final class WordTimes {
  const WordTimes({
    this.quiet = const Duration(minutes: 1),
    this.often = const Duration(days: 1),
    this.small = 50 << 20,
  });

  /// So long after the last deletion, because more mostly follow.
  final Duration quiet;

  /// Not more often where the file of the mails has more than [small] bytes: it
  /// takes about one second for each 150 MB.
  final Duration often;
  final int small;
}

/// Keeps the search index of one account in step with its mails.
///
/// One loop does a few mails at a time, those that changed last first. The index
/// is written first and the notes are taken back afterwards. Whoever is stopped
/// in between does the same again, which changes nothing.
final class WordFeed {
  WordFeed(this._box, this._open, this._tell, this._now, this._times);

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
  final DateTime Function() _now;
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

  /// Something about a mail was stored.
  void wake() {
    _hasNews = true;
    _wakeUp?.call();
  }

  /// A search has found the index damaged.
  void repair() {
    _isDamaged = true;
    wake();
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

  /// Writes the files anew if it is time for that, or says how long that is. Null
  /// if there is nothing to do.
  Future<Duration?> _tidy(SearchIndex index) async {
    final (:since, :last, :size) = await _box.words.untidy();
    if (since == null) return null;
    final now = _now();
    var due = since.add(_times.quiet);
    if (last != null && size > _times.small) {
      final next = last.add(_times.often);
      if (next.isAfter(due)) due = next;
    }
    // A clock that was ahead does not hold it up for long.
    final left = due.difference(now);
    if (left > Duration.zero && left <= _times.often + _times.quiet) {
      return left;
    }
    await index.rewrite();
    await _box.words.rewrite(now);
    return null;
  }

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
    if (gone.isNotEmpty) await words.noteGone(_now());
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
