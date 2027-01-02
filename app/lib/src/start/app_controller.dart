// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_player/app_player.dart';
import 'package:app_vault/app_vault.dart';
import 'package:app_web/app_web.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../about/newer_dialog.dart';
import '../browser/browser_trips.dart';
import '../browser/system_gate.dart';
import '../chats/bridge_bots.dart';
import '../chats/session_providers.dart';
import '../commands/shortcuts.dart';
import '../lock/unlock_controller.dart';
import '../mail/mail_providers.dart';
import '../media/avatar_store.dart';
import '../media/chosen_files.dart';
import '../media/ear_setting.dart';
import '../media/file_drops.dart';
import '../media/playing.dart';
import '../media/recording.dart';
import '../media/system_files.dart';
import '../notices/notice_center.dart';
import '../notices/system_notices.dart';
import '../protection/protection.dart';
import '../shared/device_help.dart';
import '../sharing/shared_shortcuts.dart';
import '../sign_in/browser_sign_in_controller.dart';
import '../web_sign_in/kept_page.dart';
import '../web_sign_in/web_engine.dart';
import '../workplace/kept_chats.dart';
import '../workplace/kept_notes.dart';
import 'appearance.dart';
import 'device_check.dart';
import 'environment.dart';
import 'former_drafts.dart';
import 'launcher_icon.dart';
import 'left_place.dart';
import 'local_store.dart';
import 'quiet.dart';
import 'quiet_time.dart';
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
  const StartFailed({this.canErase = false});

  /// The vault has no protection, so no lock screen leads to erasing it.
  final bool canErase;
}

/// A newer version of the app has written to the vault, and this one would not
/// understand all of it. Nothing was opened or changed.
final class WrittenByNewer extends AppPhase {
  const WrittenByNewer({this.canErase = false});

  /// As in [StartFailed].
  final bool canErase;
}

/// The files of the vault take the steps of a new version. Nothing can be used
/// meanwhile, and nothing connects.
final class BringingForward extends AppPhase {
  const BringingForward();
}

/// The app ended while they took them, and the copy from before could not be
/// put back. Nothing was opened.
final class CopyLeft extends AppPhase {
  const CopyLeft({required this.isDamaged, this.canErase = false});

  /// Neither the copy nor the vault can be read. Erasing is the only way on.
  final bool isDamaged;

  /// As in [StartFailed].
  final bool canErase;
}

/// They have not taken them, or the copy from before is still there. The vault
/// is open, but nothing in it can be used.
final class NotBroughtForward extends AppPhase {
  const NotBroughtForward(this.failure, {this.isProtected = true});

  final VaultNotForward failure;

  /// If not, there is nothing to lock.
  final bool isProtected;
}

/// The vault has no protection, and the app has ended several times in a row
/// without being asked. If opening is what ends it, nobody would ever see that
/// this is said above the chats. So it waits for a press.
final class EndedAgain extends AppPhase {
  const EndedAgain();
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
  const Locked(this.ways, {this.wasOpen = false, this.isInterrupted = false});

  final Set<Slot> ways;

  /// Whether the app was in front when it locked, or when it ended without
  /// being asked. Whoever locked it does not want to be let in again at once.
  final bool wasOpen;

  /// Whether the computer locked or slept while somebody tried to open the
  /// vault, or that took too long. Without a word the press would seem to do
  /// nothing. The same with a wrong secret: whoever comes to the computer
  /// afterwards does not learn whether it was the right one.
  final bool isInterrupted;
}

/// The vault has no protection, and the system does not hand out its key. Never
/// erased by itself: the device may only be locked.
final class KeyNotReleased extends AppPhase {
  const KeyNotReleased({this.eraseFailed = false});

  /// Somebody wanted to erase everything, and something is left.
  final bool eraseFailed;
}

/// Every database gets a new key. Nothing can be used meanwhile.
final class ChangingProtection extends AppPhase {
  const ChangingProtection({required this.isAdding, this.isCovered = false});

  final bool isAdding;

  /// The computer was locked or the app was left. Nothing is said until
  /// somebody is there again.
  final bool isCovered;
}

/// The vault is open again after a change, and this has to be read first.
final class ProtectionSaid extends AppPhase {
  const ProtectionSaid(this.news);

  final ProtectionNews news;
}

/// The vault is open, but the app is in the background or comes back from
/// there. Nothing may be shown.
final class Covered extends AppPhase {
  const Covered();
}

/// The vault is open, but the messages in it could not be opened.
final class AccountNotOpened extends AppPhase {
  const AccountNotOpened(this.failure, {this.isProtected = true});

  final AccountFailure failure;

  /// If not, there is nothing to lock.
  final bool isProtected;
}

/// Everything decrypted hangs on [content]. It ends with this phase.
final class Unlocked extends AppPhase {
  const Unlocked(this.content, {this.isProtected = true});

  final ProviderContainer content;

  /// If not, the app cannot be locked.
  final bool isProtected;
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

/// The same behind the lock, which has a container of its own.
final class _LastEndInside extends LastEndNotifier {
  _LastEndInside(this._first, this._outside);

  final LastEnd? _first;
  final LastEndNotifier _outside;

  @override
  LastEnd? build() => _first;

  @override
  void say(LastEnd? end) {
    super.say(end);
    _outside.say(end);
  }
}

/// A change of the protection that is running.
final class _Change {
  _Change({required this.isAdding});

  final bool isAdding;
  final _stop = Completer<void>();
  final _done = Completer<void>();

  /// Whether the session has closed. Before that the secret is checked, and
  /// what is wrong with it is said where it was typed.
  bool hasBegun = false;

  Future<void> get stopped => _stop.future;
  void stop() => _stop.isCompleted ? null : _stop.complete();

  Future<void> get done => _done.future;
  void end() => _done.complete();
}

/// Starts the app, opens and locks the vault, and makes sure that nothing
/// decrypted outlives the lock.
final class AppController extends Notifier<AppPhase> {
  Vault? _vault;
  VaultSession? _session;
  AutoLock? _autoLock;
  _Target? _target;
  _Change? _change;

  /// What a page has to say before the chats, and how to try it again.
  ProtectionNews? _said;
  Future<void> Function()? _again;

  /// The program ends, so whatever still opens closes again.
  bool _isEnding = false;

  /// Whoever has just taken the protection away is not asked to add it.
  bool _wasRemoved = false;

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

  SystemIdle? _idle;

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
  late final _quiet = QuietTime(ref.read(environmentProvider).uptime);
  late final _place = LeftPlace(ref.read(environmentProvider).uptime);
  late final _kept = KeptPage(
    uptime: ref.read(environmentProvider).uptime,
    now: ref.read(environmentProvider).now,
  );
  final _lockSignals = StreamController<void>.broadcast(sync: true);
  int _signals = 0;

  /// How many of them were no signal of the computer, but [lock].
  int _asked = 0;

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

  /// Whether a vault that is open now can be locked.
  @visibleForTesting
  bool get canLock => _session?.canLock ?? true;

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
              _coverChange();
              // Without the signal the time limit still holds.
            }, onError: (_) {});
    // At once: it takes the click that has started the app.
    _notices ??= environment.notices ?? SystemNotices.ofThisSystem();
    await ref.read(appearanceProvider.notifier).restore();
    unawaited(ref.read(launcherIconProvider).restore());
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
        await _enter();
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

  /// To the lock, or straight in where there is none.
  Future<void> _enter() async {
    _ways = await vault.waysIn();
    if (_ways.contains(Slot.open)) {
      if (!_mayOpen && (_record?.endsInARow ?? 0) >= _mostEnds) {
        state = const EndedAgain();
        return;
      }
      return _openWithoutProtection();
    }
    // A vault that is there may still open on a full disk.
    // After an end that nobody chose nothing opens by itself, only once: the
    // person would never see that it is said, and if opening is what ends
    // the app, it would end again and again.
    state = Locked(_ways, wasOpen: ref.read(lastEndProvider) != null);
  }

  /// After so many the next opening waits for a press.
  static const _mostEnds = 2;
  bool _mayOpen = false;

  /// After [EndedAgain].
  Future<void> openAnyway() {
    _mayOpen = true;
    return tryKeyAgain();
  }

  /// Nobody is asked. An end that nobody chose is said above the chats then.
  Future<void> _openWithoutProtection() async {
    try {
      await _open(vault.openWithoutProtection);
    } on SlotNotOpened catch (error) {
      reportEvent(AppEvent.startFailed);
      state = error.failure == SlotFailure.unavailable
          ? const KeyNotReleased()
          : const StartFailed(canErase: true);
    } on VaultInUse {
      rethrow;
    } on Exception {
      reportEvent(AppEvent.startFailed);
      state = const StartFailed(canErase: true);
    }
  }

  /// After [KeyNotReleased]. The device or its keyring may be open by now.
  Future<void> tryKeyAgain() async {
    state = const Starting();
    try {
      if (!await vault.isCreated()) {
        state = const FirstStart();
        return;
      }
      await _enter();
    } catch (_) {
      state = const StartFailed();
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
    _isEnding = true;
    // Not every system ends a program in a way that lets it do this itself.
    final forgotten = DeviceHelp.forgetSecret().timeout(
      const Duration(seconds: 1),
      onTimeout: () {},
    );
    await _closeToEnd();
    await forgotten;
  }

  Future<void> _closeToEnd() async {
    if (_change case final change?) {
      change.stop();
      // An end at any moment leaves a vault that opens.
      return change.done.timeout(const Duration(seconds: 2), onTimeout: () {});
    }
    if (_session?.canLock ?? true) return lock();
    await _close();
    await _withdraw();
  }

  /// Closes a vault that cannot be locked.
  Future<void> _close() async {
    if (_session case final session?) {
      _letGo();
      _locking = session.close().then((_) {}, onError: (_) {});
      _hide(const Covered());
      _place.forget();
    }
    await _locking;
  }

  /// The app came to the front or left it.
  void showed(AppLifecycleState state) {
    _record?.show(state);
    _quiet.showed(isInFront: state == AppLifecycleState.resumed);
    switch (state) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _coverChange();
      case AppLifecycleState.resumed:
        _uncoverChange();
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  /// Whether closing the window leaves the app running: on a Mac always, as
  /// people know it there, and on Linux while somebody hears of new messages
  /// that way. An app that would lock right after the last touch of its window
  /// only pretended to. Windows has no way back to the window yet.
  bool get goesOnWithoutWindow => switch (defaultTargetPlatform) {
    TargetPlatform.macOS => true,
    TargetPlatform.linux => switch (state) {
      Unlocked(:final content) =>
        (content.read(noticeCenterProvider)?.isHeard ?? false) && _staysOpen,
      _ => false,
    },
    _ => false,
  };

  /// Whether work in other programs keeps the vault open.
  bool get _staysOpen =>
      !(_autoLock?.canLock ?? true) ||
      (_autoLock?.policy.countsSystemUse ?? false) && _idle?.read() != null;

  /// The window is gone and the app goes on. What somebody sees or hears ends
  /// as if they had left: nobody could stop it.
  void windowClosed() {
    final content = switch (state) {
      Unlocked(:final content) => content,
      _ => null,
    };
    if (content == null) return;
    content.read(playerProvider).pauseAll();
    if (content.exists(recordingProvider)) {
      unawaited(content.read(recordingProvider.notifier).leaveAny());
    }
    if (defaultTargetPlatform == TargetPlatform.linux) {
      content.read(noticeCenterProvider)?.sayGoesOn();
    }
  }

  void _coverChange() {
    if (state case ChangingProtection(isCovered: false, :final isAdding)) {
      state = ChangingProtection(isAdding: isAdding, isCovered: true);
    }
  }

  void _uncoverChange() {
    if (state case ChangingProtection(isCovered: true, :final isAdding)) {
      state = ChangingProtection(isAdding: isAdding);
    }
  }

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

  /// Where the key of a vault without protection would lie. On Linux this may
  /// open the window of the keyring, so it is asked only when somebody wants
  /// such a vault.
  Future<KeyPlace> newKeyPlace() => vault.newKeyPlace();

  /// Creates a vault that opens by itself. [shown] is what the person has read.
  Future<void> createWithoutProtection(KeyPlace shown) => _open(() async {
    final session = await vault.createWithoutProtection(
      shown: shown,
      fill: (main) => ProfileStore.write(main, const PersonalProfile()),
    );
    _ways = {Slot.open};
    return session;
  });

  /// Gives the open vault a passphrase and a recovery key. It gets a new key,
  /// because the old one lay open.
  ///
  /// Throws if nothing has begun. Everything after that is said on a page of
  /// its own, see [ProtectionSaid].
  Future<void> addProtection({
    required ConfirmedRecoveryKey recoveryKey,
    required String passphrase,
    required bool deviceSlot,
  }) => _changeProtection(
    isAdding: true,
    change: (stop) => vault.addProtection(
      recoveryKey: recoveryKey,
      passphrase: passphrase,
      deviceSlot: deviceSlot,
      stop: stop,
    ),
    ways: {if (deviceSlot) Slot.device, Slot.passphrase, Slot.recovery},
    // The device may be what refused, and not every system says so. The
    // passphrase is enough.
    dropsDevice: (failure) =>
        deviceSlot &&
        const {
          ProtectionOutcome.keyRefused,
          ProtectionOutcome.failed,
        }.contains(failure),
    again: ({required withDevice}) => addProtection(
      recoveryKey: recoveryKey,
      passphrase: passphrase,
      deviceSlot: deviceSlot && withDevice,
    ),
  );

  /// Takes the protection away. Needs one of the two secrets, also while the
  /// vault is open. Throws like an unlocking if it is wrong.
  Future<void> removeProtection({
    required KeyPlace shown,
    String? passphrase,
    String? recoveryKey,
  }) => _changeProtection(
    isAdding: false,
    change: (stop) => vault.removeProtection(
      shown: shown,
      passphrase: passphrase,
      recoveryKey: recoveryKey,
      stop: stop,
    ),
    ways: const {Slot.open},
  );

  Future<void> _changeProtection({
    required bool isAdding,
    required Future<VaultSession> Function(Future<void> stop) change,
    required Set<Slot> ways,
    bool Function(ProtectionOutcome failure)? dropsDevice,
    Future<void> Function({required bool withDevice})? again,
  }) async {
    if (_change != null) return;
    final running = _change = _Change(isAdding: isAdding);
    // Whoever locks the computer wants everything closed. Adding goes on: the
    // key it replaces lies open anyway, and it locks as soon as it is done.
    final signals = isAdding
        ? null
        : _lockSignals.stream.listen((_) => running.stop());
    unawaited(DeviceHelp.stayAwake(on: true));
    try {
      await _open(() async {
        // In here, so that a lock from now on is not missed.
        final room = await vault.sizeToCopy();
        try {
          final session = await change(running.stopped);
          _ways = ways;
          _tell(
            ProtectionNews(
              isAdding ? ProtectionOutcome.added : ProtectionOutcome.removed,
              wasAdding: isAdding,
              hasRemains: vault.hasRemains,
            ),
          );
          return session;
        } on ProtectionNotChanged catch (error) {
          final outcome = ProtectionNews.outcomeOf(error.failure);
          final goesWithout = dropsDevice?.call(outcome) ?? false;
          if (error.failure != ProtectionFailure.unfinished) {
            _tell(
              ProtectionNews(
                outcome,
                wasAdding: isAdding,
                room: room,
                canRetry: again != null && error.session != null,
                goesWithoutDevice: goesWithout,
              ),
              again: again == null
                  ? null
                  : () => again(withDevice: !goesWithout),
            );
          }
          if (error.session case final session?) return session;
          rethrow;
        }
      });
    } catch (error) {
      // A phone may have put the vault to sleep right before it closed, and
      // then the closing was not noticed as the beginning.
      final isClosed = _session?.isClosed ?? false;
      if (!running.hasBegun && !isClosed) rethrow;
      if (isClosed) _letGo();
      await _enterAfter(error, isAdding: isAdding);
    } finally {
      _change = null;
      running.end();
      unawaited(DeviceHelp.stayAwake(on: false));
      await signals?.cancel();
    }
  }

  /// The change has left no open vault: it was locked, or the folders could not
  /// change places. Then the vault itself finishes that or takes it back.
  Future<void> _enterAfter(Object error, {required bool isAdding}) async {
    if (_isEnding) return;
    try {
      if (!await vault.isCreated()) throw StateError('the vault is gone');
      if (error case ProtectionNotChanged(failure: ProtectionFailure.stopped)) {
        state = Locked(_ways, wasOpen: true);
        return;
      }
      final isDone = await vault.isProtected() == isAdding;
      _tell(
        ProtectionNews(
          !isDone
              ? ProtectionOutcome.failed
              : isAdding
              ? ProtectionOutcome.added
              : ProtectionOutcome.removed,
          wasAdding: isAdding,
          hasRemains: isDone && vault.hasRemains,
        ),
      );
      await _enter();
    } catch (_) {
      ref.read(protectingProvider.notifier).end();
      reportEvent(AppEvent.startFailed);
      state = const StartFailed();
    }
  }

  void _tell(ProtectionNews news, {Future<void> Function()? again}) {
    _said = news;
    _again = news.canRetry ? again : null;
    if (news.outcome == ProtectionOutcome.removed) _wasRemoved = true;
    ref.read(protectingProvider.notifier).end();
  }

  /// The person has read [ProtectionSaid] and goes on to the chats.
  Future<void> readNews() async {
    _said = _again = null;
    await openAgain();
  }

  /// Once more with the same passphrase and key.
  Future<void> changeAgain() async {
    final again = _again;
    if (again == null) return readNews();
    try {
      await again();
    } catch (_) {
      // Nothing has begun: the page still says what was wrong before.
    }
  }

  /// Opens the vault with one of its ways, such as [Vault.unlockWithDevice].
  Future<void> unlock(Future<VaultSession> Function(Vault vault) open) async {
    // The files of the last session may still be closing.
    await _locking;
    await _open(() => open(vault), isUnlocking: true);
  }

  /// Destroys the keys and every file of the vault.
  Future<void> erase() async {
    await _locking;
    await vault.erase();
    await _trips?.cancel();
    await ref.read(appearanceProvider.notifier).reset();
    unawaited(ref.read(launcherIconProvider).reset());
    ref.read(protectingProvider.notifier).end();
    _said = _again = null;
    state = const FirstStart();
  }

  /// After [CopyLeft], where somebody has shown the right secret.
  Future<void> eraseDamaged() async {
    if (_ways.contains(Slot.open)) return eraseUnprotected();
    state = const Starting();
    try {
      await erase();
    } catch (_) {
      // There it can be tried again.
      state = Locked(_ways, wasOpen: true);
    }
  }

  /// Where there is no lock screen on which it could be tried again.
  Future<void> eraseUnprotected() async {
    await _close();
    state = const Starting();
    try {
      await erase();
    } catch (_) {
      state = const KeyNotReleased(eraseFailed: true);
    }
  }

  /// From inside. What goes wrong is said on the lock screen, where erasing can
  /// be tried again.
  Future<void> _eraseDevice() async {
    if (!(_session?.canLock ?? true)) return eraseUnprotected();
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
    if (session.canLock) return lock();
    // The vault refuses such a device without protection, so this cannot be.
    await _close();
    await tryKeyAgain();
  }

  /// Checking a passphrase takes seconds. Somebody may lock the computer or
  /// close its lid meanwhile, and must not find everything open afterwards.
  Future<void> _open(
    Future<VaultSession> Function() open, {
    bool isUnlocking = false,
  }) async {
    final environment = ref.read(environmentProvider);
    final signals = _signals;
    final asked = _asked;
    final since = environment.uptime();
    final awake = environment.newStopwatch()..start();
    bool isInterrupted(LockPolicy policy) {
      final passed = environment.uptime() - since;
      return signals != _signals ||
          passed - awake.elapsed > const Duration(seconds: 2) ||
          passed >= policy.limit;
    }

    // Whoever asked for the lock knows it.
    Locked locked() => Locked(
      _ways,
      wasOpen: _change != null,
      isInterrupted: isUnlocking && asked == _asked,
    );
    final VaultSession session;
    try {
      session = await open();
    } on SlotNotOpened catch (error) {
      final isWrong =
          error.failure == SlotFailure.rejected &&
          (error.slot == Slot.passphrase || error.slot == Slot.recovery);
      if (!isUnlocking ||
          !isWrong ||
          _isEnding ||
          !isInterrupted(environment.policy ?? _policyFor(null))) {
        rethrow;
      }
      state = locked();
      return;
    } on Exception catch (error) {
      if (error is! VaultIsNewer && error is! CopyNotPutBack) rethrow;
      if (_isEnding) return;
      // That the secret was right is nothing for whoever came meanwhile.
      if (isInterrupted(environment.policy ?? _policyFor(null)) &&
          !_ways.contains(Slot.open)) {
        state = locked();
        return;
      }
      reportEvent(AppEvent.startFailed);
      final canErase = _ways.contains(Slot.open);
      state = error is CopyNotPutBack
          ? CopyLeft(isDamaged: error.isDamaged, canErase: canErase)
          : WrittenByNewer(canErase: canErase);
      return;
    }
    final profile = await _profileIn(session);
    final policy = environment.policy ?? _policyFor(profile);
    if (_isEnding) {
      return _locking = session.close().then((_) {}, onError: (_) {});
    }
    // Without protection there is nothing to lock: it would open again by
    // itself.
    if (session.canLock && isInterrupted(policy)) {
      state = locked();
      return _locking = session.lock().then((_) {}, onError: (_) {});
    }
    // For the same reason: what watched over the vault before the change must
    // not close this one.
    if (_target != null) _letGo();
    _session = session;
    _profile = profile;
    _picture.unlock();
    _files.unlock();
    // What a program still held at the lock.
    unawaited(_forgetCopies());
    session.addUnfinishedWork(_finishWork);
    final autoLock = _autoLock = AutoLock(
      _target = _Target(this, session),
      policy: policy,
      systemIdle: (_idle = environment.openIdle())?.read,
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

  /// What a person has said after [NotBroughtForward]. Counts once.
  ({bool isAsked, bool withoutCopy}) _forward = _byItself;
  static const _byItself = (isAsked: false, withoutCopy: false);

  /// Tries again after [NotBroughtForward]. With [withoutCopy] the files take
  /// their steps without one, and nobody could take that back.
  Future<void> bringForwardAgain({bool withoutCopy = false}) {
    _forward = (isAsked: true, withoutCopy: withoutCopy);
    return openAgain();
  }

  /// False if this is not the time to go on: something is said then, or a lock
  /// or the way into the background was faster.
  Future<bool> _bringForward(
    VaultSession session,
    DeviceProfile profile,
    bool Function() isOvertaken,
  ) async {
    final (:isAsked, :withoutCopy) = _forward;
    _forward = _byItself;
    state = const BringingForward();
    // A phone that goes dark would lock in the middle.
    unawaited(DeviceHelp.stayAwake(on: true));
    try {
      await session.bringForward(
        (behind, open) =>
            ref.read(environmentProvider).bringForward(profile, behind, open),
        isAsked: isAsked,
        withoutCopy: withoutCopy,
      );
      return !isOvertaken();
    } on VaultNotForward catch (failure) {
      if (isOvertaken()) return false;
      reportEvent(AppEvent.startFailed);
      state = NotBroughtForward(failure, isProtected: session.isProtected);
      return false;
    } finally {
      unawaited(DeviceHelp.stayAwake(on: false));
    }
  }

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
    if (_said case final news?) {
      state = ProtectionSaid(news);
      return;
    }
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
      // Before anything that could connect: until this is done the vault hands
      // out no other file.
      if (session.needsForward &&
          (isOvertaken() ||
              !await _bringForward(session, profile, isOvertaken))) {
        return;
      }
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
      _kept.close();
      reportEvent(AppEvent.accountNotOpened);
      state = AccountNotOpened(
        error is AccountException ? error.failure : AccountFailure.startFailed,
        isProtected: session.isProtected,
      );
      return;
    }
    final account = opened;
    // Chats open also if the mail does not.
    MailDesk? mail;
    if (!isOvertaken()) {
      try {
        mail = await ref.read(environmentProvider).openMail(profile, session);
      } on Exception {
        reportEvent(AppEvent.mailNotOpened);
      }
    }
    // Locked or sent to the background meanwhile.
    if (isOvertaken()) {
      await mail?.close();
      return account.close();
    }
    mail?.tidyWhen(() => _quiet.isNow);
    _place.comeBack();
    _kept.comeBack(
      _reachesBridges(account.state) ? account.identity?.userId : null,
    );
    // Left for too long, and forgotten with the rest.
    if (!_place.isProtecting) ref.read(protectingProvider.notifier).end();
    if (_wasRemoved) store[LocalStore.protectLater] = 'yes';
    _wasRemoved = false;
    final content = _content = _Content(
      account,
      store,
      mail: mail,
      quiet: _quiet,
      profile: profile,
      shortcuts: _shortcuts,
      now: ref.read(environmentProvider).now,
      openLink: ref.read(environmentProvider).openLink,
      pickPicture: ref.read(environmentProvider).pickPicture,
      newestVersion: ref.read(environmentProvider).newestVersion,
      webEngine: ref.read(environmentProvider).openWebEngine(),
      // The screen is dark at the ear and nobody touches it. Without this a
      // long message would lock the app in the middle.
      player: ref.read(environmentProvider).openPlayer()..onUse = used,
      links: _links ??= ref.read(environmentProvider).links ?? SystemLinks(),
      power: _power ??= ref.read(environmentProvider).power ?? SystemPower(),
      trips: _trips ??= _newTrips(),
      notices: _notices!,
      picture: _picture,
      systemFiles: ref.read(environmentProvider).files,
      drops: _drops ??= ref.read(environmentProvider).drops ?? FileDrops(),
      files: _files,
      place: _place,
      kept: _kept,
      closesWhenLeft: _closesWhenLeft,
      goesOnWithoutWindow: () => goesOnWithoutWindow,
      eraseDevice: _eraseDevice,
      shortenDays: _shortenDays,
      forgetCopies: _forgetCopies,
      lastEnd: _LastEndInside(
        ref.read(lastEndProvider),
        ref.read(lastEndProvider.notifier),
      ),
      protection: ProtectionDoor(
        isProtected: session.isProtected,
        begin: beginProtection,
        newKeyPlace: newKeyPlace,
        remove: removeProtection,
      ),
      icon: ref.read(launcherIconProvider),
    );
    // What the first frame shows is opened before it, as far as it is here.
    await content.preparePictures();
    // Whoever locked meanwhile has ended it already.
    if (isOvertaken()) return;
    state = Unlocked(content.container, isProtected: session.isProtected);
  }

  /// To the pages that add the protection.
  void beginProtection() {
    if (_session?.isProtected ?? true) return;
    // Those pages have no bar to pause what plays.
    if (_content?.container case final content?
        when content.exists(playingProvider)) {
      content.read(playingProvider.notifier).pause();
    }
    _place.isProtecting = true;
    ref.read(protectingProvider.notifier).begin();
  }

  /// Back to the chats without it.
  void leaveProtection() {
    _place.isProtecting = false;
    ref.read(protectingProvider.notifier).end();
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
    if (_change case final change?
        when !change.hasBegun && (_session?.isClosed ?? false)) {
      // The secret was right, and from here on nothing can be used.
      change.hasBegun = true;
      // If the program ends now, nobody has read that it is still open. So the
      // reminder is there again, also for somebody who had sent it away.
      if (change.isAdding) _content?._store[LocalStore.protectLater] = null;
      final autoLock = _autoLock;
      _letGo();
      // Its target does nothing any more. This ends the timer.
      if (autoLock?.canLock ?? false) unawaited(autoLock!.lock());
      _hide(ChangingProtection(isAdding: change.isAdding));
    }
    final content = _content;
    _content = null;
    await _shortcuts.written;
    await content?.close();
  }

  /// The person used the app.
  void used() {
    _quiet.interrupt();
    _autoLock?.used();
    _uncoverChange();
  }

  /// At once: on request, or before the program ends. Completes when every
  /// file is closed, also if another lock has begun before. Does nothing where
  /// there is no protection.
  Future<void> lock() async {
    if (!(_session?.canLock ?? true)) return;
    // An opening that is still running locks as soon as it is done.
    _signals++;
    _asked++;
    await _autoLock?.lock();
    await _locking;
    await _withdraw();
  }

  Future<void> _withdraw() async {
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
    _letGo();
    _hide(Locked(_ways, wasOpen: wasOpen));
    // Last, when nothing is left that could still say where it was.
    _place.forget();
  }

  /// Nothing of the open vault is used from here on.
  void _letGo() {
    _target?.isOver = true;
    _target = null;
    _autoLock = null;
    unawaited(_events?.dispose());
    _events = null;
    _idle?.close();
    _idle = null;
    _session = null;
    _profile = null;
    _picture.lock();
    _files.lock();
    _kept.close();
    unawaited(_forgetCopies());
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

  /// The session belongs to somebody else now, and a timer may still run.
  bool isOver = false;

  @override
  bool get canLock => _session.canLock;

  @override
  Future<void> lock() {
    if (isOver) return Future.value();
    final done = Completer<void>();
    _controller._onLock(done.future);
    return _session.lock().whenComplete(done.complete);
  }

  @override
  Future<void> suspend() {
    if (isOver) return Future.value();
    // First, while there is still somebody who knows of it.
    _controller._kept.leave();
    _controller._hide(const Covered());
    _controller._place.leave();
    return _session.suspend();
  }

  @override
  Future<void> resume() async {
    if (isOver) return;
    await _session.resume();
    await _controller._openContent();
  }
}

/// Whether there is a session through which somebody can reach a bridge.
bool _reachesBridges(AccountState state) => switch (state) {
  AccountState.connecting ||
  AccountState.online ||
  AccountState.offline => true,
  AccountState.signedOut ||
  AccountState.passwordNeeded ||
  AccountState.ended => false,
};

/// What exists only while the vault is open and in the foreground.
final class _Content {
  _Content(
    this._account,
    this._store, {
    required this._mail,
    required QuietTime quiet,
    required this._player,
    required WebEngine webEngine,
    required this._profile,
    required AppShortcuts shortcuts,
    required DateTime Function() now,
    required Future<bool> Function(Uri) openLink,
    required Future<Uint8List?> Function() pickPicture,
    required Future<String?> Function() newestVersion,
    required SystemLinks links,
    required SystemPower power,
    required BrowserTrips trips,
    required SystemNotices notices,
    required WaitingPicture picture,
    required SystemFiles systemFiles,
    required FileDrops drops,
    required WaitingFiles files,
    required LeftPlace place,
    required KeptPage kept,
    required bool closesWhenLeft,
    required bool Function() goesOnWithoutWindow,
    required Future<void> Function() eraseDevice,
    required Future<void> Function(KeptDays days) shortenDays,
    required this._forgetCopies,
    required LastEndNotifier lastEnd,
    required ProtectionDoor protection,
    required LauncherIcon icon,
  }) : container = ProviderContainer(
         overrides: [
           accountProvider.overrideWithValue(_account),
           localStoreProvider.overrideWithValue(_store),
           mailDeskProvider.overrideWithValue(_mail),
           deviceProfileProvider.overrideWithValue(_profile),
           shortcutsProvider.overrideWithValue(shortcuts),
           clockProvider.overrideWithValue(now),
           openLinkProvider.overrideWithValue(openLink),
           pickPictureProvider.overrideWithValue(pickPicture),
           newestVersionProvider.overrideWithValue(newestVersion),
           playerProvider.overrideWithValue(_player),
           webEngineProvider.overrideWithValue(webEngine),
           systemLinksProvider.overrideWithValue(links),
           systemPowerProvider.overrideWithValue(power),
           browserTripsProvider.overrideWithValue(trips),
           systemNoticesProvider.overrideWithValue(notices),
           waitingPictureProvider.overrideWithValue(picture),
           systemFilesProvider.overrideWithValue(systemFiles),
           fileDropsProvider.overrideWithValue(drops),
           waitingFilesProvider.overrideWithValue(files),
           leftPlaceProvider.overrideWithValue(place),
           keptPageProvider.overrideWithValue(kept),
           closesWhenLeftProvider.overrideWithValue(closesWhenLeft),
           goesOnWithoutWindowProvider.overrideWithValue(goesOnWithoutWindow),
           eraseDeviceProvider.overrideWithValue(eraseDevice),
           shortenDaysProvider.overrideWithValue(shortenDays),
           lastEndProvider.overrideWith(() => lastEnd),
           protectionProvider.overrideWithValue(protection),
           launcherIconProvider.overrideWithValue(icon),
         ],
       ) {
    if (_account.keptChats case final kept?) {
      _store.limit = (name, value) =>
          _isLeft ? null : keptPart(name, value, kept.chosen);
    }
    _belong();
    // Before anything in the container hears of it.
    _states = _account.states.listen((state) {
      _belong();
      // Its page is nothing for whoever signs in next.
      if (!_reachesBridges(state)) kept.close();
    });
    // An answer from the browser counts whatever is on the screen.
    container.listen(browserSignInProvider, (_, _) {});
    // A message was sent or has come.
    container.listen(chatsProvider, (_, _) => quiet.interrupt());
    // How chats look counts before the list is seen for the first time.
    container.listen(
      hidesBotsProvider,
      (_, hides) => _account.hidesBots = hides,
      fireImmediately: true,
    );
    // Before anything plays.
    container.listen(
      listensAtEarProvider,
      (_, listens) => _player.listensAtEar = listens,
      fireImmediately: true,
    );
    // So does a chat that goes, on a workplace device.
    container.listen(chosenChatsProvider, (_, _) {});
    // Whoever looks away may go on writing on another device.
    _lifecycle = AppLifecycleListener(
      onInactive: () => _account.sharing?.hurry(),
      // A computer that slept, or a window that was behind others for long.
      onResume: () => unawaited(_mail?.refresh().onError((_, _) {})),
    );
    if (_profile is PersonalProfile) {
      _sharedShortcuts = SharedShortcuts(_account, shortcuts);
    }
  }

  final ChatAccount _account;
  final LocalStore _store;

  /// Of the vault, whoever is signed in for chats.
  final MailDesk? _mail;
  final DeviceProfile _profile;
  final AppPlayer _player;

  /// Deletes what other programs were given to open.
  final Future<void> Function() _forgetCopies;
  late final StreamSubscription<void> _states;
  late final AppLifecycleListener _lifecycle;
  SharedShortcuts? _sharedShortcuts;
  bool _wasLeft = false;
  bool _isOver = false;
  Future<void> _finishing = Future.value();
  Future<void> _cleaning = Future.value();

  /// The pictures of the chats at the top of the list. It ends soon, whatever
  /// happens.
  Future<void> preparePictures() async {
    if (_isLeft) return;
    await container
        .read(avatarStoreProvider)
        .prepareFirst(container.read(chatsProvider));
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
    _sharedShortcuts?.close();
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
    // Side by side: the vault gives both the same short time.
    await Future.wait([_account.close(), ?_mail?.close()]);
    await _states.cancel();
    await _store.close();
    // It has begun first and has a limit of its own.
    await _player.closeAll();
  }
}
