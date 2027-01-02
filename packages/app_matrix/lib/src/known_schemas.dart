// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:matrix/matrix.dart' show MatrixSdkDatabase;

import 'file_store.dart';
import 'matrix_store.dart';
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
