// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:matrix/matrix.dart' show MatrixSdkDatabase;
import 'package:sqflite_common/sqlite_api.dart';

import 'file_store.dart';
import 'matrix_store.dart';
import 'quiet.dart';
import 'trust_store.dart';
import 'work_store.dart';

const _version = 'PRAGMA user_version';

/// The database files of an account, and how much this version of the app knows
/// of each: statements that read a number, and the highest one it can work with.
/// Every file that is opened for an account has to be here. Left out is the
/// index for the search, which is made again.
final matrixSchemas = <String, Map<String, int>>{
  'matrix': {
    _version: MatrixStore.looks,
    // The SDK counts its own.
    "SELECT v FROM box_client WHERE k = 'version'": MatrixSdkDatabase.version,
  },
  'matrix_trust': {_version: TrustStore.steps.length},
  'matrix_work': {_version: WorkStore.steps.length},
  'matrix_files': {_version: FileStore.version},
};

/// Has the file [name] take every step that is missing, as its first opening
/// would. Nothing here knows a server, so nothing connects. Throws
/// [NoRoomForStep] if the disk is full.
Future<void> bringMatrixForward(
  String name,
  Database db,
  DeviceProfile profile,
) async {
  var isFull = false;
  try {
    await quietly(() async {
      try {
        await switch (name) {
          'matrix' => MatrixStore.bringForward(
            db,
            isWorkplace: profile is WorkplaceProfile,
          ),
          matrixMarked => takeSteps(db, TrustStore.steps, isCopied: true),
          'matrix_work' => takeSteps(db, WorkStore.steps),
          'matrix_files' => FileStore.bringForward(db),
          _ => throw ArgumentError('not of an account'),
        };
      } on DatabaseException catch (error) {
        isFull = error.getResultCode() == 13; // SQLITE_FULL
        rethrow;
      }
    });
  } on AccountException {
    if (isFull) throw const NoRoomForStep();
    rethrow;
  }
}

/// The file that gets the [markOfCopy] for the others of [matrixFamily]. Every
/// version looks at its number before it uses any of them, also those that do
/// not look at all numbers first.
const matrixMarked = 'matrix_trust';

/// Of the files [all], those that have to fit to the ones that are [behind]:
/// they name the chats, messages and keys of each other. That of the pictures
/// and attachments is large and can be loaded again, so it is among them only if
/// it is behind itself.
Set<String> matrixFamily(Set<String> behind, Set<String> all) =>
    behind.any(matrixSchemas.containsKey)
    ? {
        for (final name in matrixSchemas.keys)
          if (all.contains(name) &&
              (name != 'matrix_files' || behind.contains(name)))
            name,
      }
    : const {};
