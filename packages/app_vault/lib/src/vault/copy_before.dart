// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/stored.dart' show markOfCopy;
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
/// 2. One database of each family in the vault gets the [markOfCopy]. Versions
///    of the app that know of no copies take the vault for a newer one then.
/// 3. The copy is renamed to `.before`. From here on it counts: whoever finds
///    it puts it back before anything is opened. But only the families that
///    have their mark: without it somebody has used them since, or it is another
///    vault, and that part of the copy is only deleted.
/// 4. The steps run.
/// 5. It is renamed to `.before.part`, and with that it counts no more. Then it
///    is deleted.
/// 6. The marks go.
///
/// **Nothing may connect between 3 and the renaming in 5.** The copy holds the state
/// of the encryption. If it came back after something was sent or received,
/// keys would be used a second time.
@internal
final class CopyBefore {
  CopyBefore(this._vault);

  final Directory _vault;

  /// Called before each change of a file, folder or mark. Only tests set it.
  static void Function()? onChange;

  late final folder = Directory('${_vault.path}.before');
  late final part = Directory('${_vault.path}.before.part');
  late final _tries = File('${_vault.path}.tries');

  /// Whether it counts, if the vault has a mark.
  bool get counts => folder.existsSync();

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
    await _dropPart(part);
    onChange?.call();
    await part.create();
    excludeFromBackup(part);
    return part;
  }

  /// In one piece, so that no lock comes between the last look and this.
  void finish() {
    flushFolder(part);
    onChange?.call();
    part.renameSync(folder.path);
    flushFolder(_vault.parent);
  }

  static Future<void> _dropPart(Directory part) async {
    if (!part.existsSync()) return;
    onChange?.call();
    await patiently(() => part.delete(recursive: true));
  }

  /// When this completes, nothing of it can come back, also after a loss of
  /// power. Throws only if it still counts. What counts no more and cannot be
  /// deleted stays, and the next opening tries again: it is encrypted like the
  /// vault, and nobody puts it back.
  Future<void> drop() async {
    if (counts) {
      var to = part;
      for (var i = 1; to.existsSync(); i++) {
        try {
          await _dropPart(to);
        } on FileSystemException {
          to = Directory('${part.path}$i');
        }
      }
      onChange?.call();
      await patiently(() => folder.rename(to.path));
      flushFolder(_vault.parent);
    }
    await tidy();
  }

  /// Deletes what is left of copies that count no more, if the system lets it.
  Future<void> tidy() async {
    for (final entry in _all()) {
      if (entry.path == folder.path || entry is! Directory) continue;
      try {
        await _dropPart(entry);
      } on FileSystemException {
        // The next opening tries again.
      }
    }
  }

  /// Everything of it, whatever it is, and without the count.
  List<FileSystemEntity> _all() => _vault.parent.existsSync()
      ? [
          for (final entry in _vault.parent.listSync(followLinks: false))
            if (p
                .basename(entry.path)
                .startsWith('${p.basename(_vault.path)}.before'))
              entry,
        ]
      : const [];

  /// For whoever erases the vault or gives it another key: everything, whatever
  /// lies there. Throws if something stays.
  Future<void> erase() async {
    for (final entry in [
      ..._all(),
      if (FileSystemEntity.isDirectorySync(_tries.path))
        Directory(_tries.path)
      else if (_tries.existsSync())
        _tries,
    ]) {
      await entry.delete(recursive: true);
    }
  }

  /// The databases in the copy.
  List<String> names() => [
    for (final file in folder.listSync().whereType<File>())
      if (!_besideOne.hasMatch(file.path) &&
          !ofTheSystem.hasMatch(p.basename(file.path)))
        p.basename(file.path),
  ]..sort();

  static final _besideOne = RegExp('-(wal|shm|journal|$_kept)\$');
  static const _kept = 'kept';

  /// Gives the files [names] their old place again, those of [marked] last: as
  /// long as one of them still has its mark, nobody else uses the vault. Nothing
  /// may have them open. Then the rest of the copy goes. An interruption at any
  /// point leaves the others in [folder], and doing it again goes on from there.
  Future<void> putBack(List<String> names, Set<String> marked) async {
    for (final name in [
      ...names.where((name) => !marked.contains(name)),
      ...names.where(marked.contains),
    ]) {
      final path = p.join(_vault.path, name);
      // First: SQLite would take the changes in it for those of the old file.
      // It is kept until that one is here, see [bringJournalsBack].
      final journal = File('$path-wal');
      if (journal.existsSync()) {
        onChange?.call();
        await patiently(() => journal.rename(_journalOf(name).path));
      }
      final index = File('$path-shm');
      if (index.existsSync()) await patiently(index.delete);
      flushFolder(folder);
      flushFolder(_vault);
      onChange?.call();
      await patiently(() => File(p.join(folder.path, name)).rename(path));
    }
    flushFolder(_vault);
    onChange?.call();
    await patiently(() => folder.delete(recursive: true));
    flushFolder(_vault.parent);
  }

  File _journalOf(String name) => File(p.join(folder.path, '$name-$_kept'));

  /// Makes the vault whole again after putting back was interrupted: a database
  /// that is not replaced yet may be without its journal, and with it without
  /// its last changes. Only for those [names] that have a mark for their family.
  Future<void> bringJournalsBack(List<String> names) async {
    for (final name in names) {
      final journal = _journalOf(name);
      if (!journal.existsSync()) continue;
      onChange?.call();
      await patiently(() => journal.rename('${p.join(_vault.path, name)}-wal'));
    }
    flushFolder(_vault);
  }
}
