// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/src/app.dart';
import 'package:app/src/lanes/lane_choice.dart';
import 'package:app/src/lanes/lane_graph.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/media/file_drops.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app/src/start/device_check.dart';
import 'package:app/src/start/environment.dart';
import 'package:app/src/start/local_store.dart';
import 'package:app/src/start/start_record.dart';
import 'package:app/src/start/system_links.dart';
import 'package:app/src/start/system_power.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/mail_view.dart' show viewContent;
import 'package:app_matrix/pictures.dart' show isOpeningPicture;
import 'package:app_player/app_player.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'fake_account.dart';
import 'fake_browser.dart';
import 'fake_mail.dart';
import 'fake_notices.dart';
import 'fake_sound.dart';
import 'fake_system_files.dart';
import 'fake_web.dart';

const testPassphrase = 'four invented test words';

const phone = Size(390, 844);
const desktop = Size(1280, 800);
const macControls = Rect.fromLTRB(19, 19, 79, 33);

/// The whole app with a real vault in a temporary folder and an invented
/// account behind it.
final class AppTester {
  AppTester._(this.tester, this.root);

  /// Mails are read here and not in an isolate, which could still be at it when
  /// a test ends, unless it [readsMailsApart].
  static Future<AppTester> create(
    WidgetTester tester, {
    Directory? at,
    bool readsMailsApart = false,
  }) async {
    if (!readsMailsApart && otherMailReader == null) {
      otherMailReader = (raw, known) async => viewContent(raw, [...known]);
      addTearDown(() => otherMailReader = null);
    }
    final root = at ?? Directory.systemTemp.createTempSync('app-');
    final app = AppTester._(tester, root);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      if (app.container != null) await app.lock();
      // One picture after the other is opened, also across tests.
      await app.until(() => !isOpeningPicture);
      await tester.runAsync(() async {
        app.container?.dispose();
        await app.computerLocks.close();
        if (root.existsSync()) root.deleteSync(recursive: true);
      });
    });
    return app;
  }

  final WidgetTester tester;
  final Directory root;

  /// Null acts like Linux or an unsigned Mac build.
  TestDeviceKeys? deviceKeys;

  /// Where the key of a vault without protection lies.
  TestDeviceKeys openKeys = TestDeviceKeys();
  DateTime Function() now = DateTime.now;
  FakeAccount account = FakeAccount();

  /// Null is an app without mail.
  FakeMailDesk? mail;

  /// Instead of [mail], with the files of the vault.
  Future<MailDesk?> Function(VaultSession session)? openMail;

  /// Called for each opening of the vault with its files, before [account]
  /// takes its place behind the screens.
  Future<void> Function(
    DeviceProfile profile,
    Future<Database> Function(String name) open,
  )?
  withFiles;

  /// Called for each opening of the vault, because a closed account is gone.
  FakeAccount Function()? newAccount;

  /// What the account was told to be on, each time it was opened.
  final accountProfiles = <DeviceProfile>[];

  /// What every account finds again, see [FakeAccount.storedDrafts].
  final storedDrafts = <String, Map<String, Draft>>{};

  /// Null has the files of the vault take the real steps.
  Future<void> Function(
    DeviceProfile profile,
    Set<String> behind,
    Future<Database> Function(String name) open,
  )?
  bringForward;

  /// Opening the account waits for this.
  Future<void> Function()? beforeAccount;
  Object? vaultError;
  AccountFailure? accountError;

  /// Null finds everything in order. The real one has a test of its own.
  Future<void> Function(DevicePart part)? tryPart;

  /// Null writes into [root].
  StartRecord Function()? startRecord;
  // Closed at the end of the test.
  // ignore: close_sinks
  final computerLocks = StreamController<void>.broadcast();
  bool suspendsInBackground = false;

  /// What GitHub would say about the releases.
  Future<String?> Function() newestVersion = () async =>
      throw StateError('nobody has pressed');

  /// Instead of what was built with the app.
  AssetBundle? assets;

  /// Links given to the browser, and whether it takes them.
  final opened = <Uri>[];
  bool opens = true;

  /// The picture that somebody chooses, and links from other apps.
  Uint8List? picked;

  /// Instead of [picked], for a choice that takes its time.
  Future<Uint8List?>? picking;
  final links = SystemLinks.silent();
  final browser = FakeBrowser();
  final notices = FakeNotices();

  /// Shows the pages of services.
  final web = FakeWebEngine();

  /// Files from the system and to it.
  final files = FakeSystemFiles();
  final drops = FileDrops.silent();

  /// Nothing wanders in a test unless it says so: a screen that never rests
  /// cannot be waited for.
  final power = SystemPower.silent();

  /// Plays and records without a sound. Null is the real one, which has no
  /// system here.
  FakeSound? sound;

  /// Null is the real one.
  Duration Function()? uptime;
  DateTime Function()? clock;
  Stopwatch Function() newStopwatch = Stopwatch.new;

  /// Null is the one of the profile.
  LockPolicy? policy;

  /// How often the app has ended the program by itself.
  int endings = 0;

  /// How long nobody has touched the computer. Null is a system that does not
  /// say it.
  Duration? idle;

  ProviderContainer? container;

  /// What the runner says about the window. The default on a Mac has the
  /// system's three buttons in the corner, so every test runs around them.
  Map<String, Object?>? window = defaultTargetPlatform == TargetPlatform.macOS
      ? {
          'drag': true,
          'systemControls': [
            macControls.left,
            macControls.top,
          ].followedBy([macControls.right, macControls.bottom]).toList(),
        }
      : null;

  static final _journal = RegExp(r'-(wal|shm|journal)$');

  /// Every file and folder here, without what SQLite keeps beside a database.
  /// Null if something went while we looked.
  String? _names() {
    try {
      return ([
        for (final entry in root.listSync(recursive: true))
          if (!_journal.hasMatch(entry.path)) entry.path,
      ]..sort()).join('\n');
    } on FileSystemException {
      return null;
    }
  }

  /// The files and keys of [root] as they are now, for an app that starts after
  /// this one was ended in the middle of something. With [unlike] only if other
  /// files are there than those.
  ///
  /// Null while the vault itself is open, and if something was moved meanwhile:
  /// that would be no picture of any moment.
  ({Directory folder, TestDeviceKeys keys, String names})? snapshot({
    String? unlike,
  }) {
    final names = _names();
    if (names == null || names == unlike) return null;
    if (File('${vaultFolder.path}/app.db-wal').existsSync()) return null;
    final keys = openKeys.copy();
    final copy = Directory.systemTemp.createTempSync('app-ended-');
    try {
      for (final path in names.split('\n')) {
        final to = '${copy.path}${path.substring(root.path.length)}';
        if (FileSystemEntity.isDirectorySync(path)) {
          Directory(to).createSync(recursive: true);
        } else {
          File(to).parent.createSync(recursive: true);
          File(path).copySync(to);
        }
      }
      if (_names() == names) return (folder: copy, keys: keys, names: names);
    } on FileSystemException {
      // It was moved or deleted.
    }
    copy.deleteSync(recursive: true);
    return null;
  }

  static const _window = MethodChannel('app/window');
  final windowCalls = <MethodCall>[];

  /// The runner says something new about the window.
  Future<void> report(Map<String, Object?> state) async {
    window = {...?window, ...state};
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _window.name,
      _window.codec.encodeMethodCall(MethodCall('state', window)),
      null,
    );
    await settle();
  }

  AppController? get controller =>
      container?.read(appControllerProvider.notifier);
  AppPhase get phase => container!.read(appControllerProvider);

  Directory get vaultFolder => Directory('${root.path}/vault');

  /// The vault without the app, as the app would open it.
  Future<Vault> vaultAlone() => _vault();

  Future<Vault> _vault() => testVault(
    vaultFolder,
    deviceKeys: deviceKeys,
    openKeys: openKeys,
    now: () => now(),
    known: knownSchema,
    copied: copiedBefore,
    marks: markedFiles,
  );

  /// A vault that opens by itself, without the screens.
  Future<void> createOpenVault() async => tester.runAsync(() async {
    final vault = await _vault();
    final session = await vault.createWithoutProtection(
      shown: KeyPlace.system,
      fill: (main) => ProfileStore.write(main, const PersonalProfile()),
    );
    await session.close();
    await vault.release();
  });

  /// As if a newer version of the app had worked in the vault, which is open
  /// and can be locked or not. Returns what its files hold.
  Future<Map<String, List<int>>> useWithNewerApp({
    String file = 'mail',
  }) async => (await tester.runAsync(() async {
    final vault = await _vault();
    final session = await (await vault.isProtected()
        ? vault.unlockWithPassphrase(testPassphrase)
        : vault.openWithoutProtection());
    final db = await session.openDatabase(file);
    await db.execute('PRAGMA user_version = 9999');
    await session.close();
    await vault.release();
    return databases();
  }))!;

  /// What the files of the vault hold, without its keys.
  Map<String, List<int>> databases() => {
    for (final file in vaultFolder.listSync().whereType<File>())
      if (!file.path.endsWith('.slot') && !file.path.contains('attempts'))
        file.path: file.readAsBytesSync(),
  };

  /// Creates a vault without the screens and returns its recovery key.
  /// Without [fill] it is like one that was used before there were profiles.
  Future<String> createVault({
    bool deviceSlot = false,
    Future<void> Function(Database main)? fill,
  }) async => (await tester.runAsync(() async {
    final vault = await _vault();
    final key = vault.newRecoveryKey();
    final session = await vault.create(
      recoveryKey: key.confirm(key.text)!,
      passphrase: testPassphrase,
      deviceSlot: deviceSlot,
      fill: fill ?? LocalStore.open,
    );
    await session.lock();
    await vault.release();
    return key.text;
  }))!;

  Future<void> start({
    Locale locale = const Locale('en'),
    Size size = desktop,
    double textScale = 1,
    Brightness brightness = Brightness.light,
    double pixelRatio = 2,
    // What the system covers at the edges of a phone.
    EdgeInsets safe = EdgeInsets.zero,
    AppEnvironment? environment,
    // Without it the test itself waits for the first page.
    bool waits = true,
  }) async {
    final covered = FakeViewPadding(
      top: safe.top * pixelRatio,
      bottom: safe.bottom * pixelRatio,
    );
    tester.view
      ..devicePixelRatio = pixelRatio
      ..physicalSize = size * pixelRatio
      ..padding = covered
      ..viewPadding = covered;
    tester.platformDispatcher
      ..textScaleFactorTestValue = textScale
      ..platformBrightnessTestValue = brightness;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_window, (
      call,
    ) async {
      windowCalls.add(call);
      return call.method == 'state' ? window : null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _window,
        null,
      ),
    );
    container = ProviderContainer(
      overrides: [
        environmentProvider.overrideWithValue(
          environment ??
              AppEnvironment(
                loadLibraries: () async {},
                startRecord: () async =>
                    startRecord?.call() ?? StartRecord(root),
                tryPart: (part, _) async => await tryPart?.call(part),
                endSignals: const Stream.empty(),
                openVault: (_) async =>
                    vaultError == null ? _vault() : throw vaultError!,
                bringForward: (profile, behind, open) =>
                    (bringForward ?? const AppEnvironment().bringForward)(
                      profile,
                      behind,
                      open,
                    ),
                openAccount: (profile, open, _) async {
                  accountProfiles.add(profile);
                  await withFiles?.call(profile, open);
                  await beforeAccount?.call();
                  if (accountError case final failure?) {
                    throw AccountException(failure);
                  }
                  final next = newAccount?.call() ?? account;
                  return account = next
                    ..storedDrafts = (storedDrafts..addAll(next.storedDrafts));
                },
                openMail: (_, session) async =>
                    openMail == null ? mail : await openMail!(session),
                brightnessFile: () async => File('${root.path}/brightness'),
                launcherIconFile: () async => File('${root.path}/icon'),
                newestVersion: () => newestVersion(),
                openLink: (address) async {
                  opened.add(address);
                  return opens;
                },
                pickPicture: () async => await picking ?? picked,
                links: links,
                browserGate: browser,
                notices: notices,
                files: files,
                drops: drops,
                power: power,
                openPlayer: sound?.open ?? AppPlayer.new,
                openWebEngine: () => web,
                uptime: () => (uptime ?? timeSinceBoot)(),
                now: () => (clock ?? DateTime.now)(),
                newStopwatch: newStopwatch,
                policy: policy,
                computerLocks: computerLocks.stream,
                openIdle: () => _Idle(this),
                endProgram: () async => endings++,
                suspendsInBackground: suspendsInBackground,
              ),
        ),
      ],
    );
    await _show(App(locale: locale));
    if (waits) await until(() => phase is! Starting);
  }

  Future<void> _show(Widget child) => tester.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: UncontrolledProviderScope(
        container: container!,
        child: DefaultTextStyle(
          // Without a font of its own, a text in a test is drawn as boxes.
          style: drawsLetters ? _pictureStyle : const TextStyle(),
          child: DefaultAssetBundle(bundle: assets ?? rootBundle, child: child),
        ),
      ),
    ),
  );

  /// Shows [screen] alone and from right to left, after [start]. No language
  /// of the app is written that way yet.
  Future<void> showMirrored(Widget screen) =>
      showAlone(screen, direction: TextDirection.rtl);

  /// The same in a direction and language of its own, for a screen that nothing
  /// in the app opens yet.
  Future<void> showAlone(
    Widget screen, {
    TextDirection direction = TextDirection.ltr,
    Locale? locale,
  }) async {
    await _show(
      WidgetsApp(
        color: AppColors.light.accent,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        debugShowCheckedModeBanner: false,
        builder: (_, _) => Directionality(
          textDirection: direction,
          child: AppTheme(
            // The window has it in the app.
            child: Builder(
              builder: (context) => ColoredBox(
                color: AppTheme.of(context).colors.window,
                child: Overlay.wrap(child: screen),
              ),
            ),
          ),
        ),
      ),
    );
    await settle();
  }

  /// Lets files and the vault work until [condition] holds, then settles.
  Future<void> until(bool Function() condition) async {
    for (var i = 0; !condition(); i++) {
      if (i > 500) fail('waited too long');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
    await settle();
  }

  /// Lets pictures be read and opened, which happens outside of the time of a
  /// test, however long the computer takes for one. Between reading a file and
  /// opening it nothing tells that more will come, so say with [until] what has
  /// to be there afterwards.
  Future<void> pictures({bool Function()? until}) async {
    for (var i = 0; i < 12 || isOpeningPicture; i++) {
      if (i > 2000) fail('a picture is never opened');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    until == null ? await settle() : await this.until(until);
  }

  /// A few frames: longer than every animation, but a spinner never ends.
  Future<void> settle() async {
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The keyboard of a phone, which a test never opens by itself. Null is as
  /// high as that of an iPhone.
  Future<void> keyboard([double? height]) async {
    if (!isTouchPlatform) return;
    tester.view.viewInsets = FakeViewPadding(bottom: (height ?? 291) * 2);
    await settle();
  }

  /// Until the chats are there: straight from the first start the landscape
  /// stands alone for a moment on a phone.
  Future<void> arrive() async {
    await settle();
    await settle();
    await settle();
  }

  /// Both pages of a new passphrase.
  /// The three groups of [key] that the page asks for.
  Future<void> typeGroups(String key) async {
    final field = tester.widget<AppKeyField>(find.byType(AppKeyField));
    final groups = key.split('-');
    await tester.enterText(
      find.byType(EditableText),
      [for (final place in field.places!) groups[place]].join('-'),
    );
  }

  Future<void> choosePassphrase([String passphrase = testPassphrase]) async {
    final next = AppLocalizations.of(tester.element(find.byType(AppSheet)))
        .next;
    for (var i = 0; i < 2; i++) {
      await tester.enterText(find.byType(EditableText), passphrase);
      await press(next);
    }
  }

  Future<void> unlock() async {
    // With a device that knows its owner the field comes after a press.
    if (find.byType(EditableText).evaluate().isEmpty) {
      await press('Use the passphrase');
    }
    await tester.enterText(find.byType(EditableText), testPassphrase);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await until(() => phase is Unlocked || phase is AccountNotOpened);
    if (phase case Unlocked(:final content) when hasGraph) {
      content.read(laneTabsProvider.notifier).set(isOn: hasLaneTabs);
      content.read(laneGraphProvider.notifier).set(isOn: true);
      await tester.pump();
    }
  }

  /// Whether the lanes of a person and of addresses have tabs, see
  /// [laneTabsProvider].
  bool hasLaneTabs = false;

  /// Whether the lines of a person are there, see [laneGraphProvider]. Tabs have
  /// none without them.
  late bool hasGraph = hasLaneTabs;

  /// Locks and waits until every file is closed.
  Future<void> lock() async {
    var isClosed = false;
    // Without protection only the end of the program closes the files.
    unawaited(controller!.canLock ? controller!.lock() : controller!.end());
    unawaited(controller!.closed.whenComplete(() => isClosed = true));
    await until(() => isClosed);
  }

  /// The button of a sheet lies above its text. Where that has to be read
  /// first, the button is at its end.
  Future<void> _reach(Finder finder) async {
    final target = finder.evaluate().firstOrNull;
    if (target == null ||
        target.findAncestorWidgetOfExactType<AppSheet>() == null ||
        Scrollable.maybeOf(target) != null ||
        !tester
            .widgetList<AppSheet>(find.byType(AppSheet))
            .last
            .pages
            .last
            .isReadFirst) {
      return;
    }
    for (final sheet in tester.stateList<ScrollableState>(
      find.descendant(
        of: find.byType(AppSheet),
        matching: find.byType(Scrollable),
      ),
    )) {
      if (sheet.widget.axis == Axis.vertical &&
          sheet.context.findAncestorWidgetOfExactType<EditableText>() == null) {
        sheet.position.jumpTo(sheet.position.maxScrollExtent);
      }
    }
    await tester.pump();
  }

  Future<void> tap(Finder finder) async {
    await _reach(finder);
    await tester.ensureVisible(finder);
    // Where the last frame has drawn it.
    await tester.pump();
    await tester.tap(finder);
    await settle();
  }

  /// What the button for the ways of a person says, such as "Only Mail".
  String get saidOfWays =>
      tester.widget<AppWayFoldButton>(find.byType(AppWayFoldButton)).hint;

  /// Runs a command that has no button here.
  Future<void> run(AppAction action) async {
    ActionScope.registryOf(tester.element(find.byType(AppSplit))).run(action);
    await settle();
  }

  Future<void> press(String label) =>
      tap(find.widgetWithText(AppButton, label));

  /// By hand, letter by letter. [WidgetTester.enterText] is like pasting.
  Future<void> type(Finder field, String text) async {
    for (var i = 1; i <= text.length; i++) {
      await tester.enterText(field, text.substring(0, i));
    }
  }

  /// Chooses [provider] on the first page of the sign-in, in English.
  Future<void> useProvider(String provider) async {
    await tap(find.bySemanticsLabel(RegExp(r'^Provider .*, change$')));
    await tester.enterText(find.byType(EditableText), provider);
    await press('Use this one');
  }

  /// To the user name and the password at [provider], or to its page.
  Future<void> signInAt(String provider) async {
    await useProvider(provider);
    await press('I have one');
  }

  final _boundary = GlobalKey();

  /// Writes what is on the screen to the folder in PICTURES, for looking at.
  /// [isCut] says that a scrolled edge cuts through something to press.
  Future<void> picture(String name, {bool isCut = false, String? into}) async {
    // A finger needs room on every screen.
    if (isTouchPlatform && !isCut) {
      await expectLater(
        tester,
        meetsGuideline(iOSTapTargetGuideline),
        reason: name,
      );
    }
    final folder = into ?? Platform.environment['PICTURES'];
    if (folder == null) return;
    final boundary =
        _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    void repaint(RenderObject object) {
      object
        ..markNeedsPaint()
        ..visitChildren(repaint);
      // Fields do not take the font from around them.
      if (object is RenderEditable) {
        object.text = TextSpan(style: _pictureStyle, children: [?object.text]);
      }
    }

    // Tests also draw shadows as lines, and check that at the end.
    debugDisableShadows = false;
    repaint(boundary);
    await tester.pump();
    // The letters are narrower now. A field that had to be moved to show its end
    // would still be moved, and cut the beginning of a text that fits.
    void straighten(RenderObject object) {
      if (object case RenderEditable(offset: final ScrollPosition position)
          when position.pixels > position.maxScrollExtent) {
        position.jumpTo(position.maxScrollExtent);
      }
      object.visitChildren(straighten);
    }

    straighten(boundary);
    await tester.pump();
    debugDisableShadows = true;
    await tester.runAsync(() async {
      final image = await boundary.toImage(
        pixelRatio: tester.view.devicePixelRatio,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$folder/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  }
}

/// Whether texts are written with the font for pictures.
bool drawsLetters = Platform.environment['PICTURES'] != null;

/// Real letters for [AppTester.picture]; tests otherwise draw boxes.
Future<void> loadPictureFont() async {
  for (final (variable, family) in [
    ('PICTURE_FONT', _pictureFont),
    // For keys to compare, see AppKeySheet.
    ('PICTURE_KEY_FONT', _keyFont),
    ('PICTURE_EMOJI_FONT', _emojiFont),
  ]) {
    if (Platform.environment[variable] case final path?) {
      await _loadFont(path, family);
    }
  }
}

/// The free fonts of the gallery. Two are in this repository, the one for keys
/// comes with every copy of Flutter.
Future<void> loadGalleryFonts() async {
  drawsLetters = true;
  for (final (path, families) in [
    // The second name is the one of the boxes. Fields ask for it.
    ('../tool/fonts/Inter.ttf', [_pictureFont, 'FlutterTest']),
    ('../tool/fonts/Emoji.ttf', [_emojiFont]),
    (
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/dart-sdk/bin/resources/devtools/assets/fonts/'
          'Roboto_Mono/RobotoMono-Regular.ttf',
      [_keyFont],
    ),
  ]) {
    for (final family in families) {
      await _loadFont(path, family, withoutSigns: family != _emojiFont);
    }
  }
}

Future<void> _loadFont(
  String path,
  String family, {
  bool withoutSigns = false,
}) async {
  final bytes = File(path).readAsBytesSync();
  // Inter has a black heart and a black sun, and would draw them instead of the
  // emoji. A row of its list of letters is: from, to, and which drawing.
  for (final sign in withoutSigns ? const [0x2764, 0x2600] : const <int>[]) {
    final row = [0, 0, sign >> 8, sign & 0xFF];
    for (var i = 0; i < bytes.length - 12; i += 4) {
      if (listEquals(bytes.sublist(i, i + 8), [...row, ...row])) {
        bytes.fillRange(i + 8, i + 12, 0);
      }
    }
  }
  await (FontLoader(
    family,
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

const _pictureFont = 'picture';
const _keyFont = 'Menlo';
const _emojiFont = 'picture emoji';
const _pictureStyle = TextStyle(
  fontFamily: _pictureFont,
  fontFamilyFallback: [_emojiFont],
);

final class _Idle implements SystemIdle {
  _Idle(this._app);

  final AppTester _app;

  @override
  Duration? read() => _app.idle;

  @override
  void close() {}
}
