// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_vault/app_vault.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../browser/browser_trips.dart';
import '../browser/system_gate.dart';
import '../chats/bridge_bots.dart';
import '../chats/session_providers.dart';
import '../commands/shortcuts.dart';
import '../lock/unlock_controller.dart';
import '../media/avatar_store.dart';
import '../media/chosen_files.dart';
import '../media/file_drops.dart';
import '../media/recording.dart';
import '../media/system_files.dart';
import '../notices/notice_center.dart';
import '../notices/system_notices.dart';
import '../sign_in/browser_sign_in_controller.dart';
import '../workplace/kept_chats.dart';
import '../workplace/kept_notes.dart';
import 'appearance.dart';
import 'device_check.dart';
import 'environment.dart';
import 'former_drafts.dart';
import 'left_place.dart';
import 'local_store.dart';
import 'quiet.dart';
import 'start_record.dart';
import 'system_links.dart';
import 'system_power.dart';
import 'waiting_picture.dart';

/// Which part of the app can be on the screen now.
sealed class AppPhase {
  const AppPhase();
}

final class Starting extends AppPhase {
  const Starting();
}

/// Another running copy has the vault.
final class InUseElsewhere extends AppPhase {
  const InUseElsewhere();
}

/// The vault or the encryption could not be loaded. Nothing was changed.
final class StartFailed extends AppPhase {
  const StartFailed();
}

/// Nothing could be kept safe here, so nothing is asked for.
final class Unsafe extends AppPhase {
  const Unsafe(this.report, {this.isFull = false});

  /// Technical, to copy.
  final String report;

  /// Only writing failed. More room may help.
  final bool isFull;
}

/// There is no vault yet.
final class FirstStart extends AppPhase {
  const FirstStart();
}

final class Locked extends AppPhase {
  const Locked(this.ways, {this.wasOpen = false});

  final Set<Slot> ways;

  /// Whether the app was in front when it locked, or when it ended without
  /// being asked. Whoever locked it does not want to be let in again at once.
  final bool wasOpen;
}

/// The vault is open, but the app is in the background or comes back from
/// there. Nothing may be shown.
final class Covered extends AppPhase {
  const Covered();
}

/// The vault is open, but the messages in it could not be opened.
final class AccountNotOpened extends AppPhase {
  const AccountNotOpened(this.failure);

  final AccountFailure failure;
}

/// Everything decrypted hangs on [content]. It ends with this phase.
final class Unlocked extends AppPhase {
  const Unlocked(this.content);

  final ProviderContainer content;
}

/// What is known about an end of the app that nobody chose, until the person
/// has deleted it or the app ends.
final lastEndProvider = NotifierProvider<LastEndNotifier, LastEnd?>(
  LastEndNotifier.new,
);

final class LastEndNotifier extends Notifier<LastEnd?> {
  @override
  LastEnd? build() => null;

  void say(LastEnd? end) => state = end;
}

final appControllerProvider = NotifierProvider<AppController, AppPhase>(
  AppController.new,
);

/// Starts the app, opens and locks the vault, and makes sure that nothing
/// decrypted outlives the lock.
final class AppController extends Notifier<AppPhase> {
  Vault? _vault;
  VaultSession? _session;
  AutoLock? _autoLock;

  /// Null while it is not read.
  DeviceProfile? _profile;
  SystemLockEvents? _events;
  _Content? _content;
  Set<Slot> _ways = const {};

  /// Counts openings, so that one that was overtaken by a lock is dropped.
  int _opening = 0;

  /// Whether the computer locks or sleeps, for the whole life of the app. While
  /// a passphrase is checked there is no session yet that could listen.
  StreamSubscription<void>? _computerLocks;

  /// Null until the first start.
  StartRecord? _record;
  bool _hasLooked = false;
  StreamSubscription<void>? _endSignals;
  SystemLinks? _links;
  SystemPower? _power;
  FileDrops? _drops;
  BrowserTrips? _trips;
  SystemNotices? _notices;

  /// Whether the notices in the list of the system can only be from here.
  bool _ownsNotices = false;
  final _picture = WaitingPicture();
  final _files = WaitingFiles();
  late final _place = LeftPlace(ref.read(environmentProvider).uptime);
  final _lockSignals = StreamController<void>.broadcast(sync: true);
  int _signals = 0;

  /// The lock that is still running.
  Future<void> _locking = Future.value();

  @override
  AppPhase build() {
    ref.onDispose(() {
      unawaited(_computerLocks?.cancel());
      unawaited(_endSignals?.cancel());
      unawaited(_lockSignals.close());
      _picture.dispose();
      _files.dispose();
      _trips?.dispose();
    });
    return const Starting();
  }

  AppShortcuts get _shortcuts => ref.read(shortcutsProvider);

  Vault get vault => _vault!;

  /// Completes when the last lock has closed every file.
  @visibleForTesting
  Future<void> get closed => _locking;

  /// Whether the system can release a key by biometrics here.
  bool get offersDeviceUnlock => _vault?.deviceKeys != null;

  Future<void> start(BiometricPromptText prompt) async {
    final environment = ref.read(environmentProvider);
    state = const Starting();
    _computerLocks ??=
        (environment.computerLocks ??
                SystemLockEvents.signalsOf(Platform.operatingSystem))
            .listen((_) {
              _signals++;
              _lockSignals.add(null);
              // Without the signal the time limit still holds.
            }, onError: (_) {});
    // At once: it takes the click that has started the app.
    _notices ??= environment.notices ?? SystemNotices.ofThisSystem();
    await ref.read(appearanceProvider.notifier).restore();
    unawaited(_forgetCopies());
    Unsafe? trouble;
    try {
      final record = _record ??= await environment.startRecord();
      try {
        await record.claim();
      } on FileSystemException {
        // A full disk. The vault has a claim of its own.
      }
      onFault = record.note;
      if (!_hasLooked) {
        _hasLooked = true;
        final last = record.takeLast();
        if (last?.during != null) {
          // Trying it again could end the app again, so the person decides.
          state = Unsafe(last!.report);
          return;
        }
        ref.read(lastEndProvider.notifier).say(last);
      }
      // First, so that a broken build is noticed before there is a vault and
      // before anybody has typed something.
      trouble = await _tryDevice(record);
      if (trouble != null && !trouble.isFull) {
        _withdrawOld();
        reportEvent(AppEvent.startFailed);
        state = trouble;
        return;
      }
      await environment.loadLibraries();
      final vault = _vault ??= await environment.openVault(prompt);
      final isCreated = await vault.isCreated();
      record.opened(WidgetsBinding.instance.lifecycleState);
      _endSignals ??= (environment.endSignals ?? _signalsToEnd()).listen(
        (_) => unawaited(_endNow()),
      );
      _withdrawOld();
      if (isCreated) {
        _ways = await vault.waysIn();
        // A vault that is there may still open on a full disk.
        // After an end that nobody chose nothing opens by itself, only once: the
        // person would never see that it is said, and if opening is what ends
        // the app, it would end again and again.
        state = Locked(_ways, wasOpen: ref.read(lastEndProvider) != null);
      } else {
        state = trouble ?? const FirstStart();
      }
    } on VaultInUse {
      state = const InUseElsewhere();
    } catch (_) {
      _withdrawOld();
      reportEvent(AppEvent.startFailed);
      // Nothing else opens either where nothing can be written.
      state = trouble ?? const StartFailed();
    }
  }

  /// How long a part may take, twice. Something that hangs keeps nobody before
  /// an empty page. But this time also passes while a phone holds the app
  /// still, and then the answer comes right after the first of the two.
  static const _patience = Duration(seconds: 10);

  /// Null if everything works that the app needs to keep something safe.
  Future<Unsafe?> _tryDevice(StartRecord record) async {
    for (final part in DevicePart.values) {
      record.begin(part);
      try {
        final answer = ref
            .read(environmentProvider)
            .tryPart(part, record.tryFolder);
        await answer.timeout(
          _patience,
          onTimeout: () => answer.timeout(_patience),
        );
      } catch (error, stack) {
        record.note(error, stack);
        if (!part.isNeeded) continue;
        record.passed();
        return Unsafe(
          record.describeFailure(part, error, stack),
          isFull: error is SafetyNotTried,
        );
      }
    }
    record.passed();
    return null;
  }

  /// An end that somebody or the system has asked for. Windows and phones have
  /// other ways, which Flutter tells about.
  static Stream<void> _signalsToEnd() {
    if (!Platform.isLinux && !Platform.isMacOS) return const Stream.empty();
    // Lives as long as the program.
    // ignore: close_sinks
    final asked = StreamController<void>();
    final signals = [
      for (final signal in [
        ProcessSignal.sigterm,
        ProcessSignal.sigint,
        ProcessSignal.sighup,
      ])
        signal.watch().listen(asked.add),
    ];
    asked.onCancel = () async {
      for (final signal in signals) {
        await signal.cancel();
      }
    };
    return asked.stream;
  }

  Future<void> _endNow() async {
    await end().timeout(const Duration(seconds: 3), onTimeout: () {});
    exit(0);
  }

  /// Right before the program ends in order.
  Future<void> end() async {
    // First: closing may hang, and that end was asked for all the same.
    _record?.ended();
    await lock();
  }

  /// The app came to the front or left it.
  void showed(AppLifecycleState state) => _record?.show(state);

  /// What was opened elsewhere is not protected there. Nobody waits for this.
  Future<void> _forgetCopies() async {
    try {
      await ref.read(environmentProvider).files.forgetCopies();
    } catch (_) {
      // The next lock or start tries again.
    }
  }

  /// What a crash has left. Nothing may be there that the lock should hide.
  /// Only once it is clear that no other copy runs: some systems keep one list
  /// for both.
  void _withdrawOld() {
    _ownsNotices = true;
    unawaited(_notices?.withdrawAll());
  }

  /// Creates the vault and goes on into the app. Before this nothing of the
  /// set-up is stored anywhere. The vault never exists without its [profile].
  Future<void> create({
    required ConfirmedRecoveryKey recoveryKey,
    required String passphrase,
    required bool deviceSlot,
    DeviceProfile profile = const PersonalProfile(),
  }) async {
    await _open(() async {
      final session = await vault.create(
        recoveryKey: recoveryKey,
        passphrase: passphrase,
        deviceSlot: deviceSlot,
        fill: (main) => ProfileStore.write(main, profile),
      );
      _ways = {if (deviceSlot) Slot.device, Slot.passphrase, Slot.recovery};
      return session;
    });
  }

  /// Opens the vault with one of its ways, such as [Vault.unlockWithDevice].
  Future<void> unlock(Future<VaultSession> Function(Vault vault) open) async {
    // The files of the last session may still be closing.
    await _locking;
    await _open(() => open(vault));
  }

  /// Destroys the keys and every file of the vault.
  Future<void> erase() async {
    await _locking;
    await vault.erase();
    await _trips?.cancel();
    await ref.read(appearanceProvider.notifier).reset();
    state = const FirstStart();
  }

  /// From inside. What goes wrong is said on the lock screen, where erasing can
  /// be tried again.
  Future<void> _eraseDevice() async {
    await lock();
    if (state is Locked) await ref.read(unlockProvider.notifier).erase();
  }

  /// Everything that runs has the days from when it was opened. So it closes,
  /// and the next opening deletes what is too old before it shows anything.
  Future<void> _shortenDays(KeptDays days) async {
    final session = _session;
    if (session == null) return;
    await ProfileStore.shorten(
      await session.openDatabase(VaultSession.mainDatabase),
      days,
    );
    await lock();
  }

  /// Checking a passphrase takes seconds. Somebody may lock the computer or
  /// close its lid meanwhile, and must not find everything open afterwards.
  Future<void> _open(Future<VaultSession> Function() open) async {
    final environment = ref.read(environmentProvider);
    final signals = _signals;
    final since = environment.uptime();
    final awake = environment.newStopwatch()..start();
    final session = await open();
    final profile = await _profileIn(session);
    final policy = environment.policy ?? _policyFor(profile);
    final passed = environment.uptime() - since;
    if (signals != _signals ||
        passed - awake.elapsed > const Duration(seconds: 2) ||
        passed >= policy.limit) {
      state = Locked(_ways);
      return _locking = session.lock().then((_) {}, onError: (_) {});
    }
    _session = session;
    _profile = profile;
    _picture.unlock();
    _files.unlock();
    // What a program still held at the lock.
    unawaited(_forgetCopies());
    session.addUnfinishedWork(_finishWork);
    final autoLock = _autoLock = AutoLock(
      _Target(this, session),
      policy: policy,
      systemIdle: systemIdleTime(),
      now: environment.now,
      uptime: environment.uptime,
    );
    _events = SystemLockEvents(
      autoLock,
      computerLocks: _lockSignals.stream,
      suspendsInBackground: environment.suspendsInBackground,
    );
    final hidden = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden || AppLifecycleState.paused => true,
      _ => false,
    };
    if (hidden && _closesWhenLeft) {
      // Left while the vault was opening, so the event is already over.
      state = const Covered();
      return autoLock.background();
    }
    await _openContent();
  }

  /// Null if it cannot be read. Then the shorter time holds, and the account
  /// does not open, see [_openContent].
  static Future<DeviceProfile?> _profileIn(VaultSession session) async {
    try {
      return await ProfileStore.read(
        await session.openDatabase(VaultSession.mainDatabase),
      );
    } catch (_) {
      return null;
    }
  }

  static LockPolicy _policyFor(DeviceProfile? profile) => switch (profile) {
    PersonalProfile() => LockPolicy.personal,
    WorkplaceProfile() || null => LockPolicy.workplace,
  };

  bool get _closesWhenLeft => closesWhenLeft;

  /// Whether the system may end the app at any time once it is left, as on a
  /// phone.
  bool get closesWhenLeft =>
      ref.read(environmentProvider).suspendsInBackground ??
      (Platform.isAndroid || Platform.isIOS);

  /// Tries again after [AccountNotOpened].
  Future<void> openAgain() async {
    // A press that arrives together with the lock.
    if (!(_session?.isOpen ?? false)) return;
    state = const Covered();
    await _openContent();
  }

  Future<void> _openContent() async {
    final session = _session;
    final autoLock = _autoLock;
    if (session == null || autoLock == null || !session.isOpen) return;
    final opening = ++_opening;
    // The step that covers an app which is hidden again waits for this one.
    bool isOvertaken() =>
        opening != _opening || !session.isOpen || !autoLock.isForeground;
    final LocalStore store;
    final DeviceProfile profile;
    ChatAccount? opened;
    try {
      final database = await session.openDatabase(VaultSession.mainDatabase);
      // Before anything else: nothing may be stored that it forbids.
      profile = _profile ??= await ProfileStore.read(database);
      store = await LocalStore.open(database);
      // Locked again, the first ones hold.
      if (!isOvertaken()) await _shortcuts.open(database);
      opened = await ref
          .read(environmentProvider)
          .openAccount(profile, session.openDatabase, session.openSearchIndex);
      if (!isOvertaken()) {
        // First, so that no text of another account is moved.
        store.belongTo(opened.identity?.userId);
        await moveFormerDrafts(store, opened.moveDrafts);
        if (opened.keptChats case final kept?) {
          await forgetOthers(store, kept.chosen, kept.oldest);
        }
      }
    } catch (error) {
      // The drafts are where they were, and the next try goes on.
      await opened?.close();
      if (isOvertaken()) return;
      reportEvent(AppEvent.accountNotOpened);
      state = AccountNotOpened(
        error is AccountException ? error.failure : AccountFailure.startFailed,
      );
      return;
    }
    final account = opened;
    // Locked or sent to the background meanwhile.
    if (isOvertaken()) return account.close();
    _place.comeBack();
    final content = _content = _Content(
      account,
      store,
      profile: profile,
      shortcuts: _shortcuts,
      now: ref.read(environmentProvider).now,
      openLink: ref.read(environmentProvider).openLink,
      pickPicture: ref.read(environmentProvider).pickPicture,
      player: ref.read(environmentProvider).openPlayer(),
      links: _links ??= ref.read(environmentProvider).links ?? SystemLinks(),
      power: _power ??= ref.read(environmentProvider).power ?? SystemPower(),
      trips: _trips ??= _newTrips(),
      notices: _notices!,
      picture: _picture,
      systemFiles: ref.read(environmentProvider).files,
      drops: _drops ??= ref.read(environmentProvider).drops ?? FileDrops(),
      files: _files,
      place: _place,
      closesWhenLeft: _closesWhenLeft,
      eraseDevice: _eraseDevice,
      shortenDays: _shortenDays,
      forgetCopies: _forgetCopies,
    );
    // What the first frame shows is opened before it, as far as it is here.
    await content.preparePictures();
    // Whoever locked meanwhile has ended it already.
    if (isOvertaken()) return;
    state = Unlocked(content.container);
  }

  BrowserTrips _newTrips() {
    final environment = ref.read(environmentProvider);
    return BrowserTrips(
      environment.browserGate ??
          browserGateFor(Platform.operatingSystem, environment.openLink),
    );
  }

  /// The vault calls this before it closes its files. Together with everything
  /// else it has two seconds; what is unsent goes out after the next opening.
  Future<void> _finishWork() async {
    final content = _content;
    _content = null;
    await _shortcuts.written;
    await content?.close();
  }

  /// The person used the app.
  void used() => _autoLock?.used();

  /// At once: on request, or before the program ends. Completes when every
  /// file is closed, also if another lock has begun before.
  Future<void> lock() async {
    // An opening that is still running locks as soon as it is done.
    _signals++;
    await _autoLock?.lock();
    await _locking;
    if (!_ownsNotices) return;
    // Withdrawn already, but the program may end after this. A service that
    // does not answer keeps nobody waiting.
    await _notices?.withdrawAll().timeout(
      const Duration(seconds: 1),
      onTimeout: () {},
    );
  }

  /// Called before the vault begins to lock, so that the screen is empty even
  /// if closing takes long.
  void _onLock(Future<void> done) {
    _locking = done;
    final wasOpen = _autoLock?.isForeground ?? false;
    _autoLock = null;
    unawaited(_events?.dispose());
    _events = null;
    _session = null;
    _profile = null;
    _picture.lock();
    _files.lock();
    unawaited(_forgetCopies());
    _hide(Locked(_ways, wasOpen: wasOpen));
    // Last, when nothing is left that could still say where it was.
    _place.forget();
  }

  void _hide(AppPhase next) {
    _opening++;
    state = next;
    _shortcuts.close();
    // After the state, so that no widget looks at a container that has ended.
    _content?.end();
  }
}

/// Tells the interface before the vault itself locks, sleeps or wakes.
final class _Target implements LockTarget {
  _Target(this._controller, this._session);

  final AppController _controller;
  final VaultSession _session;

  @override
  bool get canLock => _session.canLock;

  @override
  Future<void> lock() {
    final done = Completer<void>();
    _controller._onLock(done.future);
    return _session.lock().whenComplete(done.complete);
  }

  @override
  Future<void> suspend() {
    _controller._hide(const Covered());
    _controller._place.leave();
    return _session.suspend();
  }

  @override
  Future<void> resume() async {
    await _session.resume();
    await _controller._openContent();
  }
}

/// What exists only while the vault is open and in the foreground.
final class _Content {
  _Content(
    this._account,
    this._store, {
    required this._player,
    required this._profile,
    required AppShortcuts shortcuts,
    required DateTime Function() now,
    required Future<bool> Function(Uri) openLink,
    required Future<Uint8List?> Function() pickPicture,
    required SystemLinks links,
    required SystemPower power,
    required BrowserTrips trips,
    required SystemNotices notices,
    required WaitingPicture picture,
    required SystemFiles systemFiles,
    required FileDrops drops,
    required WaitingFiles files,
    required LeftPlace place,
    required bool closesWhenLeft,
    required Future<void> Function() eraseDevice,
    required Future<void> Function(KeptDays days) shortenDays,
    required this._forgetCopies,
  }) : container = ProviderContainer(
         overrides: [
           accountProvider.overrideWithValue(_account),
           localStoreProvider.overrideWithValue(_store),
           deviceProfileProvider.overrideWithValue(_profile),
           shortcutsProvider.overrideWithValue(shortcuts),
           clockProvider.overrideWithValue(now),
           openLinkProvider.overrideWithValue(openLink),
           pickPictureProvider.overrideWithValue(pickPicture),
           playerProvider.overrideWithValue(_player),
           systemLinksProvider.overrideWithValue(links),
           systemPowerProvider.overrideWithValue(power),
           browserTripsProvider.overrideWithValue(trips),
           systemNoticesProvider.overrideWithValue(notices),
           waitingPictureProvider.overrideWithValue(picture),
           systemFilesProvider.overrideWithValue(systemFiles),
           fileDropsProvider.overrideWithValue(drops),
           waitingFilesProvider.overrideWithValue(files),
           leftPlaceProvider.overrideWithValue(place),
           closesWhenLeftProvider.overrideWithValue(closesWhenLeft),
           eraseDeviceProvider.overrideWithValue(eraseDevice),
           shortenDaysProvider.overrideWithValue(shortenDays),
         ],
       ) {
    if (_account.keptChats case final kept?) {
      _store.limit = (name, value) =>
          _isLeft ? null : keptPart(name, value, kept.chosen);
    }
    _belong();
    // Before anything in the container hears of it.
    _states = _account.states.listen((_) => _belong());
    // An answer from the browser counts whatever is on the screen.
    container.listen(browserSignInProvider, (_, _) {});
    // How chats look counts before the list is seen for the first time.
    container.listen(
      hidesBotsProvider,
      (_, hides) => _account.hidesBots = hides,
      fireImmediately: true,
    );
    // So does a chat that goes, on a workplace device.
    container.listen(chosenChatsProvider, (_, _) {});
    // Whoever looks away may go on writing on another device.
    _lifecycle = AppLifecycleListener(
      onInactive: () => _account.sharing?.hurry(),
    );
  }

  final ChatAccount _account;
  final LocalStore _store;
  final DeviceProfile _profile;
  final AppPlayer _player;

  /// Deletes what other programs were given to open.
  final Future<void> Function() _forgetCopies;
  late final StreamSubscription<void> _states;
  late final AppLifecycleListener _lifecycle;
  bool _wasLeft = false;
  bool _isOver = false;
  Future<void> _finishing = Future.value();
  Future<void> _cleaning = Future.value();

  /// The pictures of the chats at the top of the list. It ends soon, whatever
  /// happens.
  Future<void> preparePictures() async {
    if (_isLeft) return;
    await container.read(avatarStoreProvider).prepareFirst(_account.chats);
  }

  /// Without a parent: nothing in it can be kept by the rest of the app.
  final ProviderContainer container;

  /// Whether a workplace device has nobody to remember anything for. There the
  /// session does not wait for a new sign-in after it was ended elsewhere.
  bool get _isLeft =>
      _profile is WorkplaceProfile &&
      const {
        AccountState.ended,
        AccountState.signedOut,
      }.contains(_account.state);

  void _belong() {
    final wasEmpty = _store.namesWith('').isEmpty;
    _store.belongTo(_isLeft ? null : _account.identity?.userId);
    if (_isLeft && !_wasLeft) unawaited(_forgetCopies());
    _wasLeft = _isLeft;
    if (!_isLeft || wasEmpty) return;
    // One after the other. If it fails, the lock or the next start does it.
    _cleaning = _cleaning
        .then((_) => _store.settleForGood())
        .onError((_, _) {});
  }

  /// At once: nothing is shown or heard any more.
  void end() {
    if (_isOver) return;
    _isOver = true;
    // The microphone is off at once, and what was said is not lost.
    if (container.exists(recordingProvider)) {
      _finishing = container.read(recordingProvider.notifier).finish();
    }
    unawaited(_player.closeAll());
    _lifecycle.dispose();
    container.dispose();
  }

  Future<void> close() async {
    end();
    // A microphone that hangs does not hold back the lock.
    await _finishing
        .then((_) {}, onError: (_) {})
        .timeout(const Duration(seconds: 1), onTimeout: () {});
    await _cleaning;
    // What is typed is safe before anything can take long.
    await (_isLeft
        ? _store.settleForGood().onError((_, _) {})
        : _store.flush());
    // The account forgets the choice when it closes. What is written now may
    // stay until the next opening looks at it.
    if (!_isLeft) _store.limit = null;
    // A message that is being stored ends here, and then its draft can go.
    await _account.close();
    await _states.cancel();
    await _store.close();
    // It has begun first and has a limit of its own.
    await _player.closeAll();
  }
}
