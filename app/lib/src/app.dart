// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_vault/app_vault.dart' show BiometricPromptText;
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/generated/app_localizations.dart';
import 'brand.g.dart';
import 'chats/session_providers.dart';
import 'commands/shortcuts.dart';
import 'home/home_screen.dart';
import 'home/own_bubbles.dart';
import 'lock/lock_screen.dart';
import 'protection/protection.dart';
import 'protection/protection_screens.dart';
import 'setup/setup_screen.dart';
import 'start/app_controller.dart';
import 'start/appearance.dart';
import 'start/environment.dart';
import 'start/forward_screens.dart';
import 'start/start_screens.dart';
import 'window/app_menu.dart';
import 'window/window_channel.dart';
import 'window/window_frame.dart';

/// Root of the interface: theme, keyboard, and the phase that is shown.
class App extends ConsumerStatefulWidget {
  const App({super.key, this.locale});

  /// Null follows the system.
  final Locale? locale;

  @override
  ConsumerState<App> createState() => _AppState();
}

class _AppState extends ConsumerState<App> {
  final _registry = ActionRegistry();
  late final AppLifecycleListener _lifecycle;

  AppController get _controller => ref.read(appControllerProvider.notifier);

  late final AppShortcuts _shortcuts = ref.read(shortcutsProvider);

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onExitRequested: () async {
        // On Linux this asks for the end of the window. The others ask only
        // when the program is to end.
        if (defaultTargetPlatform == TargetPlatform.linux &&
            _controller.goesOnWithoutWindow) {
          await WindowChannel.hide();
          return AppExitResponse.cancel;
        }
        // Closes the files and stores what is unfinished.
        await _controller.end();
        return AppExitResponse.exit;
      },
      onStateChange: (state) => _controller.showed(state),
    );
    HardwareKeyboard.instance.addHandler(_onKey);
    SemanticsBinding.instance.addSemanticsActionListener(_onScreenReader);
  }

  @override
  void dispose() {
    SemanticsBinding.instance.removeSemanticsActionListener(_onScreenReader);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle.dispose();
    super.dispose();
  }

  /// Closed while the app goes on.
  bool _isWindowClosed = false;

  void _onClosed() {
    _isWindowClosed = true;
    _controller.windowClosed();
  }

  void _quit() => unawaited(
    _controller.end().whenComplete(ref.read(environmentProvider).endProgram),
  );

  bool _onKey(KeyEvent event) {
    _controller.used();
    _shortcuts.onKey(event);
    return false;
  }

  void _onScreenReader(SemanticsActionEvent _) => _controller.used();

  /// A keyboard on the screen sends no keys.
  bool _onTyped(AppTextTyped _) {
    _controller.used();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(appControllerProvider, (previous, _) {
      if (previous is! Unlocked) return;
      // Locked, it has nothing to tell, and on Linux nobody would know that it
      // is still there. A Mac shows it in the Dock.
      if (_isWindowClosed && defaultTargetPlatform == TargetPlatform.linux) {
        _quit();
      }
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
      // A window that is hidden, as while the computer locks, draws no frames
      // by itself and would keep its texts. One that is being drawn has not
      // built its widgets yet.
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.idle) {
        scheduler.scheduleWarmUpFrame();
      }
    });
    final isUnlocked = ref.watch(
      appControllerProvider.select((p) => p is Unlocked),
    );
    return WidgetsApp(
      title: Brand.name,
      color: AppColors.light.accent,
      locale: widget.locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      debugShowCheckedModeBanner: false,
      builder: (context, _) => AppTheme(
        settings: ref.watch(appearanceProvider),
        child: ListenableBuilder(
          listenable: _shortcuts,
          builder: (context, child) => ActionScope(
            registry: _registry,
            keymap: _shortcuts.keymap,
            enabled: isUnlocked && !_shortcuts.isRecording,
            child: child!,
          ),
          child: Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (_) => _controller.used(),
            onPointerMove: (_) => _controller.used(),
            onPointerHover: (_) => _controller.used(),
            onPointerSignal: (_) => _controller.used(),
            // Two fingers on a trackpad.
            onPointerPanZoomStart: (_) => _controller.used(),
            onPointerPanZoomUpdate: (_) => _controller.used(),
            child: NotificationListener(
              onNotification: _onTyped,
              child: WindowFrame(
                onClosed: _onClosed,
                onOpened: () => _isWindowClosed = false,
                onQuit: _quit,
                child: AppMenu(
                  isUnlocked: isUnlocked,
                  shortcuts: _shortcuts,
                  child: const _Phases(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Phases extends ConsumerStatefulWidget {
  const _Phases();

  @override
  ConsumerState<_Phases> createState() => _PhasesState();
}

class _PhasesState extends ConsumerState<_Phases> {
  bool _hasStarted = false;

  void _start() {
    final texts = AppLocalizations.of(context);
    unawaited(
      ref
          .read(appControllerProvider.notifier)
          .start(
            BiometricPromptText(
              title: texts.promptTitle(Brand.shortName),
              subtitle: texts.lockText,
              cancel: texts.lockUsePassphrase,
            ),
          ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_hasStarted) return;
    _hasStarted = true;
    // A provider may not change while widgets are built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  void _toggleBrightness() => ref
      .read(appearanceProvider.notifier)
      .toggle(MediaQuery.platformBrightnessOf(context));

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(appControllerProvider);
    final controller = ref.read(appControllerProvider.notifier);
    final isProtecting = ref.watch(protectingProvider);
    return AppActions(
      handlers: {
        AppAction.lock: phase is Unlocked && !phase.isProtected
            ? null
            : () => unawaited(controller.lock()),
        AppAction.protect:
            phase is Unlocked && !phase.isProtected && !isProtecting
            ? controller.beginProtection
            : null,
        AppAction.toggleBrightness: _toggleBrightness,
      },
      // The place stays in every phase, so that nothing jumps between them. It
      // knows only shapes.
      child: AppPlace(
        // A new key for every phase: dialogs, focus, scroll positions and every
        // word on the sheet end with it.
        child: switch (phase) {
          Starting() || Covered() || ChangingProtection(isCovered: true) =>
            // Also what the system of a phone has shown just before.
            const AppPlaceAlone(),
          ChangingProtection(:final isAdding) => AppStage(
            key: const ValueKey('changing'),
            child: ChangingProtectionScreen(isAdding: isAdding),
          ),
          ProtectionSaid(:final news) => AppStage(
            key: const ValueKey('said'),
            child: ProtectionSaidScreen(
              news: news,
              onRead: controller.readNews,
              onRetry: controller.changeAgain,
            ),
          ),
          BringingForward() => const AppStage(
            key: ValueKey('bringing forward'),
            child: BringingForwardScreen(),
          ),
          CopyLeft(:final isDamaged, :final canErase) => AppStage(
            key: const ValueKey('copy left'),
            child: CopyLeftScreen(
              isDamaged: isDamaged,
              onRetry: _start,
              onErase: isDamaged || canErase ? controller.eraseDamaged : null,
            ),
          ),
          NotBroughtForward(:final failure, :final isProtected) => AppStage(
            key: const ValueKey('not forward'),
            child: NotForwardScreen(
              failure: failure,
              onRetry: controller.bringForwardAgain,
              onWithoutCopy: () =>
                  controller.bringForwardAgain(withoutCopy: true),
              onLock: isProtected ? controller.lock : null,
              onErase: controller.eraseUnprotected,
            ),
          ),
          EndedAgain() => AppStage(
            key: const ValueKey('ended again'),
            child: EndedAgainScreen(
              onOpen: controller.openAnyway,
              onErase: controller.eraseUnprotected,
            ),
          ),
          KeyNotReleased(:final eraseFailed) => AppStage(
            key: const ValueKey('not released'),
            child: KeyNotReleasedScreen(
              eraseFailed: eraseFailed,
              onRetry: controller.tryKeyAgain,
              onErase: controller.eraseUnprotected,
            ),
          ),
          InUseElsewhere() => AppStage(
            key: const ValueKey('in use'),
            child: InUseScreen(onRetry: _start),
          ),
          StartFailed(:final canErase) => AppStage(
            key: const ValueKey('failed'),
            child: StartFailedScreen(
              onRetry: _start,
              onErase: canErase ? controller.eraseUnprotected : null,
            ),
          ),
          WrittenByNewer(:final canErase) => AppStage(
            key: const ValueKey('newer'),
            child: NewerVaultScreen(
              onRetry: _start,
              onErase: canErase ? controller.eraseUnprotected : null,
            ),
          ),
          Unsafe() => AppStage(
            key: const ValueKey('unsafe'),
            child: UnsafeScreen(
              report: phase.report,
              isFull: phase.isFull,
              onRetry: _start,
            ),
          ),
          FirstStart() => const AppStage(
            key: ValueKey('first start'),
            child: SetupScreen(),
          ),
          Locked() => AppStage(
            // A new one for each lock, or a passphrase would stay in the field.
            key: ObjectKey(phase),
            child: LockScreen(
              ways: phase.ways,
              wasOpen: phase.wasOpen,
              isInterrupted: phase.isInterrupted,
            ),
          ),
          AccountNotOpened() => AppStage(
            key: const ValueKey('not opened'),
            child: AccountNotOpenedScreen(
              failure: phase.failure,
              onRetry: controller.openAgain,
              onLock: phase.isProtected ? controller.lock : null,
              onErase: controller.eraseUnprotected,
            ),
          ),
          // The chats go on behind it.
          Unlocked(isProtected: false) when isProtecting => const AppStage(
            key: ValueKey('protecting'),
            child: SetupScreen(),
          ),
          Unlocked(:final content) => UncontrolledProviderScope(
            key: ObjectKey(content),
            container: content,
            child: const _Session(),
          ),
        },
      ),
    );
  }
}

/// Behind the lock. A session that the server ends takes every dialog and menu
/// with it, whoever opened them: they name people and chats.
class _Session extends ConsumerWidget {
  const _Session();

  @override
  Widget build(BuildContext context, WidgetRef ref) => AppOwnBubblesScope(
    value: ref.watch(ownBubblesProvider),
    child: AppStage(
      key: ValueKey(
        ref.watch(accountStateProvider.select((s) => s == AccountState.ended)),
      ),
      child: const HomeScreen(),
    ),
  );
}
