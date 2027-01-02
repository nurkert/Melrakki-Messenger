// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show PictureSize;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/chat_actions.dart';
import '../chats/drafts.dart';
import '../chats/emoji.dart';
import '../chats/read_marks.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../chats/timeline_rows.dart';
import '../chats/way_rows.dart';
import '../lanes/lane_choice.dart';
import '../lanes/lane_graph.dart';
import '../lanes/lane_lines.dart';
import '../lanes/lane_tabs.dart';
import '../lanes/lane_texts.dart';
import '../lanes/lanes_controller.dart';
import '../lanes/way_lanes.dart';
import '../mail/begun_text.dart' show begunWords;
import '../mail/drawn_mails.dart';
import '../mail/mail_doings.dart';
import '../mail/mail_item_view.dart';
import '../mail/mail_origin.dart';
import '../mail/mail_part.dart';
import '../mail/mail_providers.dart' show mailNowProvider;
import '../mail/mail_texts.dart';
import '../mail/mail_write_dialog.dart';
import '../mail/person_mail_field.dart';
import '../media/attachment_dialog.dart';
import '../media/attachment_status.dart';
import '../media/chosen_files.dart';
import '../media/file_sending.dart';
import '../media/handing_out.dart';
import '../media/picture_viewer.dart';
import '../media/playing.dart';
import '../media/recording.dart';
import '../media/sound_views.dart';
import '../media/voice_field.dart';
import '../messages/forward_dialog.dart';
import '../messages/poll_view.dart';
import '../messages/sticker_view.dart';
import '../people/chat_dialog.dart';
import '../people/matrix_link_dialog.dart';
import '../people/same_person_dialog.dart';
import '../place/map_address.dart';
import '../place/place_dialog.dart';
import '../polls/poll_handling.dart';
import '../scheduled/scheduled_providers.dart';
import '../scheduled/scheduling.dart';
import '../search/chat_finder.dart';
import '../search/find_bar.dart';
import '../services/service_providers.dart';
import '../shared/ability_texts.dart';
import '../shared/action_button.dart';
import '../shared/apart.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';
import '../workplace/kept_chats.dart';
import 'bottom_heights.dart';
import 'chat_toast.dart';
import 'composer_area.dart';
import 'composer_bars.dart' show signInAgain;
import 'composer_bars.dart' show barrierIn;
import 'link_dialog.dart';
import 'locked_line.dart';
import 'message_dialogs.dart';
import 'message_view.dart';
import 'service_report.dart';
import 'threads_dialog.dart';

/// The open chat, or all chats with one person. Whoever chooses another way to
/// them gets the field of that one, and everything else stays where it is.
class ConversationPage extends StatefulWidget {
  const ConversationPage({super.key, required this.chatId});

  final String chatId;

  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> {
  final _stays = ConversationStays();

  /// The same widget for as long as the same way is open: whatever else changes
  /// on the screen builds nothing in here.
  ConversationView? _view;

  @override
  Widget build(BuildContext context) => _view?.chatId == widget.chatId
      ? _view!
      : _view = ConversationView(
          key: ValueKey(widget.chatId),
          chatId: widget.chatId,
          stays: _stays,
        );
}

/// What goes over from one way to a person to the next.
final class ConversationStays {
  final timeline = GlobalKey();
  final tabs = GlobalKey<AppLaneTabsState>();
  final switches = GlobalKey();

  /// The heights that were measured last, so that nothing jumps for a frame.
  double bottom = 74, titleEnd = 0;

  /// The keyboard was in the field that goes.
  bool hadFocus = false;

  /// What the next field has to say, because it writes something else than the
  /// one before.
  String? kindNote;

  /// What was begun with a message of another way goes on when that has the
  /// field.
  ({String chatId, void Function(_ConversationViewState view) act})? handed;

  /// The first message that was new in any way when the conversation was opened.
  /// Choosing another way changes nothing about that.
  String? firstNew;
  bool hasBegun = false;

  /// What was shown last of each way.
  final views = <String, TimelineView>{};

  /// See [_ConversationViewState._fruitless].
  final fruitless = <String, int>{};
}

/// One open chat.
class ConversationView extends ConsumerStatefulWidget {
  const ConversationView({super.key, required this.chatId, this.stays});

  final String chatId;
  final ConversationStays? stays;

  @override
  ConsumerState<ConversationView> createState() => _ConversationViewState();
}

/// What is said above the field for a moment.
typedef _Said = ({
  String text,
  bool isSearch,
  VoidCallback? undo,

  /// Whether typing ends it, because going back would lose what is typed.
  bool isFragile,

  /// A way on, in place of closing it.
  ({String label, VoidCallback go})? way,
});

class _ConversationViewState extends ConsumerState<ConversationView>
    with FileSending, PollHandling, Scheduling, SingleTickerProviderStateMixin
    implements ComposerActions {
  /// From below the safe area to where the messages begin: the title with the
  /// room that the layer behind it needs to run out.
  double _headerHeight = 0;
  static const _belowHeader = 12.0;

  @override
  String get chatId => widget.chatId;

  @override
  late final Drafts drafts = ref.read(draftsProvider);
  late final _text = TextEditingController(text: drafts.of(widget.chatId));
  @override
  final composerFocus = FocusNode();
  final _findFocus = FocusNode();
  late final ChatFinder _finder = ref.read(chatFinderProvider.notifier);
  late final StreamSubscription<FinderGoal> _goals;
  final _scroll = AppTimelineController();
  late final _tabs = widget.stays?.tabs ?? GlobalKey<AppLaneTabsState>();
  final _toTabs = AppLaneTabsLink();
  final _room = LaneRoom();
  final _look = AppLaneLook();
  late final _motion = AppLaneMotion(this);

  /// Whether the lanes had their chance to grow since the chat was opened.
  bool _hasGrown = false;

  /// Where the messages stood before the first lane was hidden.
  AppTimelinePlace? _home;

  /// The oldest unread message of each lane that is shown again, oldest first,
  /// while nobody has seen it: until then the end of the chat says nothing about
  /// these lanes.
  List<String> _unseen = const [];

  /// Up to where the server was told that single lanes are read.
  Map<String?, String> _readLanes = const {};

  /// Whether it has to be told of all lanes, since it may not know single ones.
  bool _tellsAll = false;

  /// Pages of older messages that brought nothing that is shown. Nobody asked
  /// for the whole chat.
  int _emptyPages = 0;
  static const _mostEmptyPages = 4;
  late final WatchedChat _watched = ref.read(watchedChatProvider.notifier);
  late final WaysBeside _beside = ref.read(waysBesideProvider.notifier);
  late final StreamSubscription<String> _draftChanges;
  late final AppLifecycleListener _lifecycle;

  /// Height of what floats at the bottom. It can change with every frame, and
  /// then only the place of the messages follows, not what is in them.
  late final _bottom = ValueNotifier(
    widget.stays?.bottom ??
        ref
            .read(bottomHeightsProvider)
            .of(widget.chatId, usual: 74, others: (id) => !MailTalk.isIdOf(id)),
  );

  /// How much of it stands above the tabs of the lanes.
  double _aboveTabs = 0;

  /// How far the tabs have opened, from 0 to 1. The room above them grows with
  /// them.
  double _tabsShare = 1;

  /// Where the title ends, for the symbols of the lanes below it.
  final _title = GlobalKey();
  late double _titleEnd = widget.stays?.titleEnd ?? 0;

  /// Height of what plays, on a phone.
  double _playing = 0;

  /// Height of what says that lanes are hidden, where it has a line of its own.
  double _laneBar = 0;

  /// Height of the search at the top, which grows with what it says.
  double _bar = 0;
  bool _isSending = false;

  /// The window or app that somebody works in, not one behind it.
  bool _isInFront = true;
  bool _isAtNewest = false;

  final _voice = VoiceFieldController();

  /// Up to where the server was told that this chat is read.
  String? _readUpTo;

  /// The row the keyboard is at, and in an album which picture. Without one all
  /// of the album is meant.
  String? _focused;
  int? _tile;

  /// Messages have a stable key here, because their ID changes once.
  String? _newestKey;

  /// The first message that came while nobody was looking.
  String? _firstNew;

  /// The same over all ways when they were shown first, and what it was of the
  /// open one then.
  String? _firstOfAll, _ownAtFirst;
  bool _hasBegun = false;
  bool _hasSeenAll = false;

  /// The reaction that flies to its message.
  ({String key, String symbol})? _arriving;
  _Said? _said;
  Timer? _saying;

  /// Kept, because looking through thousands of messages takes a while.
  List<Message>? _namesOf;
  Set<String> _sharedNames = const {};

  /// How the chat was called, once it is not in the list any more.
  Chat? _lastChat;

  @override
  void initState() {
    super.initState();
    _text.addListener(_keepDraft);
    _draftChanges = drafts.changes.listen(_onDraft);
    waitingFiles.addListener(showWaiting);
    _goals = _finder.goals.listen((goal) => unawaited(_showHit(goal)));
    _isInFront = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _checkRead();
      },
    );
    final hadFocus = widget.stays?.hadFocus ?? false;
    widget.stays?.hadFocus = false;
    if (!isTouchPlatform || hadFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // A search can lead here from outside. The field for a mail takes the
        // keyboard itself, and the switches keep it: one of them led here.
        if (mounted &&
            !ref.read(openSwitchesProvider) &&
            ref.read(chatFinderProvider) == null &&
            ref.read(mailWayProvider) == null) {
          composerFocus.requestFocus();
        }
      });
    }
    if (widget.stays?.handed case (:final chatId, :final act)
        when chatId == widget.chatId) {
      widget.stays!.handed = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) act(this);
      });
    }
    if (widget.stays?.kindNote case final note?) {
      widget.stays!.kindNote = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) say(note, isFragile: false);
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Counts only until the lanes of this opening are there.
    _lanes.maxColumns = AppSplit.isNarrow(context) ? 3 : 4;
    _motion.isStill = AppTheme.of(context).reduceMotion;
  }

  LanesController get _lanes => ref.read(lanesProvider(widget.chatId).notifier);

  void _keepDraft() {
    drafts.keep(widget.chatId, _text.text);
    if (_text.text.trim().isEmpty) drafts.forgetFailure(widget.chatId);
  }

  @override
  void dispose() {
    final watched = _watched;
    // Nothing may change while widgets go.
    scheduleMicrotask(() => watched.leave(widget.chatId));
    final beside = _beside;
    scheduleMicrotask(() => beside.show(widget.chatId, const {}));
    unawaited(_draftChanges.cancel());
    waitingFiles.removeListener(showWaiting);
    final drops = this.drops;
    final taker = takeDropped;
    scheduleMicrotask(() => drops.leave(taker));
    unawaited(_goals.cancel());
    _saying?.cancel();
    _lifecycle.dispose();
    _text.dispose();
    _bottom.dispose();
    _toTabs.dispose();
    _look.dispose();
    _motion.dispose();
    composerFocus.dispose();
    _findFocus.dispose();
    super.dispose();
  }

  /// Read is what somebody can see: the newest message, in the app in front.
  void _checkRead() {
    if (!mounted) return;
    final view = ref.read(timelineProvider(widget.chatId));
    // Marked as unread by hand: only coming back reads it.
    final isHeld = ref.read(heldUnreadProvider) == widget.chatId;
    if (isHeld) {
      _readUpTo = null;
      _readLanes = const {};
    }
    final isLeft = ref.read(openChatProvider) != widget.chatId;
    // Read on another device, or taken back.
    if (_unseen.isNotEmpty) _unseen = _lanes.stillUnread(_unseen);
    if (!_isInFront || !_isAtNewest || !view.isOpen || isHeld || isLeft) {
      _beside.show(widget.chatId, const {});
      return _watched.leave(widget.chatId);
    }
    _readElsewhere();
    // Only mails are shown: nobody sees what comes into the chat.
    if (_hidesOwn) return _watched.leave(widget.chatId);
    _hasSeenAll = _unseen.isEmpty;
    final chat = _chatIn(ref.read(chatsProvider));
    final lanes = ref.read(lanesProvider(widget.chatId));
    final unseen = _lanes.lanesOf(_unseen);
    _watched.watch(widget.chatId, unread: lanes.unreadBeside(unseen));
    if (!lanes.filter.isAll || _unseen.isNotEmpty) {
      final read = _lanes.readable(
        unseen: unseen,
        isMarked: chat?.isMarkedUnread ?? false,
      );
      if (mapEquals(read, _readLanes)) return;
      _readLanes = read;
      if (read.isNotEmpty) unawaited(_markLanesRead(read));
      return;
    }
    final newest = view.messages
        .where((m) => m.delivery == null || m.delivery == Delivery.sent)
        .firstOrNull
        ?.id;
    final isRead = (chat?.unread ?? 0) == 0 && !(chat?.isMarkedUnread ?? false);
    if (newest == null || newest == _readUpTo || isRead && !_tellsAll) {
      return;
    }
    _readUpTo = newest;
    unawaited(_markRead(newest));
  }

  /// Nothing is said about the lanes that nobody can see.
  Future<void> _markLanesRead(Map<String?, String> lanes) async {
    _tellsAll = true;
    final account = ref.read(accountProvider);
    final failure = await failureIn(
      () => account.markRead(widget.chatId, lanes: lanes, tellOthers: false),
    );
    if (failure != null && mapEquals(_readLanes, lanes)) {
      _readLanes = const {};
    }
  }

  Future<void> _markRead(String messageId) async {
    final account = ref.read(accountProvider);
    final failure = await failureIn(
      () => account.markRead(
        widget.chatId,
        messageId: messageId,
        // Nobody is told before there is a setting for it.
        tellOthers: false,
      ),
    );
    // Tried again with the next message or connection.
    if (_readUpTo != messageId) return;
    failure == null ? _tellsAll = false : _readUpTo = null;
  }

  Chat? _chatIn(List<Chat> chats) =>
      chats.where((c) => c.id == widget.chatId).firstOrNull;

  TimelineController get _timeline =>
      ref.read(timelineProvider(widget.chatId).notifier);

  /// The draft was changed by something else than typing: it was sent, or it is
  /// about another message now. It may be another field than the one it was
  /// sent from, after going away and back.
  void _onDraft(String chatId) {
    if (chatId != widget.chatId) return;
    final text = drafts.of(chatId);
    if (text != _text.text) {
      _text.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    setState(() {});
  }

  @override
  String get chatName => AppLocalizations.of(context).chatName(_lastChat);

  @override
  void keepText(String text) {
    drafts.keep(widget.chatId, text);
    _onDraft(widget.chatId);
  }

  @override
  void send() => unawaited(_send());

  /// The conversation by mail that the field writes to, or null while it writes
  /// messages.
  MailTalk? _mailWay;

  /// One for each conversation by mail, as each has a text of its own.
  final _mailFields = <String, GlobalKey<PersonMailFieldState>>{};
  GlobalKey<PersonMailFieldState> _mailFieldOf(String talkId) =>
      _mailFields[talkId] ??= GlobalKey();

  /// The one that is there now.
  PersonMailFieldState? get _mailField => switch (_mailWay) {
    null => null,
    final talk => _mailFieldOf(talk.id).currentState,
  };

  /// The field writes something else from now on. If something stood in the one
  /// that goes, it is said where that waits; a screen reader always hears it.
  void _onKind(String? last, String? next) {
    if (last == null && next == null) return;
    final texts = AppLocalizations.of(context);
    final mails = ref.read(mailsBesideProvider(widget.chatId));
    MailTalk? talkOf(String? id) =>
        mails.where((talk) => talk.id == id).firstOrNull;
    final to = talkOf(next);
    final from = talkOf(last);
    final openId = ref.read(openChatProvider);
    final ways = ref.read(waysProvider(widget.chatId));
    // Without the mail it can be the only way that is left.
    final chat = ways.isEmpty && openId == widget.chatId
        ? _lastChat
        : ways.where((way) => way.id == openId).firstOrNull;
    // Somebody else is open now.
    if (to == null && chat == null) return;
    String wayOf(Chat chat) => ways.contains(chat)
        ? texts.wayNames(ways)[ways.indexOf(chat)]
        : texts.way(chat);
    final now = to != null
        ? texts.kindMail(readableAddress(to.address))
        : texts.kindMessage(wayOf(chat!));
    final store = ref.read(localStoreProvider);
    final wasLost = _hasLostMail;
    _hasLostMail = false;
    final wasBegun = last != null
        // Of a removed account nothing is stored any more.
        ? wasLost || begunWords(store, last).isNotEmpty
        : _text.text.trim().isNotEmpty;
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        now,
        Directionality.of(context),
      ),
    );
    if (!wasBegun) return;
    final here = ways.where((way) => way.id == widget.chatId).firstOrNull;
    final note = [
      last != null
          ? from == null
                ? texts.kindMailGone
                : texts.kindMailWaits(readableAddress(from.address))
          : texts.kindMessageWaits(here == null ? '' : wayOf(here)),
      now,
    ].join(' ');
    openId == widget.chatId
        ? say(note, isFragile: false)
        : widget.stays?.kindNote = note;
  }

  /// Something stood in the field for a mail that is gone.
  bool _hasLostMail = false;

  /// The keyboard was in the field that goes, so the next one gets it.
  bool _hadKeyboard = false;

  /// What is typed is a message again, in this chat.
  void _toMessages() => ref.read(mailWayProvider.notifier).choose(null);

  /// The field writes mails to [talkId]. Nothing of a text goes along.
  void _toMail(String talkId) {
    _look.end();
    _hadKeyboard =
        composerFocus.hasFocus || (_mailField?.answerFocus.hasFocus ?? false);
    if (ref.read(lanesProvider(widget.chatId)).wholeId != null) {
      _lanes.showAll();
    }
    ref.read(mailWayProvider.notifier).choose(talkId);
  }

  Future<void> _send() async {
    // Every way here, not only the button: what stands before the user is the
    // field for a mail.
    if (ref.read(mailWayProvider) != null) return;
    final view = ref.read(timelineProvider(widget.chatId));
    if (_isSending || !view.canSend) return;
    final isEdit = drafts.targetOf(widget.chatId)?.use == DraftUse.edit;
    if (barrierIn(view, drafts, widget.chatId) != null) return;
    // Every way here, not only the button.
    if (!isEdit && ref.read(lanesProvider(widget.chatId)).block != null) return;
    _isSending = true;
    final held = isEdit ? null : await whyHeld(_text.text);
    if (held != null || !mounted || ref.read(mailWayProvider) != null) {
      _isSending = false;
      return mounted ? say(held) : null;
    }
    final isStored = await _timeline.send(_text.text);
    _isSending = false;
    if (!mounted || !isStored) return;
    isEdit
        ? ref.read(heldUnreadProvider.notifier).release(widget.chatId)
        : onStored();
  }

  /// Follows what the draft is about, and finds the first new message.
  void _onTimeline(TimelineView view) {
    if (!view.isOpen) return;
    final target = drafts.targetOf(widget.chatId);
    if (target != null) {
      final message = view.find(target.messageId);
      if (message == null) {
        // From before the app was closed. The search looks only once, and its
        // own first step comes by here again.
        if (!_hasBegun && !_isFinding) unawaited(_findTarget(target));
      } else if (target.use == DraftUse.reply &&
              !view.state.mayReply(message) ||
          target.use == DraftUse.edit && !view.state.mayEdit(message)) {
        if (view.state.rights.canSend) drafts.loseTarget(widget.chatId);
      } else if (message.id != target.messageId) {
        drafts.moveTarget(widget.chatId, message.id);
      }
    }
    final newest = view.messages.firstOrNull?.key;
    if (!_hasBegun) {
      _hasBegun = true;
      _firstNew = _firstUnread(view);
      _hasSeenAll = _firstNew == null;
    } else if (newest != _newestKey && _newestKey != null) {
      final arrived = view.messages
          .take(
            math.max(0, view.messages.indexWhere((m) => m.key == _newestKey)),
          )
          .where((m) => !m.isMine)
          .lastOrNull;
      if (arrived != null && _hasSeenAll && !(_isInFront && _isAtNewest)) {
        _firstNew = arrived.key;
        _hasSeenAll = false;
      }
    }
    _newestKey = newest;
  }

  /// Nobody can stop this search, so it ends on its own.
  static const _pagesForDraft = 20;

  /// While it runs, the text waits. Whatever else keeps the message away is
  /// said above the field, with a way on.
  bool _isFinding = false;

  @override
  void findTarget(DraftTarget target) => unawaited(_findTarget(target));

  Future<void> _findTarget(DraftTarget target) async {
    setState(() => _isFinding = true);
    var found = await _timeline.search(target.messageId, pages: 0);
    if (!mounted) return;
    if (found == Search.tooFar) {
      // Its thread is a shorter way than the whole chat.
      await _lanes.loadThreadOfField();
      if (!mounted) return;
      await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
      found = await _timeline.search(
        target.messageId,
        pages: _pagesForDraft,
        isGoingOn: true,
      );
    }
    if (!mounted) return;
    setState(() => _isFinding = false);
    if (found == Search.missing && drafts.targetOf(widget.chatId) == target) {
      drafts.loseTarget(widget.chatId);
      say(AppLocalizations.of(context).jumpMissing);
    }
  }

  /// The oldest message of somebody else that is not read yet.
  String? _firstUnread(TimelineView view) =>
      _firstOf(view, _chatIn(ref.read(chatsProvider))?.unread ?? 0);

  /// Whether the conversation stands there, also if it was in another way that
  /// the field wrote to then. Nothing takes it away again.
  bool get _isShown => _hasGrown || (widget.stays?.hasBegun ?? false);

  /// Otherwise a part of the conversation would come a moment later.
  bool get _waitsForWays =>
      !_isShown &&
      (_wayLanes?.ways ?? const <WayLane>[]).any(
        (way) =>
            way.isMail ? _partOf(way.id).isAwaited : _shownOf(way.id).isAwaited,
      );

  /// The ways that are to be seen and are not here, and why if that is known.
  List<(WayLane, AccountFailure?)> get _missing => [
    for (final way in _wayLanes?.ways ?? const <WayLane>[])
      if (_wayLanes!.isShown(way))
        if (way.isMail) ...[
          if (_partOf(way.id).isMissing) (way, null),
        ] else if (_shownOf(way.id) case final view when view.isMissing)
          (way, view.loadFailure),
  ];

  /// A way came later than the others. What is new there can be older than the
  /// message above which "New messages" stands so far.
  void _findFirstIn(String chatId, TimelineView view) {
    final unread = ref
        .read(waysProvider(widget.chatId))
        .where((way) => way.id == chatId)
        .firstOrNull
        ?.unread;
    final first = view.find(_firstOf(view, unread ?? 0));
    if (first == null) return;
    final before = _merged?.where((one) => one.key == _firstOfAll).firstOrNull;
    if (before != null && !first.time.isBefore(before.time)) return;
    _firstOfAll = first.key;
    widget.stays?.firstNew = first.key;
  }

  /// The same over all ways, by the time. [own] is that of the open one.
  String? _firstUnreadOfAll(TimelineView view, String? own) {
    final found = <Message>[
      if (own != null) ?view.find(own),
      for (final way in _otherWays)
        if (_shownOf(way.id) case final other)
          if (_firstOf(other, way.unread) case final key?) ?other.find(key),
    ];
    final all = [
      for (final message in found) (message.time, message.key),
      for (final (:id, :mails, hasOlder: _) in _mailsShown)
        if (mails.where((mail) => mail.isUnread).lastOrNull case final mail?)
          (mail.time, MailRow.keyOf(id, mail.id)),
    ];
    if (all.isEmpty) return own;
    return all.reduce((a, b) => b.$1.isBefore(a.$1) ? b : a).$2;
  }

  static String? _firstOf(TimelineView view, int unread) {
    if (unread == 0) return null;
    bool isNew(Message m) => !m.isMine && m.content.isNews;
    // It can also have been read up to something that is no news.
    final messages = view.messages;
    final read = messages.indexWhere((m) => m.id == view.state.readUpTo);
    if (read >= 0) return messages.take(read).where(isNew).lastOrNull?.key;
    // How far it was read is not known here, only how much is new.
    return messages.where(isNew).take(unread).lastOrNull?.key;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = _shownOf(
      widget.chatId,
      ref.watch(timelineProvider(widget.chatId)),
    );
    final ways = ref.watch(waysProvider(widget.chatId));
    final chat = _lastChat =
        // Of somebody with several ways nothing is forgotten for a moment.
        _chatIn(ways) ??
        ref.watch(chatsProvider.select(_chatIn)) ??
        ref.watch(chatsWithBotsProvider.select(_chatIn)) ??
        _lastChat;
    final ending = ref.watch(
      entriesProvider.select(
        (e) => e.endings.where((e) => e.chatId == widget.chatId).firstOrNull,
      ),
    );
    ref.listen(timelineProvider(widget.chatId), (last, next) {
      _onTimeline(next);
      if (last != null) {
        _holdForChanges(last, next);
        // What is said about a gap has another height then.
        if (_merged != null &&
            (last.loadFailure != next.loadFailure ||
                last.hasOlder != next.hasOlder)) {
          _holdUnlessAtEnd();
        }
        _moveSent(last, next);
      }
      if (last?.messages != next.messages || last?.gone != next.gone) {
        _finder.refresh();
      }
      if (next.failure != null && last?.failure == null) {
        say(texts.failure(next.failure!));
      }
    });
    // Its command comes and goes with the server.
    ref.watch(scheduleLimitsProvider);
    final lanes = ref.watch(lanesProvider(widget.chatId));
    ref.watch(laneTabsProvider);
    final hasGraph = ref.watch(laneGraphProvider);
    ref.listen(laneGraphProvider, (_, _) => _followGraph());
    ref.listen(lanesProvider(widget.chatId), (last, next) {
      if (next.lost > (last?.lost ?? 0)) say(texts.threadLost);
      // At the opening nothing has changed yet.
      if (last?.isReady ?? false) {
        _sayLane(last!, next);
        _followShown(last, next);
      }
      _makeRoom();
    });
    _room.begin(lanes);
    final watched = ref.watch(chatFinderProvider);
    final finder = watched?.chatId == widget.chatId ? watched : null;
    ref
      ..listen(accountStateProvider, (_, _) => _checkRead())
      ..listen(heldUnreadProvider, (_, _) => _checkRead())
      ..listen(jumpProvider, (_, _) => _jump())
      ..listen(threadsAskedProvider, (_, _) => _jump())
      ..listen(shownResultsProvider, (last, next) {
        if (_isAtNewest) return;
        final poll = next.difference(last ?? const {}).firstOrNull;
        setState(() => _holdPlace(poll == null ? null : _rowOf(poll)));
      })
      ..listen(chatFinderProvider, (last, next) => _onFinder(last, next));
    if (view.isOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jump());
    }
    if (_namesOf != view.messages) {
      _namesOf = view.messages;
      _sharedNames = view.sharedNames;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkRead();
      _measureTitle();
    });
    final isNarrow = AppSplit.isNarrow(context);
    final media = MediaQuery.of(context);
    final space = AppWindowSpace.of(context);
    final floatHeight = AppFloat.heightOf(context);
    _headerHeight = AppWindowRow.endOf(context, floatHeight) + _belowHeader;
    // The title stands beside the controls of the window, not below them.
    final safe = media.padding.copyWith(top: space.top);
    // On its own line the title needs no company from the server's side.
    final isUnencrypted = chat != null && !chat.isEncrypted;
    // Once for the chat, and not below everything that somebody says.
    final isUnsigned =
        !isUnencrypted && ChatTexts.saysUnsigned(view.state.bridge);
    final typing = ways.isEmpty
        ? _writingIn(texts, view, chat)
        : _writingOnWays(texts, ways, view);
    final pins = [
      view,
      for (final way in ways)
        if (way.id != widget.chatId) _shownOf(way.id),
    ].fold(0, (sum, one) => sum + one.state.pins.length);
    // The desk tells of a mail several times: that it came, and that it was read.
    // Only what somebody can see makes the conversation anew.
    final besides = mailsBesideProvider(widget.chatId);
    ref.watch(besides.select((talks) => DrawnTalks(talks, isSeen: _seesMails)));
    final mails = ref.read(besides);
    final ids = {
      for (final way in ways) way.id,
      for (final talk in mails) talk.id,
    };
    final allHidden = ids.isEmpty
        ? const <String>{}
        : ref.watch(hiddenWaysProvider).intersection(ids);
    // One that was shown alone may be gone.
    final hidden = allHidden.length == ids.length
        ? const <String>{}
        : allHidden;
    ref.listen(hiddenWaysProvider, (last, next) {
      if (ref.read(openChatProvider) != widget.chatId) return;
      _followWays(last ?? const {}, next);
    });
    for (final talk in mails) {
      final drawn = mailPartProvider(talk.id).select(DrawnMails.new);
      ref
        ..watch(drawn)
        ..listen(drawn, (before, now) {
          final (last, next) = (before?.part, now.part);
          if (before == null || !before.hasSameMails(now)) _finder.refresh();
          // What is held waits for the next frame, so there has to be one.
          if (before == null ||
              !before.hasSameMails(now) ||
              last?.loadFailure != next.loadFailure ||
              last?.failure != next.failure ||
              last?.hasOlder != next.hasOlder) {
            // Those that come late stand between what somebody reads already.
            _hasGrown && !(last?.isOpen ?? false)
                ? _holdPlace()
                : _holdUnlessAtEnd();
          }
          // The line above the messages is far away in a long conversation.
          if (next.failure case final failure?
              when last?.failure != failure && failure != MailFailure.gone) {
            say(
              texts.mailFailure(failure),
              way: (
                label: texts.tryAgain,
                go: () {
                  say(null);
                  ref.read(mailPartProvider(talk.id).notifier).again();
                },
              ),
            );
          }
        });
    }
    for (final way in ways) {
      if (way.id == widget.chatId) continue;
      ref
        ..watch(timelineProvider(way.id))
        ..listen(timelineProvider(way.id), (last, next) {
          // Later than the others: what is new there was seen by nobody yet.
          if (!(last?.isOpen ?? false) && next.isOpen && _isShown) {
            _findFirstIn(way.id, next);
            return _holdPlace();
          }
          // Something was done with one of its messages.
          if (next.failure != null && last?.failure == null) {
            say(texts.failure(next.failure!));
          }
          // Older ones can come between those that somebody reads.
          if (last?.messages != next.messages ||
              last?.loadFailure != next.loadFailure ||
              last?.hasOlder != next.hasOlder) {
            _holdUnlessAtEnd();
          }
        });
    }
    final mailWay = ref.watch(mailWayProvider);
    final parts = {
      for (final talk in mails) talk.id: ref.read(mailPartProvider(talk.id)),
    };
    _mailWay = mails
        .where((talk) => talk.id == mailWay && !parts[talk.id]!.isOver)
        .firstOrNull;
    if (mailWay != null && _mailWay == null && view.isOpen) {
      if (_mailFieldOf(mailWay).currentState?.answerText.text
          case final text?) {
        _hasLostMail = text.trim().isNotEmpty;
      }
      // It is gone, and not by the user. The field for messages gets no
      // keyboard: whoever goes on typing must not send a message.
      scheduleMicrotask(() {
        if (!mounted || ref.read(mailWayProvider) != mailWay) return;
        FocusManager.instance.primaryFocus?.unfocus();
        _toMessages();
      });
    }
    ref.listen(mailWayProvider, (last, next) => _onKind(last, next));
    final writesMail = _mailWay != null;
    final wayLanes = _wayLanes = _lanesOfWays(
      texts,
      ways,
      view,
      lanes,
      finder,
      mails,
      hidden: hidden,
    );
    final switched = _switched =
        wayLanes ??
        (ids.length < 2 || hidden.length < ids.length - 1
            ? null
            : WayLanes(
                ways,
                mails,
                texts,
                openId: widget.chatId,
                hidden: hidden,
                rows: const [],
                hasOlder: const {},
                accounts: _ownAddresses,
              ));
    final hasSeveral = switched != null && switched.ways.length > 1;
    final hasSwitches = hasSeveral && finder == null;
    final isUnfolded = hasSwitches && ref.watch(openSwitchesProvider);
    // Who the person is does not change with the way.
    final shownAs =
        ref.watch(joinedPeopleProvider).join(ways, mails: mails).firstOrNull ??
        chat;
    final address = ways.isNotEmpty
        // The tabs tell them apart.
        ? null
        : texts.apart(ref.watch(namesakesProvider)[widget.chatId]);
    final isInside =
        (_chatIn(ref.read(chatsProvider)) ??
            _chatIn(ref.read(chatsWithBotsProvider))) !=
        null;
    VoidCallback? on(
      Message? message,
      bool Function(Message) isPossible,
      void Function(Message) action,
    ) => message == null || !isPossible(message) ? null : () => action(message);
    // Without the field there are no tabs either.
    final canSend = view.state.isMember && view.state.rights.canSend;
    MailRow? mailAt(String? key) => key == null
        ? null
        : _merged?.where((one) => one.key == key).firstOrNull?.mail;
    final rows = lanes.rows ?? view.rows;
    final merged = _merged;
    // The chat of the message that the keyboard is at.
    WayRow? elsewhere(String? key) => key == null
        ? null
        : _elsewhere.where((one) => one.key == key).firstOrNull;
    final there = elsewhere(_focused);
    final row = _focused == null
        ? null
        : there?.message ??
              rows.rows.where((r) => r.message.key == _focused).firstOrNull;
    final focused = switch (_tile) {
      final tile? when row != null && tile < row.album.length =>
        row.album[tile],
      _ => row?.message,
    };
    final isAlbum = row != null && row.album.isNotEmpty && _tile == null;
    final home = there?.way?.view ?? view;
    final hands = _hands(there?.way?.chat.id);
    // Without a chosen message these are about what somebody else said last, in
    // whatever way. Nobody means one that is hidden.
    final seen = rows.messages;
    final last = merged
        ?.where((one) => one.message != null && !one.row.message.isMine)
        .firstOrNull;
    final about =
        focused ??
        last?.row.message ??
        (merged == null ? seen.where((m) => !m.isMine).firstOrNull : null);
    final aboutHome = focused != null ? home : last?.way?.view ?? view;
    final aboutHands = focused != null ? hands : _hands(last?.way?.chat.id);
    // A chosen one whose time is over says so. No other takes its place.
    final toEdit = focused != null && home.mayEdit(focused)
        ? focused
        : (there == null ? seen : home.messages)
              .where(home.canEdit)
              .firstOrNull;
    final failed = [
      for (final id in _chatsHere)
        if (_shownOf(id) case final one
            when one.state.isMember && one.failed.isNotEmpty)
          id,
    ];
    final handlers = <AppAction, VoidCallback?>{
      AppAction.focusComposer: () => writesMail
          ? _mailField?.answerFocus.requestFocus()
          : composerFocus.requestFocus(),
      AppAction.retryFailed: failed.isEmpty
          ? null
          : () {
              for (final id in failed) {
                unawaited(
                  ref.read(timelineProvider(id).notifier).retryFailed(),
                );
              }
            },
      AppAction.scrollUp: view.isOpen ? _scroll.pageUp : null,
      AppAction.scrollDown: view.isOpen ? _scroll.pageDown : null,
      AppAction.scrollToTop: view.isOpen ? _scroll.toOldest : null,
      AppAction.toNewest: view.isOpen ? _scroll.toNewest : null,
      AppAction.previousMessage: view.isOpen ? _scroll.focusOlder : null,
      AppAction.nextMessage: view.isOpen ? _scroll.focusNewer : null,
      AppAction.copyMessage: on(
        focused,
        (m) => _hasText(m) || m.content is PlaceContent,
        _copyText,
      ),
      // Never without a chosen message: nothing brings its text back.
      AppAction.takeBackFailed: on(
        focused,
        (m) => home.state.isMember && TimelineView.failedOf(m).isNotEmpty,
        (m) => unawaited(hands._timeline.cancelFailed(m)),
      ),
      AppAction.reply: on(about, aboutHome.canReply, aboutHands.reply),
      AppAction.replyInThread: on(
        about,
        aboutHome.canReplyInThread,
        aboutHands.replyInThread,
      ),
      AppAction.nextLane: wayLanes == null ? _laneBeside(1) : _wayBeside(1),
      AppAction.previousLane: wayLanes == null
          ? _laneBeside(-1)
          : _wayBeside(-1),
      AppAction.laneMenu: wayLanes != null
          ? () => _openWayMenu(
              wayLanes.open,
              _tabs.currentState?.placeOf(wayLanes.open.id) ??
                  (writesMail ? Rect.zero : fieldPlace()),
            )
          : lanes.selected == null || !canSend
          ? null
          : () => openLaneMenu(
              lanes.selected!,
              _tabs.currentState?.placeOf(lanes.selected!.key) ?? fieldPlace(),
            ),
      AppAction.finishLane: lanes.selected?.threadId == null || !canSend
          ? null
          : () => _finishLane(lanes.selected!),
      AppAction.highlightLane: wayLanes == null
          ? _onlyChosen(lanes, canSend: canSend)
          : () => _pressWay(wayLanes.open),
      AppAction.showAllLanes: lanes.filter.isAll && hidden.isEmpty
          ? null
          : showAllLanes,
      AppAction.toggleGraph: !hasSeveral || finder != null
          ? null
          : () => _showGraph(isOn: !hasGraph),
      AppAction.openSwitches: !hasSeveral || finder != null
          ? null
          : ref.read(openSwitchesProvider.notifier).toggle,
      for (final (i, action) in AppAction.toggleLanes.indexed)
        action: wayLanes != null
            ? switch (wayLanes.ways.elementAtOrNull(i)) {
                final way? when hasSeveral && finder == null =>
                  () => _toggleWay(way),
                _ => null,
              }
            : switch (lanes.tabs.elementAtOrNull(i)) {
                final tab? when canSend && tab.isLane => () => _toggleLane(tab),
                _ => null,
              },
      AppAction.react: on(about, aboutHome.canReact, aboutHands._reactByKey),
      AppAction.editLastMessage: focused != null && home.canChangePoll(focused)
          ? () => changePoll(focused, chat: hands.chatId)
          : toEdit == null
          ? null
          : () => hands.edit(toEdit),
      AppAction.deleteMessage: isAlbum
          ? (row.album.every((m) => m.isMine && home.canDelete(m))
                ? () => row.album.forEach(hands._delete)
                : null)
          : on(focused, home.canDelete, hands._delete),
      AppAction.pinMessage: on(focused, home.canPin, hands._togglePin),
      AppAction.showAnswered: on(
        focused,
        (m) => m.replyTo != null,
        hands.showAnswered,
      ),
      AppAction.messageDetails: on(focused, (_) => true, hands.openDetails),
      AppAction.reportMessage: on(
        focused,
        (m) => home.state.isMember && home.state.canReport(m),
        hands._report,
      ),
      AppAction.openPins: pins > 0 ? _openPins : null,
      AppAction.openThreads: view.isOpen ? _openThreads : null,
      AppAction.attachFiles: canAttach(view)
          ? () => attach(fieldPlace())
          : null,
      AppAction.recordVoiceMessage: canRecord(view) ? _voice.start : null,
      AppAction.shareLocation: canAttach(view) ? _sharePlace : null,
      AppAction.newPoll: canStartPoll(view) ? startPoll : null,
      AppAction.scheduleMessage: canSchedule(view) ? schedule : null,
      AppAction.playVoiceMessage: _playByKey(focused, hands.chatId),
      AppAction.openAttachment: on(focused, _hasFile, hands.openAttachment),
      AppAction.saveAttachment: system.canSave
          ? on(focused, _hasFile, (m) => hands._handOut(m, WayOut.save))
          : null,
      AppAction.shareAttachment: system.canShare
          ? on(focused, _hasFile, (m) => hands._handOut(m, WayOut.share))
          : null,
      AppAction.forward: on(focused, _isSticker, hands._forward),
      // What belongs to the field for messages.
      if (writesMail)
        for (final action in const [
          AppAction.recordVoiceMessage,
          AppAction.shareLocation,
          AppAction.newPoll,
          AppAction.scheduleMessage,
        ])
          action: null,
      if (writesMail)
        AppAction.attachFiles: () => _mailField?.attach(Rect.zero),
      if (writesMail && _focused == null)
        AppAction.reply: () => _mailField?.answerFocus.requestFocus(),
      if (mailAt(_focused) case final row?) ..._handlersOfMail(row),
      AppAction.searchChat: _openFinder,
      AppAction.nextHit: finder?.hasOlder ?? false ? _finder.older : null,
      AppAction.previousHit: finder?.hasNewer ?? false ? _finder.newer : null,
    };
    // The keys mean what lies on top.
    final isCovered = AppStage.isCovered(context);
    final canDrop =
        canAttach(view) && !writesMail && (!isCovered || isPreviewing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      canDrop ? drops.take(takeDropped) : drops.leave(takeDropped);
      showWaiting();
    });
    final wayTabs = !_hasWayTabs(lanes)
        ? null
        : wayLanes?.tabs(
            context,
            lanes,
            isStill: !_hasGrown,
            key: _tabs,
            link: _toTabs,
            onPressed: _pressWay,
            onMenu: _openWayMenu,
            onLook: _lookAtWay,
            onThread: chooseLane,
            onThreadMenu: openLaneMenu,
            onRest: _openOtherWays,
          );
    final toast = _toast(texts, view);
    // Beside the title there is only room for it in a wide window.
    final width = media.size.width - (isNarrow ? 0 : AppSplit.listWidth);
    final scale = media.textScaler.scale(1);
    final barWidth = 400 * scale;
    final hasBar =
        !lanes.filter.isAll ||
        finder == null && !_waitsForWays && _missing.isNotEmpty;
    final hasBarInRow =
        hasBar &&
        finder == null &&
        width - safe.horizontal - 28 > barWidth + 300 * scale;
    if (!hasBar || hasBarInRow) _laneBar = 0;
    final built = <int, Widget>{};
    _rowsBefore = _rowsNow;
    _rowsNow = {};
    final out = ref.watch(outServiceProvider(widget.chatId));
    final title = Row(
      children: [
        if (isNarrow) ...[
          AppGlass(isOnEdge: true, child: BackCorner(size: floatHeight)),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: AppTitlePill(
            key: _title,
            avatar: (size) => ChatAvatar(
              chat: shownAs,
              id: widget.chatId,
              size: size,
              isEnd: true,
            ),
            title: chat == null && ending != null
                ? texts.endedName(ending)
                : texts.chatName(shownAs),
            subtitle: isUnsigned
                ? texts.chatUnconfirmed
                : isUnencrypted
                ? texts.chatUnencrypted
                : address ??
                      (out != null
                          ? (scale >= 1.3
                                ? texts.serviceNotConnectedRow
                                : texts.serviceNotConnected(
                                    foreignName(out.name),
                                  ))
                          : ways.isNotEmpty
                          ? texts.wayNames(ways, mails: mails).join(' · ')
                          : chat == null || chat.looksDirect
                          ? chat?.bridge?.name
                          : texts.members(chat)),
            warns: isUnencrypted || isUnsigned,
            warnIcon: isUnencrypted ? AppIcons.unlocked : AppIcons.warning,
            pressHint: texts.chatOpenDetails,
            onPressed: isInside
                ? () => _open(ChatDialog(chatId: widget.chatId))
                : null,
          ),
        ),
        if (pins > 0) ...[
          const SizedBox(width: 8),
          AppCountButton(
            icon: AppIcons.pin,
            count: pins,
            label: texts.pinsCount(pins),
            shortcut: isTouchPlatform
                ? const []
                : shortcutOf(context, AppAction.openPins),
            onPressed: _openPins,
          ),
        ],
      ],
    );
    // At the other end than the way back.
    final switches = ref.read(openSwitchesProvider.notifier);
    final AppWayFoldButton? fold;
    if (!hasSwitches) {
      fold = null;
    } else {
      final only = switched.alone == null
          ? null
          : switched.ways.firstWhere(switched.isShown);
      final news = [
        for (final way in switched.ways)
          if (!switched.isShown(way)) switched.unreadIn(way),
      ].fold(0, (a, b) => a + b);
      final said = hidden.isEmpty ? null : _saidOfHidden(texts, switched.ways);
      fold = AppWayFoldButton(
        isOpen: isUnfolded,
        label: [
          texts.waysSwitches,
          ?said,
          if (news > 0) texts.laneUnread(news),
        ].join(', '),
        hint: said ?? texts.actionOpenSwitches,
        shortcut: isTouchPlatform
            ? const []
            : shortcutOf(context, AppAction.openSwitches),
        only: only == null
            ? null
            : (
                icon: only.look.icon,
                color: only.ownColorIn(AppTheme.of(context)),
              ),
        isPartial: hidden.isNotEmpty,
        count: news,
        onPressed: switches.toggle,
        onHold: () => _showGraph(isOn: !hasGraph),
        holdLabel: texts.actionToggleGraph,
      );
    }
    final sign = _signOf(texts, lanes);
    return AppActions(
      handlers: isCovered
          ? {for (final action in handlers.keys) action: null}
          : handlers,
      // The layer at the top and the glass below look at what lies behind them
      // only once.
      child: BackdropGroup(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              bottom: media.viewInsets.bottom,
              child: ValueListenableBuilder(
                valueListenable: _bottom,
                builder: (_, bottom, _) => _content(
                  texts,
                  view,
                  chat,
                  safe,
                  ending,
                  finder,
                  bottom: _belowMessages(bottom, safe, lanes, canSend: canSend),
                  lanes: lanes,
                  toast: toast,
                  writing: typing,
                  built: built,
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: safe.left,
              right: safe.right,
              child: AppWindowRow(
                padding: EdgeInsetsDirectional.only(
                  start: isNarrow ? 10 : 14,
                  end: 14,
                ).resolve(Directionality.of(context)),
                child: finder != null
                    ? AppMeasured(
                        onHeight: (height) => setState(() => _bar = height),
                        child: FindBar(
                          focusNode: _findFocus,
                          onClose: _finder.close,
                        ),
                      )
                    : hasBarInRow || fold != null
                    ? Row(
                        children: [
                          Expanded(child: title),
                          if (hasBarInRow) ...[
                            const SizedBox(width: 12),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: barWidth),
                              child: _barOf(texts, lanes),
                            ),
                          ],
                          if (fold != null) ...[const SizedBox(width: 8), fold],
                        ],
                      )
                    : title,
              ),
            ),
            if (hasBar && !hasBarInRow)
              Positioned(
                top: safe.top + _barTop(safe, finder),
                left: safe.left + 14,
                right: safe.right + 14,
                child: AppMeasured(
                  onHeight: (height) {
                    if (height != _laneBar) setState(() => _laneBar = height);
                  },
                  child: _barOf(texts, lanes, isWide: true),
                ),
              ),
            Positioned(
              top: safe.top + _besideTop(safe, finder),
              left: safe.left + 14,
              right: safe.right + 14,
              child: AppMeasured(
                onHeight: (height) {
                  if (height != _playing) setState(() => _playing = height);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isNarrow)
                      PlayingBar(
                        slot: widget.chatId,
                        padding: const EdgeInsets.only(bottom: 8),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: safe.left + 14,
              right: safe.right + 14,
              bottom: 12 + media.viewInsets.bottom + safe.bottom,
              child: AppMeasured(
                onHeight: (height) {
                  final above = _measureAboveTabs(height, media, safe);
                  if ((above > 0) != (_aboveTabs > 0) && _columns.isNotEmpty) {
                    // The field may grow higher or less high now.
                    setState(() {});
                  }
                  _aboveTabs = above;
                  _bottom.value = height;
                  ref.read(bottomHeightsProvider).note(widget.chatId, height);
                  widget.stays?.bottom = height;
                },
                onLayout: _toTabs.moved,
                child: _mailWay != null
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ?wayTabs,
                          PersonMailField(
                            takesFocus: !isTouchPlatform || _hadKeyboard,
                            key: _mailFieldOf(_mailWay!.id),
                            talk: _mailWay!,
                            ownAddress: wayLanes?.of(_mailWay!.id)?.account,
                            sign: sign,
                            maxHeight:
                                _roomForField(media, safe, finder) -
                                (wayTabs == null
                                    ? 0
                                    : AppLaneTabs.heightOf(context)),
                            onStored: _onMailStored,
                          ),
                        ],
                      )
                    : ComposerArea(
                        chatId: widget.chatId,
                        ending: ending,
                        maxHeight: _roomForField(media, safe, finder),
                        controller: _text,
                        focusNode: composerFocus,
                        voice: _voice,
                        canAttach: canAttach(view),
                        canRecord: canRecord(view),
                        isTargetLost: _hasBegun && !_isFinding,
                        tabsKey: _tabs,
                        tabsLink: _toTabs,
                        way: switch (wayLanes?.open) {
                          null => null,
                          final way => (
                            name: way.name,
                            color: way.colorIn(AppTheme.of(context)),
                          ),
                        },
                        waySign: sign,
                        hidesTabs: wayLanes != null && !_hasWayTabs(lanes),
                        wayTabs: wayTabs,
                        actions: this,
                      ),
              ),
            ),
            if (hasSwitches)
              Positioned.fill(
                top: safe.top + _belowTitle(finder) - _belowHeader,
                bottom: media.viewInsets.bottom + safe.bottom,
                left: safe.left,
                right: safe.right,
                child: _switchesOf(
                  texts,
                  switched,
                  isOpen: isUnfolded,
                  hasGraph: hasGraph,
                ),
              ),
            Positioned.fill(
              child: ValueListenableBuilder(
                valueListenable: drops,
                builder: (context, isOver, _) => AppDropTarget(
                  // Then the preview is the target.
                  isVisible: isOver && !isPreviewing,
                  text: texts.attachDrop(foreignName(texts.chatName(chat))),
                  note: texts.attachDropNote,
                  padding: EdgeInsets.fromLTRB(
                    14,
                    safe.top + _headerHeight,
                    14,
                    14 + safe.bottom,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Who is writing in [chat], or null. With one person the orb says enough.
  AppWriting? _writingIn(
    AppLocalizations texts,
    TimelineView view,
    Chat? chat,
  ) => switch (_typingIn(texts, view, chat)) {
    null => null,
    final said => AppWriting(
      label: said,
      words: said == texts.typingDirect ? null : said,
    ),
  };

  String? _typingIn(AppLocalizations texts, TimelineView view, Chat? chat) =>
      !view.isOpen || !view.state.isMember || view.state.typing.isEmpty
      ? null
      : texts.typing(
          view.state.typing,
          isDirect:
              chat != null &&
              !view.state.typing.any((p) => chat.namesPerson(p.id)),
          shared: identical(view.messages, _namesOf)
              ? _sharedNames
              : view.sharedNames,
        );

  /// The same in all ways to a person, with the service.
  AppWriting? _writingOnWays(
    AppLocalizations texts,
    List<Chat> ways,
    TimelineView open,
  ) {
    final names = texts.wayNames(ways);
    final hidden = ref.read(hiddenWaysProvider);
    final said = [
      for (final (i, way) in ways.indexed)
        // What comes on a hidden one is not seen either.
        if (!hidden.contains(way.id))
          if (_typingIn(
                texts,
                way.id == widget.chatId ? open : _shownOf(way.id),
                way,
              )
              case final typing?)
            (names[i], texts.typingThere(names[i], typing), lookOfWay(way)),
    ];
    final shown =
        ways.length +
        ref.read(mailsBesideProvider(widget.chatId)).length -
        hidden.length;
    final isLit = !ref.read(laneGraphProvider) && shown > 1;
    return said.isEmpty
        ? null
        : AppWriting(
            label: said.map((one) => one.$2).join(' · '),
            words: said.map((one) => one.$1).join(' · '),
            // With two at once the words alone say it.
            way: isLit && said.length == 1
                ? said.single.$3.color(AppTheme.of(context).colors)
                : null,
          );
  }

  /// The rows as they were built last, by their keys, with all that went into
  /// each. One that has not changed stays the same widget, and then nothing in
  /// it is built anew.
  var _rowsBefore = const <String, (List<Object?>, Widget)>{};
  var _rowsNow = <String, (List<Object?>, Widget)>{};

  /// Whatever loads or plays only in sight looks where it is when it is built.
  /// So only plain words are kept.
  static bool _mayKeep(MessageRow row) =>
      row.album.isEmpty &&
      switch (row.message.content) {
        TextContent(:final preview) => preview == null,
        _ => false,
      };

  Widget _kept(String key, List<Object?> from, Widget Function() build) {
    final row = switch (_rowsNow[key] ?? _rowsBefore[key]) {
      final last? when listEquals(last.$1, from) => last,
      _ => (from, build()),
    };
    return (_rowsNow[key] = row).$2;
  }

  var _elsewhere = const <WayRow>[];
  List<String> _mergedKeys = const [];
  List<Object?>? _mergedOf;
  List<WayRow>? _merged;

  /// The ways beside the messages. Null with only one, and where the lanes of
  /// its threads stand in their place.
  WayLanes? _wayLanes;
  List<Object?>? _wayLanesOf;

  /// All ways to this person, for the switches. The same, unless the lanes of the
  /// threads of the only one that is shown have taken its place.
  WayLanes? _switched;

  /// The columns that have room beside the messages.
  List<int> get _columns =>
      _hidesGraph ? const [] : _wayLanes?.columns ?? _room.columns;

  /// It looks like one chat: no lines stand beside the messages, and no room is
  /// left for them, see [laneGraphProvider]. Lines of threads are always there.
  bool get _hidesGraph => _wayLanes != null && !ref.read(laneGraphProvider);
  int _bends(LanesView lanes) =>
      _wayLanes?.bends ?? bendsOf(lanes, _room.columns);

  WayLanes? _lanesOfWays(
    AppLocalizations texts,
    List<Chat> ways,
    TimelineView view,
    LanesView lanes,
    FinderView? finder,
    List<MailTalk> mails, {
    required Set<String> hidden,
  }) {
    final isAlone =
        !hidden.contains(widget.chatId) &&
        hidden.length == ways.length + mails.length - 1;
    _hidden = hidden;
    final merged = _mergedWith(view, lanes, finder, mails, hidden: hidden);
    // Only what is searched is shown, see [_mergedWith].
    if (finder != null && merged != null) {
      ways = [
        for (final way in ways)
          if (way.id == widget.chatId) way,
      ];
      hidden = const {};
    }
    if (ways.isEmpty ||
        lanes.rows != null ||
        lanes.wholeId != null ||
        // Alone it is a chat like any other, with its own lanes.
        isAlone && lanes.tabs.isNotEmpty) {
      return _wayLanes = null;
    }
    final others = {
      if (merged != null)
        for (final way in ways)
          if (way.id != widget.chatId) way.id: _shownOf(way.id),
    };
    final out = {
      for (final way in ways)
        if (ref.watch(outServiceProvider(way.id)) != null) way.id,
    };
    final from = [
      texts.localeName,
      for (final way in ways) out.contains(way.id),
      _seesMails,
      merged,
      merged == null ? view.rows : null,
      view.hasOlder,
      ...hidden,
      '',
      _mailWay?.id,
      ...ways,
      ...mails,
      for (final part in _mailsShown) part.hasOlder,
      view.isOpen,
      for (final other in others.values) other.isOpen && !other.hasOlder,
    ];
    if (_wayLanes != null && listEquals(from, _wayLanesOf)) return _wayLanes;
    _wayLanesOf = from;
    return WayLanes(
      ways,
      mails,
      texts,
      openId: _mailWay?.id ?? widget.chatId,
      hidden: merged != null
          ? hidden
          : {
              for (final way in ways)
                if (way.id != widget.chatId) way.id,
              for (final talk in mails) talk.id,
            },
      rows: merged == null
          ? [for (final key in view.rows.keys) (key, widget.chatId)]
          : [for (final one in merged) (one.key, _wayIdOf(one))],
      hasOlder: {
        if (!view.isOpen || view.hasOlder) widget.chatId,
        for (final MapEntry(key: id, value: other) in others.entries)
          if (!other.isOpen || other.hasOlder) id,
        for (final part in _mailsShown)
          if (part.hasOlder) part.id,
      },
      out: out,
      seesMails: _seesMails,
      accounts: _ownAddresses,
    );
  }

  Map<String, String> get _ownAddresses => {
    for (final one in ref.read(mailNowProvider).accounts) one.id: one.address,
  };

  String _wayIdOf(WayRow one) =>
      one.mail?.talkId ?? one.way?.chat.id ?? widget.chatId;

  /// The mails are among what somebody looks at, and are read as they come.
  bool get _seesMails =>
      _isInFront &&
      _isAtNewest &&
      _merged != null &&
      !_hidesOwn &&
      !_hidden.any(MailTalk.isIdOf);

  /// The mails that stand in the conversation now.
  List<MailWayView> _mailsShown = const [];

  MailPartView _partOf(String talkId) => ref.read(mailPartProvider(talkId));

  /// The ways that are not shown, see [hiddenWaysProvider].
  Set<String> _hidden = const {};

  /// The messages of this chat are not shown. Then the field writes a mail.
  bool get _hidesOwn => _hidden.contains(widget.chatId);

  /// What is shown with the messages of all ways to this person. Null where only
  /// this chat is shown: while somebody looks at one thread, and if nobody wants
  /// to see the other ways. While somebody searches, the other chats are left
  /// out.
  List<WayRow>? _mergedWith(
    TimelineView view,
    LanesView lanes,
    FinderView? finder,
    List<MailTalk> mails, {
    required Set<String> hidden,
  }) {
    final ways = ref.read(waysProvider(widget.chatId));
    if (finder != null) _hidden = hidden = const {};
    final hidesOwn = hidden.contains(widget.chatId);
    if (ways.isEmpty ||
        finder != null && mails.isEmpty ||
        lanes.rows != null ||
        lanes.wholeId != null ||
        !hidesOwn && hidden.length == ways.length + mails.length - 1) {
      _elsewhere = const [];
      _mailsShown = const [];
      _merged = _mergedOf = null;
      return null;
    }
    final others = <WayView>[
      // The search goes through this chat and the mails, so only these show.
      if (finder == null)
        for (final chat in ways)
          if (chat.id != widget.chatId && !hidden.contains(chat.id))
            (chat: chat, view: _shownOf(chat.id)),
    ];
    final parts = [
      for (final talk in mails)
        if (!hidden.contains(talk.id))
          if (_partOf(talk.id) case final part when !part.isOver)
            (id: talk.id, mails: part.mails, hasOlder: part.hasOlder),
    ];
    final from = [
      ...hidden,
      '',
      view.rows,
      view.hasOlder,
      for (final way in others) ...[way.view, way.chat],
      for (final part in parts) ...[part.id, part.mails, part.hasOlder],
    ];
    if (_merged case final same? when listEquals(from, _mergedOf)) return same;
    _mergedOf = from;
    _mailsShown = parts;
    final merged = _merged = mergeWays(
      hidesOwn ? null : view.rows.rows,
      others,
      hasOlder: view.hasOlder,
      mails: parts,
    );
    final keys = [for (final one in merged) one.key];
    if (!listEquals(keys, _mergedKeys)) _mergedKeys = keys;
    _elsewhere = [
      for (final one in merged)
        if (one.way != null) one,
    ];
    return merged;
  }

  final _unreadOwnOf = <String, (List<MessageRow>, String?, Set<String>)>{};

  /// [unreadOwn], once for each change of the rows of [chatId].
  Set<String> _unreadOwnIn(
    String chatId,
    List<MessageRow> rows,
    Chat? chat, {
    String? seenUpTo,
  }) {
    if (_unreadOwnOf[chatId] case (final of, final seen, final own)
        when identical(of, rows) && seen == seenUpTo) {
      return own;
    }
    final own = unreadOwn(rows, chat, seenUpTo: seenUpTo);
    _unreadOwnOf[chatId] = (rows, seenUpTo, own);
    return own;
  }

  /// Those whose messages stand between the ones of this chat.
  Iterable<Chat> get _otherWays => ref
      .read(waysProvider(widget.chatId))
      .where((chat) => chat.id != widget.chatId && !_hidden.contains(chat.id));

  late final _views = widget.stays?.views ?? <String, TimelineView>{};

  /// This chat and those whose messages stand between its own.
  Iterable<String> get _chatsHere => [
    widget.chatId,
    for (final chat in _otherWays) chat.id,
  ];

  /// The messages of a way. One that was open once is never empty again: until
  /// it is back, what was there stays.
  TimelineView _shownOf(String chatId, [TimelineView? now]) {
    final TimelineView view = now ?? ref.read(timelineProvider(chatId));
    if (view.isOpen) return _views[chatId] = view;
    return _views[chatId] ?? view;
  }

  static bool _canLoadOlder(TimelineView view) =>
      view.isOpen &&
      view.hasOlder &&
      !view.isLoadingOlder &&
      view.loadFailure == null;

  /// How many pages in a row of each way brought nothing. A server can go on
  /// like that for ever, so after a few of them only a press loads more.
  late final _fruitless = widget.stays?.fruitless ?? <String, int>{};
  bool _isFruitful(String chatId) =>
      (_fruitless[chatId] ?? 0) < _mostEmptyPages;
  bool _loadsByItself(String id) => _isFruitful(id) && _canLoadMoreOf(id);

  /// [id] is that of a chat or of a conversation by mail.
  bool _canLoadMoreOf(String id) => MailTalk.isIdOf(id)
      ? _partOf(id).canLoadOlder
      : _canLoadOlder(ref.read(timelineProvider(id)));
  int _loadedOf(String id) => MailTalk.isIdOf(id)
      ? _partOf(id).mails.length
      : ref.read(timelineProvider(id)).messages.length;
  Future<void> _loadOlderOf(String id) => MailTalk.isIdOf(id)
      ? ref.read(mailPartProvider(id).notifier).loadOlder()
      : ref.read(timelineProvider(id).notifier).loadOlder();

  /// Loads more of one way, wherever it ends among the others.
  Future<void> _loadWay(String chatId, {bool isAskedFor = false}) async {
    if (!mounted) return;
    if (isAskedFor) _fruitless.remove(chatId);
    if (!_loadsByItself(chatId)) return;
    final count = _loadedOf(chatId);
    await _loadOlderOf(chatId);
    // The state with the new messages comes a moment later.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    final isMore = _loadedOf(chatId) > count;
    _holdUnlessAtEnd();
    setState(
      () => isMore
          ? _fruitless.remove(chatId)
          : _fruitless[chatId] = (_fruitless[chatId] ?? 0) + 1,
    );
    _scroll.lookAgain();
  }

  /// Above the oldest message that is here of a way, where those of others go on
  /// further up: nobody may think that there was nothing. More come by
  /// themselves as soon as this is near.
  Widget _gapOf(AppLocalizations texts, String chatId) {
    if (_loadsByItself(chatId)) {
      scheduleMicrotask(() => unawaited(_loadWay(chatId)));
    }
    final isMail = MailTalk.isIdOf(chatId);
    final failure = isMail
        ? null
        : ref.read(timelineProvider(chatId)).loadFailure;
    final mailFailure = isMail ? _partOf(chatId).loadFailure : null;
    final older = isMail
        ? texts.mailsOlder
        : texts.wayOlder(_wayLanes?.of(chatId)?.name ?? '');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Center(
        child: mailFailure != null
            ? _mailFailure(texts, mailFailure, () => _loadOlderOf(chatId))
            : failure != null
            ? _failure(
                texts,
                failure,
                ref.read(timelineProvider(chatId).notifier).loadOlder,
              )
            : !_isFruitful(chatId)
            ? AppTextLink(
                label: older,
                onPressed: () => unawaited(_loadWay(chatId, isAskedFor: true)),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const AppSpinner(),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      older,
                      style: AppTheme.of(context).text(
                        AppTextSizes.caption,
                        color: AppTheme.of(context).colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  final _readBeside = <String, String>{};

  /// What stands in the conversation in sight is read, in whatever way it came.
  void _readElsewhere() {
    _beside.show(widget.chatId, {
      if (_merged != null) ...[
        for (final chat in _otherWays) chat.id,
        for (final part in _mailsShown) part.id,
      ],
    });
    for (final part in _mailsShown) {
      unawaited(ref.read(mailPartProvider(part.id).notifier).markRead());
    }
    if (_elsewhere.isEmpty) return;
    for (final chat in _otherWays) {
      final newest = ref
          .read(timelineProvider(chat.id))
          .messages
          .where((m) => m.delivery == null || m.delivery == Delivery.sent)
          .firstOrNull
          ?.id;
      if (chat.unread == 0 ||
          newest == null ||
          _readBeside[chat.id] == newest) {
        continue;
      }
      _readBeside[chat.id] = newest;
      unawaited(
        failureIn(
          () => ref
              .read(accountProvider)
              .markRead(chat.id, messageId: newest, tellOthers: false),
        ).then((failure) {
          if (failure != null && _readBeside[chat.id] == newest) {
            _readBeside.remove(chat.id);
          }
        }),
      );
    }
  }

  // Ways.

  void _switchTo(String chatId, {bool isAlone = false}) {
    widget.stays?.hadFocus =
        composerFocus.hasFocus || (_mailField?.answerFocus.hasFocus ?? false);
    // None of what is shown now stays.
    if (isAlone) _scroll.holdNewest(part: AppBubble.boxBelow, moves: true);
    ref.read(openChatProvider.notifier).open(chatId);
    if (isAlone) _ways.showOnly(chatId);
  }

  /// The field writes to this way from now on. Of the one that it writes to
  /// already only the messages are shown, and after that all again.
  void _pressWay(WayLane way) {
    _look.end();
    final isAlone = _wayLanes?.alone != null;
    if (way.isMail && way.id == _mailWay?.id) return _showOnlyMail(way.id);
    if (way.isMail) {
      _toMail(way.id);
      if (isAlone) _ways.showOnly(way.id);
      return;
    }
    if (way.id != widget.chatId) return _switchTo(way.id, isAlone: isAlone);
    if (_mailWay != null) {
      final hadKeyboard = _mailField?.answerFocus.hasFocus ?? false;
      _toMessages();
      if (isAlone) _ways.showOnly(widget.chatId);
      if (!isTouchPlatform || hadKeyboard) _focusComposer();
      return;
    }
    if (ref.read(lanesProvider(widget.chatId)).selected?.threadId != null) {
      _choose(null);
    } else {
      isAlone ? _ways.showAll() : _ways.showOnly(widget.chatId);
    }
    if (!isTouchPlatform) composerFocus.requestFocus();
  }

  /// The field for messages comes with the next frame.
  void _focusComposer() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted) composerFocus.requestFocus();
  });

  /// Shows only the mails of a conversation, and all again if it is so already.
  void _showOnlyMail(String talkId) =>
      _wayLanes?.alone == talkId ? _ways.showAll() : _ways.showOnly(talkId);

  HiddenWays get _ways => ref.read(hiddenWaysProvider.notifier);

  /// Without tabs the lines themselves are pressed, see [laneTabsProvider]. A
  /// thread of the open way is left by its tab, so then they are there.
  bool _hasWayTabs(LanesView lanes) =>
      ref.read(laneTabsProvider) && !_hidesGraph ||
      _mailWay == null && lanes.selected?.threadId != null;

  void _showGraph({required bool isOn}) {
    _look.end();
    ref.read(laneGraphProvider.notifier).set(isOn: isOn);
  }

  /// One switch for each way, in the order of the lines, and one for the lines
  /// themselves.
  Widget _switchesOf(
    AppLocalizations texts,
    WayLanes lanes, {
    required bool isOpen,
    required bool hasGraph,
  }) {
    final theme = AppTheme.of(context);
    String said(String name, {required bool isOn}) =>
        [name, isOn ? texts.wayShown : texts.laneHidden].join(', ');
    bool isTwin(WayLane way) =>
        lanes.ways
            .where((one) => one.look == way.look && one.isMail == way.isMail)
            .length >
        1;
    return AppWayFold(
      key: widget.stays?.switches,
      isOpen: isOpen,
      label: texts.waysSwitches,
      hint: isTouchPlatform ? texts.waysOnlyHold : texts.waysOnlyClick,
      onClose: ref.read(openSwitchesProvider.notifier).close,
      onLeft: () => (_mailWay == null ? composerFocus : _mailField?.answerFocus)
          ?.requestFocus(),
      switches: [
        for (final way in lanes.ways)
          if (!isTwin(way)
                  ? null
                  : [
                      if (way.talk case final talk?)
                        readableAddress(talk.address)
                      else if (way.chat!.contact case final person?)
                        texts.personAddress(person),
                      ?way.account,
                    ].join(' · ')
              case final detail)
            AppWaySwitch(
              icon: way.look.icon,
              name: way.nameIn(texts),
              detail: detail,
              color: way.ownColorIn(theme),
              isOn: lanes.isShown(way),
              count: lanes.isShown(way) ? 0 : lanes.unreadIn(way),
              label: [
                said(way.nameIn(texts), isOn: lanes.isShown(way)),
                ?detail,
                if (!lanes.isShown(way) && lanes.unreadIn(way) > 0)
                  texts.unread(lanes.unreadIn(way)),
              ].join(', '),
              onPressed: () => _toggleWay(way),
              onOnly: () => _showOnlyWay(way),
              onlyLabel: lanes.alone == way.id
                  ? texts.laneShowAll
                  : texts.wayOnlyThis,
            ),
        AppWaySwitch(
          icon: AppIcons.graph,
          name: texts.waysLines,
          isOn: hasGraph,
          label: said(texts.waysLines, isOn: hasGraph),
          onPressed: () => _showGraph(isOn: !hasGraph),
        ),
        // Last, so that it moves none of the others.
        if (lanes.hidden.isNotEmpty)
          AppWaySwitch(
            icon: AppIcons.eye,
            name: texts.laneShowAll,
            label: texts.laneShowAll,
            onPressed: _ways.showAll,
          ),
      ],
    );
  }

  /// The lines come in from the edge and the messages make room, or the other way
  /// round. What somebody reads stays where it is.
  void _followGraph() {
    if (_wayLanes == null) return;
    const part = _bubbleIn;
    _scroll.isAtNewest
        ? _scroll.glide(part: part)
        : _scroll.hold(part: part, moves: true);
  }

  /// Chooses where the text goes while no line and no tab does. With one of them
  /// it is not there: nobody needs two ways for the same.
  Widget? _signOf(AppLocalizations texts, LanesView threads) {
    final lanes = _wayLanes;
    if (lanes == null ||
        lanes.ways.length < 2 ||
        !_hidesGraph ||
        _hasWayTabs(threads)) {
      return null;
    }
    final open = lanes.open;
    return AppWaySign(
      icon: open.look.icon,
      color: open.ownColorIn(AppTheme.of(context)),
      label: texts.wayChosen(open.toldApart(texts)),
      onPressed: _openWays,
      onMenu: (place) => _openWayMenu(open, place),
      onRest: (isOn) => _lookAtWay(isOn ? open : null, isHeld: false),
    );
  }

  /// All ways, with the one that the field writes to.
  void _openWays(Rect place) {
    _look.end();
    final lanes = _wayLanes!;
    final texts = AppLocalizations.of(context);
    final open = lanes.open;
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.lanesLabel,
        closeLabel: texts.close,
        entries: [
          for (final way in lanes.ways)
            AppContextMenuEntry(
              lanes.spoken(texts, way),
              way.look.icon,
              // It is so already. Pressing a line twice shows only that one.
              way.id == open.id ? () {} : () => _pressWay(way),
              isChosen: way.id == open.id,
            ),
        ],
      ),
    );
  }

  /// From a line, or from a screen reader.
  void _chooseWay(WayLane way) {
    AppHaptics.of(context).mark();
    _pressWay(way);
  }

  VoidCallback? _wayBeside(int by) {
    final ways = _wayLanes!.ways;
    final to = ways.indexOf(_wayLanes!.open) + by;
    return to < 0 || to >= ways.length ? null : () => _pressWay(ways[to]);
  }

  void _lookAtWay(WayLane? way, {required bool isHeld}) {
    final canLook =
        way != null && _wayLanes?.alone == null && _wayLanes!.isShown(way);
    if (!isHeld) return _look.rest(canLook ? way.lane : null);
    if (canLook) {
      _look.hold(way.lane);
    } else {
      _look
        ..end()
        ..rest(null);
    }
  }

  void _openWayMenu(WayLane way, Rect place) {
    _look.end();
    final texts = AppLocalizations.of(context);
    final isOpen = way.id == (_mailWay?.id ?? widget.chatId);
    final isAlone = _wayLanes?.alone == way.id;
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: '${texts.wayMenu}: ${way.toldApart(texts)}',
        closeLabel: texts.close,
        entries: [
          if (!isOpen)
            AppContextMenuEntry(
              texts.laneWrite,
              AppIcons.edit,
              () => _pressWay(way),
            ),
          isAlone
              ? AppContextMenuEntry(
                  texts.laneShowAll,
                  AppIcons.eye,
                  showAllLanes,
                )
              : AppContextMenuEntry(
                  texts.wayOnlyThis,
                  AppIcons.laneOnly,
                  () => _showOnlyWay(way),
                ),
          if (!isAlone)
            _wayLanes!.isShown(way)
                ? AppContextMenuEntry(
                    texts.laneHide,
                    AppIcons.eyeOff,
                    () => _toggleWay(way),
                  )
                : AppContextMenuEntry(
                    texts.laneShow,
                    AppIcons.eye,
                    () => _toggleWay(way),
                  ),
          if (way.isOut)
            if (signInAgain(ref, way.id) case final go?)
              AppContextMenuEntry(texts.serviceSignInAgain, AppIcons.link, go),
          if (way.talk case final talk?)
            AppContextMenuEntry(
              texts.mailNewTo,
              AppIcons.mail,
              () => unawaited(writeMail(context, ref, to: talk)),
            ),
          AppContextMenuEntry(
            texts.samePerson,
            AppIcons.person,
            () => unawaited(
              openSamePerson(context, way.chat?.id ?? widget.chatId),
            ),
          ),
          if (way.talk case final talk?)
            if (shownAddress(talk.address) case final address)
              AppContextMenuEntry(
                texts.mailLaneCopy(address),
                AppIcons.copy,
                () => _copy(talk.address),
              ),
        ],
      ),
    );
  }

  void _openOtherWays(List<WayLane> ways, Rect place) {
    final texts = AppLocalizations.of(context);
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.waysLabel,
        closeLabel: texts.close,
        entries: [
          for (final way in ways)
            AppContextMenuEntry(
              _wayLanes!.spoken(texts, way),
              way.look.icon,
              () => _pressWay(way),
            ),
        ],
      ),
    );
  }

  /// Hides or shows the messages of one way, whatever is shown of the others.
  /// The last one stays, and so does one for which something stands in the field.
  /// Otherwise the field goes on with one that is shown.
  void _toggleWay(WayLane way) {
    _look.end();
    final lanes = _switched;
    if (lanes == null) return;
    final texts = AppLocalizations.of(context);
    if (!lanes.isShown(way)) return _ways.show(way.id);
    final left = lanes.ways.where((one) => one != way && lanes.isShown(one));
    if (left.isEmpty) return say(texts.laneLast);
    if (way.id == lanes.open.id) {
      final field = _mailField;
      final isBegun =
          drafts.targetOf(widget.chatId) != null && !way.isMail ||
          (way.isMail ? field?.answerText.text ?? '' : _text.text)
              .trim()
              .isNotEmpty;
      if (isBegun) return say(texts.wayInUse(way.name));
      // Messages first: nobody has asked for a mail.
      final next = left.where((one) => !one.isMail).firstOrNull ?? left.first;
      // This view is another one after that.
      final ways = _ways;
      if (next.isMail) {
        _toMail(next.id);
      } else if (next.id == widget.chatId) {
        _toMessages();
      } else {
        _holdPlaceOfWays();
        widget.stays?.hadFocus = composerFocus.hasFocus;
        ref.read(openChatProvider.notifier).open(next.id);
      }
      ways.hide(way.id);
      return;
    }
    _ways.hide(way.id);
  }

  /// What must not jump in a row: its bubble, or that of a mail.
  static RenderBox? _bubbleIn(BuildContext item) =>
      AppBubble.boxBelow(item) ?? LaneGoal.boxBelow(item);

  void _holdPlaceOfWays() {
    const part = _bubbleIn;
    _scroll.isAtNewest
        ? _scroll.holdNewest(part: part, moves: true)
        : _scroll.hold(part: part, hasHidden: true, moves: true);
  }

  /// Only [way] is shown, or all again if it is so already.
  void _showOnlyWay(WayLane way) {
    if (_switched?.alone == way.id) return showAllLanes();
    if (way.isMail) {
      _toMail(way.id);
    } else if (way.id != widget.chatId) {
      return _switchTo(way.id, isAlone: true);
    } else {
      _toMessages();
    }
    _ways.showOnly(way.id);
  }

  /// Other ways are hidden than before. Whoever reads keeps the place, and gets
  /// back to exactly the first one with the last of them unless they scrolled.
  void _followWays(Set<String> last, Set<String> next) {
    const part = _bubbleIn;
    if (last.isEmpty) _home = _scroll.placeNow(part: part);
    final home = _home;
    final isStill = home != null && _scroll.isStillAt(home);
    if (next.isEmpty) {
      _home = null;
      isStill && home.isAtEnd || !isStill && _scroll.isAtNewest
          ? _scroll.holdNewest(part: part, moves: true)
          : _scroll.hold(
              part: part,
              backTo: isStill ? home : null,
              hasHidden: true,
              moves: true,
            );
    } else if (isStill ? home.isAtNewest : _isAtNewest) {
      _scroll.holdNewest(part: part, moves: true);
    } else {
      _scroll.hold(part: part, hasHidden: true, moves: true);
    }
    // The view says it again once it stands.
    _isAtNewest = false;
    final texts = AppLocalizations.of(context);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        next.isEmpty
            ? texts.laneAllShown
            : _saidOfHidden(texts, _switched?.ways ?? const [], hidden: next),
        Directionality.of(context),
      ),
    );
  }

  /// "Only Signal", or which ones are missing if several are left.
  String _saidOfHidden(
    AppLocalizations texts,
    List<WayLane> ways, {
    Set<String>? hidden,
  }) {
    bool isShown(WayLane way) => !(hidden ?? _hidden).contains(way.id);
    final shown = ways.where(isShown);
    return shown.length == 1
        ? texts.wayOnly(shown.single.name)
        : texts.waysOff(
            [
              for (final way in ways)
                if (!isShown(way)) way.name,
            ].join(', '),
          );
  }

  /// Says that not all lanes of this chat are shown, or that a way is not here.
  /// What is hidden of the ways is said by the button for them.
  Widget _barOf(
    AppLocalizations texts,
    LanesView lanes, {
    bool isWide = false,
  }) => lanes.filter.isAll
      ? _missingBar(texts, isWide: isWide)
      : _laneBarOf(texts, lanes, isWide: isWide);

  /// Says which ways are not here. The others are shown meanwhile.
  Widget _missingBar(AppLocalizations texts, {required bool isWide}) {
    final missing = _missing;
    final failure = missing.map((one) => one.$2).nonNulls.firstOrNull;
    final theme = AppTheme.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: AppLaneBar(
        symbol: AppLaneSymbol(missing.first.$1.look.icon),
        color: missing.first.$1.colorIn(theme),
        title: texts.wayNotHere(missing.map((one) => one.$1.name).join(', ')),
        detail: failure == null ? texts.wayNotHereText : texts.failure(failure),
        actionLabel: texts.tryAgain,
        actionIcon: AppIcons.retry,
        isWide: isWide,
        onAction: _askMissingAgain,
      ),
    );
  }

  void _askMissingAgain() {
    for (final (way, _) in _missing) {
      way.isMail
          ? ref.read(mailPartProvider(way.id).notifier).again()
          : unawaited(ref.read(timelineProvider(way.id).notifier).open());
    }
  }

  /// Of the height between what floats at the top and the keyboard, so much
  /// always belongs to the messages.
  static const _shareOfMessages = 0.4;

  double _roomForField(MediaQueryData media, EdgeInsets safe, FinderView? f) {
    final height =
        media.size.height -
        media.viewInsets.bottom -
        _coveredTop(safe, f) -
        AppTopEdge.reach -
        // The bends of the lanes, unless a bar covers them.
        (_columns.isEmpty || _aboveTabs > 0
            ? 0
            : AppLaneLines.turnOf(
                math.max(
                  _columns.length - 1,
                  _bends(ref.read(lanesProvider(widget.chatId))),
                ),
              ));
    return height * (1 - _shareOfMessages) - 12 - safe.bottom;
  }

  /// The lanes grow when a chat is opened for the first time, not again and again
  /// while somebody goes from one to the next. What begins later was not there.
  void _growOnce() {
    if (_hasGrown) return;
    _hasGrown = true;
    final ways = ref.read(waysProvider(widget.chatId));
    if (ref
            .read(grownChatsProvider)
            .add(ways.firstOrNull?.id ?? widget.chatId) &&
        _columns.isNotEmpty) {
      _motion.grow();
    }
  }

  /// What the user sends here runs up its lane. A message that goes on with a
  /// block has no node of its own, so nothing moves for it.
  void _moveSent(TimelineView last, TimelineView next) {
    final sent = next.messages.firstOrNull;
    if (sent == null ||
        !sent.isMine ||
        sent.delivery != Delivery.sending ||
        last.messages.any((message) => message.key == sent.key)) {
      return;
    }
    final row = next.rows.rows.first;
    if (row.isFirst && row.message.key == sent.key) _motion.sent(sent.key);
  }

  /// The lanes come, go or get more room only while somebody looks at the end.
  /// Whatever is read there stays where it is.
  void _makeRoom() {
    final lanes = ref.read(lanesProvider(widget.chatId));
    if (!_room.isNew(lanes, isAtEnd: _isAtNewest)) return;
    if (!_scroll.isAtNewest) _scroll.hold(part: AppBubble.boxBelow);
    setState(() => _room.take(lanes));
  }

  /// With large text the title is higher than the room that it has.
  void _measureTitle() {
    final title = _title.currentContext?.findRenderObject();
    if (!mounted || title is! RenderBox) return;
    if (_wayLanes == null && _columns.isEmpty) return;
    final end = title.localToGlobal(
      Offset(0, title.size.height),
      ancestor: context.findRenderObject(),
    );
    if ((end.dy + 4 - _titleEnd).abs() > 0.5) {
      setState(() => _titleEnd = end.dy + 4);
      widget.stays?.titleEnd = _titleEnd;
    }
  }

  double _measureAboveTabs(
    double height,
    MediaQueryData media,
    EdgeInsets safe,
  ) {
    final tabs = _toTabs.tabs?.visible;
    if (!mounted || tabs == null) return 0;
    _tabsShare = (tabs.height / AppLaneTabs.heightOf(context)).clamp(0, 1);
    final view = context.findRenderObject()! as RenderBox;
    final top = view.globalToLocal(tabs.topLeft).dy;
    final bottom =
        view.size.height - 12 - media.viewInsets.bottom - safe.bottom;
    return math.max(0, top - (bottom - height));
  }

  /// The messages end above what floats at the bottom, and above the bends of
  /// the lanes into their tabs. A bar above the tabs covers those.
  double _belowMessages(
    double height,
    EdgeInsets safe,
    LanesView lanes, {
    required bool canSend,
  }) {
    final least = height + 24 + safe.bottom;
    final hasTabs = _wayLanes != null
        ? _hasWayTabs(lanes)
        : canSend && lanes.tabs.isNotEmpty;
    if (!hasTabs || _columns.isEmpty) return least;
    return math.max(
      least,
      height -
          _aboveTabs -
          AppLaneTabs.rimOf(context) +
          12 +
          safe.bottom +
          AppLaneLines.turnOf(_bends(lanes)) * _tabsShare,
    );
  }

  /// Where the conversation begins below what floats at the top.
  double _besideTop(EdgeInsets safe, FinderView? finder) => _laneBar == 0
      ? _belowTitle(finder)
      : _barTop(safe, finder) + _laneBar + 8;

  /// With large text the title is higher than the room that it has.
  double _barTop(EdgeInsets safe, FinderView? finder) =>
      math.max(_belowTitle(finder), finder == null ? _titleEnd - safe.top : 0);

  double _belowTitle(FinderView? finder) => finder == null
      ? _headerHeight
      : _headerHeight + math.max(0, _bar - AppFloat.heightOf(context));

  /// The lowest edge of what floats at the top.
  double _coveredTop(EdgeInsets safe, FinderView? finder) =>
      safe.top +
      _besideTop(safe, finder) +
      _playing -
      // A bar has another gap below it than the title.
      (_playing > 0 || _laneBar > 0 ? 8 : _belowHeader);

  /// Called again when only [bottom] has changed. Then the messages in [built]
  /// are the same.
  Widget _content(
    AppLocalizations texts,
    TimelineView view,
    Chat? chat,
    EdgeInsets safe,
    ChatEnding? ending,
    FinderView? finder, {
    required double bottom,
    required LanesView lanes,
    required Widget? toast,
    required AppWriting? writing,
    required Map<int, Widget> built,
  }) {
    final theme = AppTheme.of(context);
    // One way that does not come holds up none of the others.
    final hasOthers = _merged != null && !_waitsForWays;
    if (!view.isOpen && !hasOthers ||
        !_hasGrown && waitsForLanes(lanes, view.state)) {
      // The reason stands at the lower edge.
      if (ending != null) return const SizedBox();
      return Center(
        child: view.isMissing && view.loadFailure == null && _wayLanes != null
            ? Padding(
                padding: const EdgeInsets.all(24),
                child: AppNotice(
                  icon: AppIcon(AppIcons.clock),
                  text: texts.wayNotHere(_wayLanes!.open.name),
                  actions: [
                    AppButton(
                      label: texts.tryAgain,
                      onPressed: () => unawaited(_timeline.open()),
                    ),
                  ],
                ),
              )
            : view.loadFailure == null
            ? const AppLateSpinner()
            : Padding(
                padding: const EdgeInsets.all(24),
                child: _failure(texts, view.loadFailure!, _timeline.open),
              ),
      );
    }
    final shown = lanes.rows ?? view.rows;
    final wayLanes = _wayLanes;
    final hasSeveral = wayLanes != null && wayLanes.ways.length > 1;
    final merged = _merged;
    final count = merged?.length ?? shown.rows.length;
    // Null for a mail.
    MessageRow? rowAt(int i) =>
        merged == null ? shown.rows[i] : merged[i].message;
    String keyAt(int i) =>
        merged == null ? shown.rows[i].message.key : merged[i].key;
    DateTime timeAt(int i) =>
        merged == null ? shown.rows[i].message.time : merged[i].time;
    final hidesOwn = _hidesOwn;
    WayView? wayOf(int i) => merged?[i].way;
    final ownId = ref.read(accountProvider).identity?.userId;
    final others = [
      if (merged != null && finder == null)
        for (final way in _otherWays) _shownOf(way.id),
    ];
    final parts = [
      if (merged != null)
        for (final talk in ref.read(mailsBesideProvider(widget.chatId)))
          if (!_hidden.contains(talk.id))
            if (_partOf(talk.id) case final part when !part.isOver)
              (id: talk.id, part: part),
    ];
    final notOpen = parts.where((one) => one.part.failure != null).firstOrNull;
    final waysHere = [
      if (!hidesOwn) widget.chatId,
      if (finder == null)
        for (final way in _otherWays) way.id,
      for (final one in parts) one.id,
    ];
    final stuck = [
      if (merged != null)
        for (final id in waysHere)
          if (!_isFruitful(id) && _canLoadMoreOf(id)) id,
    ];
    final hasOlder = view.hasOlder && lanes.reachesFurther;
    final canLoad = hasOlder && view.loadFailure == null;
    final isWhole = lanes.wholeId != null;
    final reach = lanes.whole?.reach ?? ThreadReach.loading;
    if (count == 0 && isWhole && reach == ThreadReach.loading) {
      return Center(
        child: Semantics(
          label: texts.threadLoading,
          child: const AppLateSpinner(),
        ),
      );
    }
    if (count == 0 &&
        (view.isOpen && !view.hasOlder || isWhole || hidesOwn) &&
        parts.every((one) => one.part.isOpen && !one.part.hasOlder) &&
        others.every((other) => other.isOpen && !other.hasOlder)) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: isWhole
                  ? _aboveThread(texts, lanes.whole!, isEmpty: true)
                  : Text(
                      ref.read(keptChatsProvider) == null
                          ? texts.conversationEmpty
                          : texts.olderElsewhere,
                      textAlign: TextAlign.center,
                      style: theme.text(
                        AppTextSizes.small,
                        color: theme.colors.textMuted,
                      ),
                    ),
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: bottom - 12,
            child: Center(child: toast),
          ),
        ],
      );
    }
    final ownNew = _firstNewIn(view, lanes);
    if (!_hasGrown && merged != null) {
      if (_waitsForWays) return const Center(child: AppLateSpinner());
      final stays = widget.stays;
      _ownAtFirst = ownNew;
      _firstOfAll = stays != null && stays.hasBegun
          ? stays.firstNew
          : _firstUnreadOfAll(view, ownNew);
      stays
        ?..firstNew = _firstOfAll
        ..hasBegun = true;
    }
    _growOnce();
    final now = clockTime();
    // What is said of a time changes with the minute.
    final minute = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    final said = <int, RowLanes>{};
    RowLanes lanesOf(int i) =>
        said[i] ??= RowLanes.of(rowAt(i)!, _lanes.graphOf, _room.columns);
    // What came while nobody looked counts again by itself.
    final firstNew = merged != null && ownNew == _ownAtFirst
        ? _firstOfAll
        : ownNew;
    bool startsNew(int i) =>
        firstNew != null &&
        (rowAt(i)?.contains(firstNew) ?? keyAt(i) == firstNew);
    final single = lanes.single;
    // Only with one other person is there one place where they are.
    final seenUpTo = single == null || !(chat?.looksDirect ?? false)
        ? null
        : view.state.seenUpToOf[single.threadId];
    final unreadHere = [
      _unreadOwnIn(widget.chatId, shown.rows, chat, seenUpTo: seenUpTo),
      if (merged != null)
        for (final way in _otherWays)
          _unreadOwnIn(way.id, _shownOf(way.id).rows.rows, way),
    ];
    bool saysSent(MessageRow row) =>
        row.message.isMine &&
        row.messages.any((m) => unreadHere.any((own) => own.contains(m.key)));
    // Only where the same person can have read up to several places.
    final hasSeveralChats = merged != null && others.isNotEmpty;
    Color? edgeOf(WayLane? lane) =>
        hasSeveralChats ? lane?.look.color(theme.colors) : null;
    final firstOfThread = _firstOfThreads([
      for (var i = 0; i < count; i++) ?rowAt(i)?.message,
    ]);
    MessageRow? rowOf(String key) {
      for (var i = 0; i < count; i++) {
        if (keyAt(i) == key) return rowAt(i);
      }
      return null;
    }

    String homeOf(String key) =>
        merged?.where((one) => one.key == key).firstOrNull?.way?.chat.id ??
        widget.chatId;

    // Asked for in every frame while the messages move.
    final days = <(int, int, int), String>{};
    String day(DateTime time) {
      final DateTime(:year, :month, :day) = time.toLocal();
      return days[(year, month, day)] ??= texts.day(time, now);
    }

    final topOfLanes = _laneBar == 0
        ? _titleEnd + _playing
        : safe.top + _besideTop(safe, finder) + _playing;
    final query = finder?.query;
    final found = query == null || query.isTooShort ? null : query;
    return FocusTraversalGroup(
      child: AppTimelineView(
        key: widget.stays?.timeline,
        controller: _scroll,
        ids: merged == null ? shown.keys : _mergedKeys,
        startAt: firstNew == null ? null : shown.rowOf(firstNew),
        notice: toast,
        lanes: wayLanes != null
            ? wayLanes.lines(
                context,
                rowAt: (i) => AppLaneRow(
                  wayLanes.graphOf(keyAt(i)),
                  // Each mail stands for itself.
                  hasNode: (rowAt(i)?.isFirst ?? true) || startsNew(i),
                ),
                tabs: _hasWayTabs(lanes) ? _toTabs : null,
                isAway: _hidesGraph,
                edge: 14 + (_isRtl ? safe.right : safe.left),
                side: MessageView.side,
                top: topOfLanes,
                look: _look,
                motion: _motion,
                onChosen: _chooseWay,
                onFirst: (way) {
                  for (var i = count - 1; i >= 0; i--) {
                    if (wayLanes.graphOf(keyAt(i))?.own == way.lane) {
                      return _scroll.show(keyAt(i));
                    }
                  }
                },
                onMenu: _openWayMenu,
              )
            : laneLines(
                context,
                lanes,
                _lanes,
                columns: _room.columns,
                rowAt: (i) => AppLaneRow(
                  lanesOf(i).graph,
                  hasNode: rowAt(i)!.isFirst || startsNew(i),
                ),
                tabs: _toTabs,
                edge: 14 + (_isRtl ? safe.right : safe.left),
                side: MessageView.side,
                top: topOfLanes,
                onRoot: (threadId) => unawaited(_show(threadId)),
                look: _look,
                motion: _motion,
                onMenu: (tab, place) => openLaneMenu(tab, place),
              ),
        toNewestLabel: (arrived) =>
            arrived == 0 ? texts.toNewest : texts.arrived(arrived),
        // The field stands 14 from the edge.
        toNewestEnd:
            14 + AppComposer.inside + (_isRtl ? safe.left : safe.right),
        topPadding: _coveredTop(safe, finder) + AppTopEdge.reach,
        topEdge: AppTopEdge(
          covered: _coveredTop(safe, finder),
          isOverBubbles: true,
        ),
        dayAt: (i) => (
          text: day(timeAt(i)),
          isLabelled: merged?[i].startsDay ?? shown.rows[i].startsDay,
        ),
        bottomPadding: bottom,
        writing: writing,
        writingInset: MessageView.side,
        // After a failure only the button tries again.
        onAtNewest: (isAtNewest) {
          _isAtNewest = isAtNewest;
          _checkRead();
          _makeRoom();
        },
        onFocus: (id) => setState(() {
          _focused = id;
          _tile = null;
          leaveAnswers(id);
        }),
        onSideways: (key, by) {
          final playing = ref.read(playingProvider);
          final row = rowOf(key);
          if (row != null &&
              isAudible(row.message) &&
              (playing.now?.key == key || playing.places.containsKey(key))) {
            ref.read(playingProvider.notifier).stepBy(row.message, by);
            return true;
          }
          final count = row?.album.length;
          if (count == null || count == 0 || row!.isLocked) return false;
          final at = _tile;
          setState(
            () => _tile = at == null
                ? (by > 0 ? 0 : count - 1)
                : (at + by).clamp(0, count - 1),
          );
          return true;
        },
        onUpDown: (key, by) => stepAnswer(key, by, chat: homeOf(key)),
        onActivate: (key, item) {
          if (merged?.where((r) => r.key == key).firstOrNull case WayRow(
            :final mail?,
          )) {
            if (item.findRenderObject() case final RenderBox box) {
              _openMailMenu(mail, box.localToGlobal(Offset.zero) & box.size);
            }
            return;
          }
          final home = homeOf(key);
          if (chooseHere(key, chat: home)) return;
          final row = rowOf(key);
          if (row != null && row.isLocked) {
            return showLockedDialog(context, home, row.messages);
          }
          final place = AppBubble.placeBelow(item);
          if (row == null || place == null) return;
          final tile = _tile;
          tile != null && !row.isLocked && tile < row.album.length
              ? _hands(home).openMenu(row.album[tile], place, one: true)
              : _hands(home).openMenu(row.message, place);
        },
        onLeave: composerFocus.requestFocus,
        onNearTop: merged != null
            ? waysHere.any(_loadsByItself)
                  ? () => scheduleMicrotask(() {
                      for (final id in waysHere) {
                        unawaited(_loadWay(id));
                      }
                    })
                  : null
            : canLoad && !view.isLoadingOlder && _emptyPages < _mostEmptyPages
            ? () => scheduleMicrotask(() => unawaited(_loadShown()))
            : null,
        header: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Center(
            child: isWhole
                ? _aboveThread(texts, lanes.whole)
                // That a whole way is not here is said at the title.
                : view.loadFailure != null && (view.isOpen || merged == null)
                ? _failure(texts, view.loadFailure!, _timeline.loadOlder)
                : notOpen != null
                ? _mailFailure(
                    texts,
                    notOpen.part.failure!,
                    () async =>
                        ref.read(mailPartProvider(notOpen.id).notifier).again(),
                  )
                : view.isLoadingOlder ||
                      parts.any((one) => one.part.isLoadingOlder) ||
                      others.any((other) => other.isLoadingOlder)
                ? Semantics(
                    label: texts.loadingOlder,
                    child: const AppSpinner(),
                  )
                : stuck.isNotEmpty ||
                      merged == null &&
                          canLoad &&
                          _emptyPages >= _mostEmptyPages
                ? AppTextLink(
                    label: texts.loadOlder,
                    onPressed: () {
                      if (stuck.isNotEmpty) {
                        for (final id in stuck) {
                          unawaited(_loadWay(id, isAskedFor: true));
                        }
                        return;
                      }
                      _emptyPages = 0;
                      unawaited(_loadShown());
                    },
                  )
                // The device deletes them, and somebody may look for them.
                : !view.hasOlder && ref.read(keptChatsProvider) != null
                ? Text(
                    texts.olderElsewhere,
                    textAlign: TextAlign.center,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.textMuted,
                    ),
                  )
                : const SizedBox(height: 20),
          ),
        ),
        itemBuilder: (context, i) {
          if (built[i] case final same?) return same;
          final way = wayOf(i);
          final chatHere = merged == null ? widget.chatId : _wayIdOf(merged[i]);
          final lane = wayLanes?.of(chatHere);
          // Those that share a place say which one it is.
          final label =
              lane != null &&
                  lane.isShared &&
                  !_hidesGraph &&
                  merged![i].startsWay
              ? AppWayLabel(icon: lane.look.icon, name: lane.name)
              : null;
          final spokenWay = wayLanes?.alone == null ? lane?.name : null;
          // Of one service alone the bar says it once for all.
          final wayColor = _hidesGraph && hasSeveral && wayLanes.alone == null
              ? lane?.ownColorIn(theme)
              : null;
          final common = [
            texts,
            minute,
            label == null ? null : lane?.look.icon,
            label == null ? null : lane?.name,
            spokenWay,
            wayColor,
          ];
          final hasGap = merged?[i].lacksOlder ?? false;
          Widget withGap(Widget child) => !hasGap
              ? child
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_gapOf(texts, chatHere), child],
                );
          if (merged?[i].mail case final mail?) {
            final startsDay = mail.startsDay ? day(mail.mail.time) : null;
            final isCurrentHit =
                finder?.isAt(mail.talkId, mail.mail.id) ?? false;
            final isBelowOwn =
                i + 1 < count &&
                (rowAt(i + 1)?.message.isMine ??
                        merged![i + 1].mail!.mail.isOwn) ==
                    mail.mail.isOwn;
            Widget build() => _mailAt(
              texts,
              mail,
              isNew: startsNew(i),
              day: startsDay,
              found: found,
              isCurrentHit: isCurrentHit,
              label: label,
              lane: lane,
              spokenLane: spokenWay,
              wayColor: wayColor,
              isBelowOwn: isBelowOwn,
            );
            if (hasGap) return built[i] = withGap(build());
            final part = _partOf(mail.talkId);
            return built[i] = _kept(mail.key, [
              ...common,
              theme,
              DrawnMail(mail.mail),
              mail.showsSubject,
              mail.origin == null,
              if (mail.answered case final answered?) DrawnMail(answered),
              startsNew(i),
              startsDay,
              lane?.colorIn(theme),
              isBelowOwn,
              _focused == mail.key,
              part.open,
              if (part.talk case final talk?) DrawnTalk(talk, isSeen: true),
              mail.mail.isUnread && !_seesMails,
              found,
              isCurrentHit,
            ], build);
          }
          final row = rowAt(i)!;
          final message = row.message;
          if (way != null) {
            final canReply = way.view.canReply(message);
            final canReact = way.view.canReact(message);
            final canStartThread =
                message.threadId == null && way.view.canReplyInThread(message);
            final arriving = row.contains(_arriving?.key)
                ? _arriving!.symbol
                : null;
            final chosen = _tile == null || message.key != _focused
                ? null
                : row.album.elementAtOrNull(_tile!)?.key;
            Widget build() => MessageView(
              chatId: way.chat.id,
              row: row,
              gone: way.view.gone,
              startsNew: startsNew(i),
              endsBlock: i > 0 && startsNew(i - 1),
              now: now,
              chat: way.chat,
              ownId: ownId,
              sharedNames: const {},
              isMember: way.view.state.isMember,
              canReply: canReply,
              wayLabel: label,
              spokenWay: spokenWay,
              wayColor: wayColor,
              startsChat: false,
              startsLane: false,
              beside: null,
              silence: null,
              saysSent: saysSent(row),
              readEdge: edgeOf(lane),
              canReact: canReact,
              canStartThread: canStartThread,
              poll: pollWays(way.view, message),
              chosen: chosen,
              arriving: arriving,
              actions: _hands(way.chat.id),
            );
            if (hasGap || !_mayKeep(row) || arriving != null) {
              return built[i] = withGap(build());
            }
            return built[i] = _kept(message.key, [
              ...common,
              row,
              way.view.gone,
              startsNew(i),
              i > 0 && startsNew(i - 1),
              way.chat,
              ownId,
              way.view.state.isMember,
              canReply,
              canReact,
              canStartThread,
              saysSent(row),
              edgeOf(lane),
            ], build);
          }
          final item = MessageView(
            chatId: widget.chatId,
            row: row,
            gone: view.gone,
            chosen: _tile == null || row.message.key != _focused
                ? null
                : row.album.elementAtOrNull(_tile!)?.key,
            startsNew: startsNew(i),
            wayLabel: label,
            spokenWay: spokenWay,
            wayColor: wayColor,
            newFrom: firstNew,
            endsBlock: i > 0 && startsNew(i - 1),
            now: now,
            chat: chat,
            ownId: ownId,
            sharedNames: _sharedNames,
            isMember: view.state.isMember,
            canReply: view.canReply(message),
            canStartThread:
                message.threadId == null && view.canReplyInThread(message),
            lane: laneOf(
              context,
              lanes,
              message,
              // Threads have no line between the ways.
              beside: wayLanes == null
                  ? lanesOf(i)
                  : const RowLanes(null, own: null, isDrawn: false),
              onPressed: (threadId) => unawaited(_show(threadId)),
            ),
            startsChat:
                !view.hasOlder &&
                lanes.rows == null &&
                i == count - 1 &&
                parts.every((one) => !one.part.hasOlder) &&
                others.every((other) => other.isOpen && !other.hasOlder),
            startsLane: firstOfThread[message.threadId] == message.key,
            // The bar says it once for all.
            showsLane:
                single?.threadId == null ||
                single!.threadId != message.threadId,
            beside: wayLanes != null || _room.columns.isEmpty
                ? null
                : lanesOf(i),
            silence: lanes.rows == null
                ? row.silence
                // Somebody may have written in a lane that is hidden.
                : view.rows.rows
                      .where((r) => r.contains(message.key))
                      .firstOrNull
                      ?.silence,
            saysSent: saysSent(row),
            isSeenHere:
                seenUpTo != null && row.messages.any((m) => m.id == seenUpTo),
            readEdge: edgeOf(lane),
            showsReaders: single == null || !(chat?.looksDirect ?? false),
            canReact: view.canReact(message),
            poll: pollWays(view, message),
            found: found,
            isCurrentHit:
                found != null &&
                _focused == null &&
                finder!.hit?.wayId == widget.chatId &&
                row.messages.any((m) => m.id == finder.hit!.id),
            arriving: row.contains(_arriving?.key) ? _arriving!.symbol : null,
            actions: _hands(),
          );
          // What a thread, a poll or a search adds says too much for a comparison.
          if (!hasGap &&
              _mayKeep(row) &&
              item.lane == null &&
              item.beside == null &&
              item.poll == null &&
              item.found == null &&
              item.arriving == null &&
              !_unseen.any(row.contains)) {
            return built[i] = _kept(message.key, [
              ...common,
              row,
              item.gone,
              item.chosen,
              item.startsNew,
              // Only what begins among several that stand in one line.
              row.contains(firstNew) ? firstNew : null,
              item.endsBlock,
              chat,
              ownId,
              _sharedNames,
              item.isMember,
              item.canReply,
              item.canStartThread,
              item.startsChat,
              item.startsLane,
              item.showsLane,
              item.silence,
              item.saysSent,
              item.isSeenHere,
              item.readEdge,
              item.showsReaders,
              item.canReact,
            ], () => item);
          }
          return built[i] = withGap(
            _unseen.any(row.contains)
                ? AppSight(
                    onChanged: (isSeen) => _onSight(row, isSeen: isSeen),
                    child: item,
                  )
                : item,
          );
        },
      ),
    );
  }

  MailDoings? _doingsOf(String talkId) {
    final part = _partOf(talkId);
    final talk =
        part.talk ??
        ref
            .read(mailsBesideProvider(widget.chatId))
            .where((talk) => talk.id == talkId)
            .firstOrNull;
    return talk == null || !part.isOpen
        ? null
        : MailDoings(
            context,
            ref,
            talk: talk,
            open: part.open!,
            read: part.read!,
          );
  }

  Map<AppAction, VoidCallback?> _handlersOfMail(MailRow row) {
    final doings = _doingsOf(row.talkId);
    final MailRow(:mail, :talkId, :answered) = row;
    final isOut = mail.sending == MailSendState.sent;
    return {
      AppAction.reply: isOut && mail.answersTo != null
          ? () => _answerMail(talkId, mail)
          : null,
      AppAction.copyMessage: doings == null ? null : () => doings.copy(mail),
      AppAction.forward: doings == null || !isOut
          ? null
          : () => doings.forward(mail),
      AppAction.openAttachment: doings == null
          ? null
          : () => doings.openPage(mail),
      AppAction.deleteMessage: doings == null || !isOut
          ? null
          : () => doings.putAway(mail, MailShelf.trash),
      AppAction.showAnswered: answered == null
          ? null
          : () => _scroll.show(MailRow.keyOf(talkId, answered.id)),
      // A mail has none of these, and no message may take its place.
      for (final action in const [
        AppAction.react,
        AppAction.replyInThread,
        AppAction.editLastMessage,
        AppAction.pinMessage,
        AppAction.messageDetails,
      ])
        action: null,
    };
  }

  List<MailWayOut> _waysOfMail(AppLocalizations texts, MailRow row) =>
      _doingsOf(row.talkId)?.waysOf(
        texts,
        row.mail,
        onAnswer: () => _answerMail(row.talkId, row.mail),
        // It is read in a moment.
        isUnread: row.mail.isUnread && !_seesMails,
        onUnread: () =>
            ref.read(mailPartProvider(row.talkId).notifier).staysUnread = true,
      ) ??
      const [];

  void _openMailMenu(MailRow row, Rect place) =>
      _doingsOf(row.talkId)?.openMenu(
        mailSpoken(
          context,
          row.mail,
          lane: _wayLanes?.of(row.talkId)?.name,
          namesOrigin: true,
        ),
        _waysOfMail(AppLocalizations.of(context), row),
        place,
      );

  /// The field is there with the next frame.
  void _inMailField(
    String talkId,
    void Function(PersonMailFieldState field) go,
  ) {
    _toMail(talkId);
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_mailFieldOf(talkId).currentState case final field? when mounted) {
          go(field);
        }
      })
      ..scheduleFrame();
  }

  void _answerMail(String talkId, MailItem mail) =>
      _inMailField(talkId, (field) {
        field
          ..answerMail(mail)
          ..answerFocus.requestFocus();
      });

  void _takeBackMail(String talkId, MailItem mail) =>
      _inMailField(talkId, (field) => unawaited(field.takeBackMail(mail)));

  /// Whoever sends something looks at what was sent.
  void _onMailStored(MailItem sent) {
    final talk = _mailWay;
    if (talk == null) return;
    if (_columns.isNotEmpty) _motion.sent(MailRow.keyOf(talk.id, sent.id));
    _ways.show(talk.id);
    _scroll.toNewest();
  }

  /// A mail between the messages, as it stands in its own conversation. Below
  /// each that is not confirmed it is said here in words, also that nobody has
  /// looked yet: it stands beside messages of which it is known who wrote them.
  Widget _mailAt(
    AppLocalizations texts,
    MailRow row, {
    required bool isNew,
    required String? day,
    required SearchQuery? found,
    required bool isCurrentHit,
    required Widget? label,
    required WayLane? lane,
    required String? spokenLane,
    required Color? wayColor,
    required bool isBelowOwn,
  }) {
    final theme = AppTheme.of(context);
    final doings = _doingsOf(row.talkId)!;
    final MailRow(:mail, :origin, :answered) = row;
    final saidOrigin = isNew ? MailOrigin.of(mail) : origin;
    return Padding(
      padding: EdgeInsets.only(
        left: MessageView.side,
        right: MessageView.side,
        top: theme.space(isBelowOwn ? 6 : 10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (day != null) ...[AppDayLabel(day), const SizedBox(height: 8)],
          if (isNew) ...[
            AppNewLabel(texts.newMessages),
            const SizedBox(height: 8),
          ],
          ?label,
          if (saidOrigin != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: mailOriginLine(
                  context,
                  mail,
                  saidOrigin,
                  color: theme.laneText(
                    lane?.colorIn(theme) ?? theme.laneColor(null),
                  ),
                  // The words stand below each mail.
                  isBrief: true,
                  onDoubt: () => doings.explain(mail),
                ),
              ),
            ),
          MailItemView(
            key: ValueKey(row.key),
            talk: doings.talk,
            mail: mail,
            read: doings.read,
            showsSubject: row.showsSubject,
            answered: answered,
            onAnswered: answered == null
                ? null
                : () => _scroll.show(MailRow.keyOf(row.talkId, answered.id)),
            saysUnchecked: true,
            wayColor: wayColor,
            found: found,
            isCurrentHit: isCurrentHit && _focused == null,
            isFocused: _focused == row.key,
            label: mailSpoken(
              context,
              mail,
              lane: spokenLane,
              namesOrigin: true,
            ),
            ways: [
              ..._waysOfMail(texts, row),
              if (spokenLane != null) ...[
                (texts.wayNext, AppIcons.below, () => _followWay(row.key, -1)),
                (
                  texts.wayPrevious,
                  AppIcons.above,
                  () => _followWay(row.key, 1),
                ),
              ],
            ],
            onMenu: (place) => _openMailMenu(row, place),
            onCheck: () => doings.check(mail),
            onTakeBack: () => _takeBackMail(row.talkId, mail),
            onSendAgain: ({mayRepeat = false}) =>
                doings.sendAgain(mail, mayRepeat: mayRepeat),
          ),
        ],
      ),
    );
  }

  Widget _mailFailure(
    AppLocalizations texts,
    MailFailure failure,
    Future<void> Function() again,
  ) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      text: texts.mailFailure(failure),
      actions: [
        AppButton(label: texts.tryAgain, onPressed: () => unawaited(again())),
      ],
    ),
  );

  /// What stands above a thread that is read on its own: how much of it is here.
  Widget _aboveThread(
    AppLocalizations texts,
    ThreadHistory? thread, {
    bool isEmpty = false,
  }) {
    final theme = AppTheme.of(context);
    if (thread == null || thread.reach == ThreadReach.loading) {
      return Semantics(label: texts.threadLoading, child: const AppSpinner());
    }
    final failure = thread.failure;
    final notes = [
      if (isEmpty) texts.threadEmpty,
      if (failure != null) texts.failure(failure),
      ...switch (thread.reach) {
        ThreadReach.stored => [if (!isEmpty) texts.threadStored],
        ThreadReach.kept => [texts.olderElsewhere],
        ThreadReach.tooLong => [texts.threadTooLong],
        ThreadReach.whole when thread.root == null && !isEmpty => [
          texts.threadRootMissing,
        ],
        _ => const <String>[],
      },
      if (!thread.hasAllChanges && !isEmpty && failure == null)
        texts.threadChangesMissing,
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              note,
              textAlign: TextAlign.center,
              style: theme.text(
                AppTextSizes.small,
                color: theme.colors.textMuted,
              ),
            ),
          ),
        if (thread.reach == ThreadReach.more ||
            thread.reach == ThreadReach.stored)
          AppTextLink(
            label: thread.reach == ThreadReach.more
                ? texts.loadOlder
                : texts.tryAgain,
            onPressed: _lanes.loadFurther,
          )
        else if (notes.isEmpty)
          const SizedBox(height: 20),
      ],
    );
  }

  bool get _isRtl => Directionality.of(context) == TextDirection.rtl;

  Widget? _toast(AppLocalizations texts, TimelineView view) {
    // The key belongs to what can be seen: it ends with the toast.
    Widget undoable(String key, String text, VoidCallback undo) => AppActions(
      key: ValueKey(key),
      handlers: {AppAction.undo: undo},
      child: AppToast(
        text: text,
        actionLabel: texts.undo,
        shortcut: isTouchPlatform
            ? const []
            : shortcutOf(context, AppAction.undo),
        onAction: undo,
      ),
    );
    final said = _said;
    if (said?.undo case final undo?) return undoable('said', said!.text, undo);
    final hasVoice = ref.watch(
      recordingProvider.select((v) => v.discarded?.chatId == widget.chatId),
    );
    if (hasVoice) {
      return undoable('voice', texts.voiceDiscarded, _voice.bringBack);
    }
    final deleted = [
      for (final id in _chatsHere)
        if (ref.read(timelineProvider(id).notifier) case final timeline
            when timeline.undoable > 0)
          (
            timeline: timeline,
            service: ref.read(timelineProvider(id)).abilities.service ?? '',
          ),
    ];
    if (deleted.isNotEmpty) {
      var count = 0, there = 0;
      var service = '';
      for (final one in deleted) {
        count += one.timeline.undoable;
        if (one.timeline.undoableThere case final stay when stay > 0) {
          there += stay;
          service = one.service;
        }
      }
      return undoable(
        'undo',
        there == 0
            ? texts.deleteDone(count)
            : there == count && deleted.length == 1
            ? texts.abilityDeleteStays(count, service)
            : texts.abilityDeleteSome(service),
        () {
          for (final one in deleted) {
            one.timeline.undoDeletion();
          }
        },
      );
    }
    if (said == null) {
      // The list, which says it otherwise, is behind this.
      return AppSplit.isNarrow(context) && ref.watch(chatToastProvider) != null
          ? const ChatToastView()
          : null;
    }
    return AppToast(
      key: ValueKey(said),
      text: said.text,
      isBusy: said.isSearch,
      actionLabel: said.isSearch
          ? texts.searchStop
          : said.way?.label ?? texts.close,
      onAction: said.isSearch
          ? (_searched ?? _timeline).stopSearch
          : said.way?.go ?? () => say(null),
    );
  }

  @override
  void say(
    String? text, {
    bool isSearch = false,
    VoidCallback? undo,
    bool isFragile = true,
    ({String label, VoidCallback go})? way,
  }) {
    _saying?.cancel();
    if (text != null && !isSearch) {
      _saying = Timer(AppDurations.undo, () => say(null));
    }
    setState(
      () => _said = text == null
          ? null
          : (
              text: text,
              isSearch: isSearch,
              undo: undo,
              isFragile: isFragile,
              way: way,
            ),
    );
  }

  // What can be done with a message.

  final _handsOf = <String, _Hands>{};

  /// For the messages of this chat or of another one that stands among them.
  _Hands _hands([String? chatId]) => _handsOf[chatId ?? widget.chatId] ??=
      _Hands(this, chatId ?? widget.chatId);

  void _change(VoidCallback change) => setState(change);

  /// Another way takes the field, and [act] goes on with it there. What stands
  /// in the field here stays the draft of this chat, and that is said.
  void _handOver(
    String chatId,
    void Function(_ConversationViewState view) act,
  ) {
    final stays = widget.stays;
    if (stays == null) return;
    final texts = AppLocalizations.of(context);
    final lanes = _switched;
    final (from, to) = (lanes?.of(widget.chatId), lanes?.of(chatId));
    // A begun mail says so itself.
    if (_mailWay == null &&
        _text.text.trim().isNotEmpty &&
        from != null &&
        to != null) {
      stays.kindNote =
          '${texts.kindMessageWaits(from.name)} ${texts.kindMessage(to.name)}';
    }
    stays
      ..hadFocus = true
      ..handed = (chatId: chatId, act: act);
    ref.read(openChatProvider.notifier).open(chatId);
  }

  /// Why [message] cannot be changed any more, if that is so. True if it was
  /// said.
  bool _saysNoEdit(String chatId, Message message) {
    final view = ref.read(timelineProvider(chatId));
    final barrier = view.editBarrier(message);
    if (barrier == null || TimelineView.failedEditOf(message) != null) {
      return false;
    }
    say(AppLocalizations.of(context).editBarrierOf(barrier, view.abilities));
    return true;
  }

  /// To a message of any way that stands in the conversation. The field stays
  /// where it is, unless only that way can find the message.
  Future<void> _showIn(String chatId, String id) async {
    if (chatId == widget.chatId) return _show(id);
    final texts = AppLocalizations.of(context);
    String? key() => ref.read(timelineProvider(chatId)).find(id)?.key;
    if (key() == null) {
      final timeline = ref.read(timelineProvider(chatId).notifier);
      _searched = timeline;
      say(texts.searching, isSearch: true);
      var result = await timeline.search(id, pages: 0);
      if (mounted && result == Search.tooFar) {
        result = await timeline.search(id, isGoingOn: true);
      }
      if (!mounted) return;
      _searched = null;
      if (result == Search.missing || result == Search.tooFar) {
        // Perhaps in a thread, which is shown there.
        say(null);
        return ref.read(jumpProvider.notifier).open(chatId, messageId: id);
      }
      say(result == Search.failed ? texts.jumpFailed : null);
      if (result != Search.found) return;
      await WidgetsBinding.instance.endOfFrame;
    }
    if (mounted && key() != null) {
      _scroll.show(_hands(chatId)._rowOf(key()!), takesFocus: !isTouchPlatform);
    }
  }

  /// Where a message is searched now, if not in this chat.
  TimelineController? _searched;

  static bool _hasText(Message message) =>
      _words(message.content)?.isNotEmpty ?? false;

  static bool _isSticker(Message message) => message.content is StickerContent;

  static bool _hasFile(Message message) => message.content is AttachmentContent;

  /// Of a place these are its numbers, without the words of the sender.
  void _copyText(Message message) {
    final text = switch (message.content) {
      PlaceContent(:final point) => point.coordinates,
      final content => _words(content),
    };
    if (text != null) _copy(text);
  }

  void _copy(String text) =>
      unawaited(Clipboard.setData(ClipboardData(text: text)));

  void copyCode(String code) => _copy(code);

  void openLink(Uri address, {Set<LinkDoubt> doubts = const {}}) {
    final link = ref.read(accountProvider).directory.readLink('$address');
    if (link != null) {
      return unawaited(openMatrixLink(context, ref, link));
    }
    if (address.isScheme('matrix')) {
      return say(AppLocalizations.of(context).linkBroken);
    }
    final texts = AppLocalizations.of(context);
    _open(
      LinkDialog(
        address: address,
        warnings: [
          if (doubts.contains(LinkDoubt.otherPlace)) texts.mailLinkOther,
          if (doubts.contains(LinkDoubt.hiddenPlace)) texts.mailLinkHidden,
        ],
      ),
    );
  }

  void openPlace(PlaceContent place) {
    final texts = AppLocalizations.of(context);
    final (:address, :map) = mapOf(place.point);
    _open(
      LinkDialog(
        address: address,
        title: texts.placeOpen,
        text: texts.placeOpenText(Brand.shortName, map ?? texts.placeMapApp),
      ),
    );
  }

  /// What somebody reads stays where it is, from the upper edge of its bubble
  /// on: a line can come above that in the same row, such as where the messages
  /// from the backup begin. At the newest message the view follows by itself.
  void _holdPlace([String? first]) => _scroll.hold(
    part: (row) =>
        AppBubble.boxBelow(row) ?? row.findRenderObject() as RenderBox?,
    first: first,
  );

  /// Whoever looks at the end goes on to see it, also if something comes there.
  void _holdUnlessAtEnd() {
    if (!_scroll.isAtNewest) _holdPlace();
  }

  /// The oldest message here of each thread. [messages] begin with the newest.
  static Map<String, String> _firstOfThreads(Iterable<Message> messages) => {
    for (final message in messages)
      if (message.threadId case final thread?) thread: message.key,
  };

  /// A result, an edit or a reaction comes at any time, and with it a line more.
  void _holdForChanges(TimelineView last, TimelineView next) {
    if (_isAtNewest || identical(last.messages, next.messages)) return;
    // Older ones take the words of a thread away from where it seemed to begin.
    if (last.messages.lastOrNull?.key != next.messages.lastOrNull?.key) {
      final now = _firstOfThreads(next.messages);
      if (_firstOfThreads(last.messages).entries.any(
        (first) =>
            now[first.key] != first.value &&
            _scroll.contextOf(_rowOf(first.value)) != null,
      )) {
        return _holdPlace();
      }
    }
    final changed = changedMessages([
      ...last.messages,
      for (final thread in last.state.threads.values) ...thread.all,
    ], next.messages);
    for (final (before, message) in changed) {
      if (_scroll.contextOf(_rowOf(message.key)) == null) {
        // Where the messages from the backup begin is said at another one.
        if (before.protection == message.protection) continue;
        return _holdPlace();
      }
      final changes = switch ((before.content, message.content)) {
        (final PollContent then, final PollContent now) => changesHeight(
          then,
          now,
        ),
        (final then, final now) => then != now,
      };
      // Who has read stands beside a message and never moves anything.
      if (changes ||
          before.edit != message.edit ||
          before.delivery != message.delivery ||
          before.unreached != message.unreached ||
          before.report != message.report ||
          before.protection != message.protection ||
          // What stands beside a name can take a line of its own.
          before.isNameShared != message.isNameShared ||
          before.sender != message.sender ||
          before.reactions.length != message.reactions.length ||
          !sameItems(before.pending, message.pending)) {
        return _holdPlace();
      }
    }
  }

  String _linkLabel(AppLocalizations texts, Uri address) {
    final link = ref.read(accountProvider).directory.readLink('$address');
    return link != null
        ? texts.linkGoal(link)
        : texts.linkMenu(foreignName(address.host));
  }

  /// The message that the keyboard is at, otherwise what plays or was paused,
  /// otherwise the last voice message.
  VoidCallback? _playByKey(Message? focused, String chatId) {
    final playing = ref.read(playingProvider.notifier);
    final isPlaying = ref.watch(playingProvider.select((v) => v.now != null));
    if (focused == null && isPlaying) {
      return () => unawaited(playing.toggleNow());
    }
    var message = focused;
    if (focused == null) {
      final last = _merged
          ?.where((one) => one.message != null && isVoice(one.row.message))
          .firstOrNull;
      message = _merged == null
          ? _rows.messages.where(isVoice).firstOrNull
          : last?.row.message;
      chatId = last?.way?.chat.id ?? widget.chatId;
    }
    return message == null || !isAudible(message)
        ? null
        : () => unawaited(playing.toggle(chatId, message!));
  }

  // Files and places.

  @override
  void openAttachMenu(Rect place) => openSources(
    place,
    others: [
      ?scheduleSource(AppLocalizations.of(context)),
      ?pollSource(AppLocalizations.of(context)),
      AppContextMenuEntry(
        AppLocalizations.of(context).placeOther,
        AppIcons.place,
        _sharePlace,
      ),
    ],
  );

  void _sharePlace() => _open(
    PlaceDialog(
      chatId: widget.chatId,
      to: chatName,
      onStored: () {
        if (mounted) onStored();
      },
    ),
  );

  Future<void> _sendSmaller(List<Message> messages) async {
    final userId = ref.read(userIdProvider);
    if (userId == null || isPreviewing) return;
    final files = <ChosenFile>[];
    var longest = 0;
    for (final message in messages) {
      final content = message.content as AttachmentContent;
      final provider = attachmentStatusProvider((
        chatId: widget.chatId,
        messageKey: message.key,
        part: AttachmentPart.full,
      ));
      // Kept while it is read.
      final watch = ref.listenManual(provider, (_, _) {});
      try {
        final file = await ref.read(provider.notifier).load();
        if (file == null) continue;
        files.add(ChosenFile.ofBytes(content.name, await file.readAll()));
        longest = math.max(
          longest,
          math.max(content.width ?? 0, content.height ?? 0),
        );
      } on AccountException {
        continue;
      } finally {
        watch.close();
      }
    }
    if (!mounted) return;
    if (files.length < messages.length) {
      return say(AppLocalizations.of(context).problemDevice);
    }
    waitingFiles.change(
      ChosenFiles(
        userId: userId,
        chatId: widget.chatId,
        files: List.unmodifiable(files),
        size: PictureSize.normal.isSmallerThan(longest)
            ? PictureSize.normal
            : PictureSize.small,
        insteadOf: (
          messageIds: [for (final m in messages) m.id],
          caption: _words(messages.first.content) ?? '',
          target: SendTarget(
            replyTo: messages.first.replyTo?.id,
            threadId: messages.first.threadId,
          ),
        ),
      ),
    );
  }

  TimelineRows get _rows =>
      ref.read(lanesProvider(widget.chatId)).rows ??
      ref.read(timelineProvider(widget.chatId)).rows;

  /// The row in which a message stands: several pictures can share one.
  String _rowOf(String key) => _rows.rowOf(key);

  void _open(Widget dialog) => unawaited(
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => dialog,
    ),
  );

  /// Whoever sends something has read the chat, and looks at what was sent.
  @override
  void onStored() {
    ref.read(heldUnreadProvider.notifier).release(widget.chatId);
    // Going back would bring the text back that was just sent.
    onTyped();
    // Nobody sends something that they cannot see afterwards.
    _lanes.show(ref.read(lanesProvider(widget.chatId)).selected?.threadId);
    // What is new in other lanes is still unseen.
    final sentTo = ref.read(lanesProvider(widget.chatId)).selected?.threadId;
    setState(() {
      _unseen = _lanes.outside(sentTo, _unseen);
      _firstNew = _unseen.firstOrNull;
    });
    _scroll.toNewest();
  }

  void _openThreads() =>
      _open(ThreadsDialog(chatId: widget.chatId, onShow: _openThread));

  /// All of a thread, wherever it is. The field writes to it from now on.
  void _openThread(String threadId) {
    _look.end();
    _toMessages();
    _leaveEdit(() => _lanes.openThread(threadId));
    if (!isTouchPlatform) composerFocus.requestFocus();
  }

  /// Of all ways to a person. One that is not chosen is chosen with the press,
  /// as with everything that leads to a message there.
  void _openPins() {
    final ways = ref.read(waysProvider(widget.chatId));
    final names = AppLocalizations.of(context).wayNames(ways);
    _open(
      PinsDialog(
        ways: ways.isEmpty
            ? [(chatId: widget.chatId, name: null)]
            : [
                for (final (i, way) in ways.indexed)
                  (chatId: way.id, name: names[i]),
              ],
        onShow: (chatId, id) {
          if (chatId != widget.chatId) {
            ref.read(jumpProvider.notifier).open(chatId, messageId: id);
            return;
          }
          // It may stand in none of what is shown.
          _ways.show(widget.chatId);
          unawaited(_show(id));
        },
      ),
    );
  }

  void reply(Message message) {
    _toMessages();
    var isInLane = true;
    _keepChange(() => isInLane = _lanes.reply(message));
    if (!isInLane) say(AppLocalizations.of(context).threadPlainReply);
    _focusComposer();
  }

  // Lanes.

  void replyInThread(Message message) {
    _toMessages();
    _choose(message.threadId ?? message.id);
    _focusComposer();
  }

  @override
  void chooseLane(LaneTab tab) {
    _look.end();
    final lanes = ref.read(lanesProvider(widget.chatId));
    final single = lanes.single;
    if (tab.lane == (single ?? lanes.selected)?.lane) {
      single != null
          ? _lanes.showAll()
          : lanes.canShowOnly(tab)
          ? _showOnly(tab)
          : null;
    } else if (single != null && lanes.canShowOnly(tab)) {
      // From one to the next.
      _showOnly(tab);
    } else {
      if (_choose(tab.threadId)) _hintAt(tab);
      _lanes.show(tab.threadId);
    }
    // On a phone the keyboard stays as it is.
    if (!isTouchPlatform) composerFocus.requestFocus();
  }

  /// An edit belongs to its message, so it ends. What was changed can be brought
  /// back for a moment, and what waited behind it comes along. False if the field
  /// answers in the main lane instead.
  bool _choose(String? threadId) {
    var isInLane = true;
    _leaveEdit(() => isInLane = _lanes.choose(threadId));
    if (!isInLane) say(AppLocalizations.of(context).threadPlainReply);
    return isInLane;
  }

  void _leaveEdit(VoidCallback choose) =>
      drafts.targetOf(widget.chatId)?.use == DraftUse.edit
      ? _keepChange(() {
          drafts.clearTarget(widget.chatId);
          choose();
        })
      : choose();

  void _showOnly(LaneTab tab) => _leaveEdit(() => _lanes.showOnly(tab));

  VoidCallback? _onlyChosen(LanesView lanes, {required bool canSend}) {
    final chosen = lanes.selected;
    if (chosen == null || !canSend) return null;
    if (lanes.single != null) return _lanes.showAll;
    return lanes.canShowOnly(chosen) ? () => _showOnly(chosen) : null;
  }

  @override
  void showAllLanes() => ref.read(lanesProvider(widget.chatId)).filter.isAll
      ? _ways.showAll()
      : _lanes.showAll();

  void _toggleLane(LaneTab tab) {
    _look.end();
    final texts = AppLocalizations.of(context);
    switch (_lanes.toggle(tab)) {
      case LaneHiding.done:
        break;
      case LaneHiding.isLast:
        say(texts.laneLast);
      case LaneHiding.isInUse:
        say(tab.threadId == null ? texts.laneMainInUse : texts.laneInUse);
    }
  }

  @override
  void lookAtLane(LaneTab? tab, {required bool isHeld}) {
    final lanes = ref.read(lanesProvider(widget.chatId));
    final canLook = tab != null && tab.isShown && lanes.shown.length > 1;
    if (!isHeld) return _look.rest(canLook ? tab.lane : null);
    if (canLook) {
      _look.hold(tab.lane);
    } else {
      _look
        ..end()
        ..rest(null);
    }
  }

  /// Said once on each device: a second press is nothing that anybody would
  /// expect.
  void _hintAt(LaneTab tab) {
    final lanes = ref.read(lanesProvider(widget.chatId));
    final store = ref.read(localStoreProvider);
    if (store[_hinted] != null || !lanes.canShowOnly(tab)) return;
    if (_said?.undo != null || !lanes.filter.isAll) return;
    store[_hinted] = 'yes';
    final texts = AppLocalizations.of(context);
    say(
      isTouchPlatform
          ? texts.laneHintTap(_onlyLabel(texts, tab))
          : texts.laneHintClick(_onlyLabel(texts, tab)),
    );
  }

  static const _hinted = 'lane_hint';

  static String _onlyLabel(AppLocalizations texts, LaneTab tab) =>
      tab.threadId == null ? texts.laneOnlyMain : texts.laneOnlyThis;

  /// Other lanes are shown than before, or a thread that has just begun took its
  /// first answer along. Whoever reads keeps the place, and gets back to exactly
  /// the first one unless they scrolled.
  void _followShown(LanesView last, LanesView next) {
    final view = ref.read(timelineProvider(widget.chatId));
    // The pointer says nothing when its tab goes.
    final looked = _look.lane;
    if (looked != null && next.shown.every((tab) => tab.lane != looked)) {
      _look.end();
    }
    for (final tab in last.tabs) {
      if (tab.isShown && next.tabs.every((now) => now.lane != tab.lane)) {
        _motion.ended(tab.lane, tab.key);
      }
    }
    for (final tab in next.shown) {
      _motion.goesOn(tab.lane);
    }
    const part = AppBubble.boxBelow;
    if (last.filter == next.filter) {
      _tellHidden(last, next);
      final reach = next.whole?.reach;
      if (_awaitsWhole && reach != null && reach != ThreadReach.loading) {
        _awaitsWhole = false;
        _markUnseen(last, next);
        _checkLater();
      }
      if (_scroll.isAtNewest || identical(last.rows, next.rows)) return;
      final left = {...?next.rows?.keys};
      final isGone =
          last.rows?.keys.any(
            (key) => _scroll.contextOf(key) != null && !left.contains(key),
          ) ??
          false;
      if (isGone) _scroll.hold(part: part);
      return;
    }
    if (last.filter.isAll) _home = _scroll.placeNow(part: part);
    final home = _home;
    final isApart = last.wholeId != null || next.wholeId != null;
    _awaitsWhole = next.wholeId != null;
    final isStill =
        home != null &&
        (_scroll.isStillAt(home) || last.wholeId != null && !_isInView(next));
    if (next.wholeId != null && !_isInView(next)) {
      // Nothing of what is read now belongs to it.
      _scroll.holdNewest(part: part, moves: true);
    } else if (next.filter.isAll) {
      _home = null;
      final isEnd =
          _scroll.isAtNewest &&
          last.rows?.messages.firstOrNull == view.messages.firstOrNull;
      isStill && home.isAtEnd || !isStill && isEnd
          ? _scroll.holdNewest(part: part, moves: true)
          : _scroll.hold(
              part: part,
              backTo: isStill ? home : null,
              hasHidden: true,
              moves: true,
            );
    } else if (isStill ? home.isAtNewest : _isAtNewest) {
      // Who looks at the end of the chat sees the end of the lane.
      _scroll.holdNewest(part: part, moves: true);
    } else {
      _scroll.hold(
        part: part,
        showsAll: !isApart,
        hasHidden: true,
        moves: true,
      );
    }
    // The view says it again once it stands.
    _isAtNewest = false;
    _readUpTo = null;
    _readLanes = const {};
    _emptyPages = 0;
    // Hidden again. It is found anew when it comes back.
    final shown = {for (final message in _rows.messages) message.key};
    _unseen = [..._unseen.where(shown.contains)];
    setState(() => _room.take(next));
    _markUnseen(last, next);
    _sayShown(next);
  }

  /// Whether a thread is read on its own whose messages are on their way.
  bool _awaitsWhole = false;

  /// Whether something that is on the screen is among the messages of [next].
  bool _isInView(LanesView next) {
    final rows = next.rows ?? ref.read(timelineProvider(widget.chatId)).rows;
    return rows.keys.any((key) => _scroll.contextOf(key) != null);
  }

  void _checkLater() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkRead());

  /// What came into a lane while it was hidden is new now.
  void _markUnseen(LanesView last, LanesView next) {
    final isBack = {
      for (final tab in next.shown)
        if (tab.unread > 0 &&
            // What the chat had not loaded was seen by nobody.
            (tab.threadId != null && tab.threadId == next.wholeId
                ? !_awaitsWhole
                : last.tabs.any((old) => old.lane == tab.lane && !old.isShown)))
          tab.lane,
    };
    if (isBack.isEmpty) return;
    final messages = next.wholeId != null
        ? next.rows!.messages
        : ref.read(timelineProvider(widget.chatId)).messages;
    final wanted = {..._unseen, ..._lanes.firstUnreadIn(isBack)};
    // Oldest first.
    _unseen = [
      for (final message in messages.reversed)
        if (wanted.contains(message.key)) message.key,
    ];
    final first = _unseen.firstOrNull;
    if (first == null) return;
    int placeOf(String? key) => messages.indexWhere((m) => m.key == key);
    if (placeOf(first) > placeOf(_firstNew)) {
      _firstNew = first;
    }
    final count = [
      for (final tab in next.shown)
        if (isBack.contains(tab.lane)) tab.unread,
    ].fold(0, (a, b) => a + b);
    void tell() {
      if (!mounted || _unseen.isEmpty || _said?.undo != null) return;
      final texts = AppLocalizations.of(context);
      say(
        texts.laneNew(count),
        way: (
          label: texts.forwardShow,
          go: () {
            say(null);
            final key = _unseen.firstOrNull ?? _firstNew;
            if (key != null) unawaited(_show(key));
          },
        ),
      );
    }

    // They may lie in front of whoever asked for them. What is in view says so
    // after the same frame.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(tell),
    );
  }

  /// Somebody sees the first one that is new in a lane. From the oldest of all
  /// the way to the newest leads past the others.
  void _onSight(MessageRow row, {required bool isSeen}) {
    if (!isSeen || !mounted || !_unseen.any(row.contains)) return;
    setState(
      () => _unseen = row.contains(_unseen.first)
          ? const []
          : [..._unseen.where((key) => !row.contains(key))],
    );
  }

  /// The line above what is new, in a lane that is shown.
  String? _firstNewIn(TimelineView view, LanesView lanes) {
    final first = _firstNew;
    final rows = lanes.rows;
    if (first == null || rows == null) return first;
    if (lanes.wholeId != null && rows.messages.any((m) => m.key == first)) {
      return first;
    }
    final from = view.messages.indexWhere((m) => m.key == first);
    if (from < 0) return null;
    final newer = {for (final m in view.messages.take(from + 1)) m.key};
    return rows.messages
        .where((m) => newer.contains(m.key) && !m.isMine && m.content.isNews)
        .lastOrNull
        ?.key;
  }

  /// Older messages may all belong to lanes that are hidden, or to those for
  /// which one line stands because they cannot be read.
  Future<void> _loadShown() async {
    final count = _rows.rows.length;
    await _timeline.loadOlder();
    // The state with the new messages comes a moment later.
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    setState(
      () => _emptyPages = _rows.rows.length > count ? 0 : _emptyPages + 1,
    );
    _scroll.lookAgain();
  }

  /// Being named, and a message that did not go out, must not wait for somebody
  /// to look into a hidden lane.
  void _tellHidden(LanesView last, LanesView next) {
    if (next.filter.isAll || _said?.undo != null) return;
    for (final tab in next.hidden) {
      final before = last.tabs.where((t) => t.lane == tab.lane).firstOrNull;
      final isMention = tab.mention != null && tab.mention != before?.mention;
      final isRefused = tab.refused != null && tab.refused != before?.refused;
      if (!isMention && !isRefused) continue;
      final texts = AppLocalizations.of(context);
      final name = texts.laneTitle(context, next, tab.threadId);
      return say(
        isRefused ? texts.laneRefused(name) : texts.laneMention(name),
        way: (
          label: texts.forwardShow,
          go: () {
            say(null);
            unawaited(_show(isRefused ? tab.refused! : tab.mention!));
          },
        ),
      );
    }
  }

  void _sayShown(LanesView lanes) {
    final texts = AppLocalizations.of(context);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        lanes.filter.isAll
            ? texts.laneAllShown
            : [
                texts.shownTitle(context, lanes),
                ?texts.hiddenDetail(lanes),
              ].join('. '),
        Directionality.of(context),
      ),
    );
  }

  Widget _laneBarOf(
    AppLocalizations texts,
    LanesView lanes, {
    bool isWide = false,
  }) {
    final theme = AppTheme.of(context);
    final single = lanes.single;
    return AppLaneBar(
      symbol: switch (single) {
        null => AppLaneSymbol(AppIcons.eyeOff),
        LaneTab(threadId: null) => AppLaneSymbol(AppIcons.chat),
        LaneTab(:final threadId?) => AppLaneSymbol(
          AppIcons.thread,
          letter: texts.laneLetter(lanes, threadId),
        ),
      },
      color: theme.laneColor(single?.column),
      title: texts.shownTitle(context, lanes),
      detail: texts.hiddenDetail(lanes),
      news: texts.hiddenNews(lanes),
      actionLabel: texts.laneShowAll,
      shortcut: isTouchPlatform
          ? const []
          : shortcutOf(context, AppAction.showAllLanes),
      isWide: isWide,
      onAction: _lanes.showAll,
    );
  }

  /// To the next message that stands in the same lane, however many others are
  /// in between. Later is negative, as in the list.
  void followLane(Message message, int by) {
    if (_wayLanes != null) return _followWay(message.key, by);
    final rows = _rows.rows;
    LaneId? laneOf(MessageRow row) => _lanes.graphOf(row.message.id)?.own;
    final from = rows.indexWhere((row) => row.contains(message.key));
    final lane = from < 0 ? null : laneOf(rows[from]);
    if (lane == null) return;
    for (var i = from + by; i >= 0 && i < rows.length; i += by) {
      if (laneOf(rows[i]) == lane) {
        return _scroll.show(rows[i].message.key, takesFocus: true);
      }
    }
    say(AppLocalizations.of(context).laneNoMore);
  }

  /// The same along the messages that came through one service.
  void _followWay(String key, int by) {
    final lanes = _wayLanes;
    final keys = _merged == null ? _rows.keys : _mergedKeys;
    final from = keys.indexOf(key);
    final own = lanes?.graphOf(key)?.own;
    for (var i = from + by; from >= 0 && i >= 0 && i < keys.length; i += by) {
      if (lanes?.graphOf(keys[i])?.own == own) {
        return _scroll.show(keys[i], takesFocus: true);
      }
    }
    say(AppLocalizations.of(context).laneNoMore);
  }

  VoidCallback? _laneBeside(int by) {
    final tab = _lanes.besides(by);
    return tab == null ? null : () => chooseLane(tab);
  }

  @override
  void openLaneMenu(LaneTab tab, Rect place) {
    _look.end();
    final texts = AppLocalizations.of(context);
    final lanes = ref.read(lanesProvider(widget.chatId));
    final isSingle = tab.lane == lanes.single?.lane;
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: tab.threadId == null
            ? texts.laneMain
            : '${texts.actionLaneMenu}: '
                  '${texts.laneTitle(context, lanes, tab.threadId)}',
        closeLabel: texts.close,
        entries: [
          if (tab.lane != lanes.selected?.lane)
            AppContextMenuEntry(
              texts.laneWrite,
              AppIcons.edit,
              () => chooseLane(tab),
            ),
          if (lanes.canShowOnly(tab)) ...[
            if (!isSingle) ...[
              AppContextMenuEntry(
                _onlyLabel(texts, tab),
                AppIcons.laneOnly,
                () => _showOnly(tab),
              ),
              if (tab.isLane)
                AppContextMenuEntry(
                  tab.isShown ? texts.laneHide : texts.laneShow,
                  tab.isShown ? AppIcons.eyeOff : AppIcons.eye,
                  () => _toggleLane(tab),
                ),
            ],
            if (!lanes.filter.isAll)
              AppContextMenuEntry(
                texts.laneShowAll,
                AppIcons.eye,
                _lanes.showAll,
              ),
          ],
          if (tab.threadId case final threadId?) ...[
            AppContextMenuEntry(
              texts.laneToFirst,
              AppIcons.above,
              () => unawaited(_show(threadId)),
            ),
            AppContextMenuEntry(
              texts.actionFinishLane,
              AppIcons.check,
              () => _finishLane(tab),
            ),
          ] else
            AppContextMenuEntry(
              texts.toNewest,
              AppIcons.below,
              _scroll.toNewest,
            ),
          AppContextMenuEntry(
            texts.actionOpenThreads,
            AppIcons.thread,
            _openThreads,
          ),
        ],
      ),
    );
  }

  @override
  void openOtherLanes(List<LaneTab> tabs, Rect place) {
    final texts = AppLocalizations.of(context);
    final lanes = ref.read(lanesProvider(widget.chatId));
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.laneMore(tabs.length),
        closeLabel: texts.close,
        entries: [
          // What is new comes first, then what began last.
          for (final tab in [
            ...tabs.reversed.where((tab) => tab.unread > 0),
            ...tabs.reversed.where((tab) => tab.unread == 0),
          ])
            AppContextMenuEntry(
              texts.laneSpoken(context, lanes, tab),
              AppIcons.thread,
              () => chooseLane(tab),
            ),
        ],
      ),
    );
  }

  void _finishLane(LaneTab tab) {
    final texts = AppLocalizations.of(context);
    say(switch (_lanes.finish(tab)) {
      LaneEnd.done => texts.laneFinished,
      LaneEnd.later => texts.laneFinishLater,
      LaneEnd.isInUse => texts.laneInUse,
    });
  }

  /// Whoever does not see the tabs hears where the field writes to now.
  void _sayLane(LanesView last, LanesView next) {
    // Tabs that come or go do not change it.
    if (last.choice == next.choice) return;
    final texts = AppLocalizations.of(context);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        next.selected == null ? texts.laneMainField : texts.fieldLabel(next),
        Directionality.of(context),
      ),
    );
  }

  /// [action] takes the text of an edit out of the field. If something was
  /// changed in it, that can be brought back for a moment.
  void _keepChange(VoidCallback action) {
    final target = drafts.targetOf(widget.chatId);
    final message = ref
        .read(timelineProvider(widget.chatId))
        .find(target?.messageId);
    final original = _words(message?.content);
    final comeBack =
        original != null && drafts.hasChange(widget.chatId, original)
        ? drafts.remember(widget.chatId)
        : null;
    action();
    if (comeBack == null) return;
    say(
      AppLocalizations.of(context).editDropped,
      undo: () {
        say(null);
        comeBack();
        composerFocus.requestFocus();
      },
    );
  }

  @override
  void clearTarget() => _keepChange(() => drafts.clearTarget(widget.chatId));

  @override
  void showMessage(Message message) => unawaited(_show(message.id));

  /// What is typed now would be lost by going back.
  @override
  void onTyped() {
    if (_said?.undo != null && _said!.isFragile) say(null);
  }

  /// What an edit changes. Of an attachment that is what was written about it.
  static String? _words(MessageContent? content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    _ => null,
  };

  @override
  void edit(Message message) {
    // The time for it can have run out while a menu was open.
    _toMessages();
    if (_saysNoEdit(widget.chatId, message)) return;
    if (_words(message.content) case final text?) {
      // What was refused is not lost.
      final failed = message.pending
          .where((c) => c.kind == ChangeKind.edit)
          .lastOrNull;
      // The same one again: what was typed goes on.
      if (drafts.targetOf(widget.chatId) !=
          (use: DraftUse.edit, messageId: message.id)) {
        _keepChange(
          () => drafts.edit(widget.chatId, message.id, failed?.text ?? text),
        );
      }
      composerFocus.requestFocus();
    }
  }

  /// To the message of a link that led here.
  void _jump() {
    if (!mounted || !ref.read(timelineProvider(widget.chatId)).isOpen) return;
    final jump = ref.read(jumpProvider.notifier);
    if (jump.take(widget.chatId) case final id?) unawaited(_show(id));
    for (final talk in ref.read(mailsBesideProvider(widget.chatId))) {
      if (jump.take(talk.id) case final id?) {
        unawaited(_goToMail(talk.id, id));
      }
    }
    if (ref.read(threadsAskedProvider.notifier).take(widget.chatId)) {
      _openThreads();
    }
  }

  void _openFinder() {
    _finder.open(widget.chatId);
    takeTextField(_findFocus);
  }

  /// The view stays where it is, whoever closed the search.
  void _onFinder(FinderView? last, FinderView? next) {
    final isClosed = last?.chatId == widget.chatId && next == null;
    if (!isClosed || isTouchPlatform) return;
    if (ref.read(openChatProvider) == widget.chatId) {
      composerFocus.requestFocus();
    }
  }

  /// At the last hit the bar grows, and the hit may not lie below it.
  static Future<void> _barSettles() async {
    for (var i = 0; i < 2; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  /// To a hit of the search in this chat. The keyboard stays in its field.
  Future<void> _showHit(FinderGoal goal) async {
    if (ref.read(chatFinderProvider)?.chatId != widget.chatId) return;
    final (:hit, :byHand) = goal;
    if (hit.wayId != widget.chatId) return _showMail(hit);
    if (byHand) return _show(hit.id, hit: hit);
    Message? find() => ref.read(timelineProvider(widget.chatId)).find(hit.id);
    final apart = ref
        .read(timelineProvider(widget.chatId))
        .threadOfApart(hit.id);
    if (apart != null &&
        ref.read(lanesProvider(widget.chatId)).wholeId != apart) {
      return _finder.setFar(hit);
    }
    if (find() == null) {
      // Only what this device has: nobody asked for more yet.
      final result = await _timeline.search(hit.id, pages: 0);
      if (!mounted) return;
      if (result == Search.missing) return _finder.skip(hit);
      if (result == Search.tooFar) return _finder.setFar(hit);
      if (result != Search.found) return;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final key = find()?.key;
    if (key == null) return;
    _lanes.showMessage(key);
    await _barSettles();
    if (mounted && ref.read(chatFinderProvider)?.hit == hit) {
      _scroll.show(_rowOf(key));
    }
  }

  /// To a mail of the person, which this device has.
  Future<void> _showMail(FinderHit hit) async {
    final (wayId: talkId, :id, time: _) = hit;
    var isHere = false;
    try {
      isHere = await _partOf(talkId).open?.reach(id) ?? false;
    } on MailException {
      // Said where its mails would stand.
    }
    if (!mounted) return;
    if (!isHere) return _finder.skip(hit);
    await _barSettles();
    if (!mounted) return;
    final finder = ref.read(chatFinderProvider);
    if (finder != null && finder.hit != hit) return;
    _scroll.show(MailRow.keyOf(talkId, id));
  }

  /// To a mail that somebody was led to from elsewhere. Nothing of the mails
  /// may be open yet.
  Future<void> _goToMail(String talkId, String id) async {
    final part = mailPartProvider(talkId);
    while (mounted && ref.read(part).isAwaited) {
      await Future<void>.delayed(AppDurations.fast);
    }
    if (!mounted || _partOf(talkId).open == null) return;
    await _showMail((wayId: talkId, id: id, time: clockTime()));
  }

  /// Goes to a message, however far away it is.
  Future<void> _show(String id, {FinderHit? hit}) async {
    final isHit = hit != null;
    final texts = AppLocalizations.of(context);
    Message? find() => ref.read(timelineProvider(widget.chatId)).find(id);
    // The chat has no place for it, whoever still needs its thread.
    if (ref.read(timelineProvider(widget.chatId)).threadOfApart(id)
        case final threadId?) {
      return _showInThread(threadId, id, hit: hit);
    }
    if (find() == null) {
      say(texts.searching, isSearch: true);
      var result = await _timeline.search(id, pages: 0);
      if (!mounted) return;
      if (result == Search.tooFar || result == Search.missing) {
        // Its thread is a shorter way than the whole chat.
        final threadId = await _timeline.threadOf(id);
        if (!mounted) return;
        if (threadId != null) return _showInThread(threadId, id, hit: hit);
      }
      if (result == Search.tooFar) {
        result = await _timeline.search(id, isGoingOn: true);
        if (!mounted) return;
      }
      say(switch (result) {
        Search.missing || Search.tooFar => texts.jumpMissing,
        Search.failed => texts.jumpFailed,
        Search.found || Search.stopped => null,
      });
      if (isHit && result == Search.missing) _finder.skip(hit);
      if (result != Search.found) return;
      // The view has to know the new messages first.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    final key = find()?.key;
    if (key != null && _lanes.showMessage(key)) {
      // Its lane is shown first.
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    if (isHit) await _barSettles();
    if (mounted && key != null) {
      _scroll.show(_rowOf(key), takesFocus: !isHit && !isTouchPlatform);
    }
  }

  /// To a message that is not in one piece with what the chat has loaded, in its
  /// thread. If the field holds something, nobody moves it: then somebody has to
  /// ask for the thread.
  Future<void> _showInThread(
    String threadId,
    String id, {
    required FinderHit? hit,
  }) async {
    final texts = AppLocalizations.of(context);
    if (!_lanes.canFollowTo(threadId)) {
      return say(
        texts.threadFurtherUp,
        way: (
          label: texts.threadOpen,
          go: () {
            say(null);
            _openThread(threadId);
            unawaited(_goInThread(threadId, id, hit: hit));
          },
        ),
      );
    }
    _lanes.openThread(threadId);
    await _goInThread(threadId, id, hit: hit);
  }

  Future<void> _goInThread(
    String threadId,
    String id, {
    required FinderHit? hit,
  }) async {
    final isHit = hit != null;
    final lanes = lanesProvider(widget.chatId);
    final texts = AppLocalizations.of(context);
    String? key;
    // As long as the server is asked and nobody goes elsewhere.
    while (mounted && ref.read(lanes).wholeId == threadId) {
      key = ref.read(timelineProvider(widget.chatId)).find(id)?.key;
      final reach = ref.read(lanes).whole?.reach;
      if (key != null || reach != null && reach != ThreadReach.loading) break;
      await Future<void>.delayed(AppDurations.fast);
    }
    if (!mounted || ref.read(lanes).wholeId != threadId) return;
    if (key == null) {
      say(texts.jumpMissing);
      return isHit ? _finder.skip(hit) : null;
    }
    // The way here can have ended an edit, which can still be brought back.
    if (_said?.isSearch ?? false) say(null);
    await WidgetsBinding.instance.endOfFrame;
    if (isHit) await _barSettles();
    if (mounted) {
      _scroll.show(_rowOf(key), takesFocus: !isHit && !isTouchPlatform);
    }
  }

  Widget _failure(
    AppLocalizations texts,
    AccountFailure failure,
    Future<void> Function() again,
  ) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: texts.failure(failure),
      actions: [
        AppButton(label: texts.tryAgain, onPressed: () => unawaited(again())),
      ],
    ),
  );
}

/// What can be done with the messages of one chat. That need not be the one
/// which the field writes to: with somebody who is reached in several ways all
/// of them stand in one conversation. Whatever is done goes to the chat of the
/// message, and what needs the field brings that along.
final class _Hands implements MessageActions {
  const _Hands(this._view, this.chatId);

  final _ConversationViewState _view;
  final String chatId;

  WidgetRef get ref => _view.ref;
  BuildContext get context => _view.context;
  TimelineController get _timeline =>
      ref.read(timelineProvider(chatId).notifier);
  TimelineView get _now => ref.read(timelineProvider(chatId));
  bool get _isOpen => chatId == _view.widget.chatId;

  TimelineRows get _rows => _isOpen ? _view._rows : _now.rows;

  /// The row in which a message stands: several pictures can share one.
  String _rowOf(String key) => _rows.rowOf(key);

  /// The field writes to this chat from now on, and [act] goes on there.
  void _inField(void Function(_ConversationViewState view) act) =>
      _isOpen ? act(_view) : _view._handOver(chatId, act);

  @override
  void reply(Message message) => _inField((view) => view.reply(message));

  @override
  void replyInThread(Message message) =>
      _inField((view) => view.replyInThread(message));

  void edit(Message message) {
    // Where it cannot be changed, nobody has to go there to hear so.
    if (_view._saysNoEdit(chatId, message)) return;
    _inField((view) => view.edit(message));
  }

  /// The preview of files belongs to the field too.
  @override
  void sendSmaller(List<Message> messages) =>
      _inField((view) => unawaited(view._sendSmaller(messages)));

  @override
  void openLink(Uri address, {Set<LinkDoubt> doubts = const {}}) =>
      _view.openLink(address, doubts: doubts);

  @override
  void copyCode(String code) => _view._copy(code);

  @override
  void openPlace(PlaceContent place) => _view.openPlace(place);

  @override
  void chooseAnswer(Message message, String optionId) =>
      _view.chooseAnswer(message, optionId, chat: chatId);

  @override
  void showVotes(Message message) => _view.showVotes(message, chat: chatId);

  @override
  void showPoll(String pollId) => unawaited(_view._showIn(chatId, pollId));

  @override
  void showAnswered(Message message) =>
      message.replyTo?.state == ReferenceState.missing
      ? _view.say(AppLocalizations.of(context).jumpMissing)
      : unawaited(_view._showIn(chatId, message.replyTo!.id));

  @override
  void followLane(Message message, int by) => _view.followLane(message, by);

  void _forward(Message message) => _view._open(
    ForwardDialog(
      chatId: chatId,
      messageKey: message.key,
      onSent: (chat) {
        if (!_view.mounted) return;
        if (chat.id == _view.widget.chatId) {
          // It answers nothing, so it stands in the main lane.
          _view._lanes.show(null);
          return _view.onStored();
        }
        final texts = AppLocalizations.of(context);
        _view.say(
          texts.forwardDone(foreignName(texts.chatName(chat))),
          way: (
            label: texts.forwardShow,
            go: () => ref.read(openChatProvider.notifier).open(chat.id),
          ),
        );
      },
    ),
  );

  /// Plays a sticker that can move, or stops it.
  AppContextMenuEntry? _playSticker(Message message) {
    final motion = stickerMotionProvider((
      chatId: chatId,
      messageKey: message.key,
    ));
    // Nobody shows it now.
    if (!_ConversationViewState._isSticker(message) || !ref.exists(motion)) {
      return null;
    }
    final now = ref.read(motion);
    if (!now.isMoving) return null;
    final plays = now.plays(reduceMotion: AppTheme.of(context).reduceMotion);
    final texts = AppLocalizations.of(context);
    return AppContextMenuEntry(
      plays ? texts.stickerStop : texts.stickerPlay,
      plays ? AppIcons.pause : AppIcons.play,
      () {
        if (ref.exists(motion)) {
          ref.read(motion.notifier).toggle(isPlaying: plays);
        }
      },
    );
  }

  /// One that does not come by itself, for whoever has no mouse.
  AppContextMenuEntry? _loadSticker(Message message) {
    final provider = attachmentStatusProvider((
      chatId: chatId,
      messageKey: message.key,
      part: AttachmentPart.full,
    ));
    if (!_ConversationViewState._isSticker(message) || !ref.exists(provider)) {
      return null;
    }
    final now = ref.read(provider);
    if (now == null || now.file != null || now.progress != null) return null;
    return AppContextMenuEntry(
      AppLocalizations.of(context).attachmentLoad,
      AppIcons.save,
      () {
        if (ref.exists(provider)) {
          unawaited(ref.read(provider.notifier).load());
        }
      },
    );
  }

  @override
  void openAttachment(Message message) {
    if (isVisual(message)) {
      return unawaited(
        showAppViewer(
          context,
          builder: (_) => PictureViewer(
            chatId: chatId,
            messageKey: message.key,
            onReply: (m) {
              if (_view.mounted) reply(m);
            },
          ),
        ),
      );
    }
    _view._open(AttachmentDialog(chatId: chatId, messageKey: message.key));
  }

  void _handOut(Message message, WayOut way) {
    // What needs a warning or a word about it has its dialog.
    if (!isVisual(message) && !isAudible(message)) {
      return openAttachment(message);
    }
    final item = _view._scroll.contextOf(_rowOf(message.key));
    unawaited(
      handOut(
        ref,
        AppLocalizations.of(context),
        chatId: chatId,
        message: message,
        way: way,
        from: item == null ? null : AppBubble.placeBelow(item),
      ).then((result) {
        if (!_view.mounted) return;
        if (result.needsWarning) return explainAttachment(message);
        if (result.said != null) _view.say(result.said);
      }),
    );
  }

  @override
  void keepAttachment(Message message) =>
      _handOut(message, keepingOn(_view.system));

  @override
  void explainAttachment(Message message) =>
      _view._open(AttachmentDialog(chatId: chatId, messageKey: message.key));

  @override
  void openDetails(Message message) => _view._open(
    MessageDetailsDialog(
      chatId: chatId,
      messageKey: message.key,
      way: _view._wayLanes?.of(chatId)?.name,
    ),
  );

  @override
  void openSender(Message message) =>
      _view._open(ChatDialog(chatId: chatId, person: message.sender));

  void _togglePin(Message message) {
    final view = ref.read(timelineProvider(chatId));
    unawaited(
      view.isPinned(message)
          ? _timeline.unpin(message.id)
          : _timeline.pin(message.id),
    );
  }

  /// An own one goes at once and can be brought back for a moment. For one of
  /// somebody else there is a question first.
  void _delete(Message message) {
    if (message.isMine) return unawaited(_timeline.delete(message));
    final texts = AppLocalizations.of(context);
    _view._open(
      ReasonDialog.delete(
        chatId: chatId,
        messageId: message.id,
        name: texts.sender(message),
      ),
    );
  }

  void _report(Message message) {
    final texts = AppLocalizations.of(context);
    _view._open(
      ReasonDialog.report(
        chatId: chatId,
        messageId: message.id,
        onDone: () {
          if (_view.mounted) _view.say(texts.reportDone);
        },
      ),
    );
  }

  @override
  void retry(String id) => unawaited(_timeline.retry(id));

  @override
  void explain(Message message, {String? changeId}) => _view._open(
    ServiceReportDialog(
      chatId: chatId,
      messageKey: message.key,
      changeId: changeId,
    ),
  );

  @override
  void sendAgain(List<Message> messages) =>
      unawaited(_timeline.sendAgain([for (final m in messages) m.id]));

  @override
  void takeBack(String id) => unawaited(_timeline.cancel(id));

  AppReactionChoice? _reactionsTo(Message message) {
    final view = ref.read(timelineProvider(chatId));
    if (!view.canReact(message)) return null;
    final texts = AppLocalizations.of(context);
    final abilities = view.abilities;
    final takesAll = abilities.symbols == null;
    return AppReactionChoice(
      symbols: quickReactionsIn(abilities),
      chosen: {
        for (final reaction in message.reactions)
          if (reaction.isMine) reaction.symbol,
      },
      label: texts.actionReact,
      moreLabel: texts.reactMore,
      onSymbol: (symbol, from) => toggleReaction(message, symbol, from: from),
      onMore: (place) => unawaited(
        showAppEmojiPicker(
          context,
          place: place,
          groups: loadEmoji(texts, abilities: abilities),
          recent: [
            for (final symbol in ref.read(recentEmojiProvider).all)
              if (abilities.takesReaction(symbol)) symbol,
          ],
          texts: (
            title: texts.emojiTitle,
            search: texts.emojiSearch,
            clear: texts.searchClear,
            recent: texts.emojiRecent,
            nothing: texts.emojiNothing,
            failed: texts.emojiFailed,
            close: texts.close,
          ),
          note: takesAll
              ? texts.emojiNote
              : '${texts.abilityReactOnly(abilities.service ?? '')} '
                    '${texts.emojiNote}',
          onSymbol: (symbol, from) =>
              toggleReaction(message, symbol, from: from),
        ),
      ),
    );
  }

  void _reactByKey(Message message) {
    final item = _view._scroll.contextOf(_rowOf(message.key));
    final place = item == null ? null : AppBubble.placeBelow(item);
    if (place != null) return openReactions(message, place);
    // It is not on the screen.
    _view._scroll.show(_rowOf(message.key));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final item = _view.mounted
          ? _view._scroll.contextOf(_rowOf(message.key))
          : null;
      final place = item == null ? null : AppBubble.placeBelow(item);
      if (place != null) openReactions(message, place);
    });
  }

  /// Above the menu of a message: what its bubble leaves out for the sake of
  /// calm, and what a sign there means.
  String _aboutMessage(
    AppLocalizations texts,
    Message message, {
    required bool isMember,
  }) => [
    texts.moment(context, message.time, clockTime()),
    ?_view._wayLanes?.of(chatId)?.name,
    switch (message.delivery) {
      // In a chat that has ended nothing waits any more.
      Delivery.sending => isMember ? texts.sending : null,
      Delivery.failed => texts.sendFailed,
      Delivery.sent when message.unreached == null =>
        switch (message.report?.answer) {
          null => texts.messageSent,
          ServiceAnswer.arrived => texts.serviceArrived(
            ref.read(timelineProvider(chatId)).state.bridge?.service ??
                texts.anotherService,
          ),
          _ => null,
        },
      _ => null,
    },
    if (saysSomething(message.content) &&
        message.protection == Protection.restored)
      texts.messageRestored,
  ].nonNulls.join(' · ');

  @override
  void openReactions(Message message, Rect place) => unawaited(
    showAppMessageMenu(
      context,
      place: place,
      atEnd: message.isMine,
      reactions: _reactionsTo(message),
      closeLabel: AppLocalizations.of(context).close,
    ),
  );

  @override
  void toggleReaction(Message message, String symbol, {Rect? from}) =>
      unawaited(_toggleReaction(message, symbol, from));

  Future<void> _toggleReaction(
    Message message,
    String symbol,
    Rect? from,
  ) async {
    if (!_view.mounted) return;
    // It may have changed since the menu was opened.
    final view = ref.read(timelineProvider(chatId));
    final now = view.find(message.key);
    if (now == null) return;
    if (now.reactions.any((r) => r.symbol == symbol && r.isMine)) {
      await _timeline.takeBackReaction(now.id, symbol);
      return;
    }
    // Somebody there can use more than what is taken from here.
    if (!view.abilities.takesReaction(symbol)) {
      final texts = AppLocalizations.of(context);
      return _view.say(texts.abilityReactNot(view.abilities.service ?? ''));
    }
    ref.read(recentEmojiProvider).add(symbol);
    if (from == null) {
      await _timeline.react(now.id, symbol);
      return;
    }
    final arriving = (key: now.key, symbol: symbol);
    _view._change(() => _view._arriving = arriving);
    final isStored = await _timeline.react(now.id, symbol);
    // Until its place is there.
    Rect? to;
    for (var i = 0; isStored && _view.mounted && to == null && i < 5; i++) {
      await WidgetsBinding.instance.endOfFrame;
      final item = _view.mounted
          ? _view._scroll.contextOf(_rowOf(now.key))
          : null;
      if (item != null && item.mounted) {
        to = AppReactions.placeBelow(item, symbol);
      }
    }
    if (_view.mounted && to != null) {
      await flyEmoji(context, symbol: symbol, from: from, to: to);
    }
    if (_view.mounted && _view._arriving == arriving) {
      _view._change(() => _view._arriving = null);
    }
  }

  bool _isTooLarge(Message message) =>
      ref
          .read(
            attachmentStatusProvider((
              chatId: chatId,
              messageKey: message.key,
              part: AttachmentPart.full,
            )),
          )
          ?.problem ==
      AttachmentProblem.tooLarge;

  @override
  void openMenu(Message message, Rect place, {bool one = false}) {
    final texts = AppLocalizations.of(context);
    final view = ref.read(timelineProvider(chatId));
    final item = _view._scroll.contextOf(_rowOf(message.key));
    final bubble = item == null ? null : AppBubble.below(item);
    final album = one
        ? const <Message>[]
        : _rows.rows
                  .where((r) => r.message.key == message.key)
                  .firstOrNull
                  ?.album ??
              const <Message>[];
    if (bubble == null || view.gone.contains(message.id) && album.isEmpty) {
      return;
    }
    final here = [
      for (final m in album)
        if (!view.gone.contains(m.id)) m,
    ];
    final hasFailed =
        view.state.isMember && message.delivery == Delivery.failed;
    AppContextMenuEntry entry(
      String label,
      AppIconData icon,
      void Function(Message) action, {
      bool isDanger = false,
    }) => AppContextMenuEntry(
      label,
      icon,
      () => action(message),
      isDanger: isDanger,
    );
    unawaited(
      showAppMessageMenu(
        context,
        place: place,
        bubble: bubble,
        corners: AppBubble.cornersBelow(item!),
        about: _aboutMessage(texts, message, isMember: view.state.isMember),
        atEnd: message.isMine,
        reactions: _reactionsTo(message),
        closeLabel: texts.close,
        entries: [
          if (hasFailed) ...[
            if (_isTooLarge(message)) ...[
              if (canBeSmaller(message))
                entry(
                  texts.sendSmaller,
                  AppIcons.send,
                  (m) => sendSmaller([m]),
                ),
            ] else
              entry(texts.retry, AppIcons.send, (m) => retry(m.id)),
            entry(texts.takeBack, AppIcons.close, (m) => takeBack(m.id)),
          ],
          if (view.canSendAgain(message))
            entry(texts.retry, AppIcons.send, (m) => sendAgain([m])),
          if (message.report?.isFailure ?? false) ...[
            // Where it may be there already, that is said first.
            if (message.report!.answer == ServiceAnswer.refused &&
                view.canTryAgain(message))
              entry(texts.retry, AppIcons.send, (m) => sendAgain([m])),
            entry(texts.whyButton, AppIcons.info, explain),
          ],
          if (view.canReply(message))
            entry(texts.actionReply, AppIcons.reply, reply),
          if (message.threadId == null && view.canReplyInThread(message))
            entry(texts.actionReplyInThread, AppIcons.thread, replyInThread),
          if (_ConversationViewState._hasText(message))
            entry(texts.copyText, AppIcons.copy, _view._copyText),
          if (message.content case final PlaceContent place) ...[
            AppContextMenuEntry(
              texts.placeOpen,
              AppIcons.open,
              () => openPlace(place),
            ),
            entry(texts.placeCopy, AppIcons.copy, _view._copyText),
          ],
          ?_loadSticker(message),
          ?_playSticker(message),
          if (_ConversationViewState._isSticker(message))
            entry(texts.forward, AppIcons.forward, _forward),
          ..._view.pollEntries(
            texts,
            message,
            chat: chatId,
            focus: () =>
                _view._scroll.show(_rowOf(message.key), takesFocus: true),
            show: showPoll,
          ),
          if (_ConversationViewState._hasFile(message)) ...[
            entry(texts.attachmentOpen, AppIcons.enlarge, openAttachment),
            if (_view.system.canSave && here.length < 2)
              entry(
                texts.exportSaveAs,
                AppIcons.save,
                (m) => _handOut(m, WayOut.save),
              ),
            if (_view.system.canShare && here.length < 2)
              entry(
                texts.exportShare,
                AppIcons.share,
                (m) => _handOut(m, WayOut.share),
              ),
          ],
          if (_ConversationViewState._words(message.content) case final text?)
            // All of them: a keyboard has no other way to them.
            for (final MapEntry(key: address, value: doubts) in {
              for (final link in linksIn(text))
                link.address: const <LinkDoubt>{},
              // Their addresses stand in no words.
              if (message.content case TextContent(:final formatted?))
                for (final link in linksOf(
                  formatted.blocks ?? const [],
                ).take(20))
                  link.target: link.doubts,
            }.entries)
              AppContextMenuEntry(
                _view._linkLabel(texts, address),
                AppIcons.link,
                () => openLink(address, doubts: doubts),
              ),
          if (view.canEdit(message))
            entry(texts.menuEditMessage, AppIcons.edit, edit),
          if (view.canPin(message))
            entry(
              view.isPinned(message) ? texts.menuUnpin : texts.menuPin,
              AppIcons.pin,
              _togglePin,
            ),
          // Where a press on the writer leads, for the keyboard.
          if (bubble.sender?.onPressed != null)
            entry(
              texts.actionOpenPerson(texts.sender(message)),
              AppIcons.person,
              openSender,
            ),
          entry(texts.menuDetails, AppIcons.info, openDetails),
          // Of an album each picture has its own.
          if (here.length < 2 &&
              view.state.isMember &&
              view.state.canReport(message))
            entry(texts.menuReport, AppIcons.flag, _report),
          if (here.length > 1) ...[
            if (here.every((m) => m.isMine && view.canDelete(m)))
              AppContextMenuEntry(
                texts.menuDeleteAll(here.length),
                AppIcons.trash,
                () => here.forEach(_delete),
                isDanger: true,
              ),
          ] else if (view.canDelete(message) && !hasFailed)
            entry(
              message.isMine ? texts.menuDelete : texts.menuDeleteOther,
              AppIcons.trash,
              _delete,
              isDanger: true,
            ),
        ],
      ),
    );
  }
}
