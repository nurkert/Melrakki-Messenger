// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:app_vault/app_vault.dart' show VaultClaim, timeSinceBoot;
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
/// Like the brightness it lies outside the vault and can be read by anybody
/// who can read the files of the person: see T1 in the threat model. It holds
/// when the app was opened, which part it was trying, and kinds and places of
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
    int? processId,
    String? login,
  }) : _claim = VaultClaim(File('${folder.path}/running.lock')),
       _isPhone = isPhone ?? (Platform.isAndroid || Platform.isIOS),
       _process = processId ?? pid,
       _login = login ?? Platform.environment['XDG_SESSION_ID'];

  final Directory folder;
  final bool _isPhone;
  final DateTime Function() _now;
  final Duration Function() _uptime;
  final int _process;

  /// On Linux a number for each time that somebody signs in to the computer.
  /// Signing out can take the screen from the app before it hears of the end.
  final String? _login;
  final VaultClaim _claim;

  static const _mostErrors = 5;
  static const _mostFrames = 12;
  final _errors = <String>[];
  DevicePart? _part;
  bool _isOpen = false;
  bool _isThere = false;

  File get _file => File('${folder.path}/running');

  /// For the database that is tried before the first page.
  Directory get tryFolder => Directory('${folder.path}/try');

  /// Throws [VaultInUse] if another copy of the app runs. The files here belong
  /// to one, and the vault would refuse the second anyway.
  Future<void> claim() => _claim.take();

  /// How the last start ended, once. Null if that was in order, or if it cannot
  /// be known: a computer that was switched off took the app with it.
  LastEnd? takeLast() {
    final Object? content;
    try {
      if (!_file.existsSync()) return null;
      content = jsonDecode(_file.readAsStringSync());
      _file.deleteSync();
    } on Object {
      _remove();
      return null;
    }
    if (content case {
      'process': final int process,
      'at': final int at,
      'uptime': final int uptime,
      'errors': final List<Object?> errors,
    }) {
      final passed = _now().millisecondsSinceEpoch ~/ 1000 - at;
      final running = _uptime().inSeconds - uptime;
      // The interface was started again within the same program, as while
      // somebody works on it.
      if (process == _process || content['login'] != _login) return null;
      if (running < 0 || passed - running > 120) return null;
      final during = DevicePart.values.asNameMap()[content['part']];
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
    _part = part;
    _write();
  }

  /// Everything was tried.
  void passed() {
    _part = null;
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
    if (!_isPhone || state == null || state == AppLifecycleState.resumed) {
      if (!_isThere) _write();
    } else {
      _remove();
    }
  }

  /// Right before the app ends in order.
  void ended() {
    _isOpen = false;
    _remove();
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
      _file.writeAsStringSync(
        jsonEncode({
          'process': _process,
          'at': _now().millisecondsSinceEpoch ~/ 1000,
          'uptime': _uptime().inSeconds,
          'login': ?_login,
          'part': ?_part?.name,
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
    try {
      if (_file.existsSync()) _file.deleteSync();
    } on Object {
      return;
    }
  }

  static final _kind = RegExp(r'^[A-Za-z_$][\w$<>?, ]{0,79}$');
  static final _place = RegExp(
    r'^#\d+\s+[\w$.<> ]{1,120} \((?:package|dart):[\w/.\-]{1,160}(?::\d+){0,2}\)$',
  );

  /// The kind of a fault and lines such as
  /// "#1 Some.method (package:app/src/some.dart:12:5)", nothing else.
  static String _onlyPlaces(List<String> lines) => [
    if (lines.firstOrNull case final kind? when _kind.hasMatch(kind))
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
