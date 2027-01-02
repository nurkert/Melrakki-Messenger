// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../about/about_dialog.dart';
import '../chats/chat_actions.dart';
import '../chats/new_chat_controller.dart';
import '../chats/partings.dart';
import '../chats/session_providers.dart';
import '../commands/palette.dart';
import '../commands/palette_entries.dart';
import '../commands/recent_commands.dart';
import '../commands/run_action.dart';
import '../commands/shortcuts_dialog.dart';
import '../identity/comparison_dialog.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_screen.dart';
import '../lanes/lanes_controller.dart';
import '../mail/begun_text.dart' show begunTextsSettleProvider;
import '../mail/mail_draft.dart';
import '../mail/mail_folders_dialog.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_talk_view.dart';
import '../mail/mail_unsubscribe.dart';
import '../mail/mail_write_dialog.dart';
import '../media/playing.dart';
import '../media/sound_views.dart';
import '../notices/notice_center.dart';
import '../notices/system_notices.dart';
import '../people/chat_dialog.dart';
import '../people/contact_dialog.dart';
import '../people/matrix_link_dialog.dart';
import '../people/person_mail.dart';
import '../people/picture_dialog.dart';
import '../people/requests.dart';
import '../protection/protection.dart';
import '../protection/unprotect_dialog.dart';
import '../scheduled/scheduled_dialog.dart';
import '../scheduled/scheduled_providers.dart';
import '../search/chat_finder.dart';
import '../services/service_dialog.dart';
import '../services/services_dialog.dart';
import '../shared/action_button.dart';
import '../sign_in/sign_in_screen.dart';
import '../start/left_place.dart';
import '../start/start_parts.dart';
import '../start/system_links.dart';
import '../start/waiting_picture.dart';
import '../web_sign_in/kept_page.dart';
import '../workplace/kept_chats.dart';
import '../workplace/kept_chats_dialog.dart';
import '../workplace/leave_device.dart';
import 'account_dialog.dart';
import 'chat_list.dart';
import 'composer_bars.dart';
import 'conversation_view.dart';
import 'new_chat_dialog.dart';

/// Everything behind the lock: sign-in, or the chats.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Somebody has just signed in here. Until the chats are there, everything
  /// belongs to the first start.
  bool _isFirstStart = false;

  @override
  Widget build(BuildContext context) {
    ref.watch(noticeCenterProvider)?.texts = AppLocalizations.of(context);
    // That page has no bar to pause what plays.
    ref.listen(identityPageProvider, (_, isOpen) {
      if (isOpen) ref.read(playingProvider.notifier).pause();
    });
    final account = ref.watch(accountStateProvider);
    if (account == AccountState.signedOut) _isFirstStart = true;
    return switch (account) {
      AccountState.signedOut => const SignInScreen(),
      AccountState.ended => const SessionEndedScreen(),
      _ => ComparisonRequests(
        key: ValueKey(ref.watch(userIdProvider)),
        child: ref.watch(identityPageProvider)
            ? IdentityScreen(isFirstStart: _isFirstStart)
            : _Chats(
                isFirstTime: _isFirstStart,
                onArrived: () => _isFirstStart = false,
              ),
      ),
    };
  }
}

class _Chats extends ConsumerStatefulWidget {
  const _Chats({required this.isFirstTime, required this.onArrived});

  /// Straight from the first start. Then the landscape stands alone for a
  /// moment.
  final bool isFirstTime;
  final VoidCallback onArrived;

  @override
  ConsumerState<_Chats> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<_Chats> {
  final _searchFocus = FocusNode();
  late final SystemLinks _links = ref.read(systemLinksProvider);
  late final WaitingPicture _picture = ref.read(waitingPictureProvider);
  late final SystemNotices _notices = ref.read(systemNoticesProvider);

  /// Whoever opened something: this screen, a menu or the chat.
  bool _isCovered = false;
  late final bool _isFirstTime = widget.isFirstTime;

  @override
  void initState() {
    super.initState();
    // Kept before the screen around it forgets it.
    _isFirstTime;
    widget.onArrived();
    // Whoever locked the app within the seconds to undo it.
    unawaited(
      ref
          .read(deletionsProvider)
          .finishAll(ref.read(accountProvider))
          .then(ref.read(chatToastProvider.notifier).sayNotDeleted),
    );
    _links.addListener(_openWaiting);
    _picture.addListener(_openWaiting);
    _notices.opened.addListener(_openWaiting);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isCovered = AppStage.isCovered(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openWaiting());
    if (_wasRenewing) {
      _wasRenewing = false;
      _renewAgain(ref.read(accountStateProvider));
    }
    if (_keptPage && !_isCovered) {
      _keptPage = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) resumeService(context, ref);
      });
    }
    if (_wasUnprotecting && !_isCovered) {
      _wasUnprotecting = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isCovered) unawaited(openUnprotect(context, ref));
      });
    }
  }

  /// Looked at once, when the chats are there again.
  late bool _keptPage = ref.read(keptPageProvider).waits != null;
  late bool _wasRenewing = ref.read(leftPlaceProvider).isRenewing;
  late bool _wasUnprotecting =
      ref.read(leftPlaceProvider).isUnprotecting &&
      ref.read(protectionProvider).isProtected;

  /// The chat that a key is about: the one the keyboard is at in the list,
  /// otherwise the open one.
  Chat? _target() {
    final id = ref.watch(focusedChatProvider) ?? ref.watch(openChatProvider);
    // The line of the list, which can stand for several ways to one person.
    return ref
        .watch(joinedPeopleProvider)
        .join(ref.watch(chatsProvider), mails: ref.watch(personMailsProvider))
        .where((chat) => chat.holds(id))
        .firstOrNull;
  }

  /// The same, also for a conversation by mail: what can be kept at a place of
  /// the list.
  String? _keptTarget(Chat? chat) {
    if (chat != null) return chat.id;
    final id = ref.watch(focusedChatProvider) ?? ref.watch(openChatProvider);
    return ref.watch(
          mailTalksProvider.select((all) => all.any((talk) => talk.id == id)),
        )
        ? id
        : null;
  }

  /// What came from outside, once everything else is closed: nobody is taken
  /// away from a question.
  void _openWaiting() {
    if (!mounted || _isCovered) return;
    // On a phone the new mail was gone while somebody chose a file for it.
    if (ref.read(waitingFilesProvider).value case final files?
        when files.userId == ref.read(userIdProvider) &&
            isMailSlot(files.chatId)) {
      return unawaited(writeMail(context, ref, slot: files.chatId));
    }
    if (_picture.take() case (:final userId, :final chatId, :final file)
        when userId == ref.read(userIdProvider)) {
      return unawaited(_open(PictureDialog(chatId: chatId, picture: file)));
    }
    if (_notices.take() case final id?) return _openNotice(id);
    final text = _links.take();
    if (text == null) return;
    final link = ref.read(accountProvider).directory.readLink(text);
    if (link != null) {
      unawaited(openMatrixLink(context, ref, link));
    }
  }

  /// Opens what a notice was about. If it is gone by now, there is only the
  /// app.
  void _openNotice(String id) {
    final notice = ref.read(noticeCenterProvider)?.open(id);
    final open = ref.read(openChatProvider.notifier);
    switch (notice?.key) {
      case null:
        return;
      case ScheduledNotice.only:
        // It can have been decided meanwhile.
        if (ref.read(scheduledTroubleProvider).isNotEmpty) {
          unawaited(openScheduled(context));
        }
      case final key && (InvitationNotice.only || ManyNotice.only):
        // On a phone an open chat hides the list.
        if (AppSplit.isNarrow(context)) open.open(null);
        if (key == InvitationNotice.only &&
            ref.read(requestsProvider).isNotEmpty) {
          unawaited(_open(const RequestsDialog()));
        }
      case final talkId when MailTalk.isIdOf(talkId):
        if (ref.read(mailTalksProvider).any((talk) => talk.id == talkId)) {
          open.open(talkId);
        }
      case final chatId:
        if (ref.read(chatsProvider).any((chat) => chat.id == chatId)) {
          // In the open chat it was about a lane that is hidden.
          ref.read(hiddenLanesProvider)?.chatId == chatId
              ? ref
                    .read(jumpProvider.notifier)
                    .open(chatId, messageId: notice?.messageId)
              : open.open(chatId);
        }
    }
  }

  @override
  void dispose() {
    _links.removeListener(_openWaiting);
    _picture.removeListener(_openWaiting);
    _notices.opened.removeListener(_openWaiting);
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _open(Widget dialog) => showAppDialog<void>(
    context,
    closeLabel: AppLocalizations.of(context).close,
    builder: (_) => dialog,
  );

  void _search(OpenChat open) {
    if (AppSplit.isNarrow(context)) open.open(null);
    // The list takes no focus before it is visible again.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => takeTextField(_searchFocus))
      ..scheduleFrame();
  }

  Future<void> _openPalette() async {
    final registry = ActionScope.registryOf(context);
    final focus = LastFocus();
    final target = await showPalette(context);
    if (target == null || !mounted) return;
    switch (target) {
      case ChatTarget(:final chatId):
        ref.read(openChatProvider.notifier).open(chatId);
        if (isTouchPlatform) return;
        await focus.comesBack();
        registry.run(AppAction.focusComposer);
      case CommandTarget(:final action):
        ref.read(recentUseProvider).addCommand(action);
        final isDone = await focus.run(registry, action);
        if (isDone || !mounted) return;
        ref
            .read(chatToastProvider.notifier)
            .show(const ChatToast(ChatNote.notPossible));
      case MessagesTarget(:final text):
        ref.read(chatSearchProvider.notifier).search(text);
        await focus.comesBack();
        if (mounted) _search(ref.read(openChatProvider.notifier));
      case PeopleTarget(:final text):
        ref.read(newChatInputProvider).search = text;
        await _open(const NewChatDialog());
    }
  }

  /// Goes on with signing in again, once the server asks for it once more.
  void _renewAgain(AccountState account) {
    if (account != AccountState.passwordNeeded ||
        _isCovered ||
        !ref.read(leftPlaceProvider).isRenewing) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_isCovered) unawaited(openRenewal(context, ref));
    });
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..watch(mailDraftsGoProvider)
      ..watch(begunTextsSettleProvider);
    ref.listen(accountStateProvider, (_, next) => _renewAgain(next));
    ref.listen(leavingQuestionProvider, (_, chat) {
      if (chat == null) return;
      // A provider may not change while it tells of a change.
      scheduleMicrotask(ref.read(leavingQuestionProvider.notifier).take);
      unawaited(_open(ChatDialog(chatId: chat.id, asksToLeave: true)));
    });
    final texts = AppLocalizations.of(context);
    final openId = ref.watch(openChatProvider);
    final open = ref.read(openChatProvider.notifier);
    final hasChats = ref.watch(chatsProvider.select((c) => c.isNotEmpty));
    VoidCallback? unlessDialog(VoidCallback action) =>
        _isCovered ? null : action;
    void newChat() => unawaited(_open(const NewChatDialog()));
    final isWorkplace = ref.watch(keptChatsProvider) != null;
    void chooseChats() => unawaited(_open(const KeptChatsDialog()));
    final isFinding = ref.watch(chatFinderProvider.select((f) => f != null));
    final openBars = ref.watch(openBarsProvider);
    final hidesLanes = ref.watch(
      hiddenLanesProvider.select((h) => h != null && h.chatId == openId),
    );
    final hidesWays = ref.watch(hiddenWaysProvider.select((h) => h.isNotEmpty));
    final hasSwitches = ref.watch(openSwitchesProvider);
    final target = _target();
    final leaves = ref.watch(unsubscribeTargetProvider);
    final keptTarget = _keptTarget(target);
    final actions = ref.read(chatToastProvider.notifier);
    VoidCallback? about(void Function(Chat chat) action) =>
        target == null ? null : unlessDialog(() => action(target));
    final playing = ref.read(playingProvider.notifier);
    final (isPlaying, isVoiceNow) = ref.watch(
      playingProvider.select(
        (v) => (v.now != null, v.now != null && isVoice(v.now!.message)),
      ),
    );
    return AppActions(
      handlers: {
        AppAction.playVoiceMessage: isPlaying
            ? () => unawaited(playing.toggleNow())
            : null,
        AppAction.playbackSpeed: isVoiceNow ? playing.nextSpeed : null,
        AppAction.showPlaying: isPlaying && !_isCovered
            ? () => showPlaying(ref)
            : null,
        AppAction.stopPlaying: isPlaying ? playing.stop : null,
        AppAction.newConversation: unlessDialog(newChat),
        AppAction.openAccount: unlessDialog(
          () => unawaited(_open(const AccountDialog())),
        ),
        AppAction.openServices: unlessDialog(
          () => unawaited(_open(const ServicesDialog())),
        ),
        AppAction.openMailFolders:
            ref.watch(mailNowProvider.select((now) => now.accounts.isNotEmpty))
            ? unlessDialog(() => unawaited(openMailFolders(context)))
            : null,
        AppAction.openPalette: unlessDialog(() => unawaited(_openPalette())),
        AppAction.openShortcuts: unlessDialog(
          () => unawaited(_open(const ShortcutsDialog())),
        ),
        AppAction.openWorkplaceChats: isWorkplace
            ? unlessDialog(chooseChats)
            : null,
        AppAction.eraseDevice:
            isWorkplace || !ref.watch(protectionProvider).isProtected
            ? unlessDialog(() => unawaited(_open(const LeaveDeviceDialog())))
            : null,
        AppAction.openScheduled: ref.watch(hasScheduledProvider)
            ? unlessDialog(
                () => unawaited(openScheduled(context, chatId: openId)),
              )
            : null,
        AppAction.openAbout: unlessDialog(() => unawaited(openAbout(context))),
        AppAction.openIgnored: unlessDialog(
          () => unawaited(_open(const IgnoredDialog())),
        ),
        AppAction.markUnread: about((c) => unawaited(actions.toggleRead(c))),
        AppAction.muteChat: about((c) => unawaited(actions.toggleMute(c))),
        AppAction.quietChat: about((c) => unawaited(actions.toggleQuiet(c))),
        AppAction.leaveChat: target?.joined.isNotEmpty ?? false
            // Nobody means all of the ways with one key.
            ? null
            : about(
                (c) => unawaited(ref.read(partingsProvider.notifier).leave(c)),
              ),
        AppAction.unsubscribe: leaves == null
            ? null
            : unlessDialog(() => openUnsubscribe(ref, leaves)),
        for (final (action, place) in const [
          (AppAction.pinChat, KeptPlace.top),
          (AppAction.endChat, KeptPlace.end),
        ])
          action: keptTarget == null
              ? null
              : unlessDialog(
                  () => unawaited(actions.toggleKept(keptTarget, place)),
                ),
        for (final (action, by) in const [
          (AppAction.pinnedChatForward, -1),
          (AppAction.pinnedChatBack, 1),
        ])
          action: keptTarget != null && actions.canMovePin(keptTarget, by)
              ? unlessDialog(() => unawaited(actions.movePin(keptTarget, by)))
              : null,
        AppAction.chatDetails: about(
          (c) => unawaited(_open(ChatDialog(chatId: c.id))),
        ),
        AppAction.nextConversation: unlessDialog(() => open.move(1)),
        AppAction.previousConversation: unlessDialog(() => open.move(-1)),
        AppAction.searchList: unlessDialog(() => _search(open)),
      },
      child: AppSheetOpened(
        isSplit: !AppSplit.isNarrow(context),
        hidesScene: AppSplit.isNarrow(context) || openId != null,
        isMoment: _isFirstTime,
        scene: startScene({
          ...doneBeforeAccount(ref),
          StartPart.account,
          if (ref.watch(
            identityStatusProvider.select(
              (s) => s.state == IdentityState.confirmed && !s.lacksSecrets,
            ),
          ))
            StartPart.identity,
        }, look: AppFoxLook.ahead),
        child: Consumer(
          builder: (context, ref, child) => AppGlideLayer(
            at: openId ?? PlayingBar.inList,
            floating: AppSplit.isNarrow(context) && PlayingBar.isNeeded(ref)
                ? const PlayingControls()
                : null,
            child: child!,
          ),
          child: AppSplit(
            onBack: () => open.open(null),
            // In the order in which Esc lets go of them.
            onBackInside: hasSwitches
                ? ref.read(openSwitchesProvider.notifier).close
                : openBars != null
                ? () => ref.read(openBarsProvider.notifier).close(openBars)
                : isFinding
                ? ref.read(chatFinderProvider.notifier).close
                : openId != null && hidesLanes
                ? () => ref.read(lanesProvider(openId).notifier).showAll()
                : hidesWays
                ? ref.read(hiddenWaysProvider.notifier).showAll
                : null,
            list: AppGlidePage(child: ChatList(searchFocus: _searchFocus)),
            detail: openId == null
                ? null
                : AppKeyboardSpace(
                    // All ways to one person are one page, whatever is known
                    // of each of them now.
                    key: ValueKey(
                      ref.watch(
                            openWaysProvider.select((open) => open?.page),
                          ) ??
                          openId,
                    ),
                    child: AppGlidePage(
                      child: MailTalk.isIdOf(openId)
                          ? MailTalkView(talkId: openId)
                          : ConversationPage(chatId: openId),
                    ),
                  ),
            empty: isWorkplace && !hasChats
                ? AppSceneCard(
                    title: texts.keptNoneTitle,
                    text: texts.keptNoneText,
                    button: AppButton(
                      label: texts.actionOpenWorkplaceChats,
                      kind: AppButtonKind.primary,
                      onPressed: chooseChats,
                    ),
                  )
                : AppSceneCard(
                    title: hasChats ? texts.noChatTitle : texts.firstChatTitle,
                    text: hasChats ? texts.noChatText : texts.firstChatText,
                    button: AppButton(
                      label: texts.newChatTitle,
                      icon: AppIcon(AppIcons.edit),
                      kind: hasChats
                          ? AppButtonKind.secondary
                          : AppButtonKind.primary,
                      onPressed: newChat,
                    ),
                    keys: isTouchPlatform
                        ? const []
                        : shortcutOf(context, AppAction.newConversation),
                  ),
          ),
        ),
      ),
    );
  }
}
