// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:app_vault/app_vault.dart'
    show VaultClaim, signInToComputer, timeSinceBoot;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

import '../brand.g.dart';
import '../shared/clock.dart';
import 'device_check.dart';

/// How the app ended the last time, where that was not in order.
final class LastEnd {
  const LastEnd({required this.report, this.during});

  /// What the app was trying before the first page when it ended.
  final DevicePart? during;

  /// Technical, in English, without anything that somebody wrote or read.
  final String report;
}

/// A small file that is there while the app runs and gone when it ends in
/// order. So the next start knows about an end that nobody chose.
///
/// An end while the app tried a part of itself before the first page is told
/// apart from one that somebody else chose: a phone, a debugger or the person
/// can end the app in just that moment. So it is tried once more. After the
/// second time in a row the file stays until the person tries again or a new
/// version comes, or else every other start would end the app.
///
/// Like the brightness it lies outside the vault and can be read by anybody
/// who can read the files of the person: see T1 in the threat model. It holds
/// when the app was opened, by which version, which part it was trying, and kinds and places of
/// faults in the program. Never the text of one: it can carry a message.
///
/// Nothing here may keep the app from starting. What cannot be written is
/// left out.
final class StartRecord {
  StartRecord(
    this.folder, {
    bool? isPhone,
    this._now = clockTime,
    this._uptime = timeSinceBoot,
    String? process,
    String? login,
    String? build,
  }) : _claim = VaultClaim(File('${folder.path}/running.lock')),
       _isPhone = isPhone ?? (Platform.isAndroid || Platform.isIOS),
       _process = process ?? _thisProcess(),
       _login = login ?? _orNull(signInToComputer),
       _build = build ?? _thisBuild();

  final Directory folder;
  final bool _isPhone;
  final DateTime Function() _now;
  final Duration Function() _uptime;
  final String _process;
  final String? _login;
  final String _build;
  final VaultClaim _claim;

  static const _mostErrors = 5;
  static const _mostFrames = 12;

  /// More than [_write] ever writes.
  static const _mostBytes = 64 * 1024;

  /// After so many ends in a row the person decides.
  static const _mostTries = 2;
  final _errors = <String>[];
  DevicePart? _part;
  bool _isOpen = false;
  bool _isThere = false;

  /// How many starts in a row have tried the parts without getting to the end.
  int _tries = 0;

  /// How often in a row the app has ended by itself after it was open. Known
  /// once [takeLast] has looked.
  int get endsInARow => _ends;
  int _ends = 0;

  /// Since when the mark is there: the time, and that since the computer
  /// started, in seconds.
  (int, int)? _since;

  static T? _orNull<T>(T? Function() ask) {
    try {
      return ask();
    } on Object {
      return null;
    }
  }

  /// In the sandbox of Flatpak every start has the same number, so on Linux
  /// the time at which the process began belongs to it.
  static String _thisProcess() {
    if (!Platform.isLinux && !Platform.isAndroid) return '$pid';
    final began = _orNull(() {
      final about = File('/proc/self/stat').readAsStringSync();
      return about.substring(about.lastIndexOf(')') + 2).split(' ')[19];
    });
    return '$pid $began';
  }

  /// A repaired build can have the version of the broken one. Where the system
  /// lets us see our own program, its date tells them apart.
  static String _thisBuild() {
    final date = _orNull(
      () => FileStat.statSync(Platform.resolvedExecutable).modified,
    );
    return '${Brand.version} ${(date?.millisecondsSinceEpoch ?? 0) ~/ 1000}';
  }

  File get _file => File('${folder.path}/running');

  /// For the database that is tried before the first page.
  Directory get tryFolder => Directory('${folder.path}/try');

  /// Throws [VaultInUse] if another copy of the app runs. The files here belong
  /// to one, and the vault would refuse the second anyway.
  Future<void> claim() => _claim.take();

  /// How the last start ended, once. Null if that was in order, if it cannot
  /// be known, or if it is not worth a word: a computer that was switched off
  /// took the app with it, and so did an update.
  LastEnd? takeLast() {
    try {
      final last = _readLast();
      if (last?.during == null) _remove();
      return last;
    } on Object {
      _remove();
      return null;
    }
  }

  LastEnd? _readLast() {
    if (_file.statSync() case FileStat(:final type, :final size)
        when type != FileSystemEntityType.file || size > _mostBytes) {
      return null;
    }
    if (jsonDecode(_file.readAsStringSync())
        case {
              'process': final String process,
              'build': final String build,
              'at': final int at,
              'uptime': final int uptime,
              'errors': final List<Object?> errors,
              'login': final login,
              'part': final part,
              'tries': final int tries,
            } &&
            final all) {
      // The interface was started again within the same program, as while
      // somebody works on it.
      if (process == _process || build != _build) return null;
      // No time at all, or none that has a date.
      if (at < 0 || at > 1 << 37) return null;
      final during = DevicePart.values.asNameMap()[part];
      if (during == null || tries < _mostTries) {
        final passed = _now().millisecondsSinceEpoch ~/ 1000 - at;
        final running = _uptime().inSeconds - uptime;
        if (login != _login || running < 0 || passed - running > 120) {
          return null;
        }
      }
      if (during != null) {
        _tries = tries;
        if (tries < _mostTries) return null;
      } else {
        // One from before this was counted has none.
        _ends = switch (all['ends']) {
          final int ends when ends > 0 && ends < 1000 => ends + 1,
          _ => 1,
        };
      }
      return LastEnd(
        during: during,
        report: describe(
          during == null
              ? 'The app ended while it was open.'
              : 'The app ended while it tried: ${during.name}',
          openedAt: DateTime.fromMillisecondsSinceEpoch(at * 1000),
          // Anybody could have written into the file.
          errors: [
            for (final error in errors.take(_mostErrors))
              if (error is String) _onlyPlaces(error.split('\n')),
          ],
        ),
      );
    }
    return null;
  }

  /// Noted before it is tried: it may end the program.
  void begin(DevicePart part) {
    if (_part == null) _tries++;
    _part = part;
    _write();
  }

  /// Everything was tried.
  void passed() {
    _part = null;
    _tries = 0;
    _remove();
  }

  /// From here on an end counts, on a phone only while the app is in front:
  /// there the system ends what is not, all the time and without a word.
  void opened(AppLifecycleState? state) {
    _isOpen = true;
    show(state);
  }

  void show(AppLifecycleState? state) {
    if (!_isOpen) return;
    if (!_isPhone || state == AppLifecycleState.resumed) {
      if (!_isThere) _write();
    } else {
      // It was open and could be left.
      if (_isThere) _ends = 0;
      _remove();
    }
  }

  /// Right before the app ends in order.
  void ended() {
    _isOpen = false;
    _ends = 0;
    if (_part != null) {
      // In the middle of a try, which then says nothing.
      _part = null;
      _tries--;
    }
    // One that has ended the app before still would.
    if (_tries < _mostTries) _remove();
  }

  /// A fault in the program that nobody has caught. Only its kind and the
  /// places in the program are kept.
  void note(Object error, StackTrace? stack) {
    final text = _onlyPlaces(['${error.runtimeType}', ...'$stack'.split('\n')]);
    if (_errors.contains(text)) return;
    if (_errors.length == _mostErrors) _errors.removeAt(0);
    _errors.add(text);
    if (_isThere) _write();
  }

  void _write() {
    try {
      folder.createSync(recursive: true);
      final (at, uptime) = _since ??= (
        _now().millisecondsSinceEpoch ~/ 1000,
        _uptime().inSeconds,
      );
      _file.writeAsStringSync(
        jsonEncode({
          'process': _process,
          'build': _build,
          'at': at,
          'uptime': uptime,
          'login': _login,
          'part': _part?.name,
          'tries': _tries,
          'ends': _ends,
          'errors': _errors,
        }),
      );
      _isThere = true;
    } on Object {
      return;
    }
  }

  void _remove() {
    _isThere = false;
    _since = null;
    try {
      if (_file.existsSync()) _file.deleteSync();
    } on Object {
      return;
    }
  }

  // As narrow as Dart writes them: no spaces, so nobody can put a sentence
  // into the file that the app would then show.
  static final _kind = RegExp(r'^[A-Za-z_$][\w$]{0,59}');
  static final _place = RegExp(
    r'^#\d{1,4}\s+(?=.{1,120} \()(?:new )?[\w$]+(?:\.(?:[\w$]+|<anonymous closure>|<fn>))*'
    r' \((?:package|dart):[\w/.\-]{1,160}(?::\d{1,6}){0,2}\)$',
  );

  /// The kind of a fault and lines such as
  /// "#1 Some.method (package:app/src/some.dart:12:5)", nothing else.
  static String _onlyPlaces(List<String> lines) => [
    // Without the kinds that it is made of: "Some" for "Some<Other>".
    if (lines.firstOrNull?.split('<').first case final kind?
        when _kind.stringMatch(kind) == kind)
      kind
    else
      'unknown',
    ...lines
        .skip(1)
        .map((line) => line.trim())
        .where(_place.hasMatch)
        .take(_mostFrames),
  ].join('\n');

  /// A [part] that did not end the app but gave a wrong answer.
  String describeFailure(DevicePart part, Object error, StackTrace stack) =>
      describe(
        'It does not work here: ${part.name}',
        errors: [
          _onlyPlaces(['${error.runtimeType}', ...'$stack'.split('\n')]),
        ],
      );

  /// What somebody can copy into a report about a fault.
  static String describe(
    String what, {
    DateTime? openedAt,
    List<String> errors = const [],
  }) => [
    '${Brand.name} ${Brand.version}',
    what,
    'System: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
    'Processor: ${Abi.current()}',
    if (openedAt?.toUtc().toIso8601String() case final time?)
      'Open since: ${time.substring(0, 16).replaceFirst('T', ' ')} UTC',
    for (final error in errors) 'Fault: $error',
  ].join('\n');

  @visibleForTesting
  File get file => _file;
}
