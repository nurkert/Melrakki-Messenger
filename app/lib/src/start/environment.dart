// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show AppExitType;

import 'package:app_bridges/app_bridges.dart' show ProfileBook;
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/native_library.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_player/app_player.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/services.dart'
    show AssetManifest, PlatformException, ServicesBinding, rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite_common/sqlite_api.dart' show Database;
import 'package:url_launcher/url_launcher.dart';

import '../about/newer_version.dart';
import '../brand.g.dart';
import '../browser/browser_trips.dart';
import '../mail/sender_logos.dart' show drawnLogo;
import '../media/file_drops.dart';
import '../media/system_files.dart';
import '../notices/system_notices.dart';
import '../shared/clock.dart';
import 'data_directory.dart';
import 'device_check.dart' as check;
import 'device_check.dart' show DevicePart;
import 'start_record.dart';
import 'system_links.dart';
import 'system_power.dart';

/// What the app gets from the system it runs on. Tests replace parts of it.
final class AppEnvironment {
  const AppEnvironment({
    this.openVault = _openVault,
    this.loadLibraries = loadEncryptionLibrary,
    this.startRecord = _startRecord,
    this.tryPart = check.tryPart,
    this.endSignals,
    this.bringForward = _bringForward,
    this.openAccount = _openAccount,
    this.openMail = _openMail,
    this.brightnessFile = _brightnessFile,
    this.launcherIconFile = _launcherIconFile,
    this.openLink = _openLink,
    this.pickPicture = _pickPicture,
    this.openPlayer = AppPlayer.new,
    this.openWebEngine = SystemWebEngine.new,
    this.newestVersion = _newestVersion,
    this.links,
    this.browserGate,
    this.files = const SystemFiles(),
    this.drops,
    this.notices,
    this.power,
    this.uptime = timeSinceBoot,
    this.newStopwatch = Stopwatch.new,
    this.now = clockTime,
    this.policy,
    this.computerLocks,
    this.openIdle = SystemIdle.ofThisSystem,
    this.endProgram = _endProgram,
    this.suspendsInBackground,
  });

  final Future<Vault> Function(BiometricPromptText prompt) openVault;
  final Future<void> Function() loadLibraries;

  /// Knows how the app ended the last time.
  final Future<StartRecord> Function() startRecord;

  /// Tries a part of the app on this device, see [DevicePart].
  final Future<void> Function(DevicePart part, Directory folder) tryPart;

  /// The system asks the program to end. Null listens to it.
  final Stream<void>? endSignals;

  /// Has the files that are [behind] take the steps of this version, before
  /// anything else opens them. The copy from before is still there, so this
  /// must not connect to anything, see [VaultSession.bringForward].
  final Future<void> Function(
    DeviceProfile profile,
    Set<String> behind,
    OpenDatabase open,
  )
  bringForward;
  final Future<ChatAccount> Function(
    DeviceProfile profile,
    OpenDatabase openDatabase,
    OpenSearchIndex openSearchIndex,
  )
  openAccount;

  /// The mail of the vault, or null where there is none.
  final Future<MailDesk?> Function(DeviceProfile profile, VaultSession session)
  openMail;
  final Future<File> Function() brightnessFile;

  /// Only where the system does not remember the icon itself.
  final Future<File> Function() launcherIconFile;
  final Future<bool> Function(Uri address) openLink;
  final Future<Uint8List?> Function() pickPicture;

  /// Called once for each time the vault is open.
  final AppPlayer Function() openPlayer;

  /// The same, for the pages on which one signs in to a service.
  final WebEngine Function() openWebEngine;

  /// Asks for the newest version of the app, after a press.
  final Future<String?> Function() newestVersion;

  /// Null listens to the system.
  final SystemLinks? links;
  final SystemFiles files;

  /// Null listens to the system.
  final FileDrops? drops;
  final SystemNotices? notices;

  /// Null listens to the system.
  final SystemPower? power;

  /// Null is the way of the system.
  final BrowserGate? browserGate;
  final Duration Function() uptime;

  /// Stands still while the computer sleeps, unlike [uptime].
  final Stopwatch Function() newStopwatch;
  final DateTime Function() now;

  /// Null takes the one that belongs to the profile of the vault.
  final LockPolicy? policy;

  /// Null uses what the system reports.
  final Stream<void>? computerLocks;
  final bool? suspendsInBackground;

  /// Tells how long mouse and keyboard rest. Null where nothing does. Called
  /// once for each time the vault is open.
  final SystemIdle? Function() openIdle;

  /// Ends the program without another question.
  final Future<void> Function() endProgram;

  static Future<void> _endProgram() =>
      ServicesBinding.instance.exitApplication(AppExitType.required);

  static Future<Vault> _openVault(BiometricPromptText prompt) async =>
      platformVault(
        await vaultDirectory(),
        prompt,
        known: knownSchema,
        copied: copiedBefore,
        marks: markedFiles,
      );

  static Future<StartRecord> _startRecord() async =>
      StartRecord((await vaultDirectory()).parent);

  static Future<bool> _openLink(Uri address) async {
    try {
      return await launchUrl(address, mode: LaunchMode.externalApplication);
    } on PlatformException {
      return false;
    }
  }

  static Future<String?> _newestVersion() => const NewerVersion().newest();

  static Future<Uint8List?> _pickPicture() async {
    final XFile? file;
    try {
      file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        // Otherwise iOS asks for access to all pictures.
        requestFullMetadata: false,
      );
    } on PlatformException {
      return null;
    }
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    // Phones hand over an unencrypted copy, computers the picture itself.
    if (Platform.isIOS || Platform.isAndroid) {
      await File(file.path).delete().then((_) {}, onError: (_) {});
    }
    return bytes;
  }

  /// Beside the vault, not in it.
  static Future<File> _brightnessFile() async =>
      File('${(await vaultDirectory()).parent.path}/brightness');

  static Future<File> _launcherIconFile() async =>
      File('${(await vaultDirectory()).parent.path}/icon');

  /// A device at work has no mail yet: the clock that says which days it may keep
  /// belongs to the account for chats.
  static Future<MailDesk?> _openMail(
    DeviceProfile profile,
    VaultSession session,
  ) async => profile is PersonalProfile
      ? VaultMailDesk.open(
          databases: _MailFiles(session),
          profile: profile,
          logos: LogoFinder(WebPictures(), drawnLogo),
          now: clockTime,
        )
      : null;

  static Future<void> _bringForward(
    DeviceProfile profile,
    Set<String> behind,
    OpenDatabase open,
  ) async {
    for (final name in behind) {
      final db = await open(name);
      await (matrixSchemas.containsKey(name)
          ? bringMatrixForward(name, db, profile)
          : bringMailForward(name, db));
    }
  }

  static Future<ChatAccount> _openAccount(
    DeviceProfile profile,
    OpenDatabase openDatabase,
    OpenSearchIndex openSearchIndex,
  ) => MatrixAccount.open(
    profile: profile,
    openDatabase: (name) => _openKnown(openDatabase, name),
    openSearchIndex: openSearchIndex,
    preparePicture: redrawnProfile,
    loadProfiles: loadBridgeProfiles,
    loadLibrary: loadEncryptionLibrary,
    uptime: timeSinceBoot,
  );
}

/// What this version of the app knows of the database file [name] of the vault.
/// Null for an index of the search, that of messages and those of mail: each is
/// made again when it is another one.
KnownSchema? knownSchema(String name) => name == VaultSession.mainDatabase
    // Its tables have had no number so far.
    ? const {schemaVersion: 0}
    : matrixSchemas[name] ?? mailSchema(name);

/// The files of the vault that are copied before those that are [behind] take
/// their steps. Chats and mail are apart: neither names anything in the files of
/// the other.
Set<String> copiedBefore(Set<String> behind, Set<String> all) => {
  ...matrixFamily(behind, all),
  ...mailFamily(behind, all),
};

/// The file of each of them that tells former versions to leave the vault alone
/// while there is a copy.
const markedFiles = {matrixMarked, mailMarked};

/// A file that [knownSchema] forgets would be opened although a newer version of
/// the app has written it.
Future<Database> _openKnown(OpenDatabase open, String name) {
  assert(knownSchema(name) != null, 'nothing is known of $name');
  return open(name);
}

/// The files of the vault in which mail is kept.
final class _MailFiles implements MailDatabases {
  const _MailFiles(this._session);

  final VaultSession _session;

  @override
  Future<Database> open(String name) => _openKnown(_session.openDatabase, name);

  @override
  int? freeSpace() => _session.freeSpace();

  @override
  Future<SearchIndex> openIndex(String name) => _session.openSearchIndex(name);

  @override
  Future<void> delete(String name) => _session.deleteDatabase(name);
}

/// The profiles of bridges that come with the app, all files of their folder.
Future<ProfileBook> loadBridgeProfiles() async {
  const folder = 'packages/app_bridges/profiles/';
  final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
  return ProfileBook.read({
    for (final path in assets.listAssets())
      if (path.startsWith(folder) &&
          path.endsWith('.json') &&
          !path.endsWith('.schema.json'))
        path.substring(folder.length): await rootBundle.loadString(path),
  });
}

final environmentProvider = Provider((_) => const AppEnvironment());

/// The name of this session in the user's list of devices. The server sees it,
/// so it says nothing about the computer but its system.
String deviceName([String? system]) {
  final name = switch (system ?? Platform.operatingSystem) {
    'macos' => 'macOS',
    'ios' => 'iOS',
    'linux' => 'Linux',
    'windows' => 'Windows',
    'android' => 'Android',
    final other => other,
  };
  return '${Brand.shortName}, $name';
}
