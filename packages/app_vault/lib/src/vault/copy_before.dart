// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'backup_exclusion.dart';
import 'file_system.dart';

enum NotForward {
  /// The copy does not fit. Nothing was changed.
  noRoom,

  /// The copy could not be made, for example because a page is damaged.
  /// Nothing was changed.
  notCopied,

  /// A step failed, and everything is again as it was before.
  putBack,

  /// It was tried several times already without an end that is known, so it
  /// waits for somebody to ask for it. Everything is as it was before.
  givenUp,

  /// The system did not let the files change places. The next try goes on with
  /// that, before anything else.
  unfinished,

  /// The steps are done, but the copy could not be deleted. Nothing may
  /// connect, so nothing opens.
  copyStays,
}

/// The databases were not brought to this version, or not to the end.
final class VaultNotForward implements Exception {
  const VaultNotForward(this.reason, {this.missing});

  final NotForward reason;

  /// For [NotForward.noRoom]: how many bytes have to become free, if known.
  final int? missing;

  @override
  String toString() => 'VaultNotForward(${reason.name})';
}

/// Files of a copy are there, but could not be put back. Nothing was opened.
final class CopyNotPutBack implements Exception {
  const CopyNotPutBack({this.isDamaged = false});

  /// Neither the copy nor the vault itself can be read whole. Trying again does
  /// not help then. Otherwise the system did not let the files change places.
  final bool isDamaged;

  @override
  String toString() => 'CopyNotPutBack';
}

/// The databases as they were before they take the steps of this version, in a
/// folder beside the vault and with the same key.
///
/// 1. `.before.part` is filled. What an interruption leaves of it is deleted.
/// 2. It is renamed to `.before`. From here on the copy counts: whoever finds
///    it puts it back before anything is opened.
/// 3. The steps run.
/// 4. It is renamed to `.before.part`, and with that it counts no more. Then it
///    is deleted.
///
/// Putting it back begins with taking the list out of its folder, see
/// [isUntouched].
///
/// **Nothing may connect between 2 and the end of 4.** The copy holds the state
/// of the encryption. If it came back after something was sent or received,
/// keys would be used a second time.
@internal
final class CopyBefore {
  CopyBefore(this._vault);

  final Directory _vault;

  /// Called before each change of a file or folder.
  @visibleForTesting
  static void Function()? onChange;

  late final folder = Directory('${_vault.path}.before');
  late final part = Directory('${_vault.path}.before.part');
  late final _tries = File('${_vault.path}.tries');

  /// Whether it counts.
  bool get counts => folder.existsSync();

  /// Whether anything of a copy is there, also one that counts no more.
  bool get leavesSomething => counts || part.existsSync();

  /// So often it is tried without being asked.
  static const mostTries = 2;

  /// How often the steps have begun without an end that is known. The file
  /// holds nothing but this number. Anything else in it, or in its place,
  /// counts as none: it must never keep the vault closed.
  int get tries {
    try {
      final count = int.tryParse(_tries.readAsStringSync()) ?? 0;
      return count < 0 || count > mostTries ? 0 : count;
    } on FileSystemException {
      return 0;
    }
  }

  set tries(int count) {
    try {
      onChange?.call();
      if (count > 0) {
        _tries.writeAsStringSync('$count', flush: true);
      } else if (_tries.existsSync()) {
        _tries.deleteSync();
      } else {
        return;
      }
      flushFolder(_vault.parent);
    } on FileSystemException {
      // Then it is tried once more than it should.
    }
  }

  /// An empty folder for the copy.
  Future<Directory> begin() async {
    await _dropPart();
    onChange?.call();
    await part.create();
    excludeFromBackup(part);
    return part;
  }

  /// In one piece, so that no lock comes between the last look and this.
  void finish() {
    onChange?.call();
    _list(part)
        .writeAsStringSync([...names(part), _end].join('\n'), flush: true);
    flushFolder(part);
    onChange?.call();
    part.renameSync(folder.path);
    flushFolder(_vault.parent);
  }

  Future<void> _dropPart() async {
    if (!part.existsSync()) return;
    onChange?.call();
    await patiently(() => part.delete(recursive: true));
  }

  /// Completes only when nothing of it can come back, also after a loss of
  /// power.
  Future<void> drop() async {
    if (!leavesSomething) return;
    await _dropPart();
    if (counts) {
      onChange?.call();
      await patiently(() => folder.rename(part.path));
      flushFolder(_vault.parent);
      await _dropPart();
    }
    flushFolder(_vault.parent);
  }

  /// For whoever erases the vault: everything, whatever lies there.
  Future<void> erase() async {
    for (final entry in [folder, part, _tries]) {
      final there = switch (FileSystemEntity.typeSync(
        entry.path,
        followLinks: false,
      )) {
        FileSystemEntityType.notFound => null,
        FileSystemEntityType.directory => Directory(entry.path),
        FileSystemEntityType.link => Link(entry.path),
        _ => File(entry.path),
      };
      await there?.delete(recursive: true);
    }
  }

  /// The databases in the copy, or in its [part].
  List<String> names([Directory? part]) => [
    for (final file in (part ?? folder).listSync().whereType<File>())
      if (!_journal.hasMatch(file.path) &&
          !ofTheSystem.hasMatch(p.basename(file.path)) &&
          p.basename(file.path) != _listName)
        p.basename(file.path),
  ]..sort();

  /// What was copied lies beside it as a list. It goes before anything else
  /// when the copy is put back. So what it says is the other way round: as long
  /// as it is there and right, the vault itself still has all its journals. If
  /// it is gone, damaged or not to be read, they may be gone. To take it away
  /// also works on a full disk.
  static const _listName = 'copied.list';
  static const _end = '.';
  static File _list(Directory folder) => File(p.join(folder.path, _listName));

  List<String>? get _listed {
    try {
      final lines = _list(folder).readAsStringSync().split('\n');
      if (lines.length < 2 || lines.removeLast() != _end) return null;
      return names().every(lines.contains) ? lines : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Whether nobody has begun to put it back.
  bool get isUntouched => _listed != null;

  /// Whether a file of it is missing, as far as that is known.
  bool get isIncomplete {
    final listed = _listed;
    return listed != null && listed.length != names().length;
  }

  static final _journal = RegExp(r'-(wal|shm|journal)$');

  /// Gives every file its old place again. Nothing may have them open. An
  /// interruption at any point leaves the rest in [folder], and doing it again
  /// goes on from there.
  Future<void> putBack() async {
    final list = _list(folder);
    if (list.existsSync()) {
      onChange?.call();
      await patiently(list.delete);
    }
    // On the disk before the first journal goes.
    flushFolder(folder);
    for (final name in names()) {
      final path = p.join(_vault.path, name);
      // First: SQLite would take the changes in it for those of the old file.
      for (final end in ['-wal', '-shm', '-journal']) {
        final file = File('$path$end');
        if (!file.existsSync()) continue;
        onChange?.call();
        await patiently(file.delete);
      }
      flushFolder(_vault);
      onChange?.call();
      await patiently(() => File(p.join(folder.path, name)).rename(path));
    }
    flushFolder(_vault);
    onChange?.call();
    await patiently(() => folder.delete(recursive: true));
    flushFolder(_vault.parent);
  }
}
