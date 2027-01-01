// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show hiddenSender, isSameHouse;
import 'package:app_streams/app_streams.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/bottom_heights.dart';
import '../lanes/lane_choice.dart';
import '../media/chosen_files.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../start/local_store.dart';
import 'mail_avatar.dart';
import 'mail_files.dart';
import 'mail_item_view.dart';
import 'mail_lanes.dart';
import 'mail_origin.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_tile.dart';
import 'mail_unsubscribe.dart';
import 'mail_write_dialog.dart';

/// A conversation by mail. It looks like a chat and says at every moment that it
/// is none: below the name, and above the field.
class MailTalkView extends ConsumerStatefulWidget {
  const MailTalkView({super.key, required this.talkId});

  final String talkId;

  @override
  ConsumerState<MailTalkView> createState() => _MailTalkViewState();
}

class _MailTalkViewState extends ConsumerState<MailTalkView>
    with MailFiles, TickerProviderStateMixin {
  @override
  String get filesFor => widget.talkId;

  late final LocalStore _store = ref.read(localStoreProvider);
  late final _text = TextEditingController(
    text: _store[mailDraftName(widget.talkId)],
  );
  // The head of the field says more while somebody writes.
  late final _focus = FocusNode()..addListener(_onFocus);
  void _onFocus() {
    if (mounted) setState(() {});
  }

  final _scroll = AppTimelineController();
  late final _bottom = ValueNotifier(
    ref
        .read(bottomHeightsProvider)
        .of(widget.talkId, usual: 44, others: MailTalk.isIdOf),
  );
  void _onBottom(double height) {
    _bottom.value = height;
    ref.read(bottomHeightsProvider).note(widget.talkId, height);
  }

  /// How many lanes have room is decided when the conversation is opened.
  late final _lanes = MailLanes(places: AppSplit.isNarrow(context) ? 3 : 4);
  final _tabs = GlobalKey<AppLaneTabsState>();
  final _toTabs = AppLaneTabsLink();
  final _look = AppLaneLook();
  late final _motion = AppLaneMotion(this);

  /// What is there from the beginning does not move in.
  bool _isStarted = false;

  /// Where the mails stood before only one lane was shown.
  AppTimelinePlace? _home;

  /// Height of what says that only one lane is shown.
  double _laneBar = 0;

  /// Nobody asked for the whole conversation: after so many pages without a mail
  /// of the lane that is shown, a press loads more.
  int _emptyPages = 0;
  static const _mostEmptyPages = 4;
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<void>? _updates;
  OpenMailTalk? _open;
  MailsRead? _read;
  MailFailure? _failure;

  /// The user has marked something as unread, and is still looking at it.
  bool _staysUnread = false;

  /// The user wants to answer, here where nobody has yet.
  bool _writes = false;

  void _write() {
    setState(() => _writes = true);
    // The field is there with the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  /// The last one that was known, for the moment in which the last mail goes.
  MailTalk? _talk;
  bool _isInFront = true;
  bool _isAtNewest = false;
  bool _isReading = false;

  /// The newest one that somebody has come to. Waits a moment: whoever scrolls
  /// passes many of them.
  String? _seenTo;
  Timer? _seenSoon;

  /// Something has changed since [_isReading], which was not looked at.
  bool _looksAgain = false;
  bool _isLoadingOlder = false;
  bool _isSending = false;
  MailFailure? _olderFailure;
  String? _focused;

  /// The first mail that was unread when this was opened.
  String? _firstNew;

  /// The mail that is answered. Set by a press or with the first letter: what
  /// arrives afterwards must not change where a text goes.
  String? _target;

  /// What was sent from here: which mail it answered, whether to all, and its
  /// files. For whoever takes it back.
  final _sent = <String, ({String to, bool toAll, ChosenFiles? files})>{};

  bool _isToAll = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _checkRead();
      },
    );
    unawaited(_begin());
  }

  void _onSeen(String id) {
    _seenTo = id;
    _seenSoon ??= Timer(AppDurations.slow, () {
      _seenSoon = null;
      _checkRead();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _motion.isStill = AppTheme.of(context).reduceMotion;
  }

  @override
  void dispose() {
    _hint.hide();
    _seenSoon?.cancel();
    _look.dispose();
    _motion.dispose();
    _toTabs.dispose();
    unawaited(_updates?.cancel());
    unawaited(_open?.close());
    _lifecycle.dispose();
    _text.dispose();
    _focus.dispose();
    _bottom.dispose();
    super.dispose();
  }

  Future<void> _begin() async {
    setState(() => _failure = null);
    final desk = ref.read(mailDeskProvider);
    OpenMailTalk? open;
    MailFailure? failure;
    try {
      open = await desk?.openTalk(widget.talkId);
      if (open == null) failure = MailFailure.gone;
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return unawaited(open?.close());
    setState(() {
      _failure = failure;
      _open = open;
      if (open == null) return;
      _talk = open.talk;
      _followLanes();
      if (_lanes.columns.isNotEmpty &&
          ref.read(grownChatsProvider).add(widget.talkId)) {
        _motion.grow();
      }
      _read = MailsRead(
        open,
        ref.read(readsMailProvider),
        () => desk!.knownDomains,
      );
      final unread = open.mails.where((mail) => mail.isUnread).toList();
      _firstNew = unread.lastOrNull?.id;
      if (_text.text.trim().isNotEmpty) _target = open.mails.firstOrNull?.id;
    });
    _updates = open?.updates.listen((_) {
      if (!mounted) return;
      setState(() {
        _talk = open!.talk ?? _talk;
        _followLanes();
      });
      _checkRead();
    });
  }

  void _followLanes() {
    final wasOne = !_lanes.now.filter.isAll;
    _lanes.follow(_talk, _open!.mails, hasOlder: _open!.hasOlder);
    if (wasOne && _lanes.now.filter.isAll) {
      // The last mail of the only one that was shown is gone.
      _home = null;
      _look.end();
      _lanes.takeRoom();
    }
    _makeRoom();
  }

  /// The lanes come and get more room only while somebody looks at the newest
  /// mail. Whatever is read there stays where it is.
  void _makeRoom() {
    if (!_isAtNewest || !_lanes.wantsRoom) return;
    if (!_scroll.isAtNewest) _scroll.hold();
    _lanes.takeRoom();
  }

  /// Shows only the lane of [tab], and all again if it is the only one already.
  /// An answer goes there then.
  void _press(SenderTab tab) {
    _look.end();
    if (_lanes.now.single?.lane == tab.lane) return _showLanes(null);
    _showLanes(tab);
  }

  /// Without tabs the lines themselves are pressed, see [laneTabsProvider].
  bool get _hasTabs => ref.read(laneTabsProvider) && _lanes.now.tabs.isNotEmpty;

  final _hint = AppLaneHint();

  /// From a line, at [place], or from a screen reader.
  void _chooseLane(SenderTab tab, Offset? place) {
    AppHaptics.of(context).mark();
    if (place != null) {
      final name = _lanes.namesIn(AppLocalizations.of(context))[tab.sender]!;
      _hint.show(
        context,
        at: place,
        symbol: mailLaneSymbol(name),
        name: name,
        color: AppTheme.of(context).laneColor(tab.column),
      );
    }
    _press(tab);
  }

  void _showLanes(SenderTab? only) {
    final before = _lanes.now;
    final first = _lanes.shown.firstOrNull?.id;
    if (before.filter.isAll) {
      if (only == null) return;
      _home = _scroll.placeNow();
    }
    _lanes.show(
      only == null ? const LaneFilter.all() : LaneFilter.only(only.lane),
    );
    final home = _home;
    final isStill = home != null && _scroll.isStillAt(home);
    if (only == null) {
      _home = null;
      final isEnd = _scroll.isAtNewest && first == _lanes.shown.firstOrNull?.id;
      isStill && home.isAtEnd || !isStill && isEnd
          ? _scroll.holdNewest(moves: true)
          : _scroll.hold(
              backTo: isStill ? home : null,
              hasHidden: true,
              moves: true,
            );
    } else if (isStill ? home.isAtNewest : _isAtNewest) {
      // Who looks at the newest mail sees the newest one of the lane.
      _scroll.holdNewest(moves: true);
    } else {
      _scroll.hold(showsAll: true, hasHidden: true, moves: true);
    }
    setState(() {
      // The view says it again once it stands. What was seen of one lane says
      // nothing about the others.
      _isAtNewest = false;
      _seenTo = null;
      _emptyPages = 0;
      if (only == null) {
        // What came meanwhile is new now.
        _firstNew =
            _lanes.shown.where((mail) => mail.isUnread).lastOrNull?.id ??
            _firstNew;
        return;
      }
      if (_lanes.shown.every((mail) => mail.id != _target)) {
        _target = _text.text.trim().isEmpty
            ? null
            : _lanes.shown.firstOrNull?.id;
        _isToAll = false;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkRead());
    final texts = AppLocalizations.of(context);
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        only == null
            ? texts.laneAllShown
            : texts.mailLaneOnly(_lanes.namesIn(texts)[only.sender]!),
        Directionality.of(context),
      ),
    );
  }

  void _lookAt(SenderTab? tab, {required bool isHeld}) {
    final canLook = tab != null && _lanes.now.filter.isAll;
    if (!isHeld) return _look.rest(canLook ? tab.lane : null);
    if (canLook) {
      _look.hold(tab.lane);
    } else {
      _look
        ..end()
        ..rest(null);
    }
  }

  void _openLaneMenu(SenderTab tab, Rect place) {
    _look.end();
    final texts = AppLocalizations.of(context);
    final talk = _talk!;
    final isOnly = _lanes.now.single?.lane == tab.lane;
    final address = '\u2068${tab.sender}\u2069';
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: '${texts.mailLaneMenu}: $address',
        closeLabel: texts.close,
        entries: [
          isOnly
              ? AppContextMenuEntry(
                  texts.laneShowAll,
                  AppIcons.eye,
                  () => _showLanes(null),
                )
              : AppContextMenuEntry(
                  texts.mailLaneOnlyThis,
                  AppIcons.laneOnly,
                  () => _showLanes(tab),
                ),
          if (tab.unread > 0)
            AppContextMenuEntry(
              texts.menuMarkRead,
              AppIcons.check,
              () => unawaited(_markLaneRead(tab)),
            ),
          ?unsubscribeEntry(texts, ref, talk, _lanes.subscriptionOf(tab)),
          if (_lanes.addressOf(talk, tab) case final address?)
            AppContextMenuEntry(
              texts.mailLaneSeparate,
              AppIcons.leave,
              () => unawaited(
                ref
                    .read(mailToastProvider.notifier)
                    .separate(talk, address: address),
              ),
            ),
          AppContextMenuEntry(
            texts.mailLaneCopy(address),
            AppIcons.copy,
            () => unawaited(Clipboard.setData(ClipboardData(text: tab.sender))),
          ),
        ],
      ),
    );
  }

  void _openOtherLanes(List<SenderTab> tabs, Rect place) {
    final texts = AppLocalizations.of(context);
    final names = _lanes.namesIn(texts);
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.mailLanesMore(tabs.length),
        closeLabel: texts.close,
        entries: [
          // What is new comes first.
          for (final tab in [
            ...tabs.where((tab) => tab.unread > 0),
            ...tabs.where((tab) => tab.unread == 0),
          ])
            AppContextMenuEntry(
              texts.mailLaneSpoken(tab, names[tab.sender]!),
              AppIcons.mail,
              () => _press(tab),
            ),
        ],
      ),
    );
  }

  Future<void> _markLaneRead(SenderTab tab) async {
    try {
      await _open!.markRead(whose: (from) => _lanes.isFrom(tab, from));
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  /// To the next mail in the same lane. Later is negative, as in the list.
  void _followLane(MailItem mail, int by) {
    final shown = _lanes.shown;
    final lane = _lanes.now.laneOf(mail.id);
    final from = shown.indexWhere((one) => one.id == mail.id);
    for (var i = from + by; from >= 0 && i >= 0 && i < shown.length; i += by) {
      if (_lanes.now.laneOf(shown[i].id) == lane) {
        return _scroll.show(shown[i].id, takesFocus: true);
      }
    }
    unawaited(
      SemanticsService.sendAnnouncement(
        View.of(context),
        AppLocalizations.of(context).mailLaneNoMore,
        Directionality.of(context),
      ),
    );
  }

  /// From one tab to the next, as with the arrows.
  VoidCallback? _laneBeside(int by) {
    final tabs = _lanes.now.tabs;
    if (tabs.isEmpty) return null;
    final at = tabs.indexWhere((tab) => tab.lane == _lanes.now.single?.lane);
    final to = at < 0 ? (by > 0 ? 0 : tabs.length - 1) : at + by;
    return to < 0 || to >= tabs.length ? null : () => _showLanes(tabs[to]);
  }

  void _onText() {
    final text = _text.text;
    _store[mailDraftName(widget.talkId)] = text;
    if (_target == null && text.trim().isNotEmpty) {
      setState(() => _target = _lanes.shown.firstOrNull?.id);
    }
  }

  void _checkRead() {
    final open = _open;
    if (_isReading) _looksAgain = true;
    if (!mounted ||
        open == null ||
        _isReading ||
        _staysUnread ||
        !_isInFront ||
        // It closes with the next frame.
        ref.read(openChatProvider) != widget.talkId) {
      return;
    }
    final seenTo = _isAtNewest ? null : _seenTo;
    if (!_isAtNewest && seenTo == null) return;
    final seen = seenTo == null
        ? _lanes.shown
        : _lanes.shown.skipWhile((mail) => mail.id != seenTo);
    if (!seen.any((mail) => mail.isUnread)) return;
    _isReading = true;
    _looksAgain = false;
    unawaited(
      open
          .markRead(
            upTo: seenTo,
            // Nobody has seen what is hidden.
            whose: _lanes.now.filter.isAll ? null : _lanes.showsFrom,
          )
          .then((_) {}, onError: (_) {})
          .whenComplete(() {
            _isReading = false;
            if (_looksAgain) _checkRead();
          }),
    );
  }

  Future<void> _loadOlder() async {
    if (_isLoadingOlder) return;
    setState(() {
      _isLoadingOlder = true;
      _olderFailure = null;
    });
    MailFailure? failure;
    final count = _lanes.shown.length;
    try {
      await _open?.loadOlder();
      // The answer and the new mails come side by side.
      await Future<void>.delayed(Duration.zero);
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return;
    setState(() {
      _isLoadingOlder = false;
      _olderFailure = failure;
      _emptyPages = _lanes.now.filter.isAll || _lanes.shown.length > count
          ? 0
          : _emptyPages + 1;
    });
    if (!_lanes.now.filter.isAll) _scroll.lookAgain();
  }

  MailItem? _answered(List<MailItem> mails) =>
      mails.where((mail) => mail.id == _target).firstOrNull ??
      _lanes.shown.firstOrNull;

  /// An answer that is being stored. It is shown before this ends.
  Future<void>? _sending;

  Future<void> _send() async {
    final open = _open;
    final answered = open == null ? null : _answered(open.mails);
    final text = _text.text.trim();
    if (answered == null || _isSending || text.isEmpty) return;
    setState(() => _isSending = true);
    final files = chosen;
    try {
      final going = await preparedFiles();
      final toAll = _isToAll && answered.others.isNotEmpty;
      await open!.answer(answered.id, text, toAll: toAll, files: going);
      if (!mounted) return;
      if (open.mails.firstOrNull case final sent? when sent.isOwn) {
        _sent[sent.id] = (to: answered.id, toAll: toAll, files: files);
        if (_lanes.columns.isNotEmpty) _motion.sent(sent.id);
      }
      if (files != null) waiting.clear();
      // What was typed while it was made ready stays.
      if (_text.text.trim() == text) _text.clear();
      _scroll.toNewest();
      setState(() {
        _target = null;
        _isToAll = false;
      });
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    } on FileUnready {
      // Said in the bar.
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _choose(MailItem mail) {
    setState(() {
      _target = mail.id;
      _isToAll = false;
    });
    _write();
  }

  Future<void> _takeBack(MailItem mail) async {
    // Otherwise the field would be emptied of what comes back.
    await _sending;
    final (talk, open) = (_talk, _open);
    if (!mounted || talk == null || open == null) return;
    // Its conversation goes with it, and the field here too.
    final isOnly = open.mails.length == 1 && !open.hasOlder;
    try {
      final text = await ref
          .read(mailDeskProvider)!
          .takeBackMail(talk.accountId, mail.id);
      final sent = _sent.remove(mail.id);
      if (isOnly && mail.to.isNotEmpty) {
        final input = NewMailInput(_store);
        final before = input.typed.$3;
        input.keep(
          mail.to.first.address,
          mail.subject,
          before.trim().isEmpty ? text : '$text\n\n$before',
        );
        if (!mounted) return;
        unawaited(writeMail(context, ref));
        ref.read(openChatProvider.notifier).open(null);
        return;
      }
      if (!mounted) return;
      final now = _text.text.trim();
      // It goes to the same people as before, not to whoever wrote last.
      if (sent != null && now.isEmpty) {
        setState(() {
          _target = sent.to;
          _isToAll = sent.toAll;
        });
      }
      _text.text = now.isEmpty ? text : '$text\n\n$now';
      // Its files too, unless others have been chosen since.
      if (sent?.files case final files? when chosen == null) {
        waiting.change(files);
      }
      _focus.requestFocus();
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  Future<void> _sendAgain(MailItem mail, {bool mayRepeat = false}) async {
    try {
      await ref
          .read(mailDeskProvider)!
          .sendAgain(_talk!.accountId, mail.id, mayRepeat: mayRepeat);
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  void _openTitleMenu(BuildContext pill) {
    final talk = _talk;
    if (talk == null) return;
    final box = pill.findRenderObject()! as RenderBox;
    openMailTalkMenu(
      context,
      ref,
      talk,
      box.localToGlobal(Offset.zero) & box.size,
    );
  }

  void _openMenu(MailItem mail, Rect place) {
    final texts = AppLocalizations.of(context);
    final talk = _talk!;
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: _labelOf(texts, mail),
        closeLabel: texts.close,
        entries: [
          for (final (label, icon, go) in _waysOf(texts, talk, mail))
            AppContextMenuEntry(label, icon, go),
        ],
      ),
    );
  }

  List<(String, AppIconData, VoidCallback)> _waysOf(
    AppLocalizations texts,
    MailTalk talk,
    MailItem mail,
  ) {
    final toasts = ref.read(mailToastProvider.notifier);
    final isOut = mail.sending == MailSendState.sent;
    return [
      if (isOut && mail.answersTo != null)
        (texts.mailAnswerThis, AppIcons.reply, () => _choose(mail)),
      (
        texts.mailOpen,
        AppIcons.open,
        () => openMailPage(context, mail, _read!, () => _check(mail)),
      ),
      (texts.mailCopy, AppIcons.copy, () => unawaited(_copy(mail))),
      if (!mail.isOwn && !mail.isUnread)
        (
          texts.menuMarkUnread,
          AppIcons.unread,
          () => unawaited(_markUnread(mail)),
        ),
      if (unsubscribeEntry(texts, ref, talk, mail.subscription)
          case final entry?)
        (entry.label, entry.icon, entry.onPressed),
      if (isOut) ...[
        (
          texts.mailArchive,
          AppIcons.archive,
          () => unawaited(
            toasts.putAway(talk, MailShelf.archive, mailId: mail.id),
          ),
        ),
        (
          texts.mailTrash,
          AppIcons.trash,
          () =>
              unawaited(toasts.putAway(talk, MailShelf.trash, mailId: mail.id)),
        ),
        if (!mail.isOwn)
          (
            texts.mailSpam,
            AppIcons.spam,
            () => unawaited(
              toasts.putAway(talk, MailShelf.spam, mailId: mail.id),
            ),
          ),
      ],
    ];
  }

  void _check(MailItem mail) => unawaited(
    (_open?.checkSender(mail.id) ?? Future.value()).then(
      (_) {},
      onError: (Object e) {
        if (mounted && e is MailException) {
          ref.read(mailToastProvider.notifier).failed(e.failure);
        }
      },
    ),
  );

  Future<void> _markUnread(MailItem mail) async {
    _staysUnread = true;
    try {
      await _open!.markUnread(mailId: mail.id);
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  Future<void> _copy(MailItem mail) async {
    try {
      final read = await _read!.of(mail.id);
      await Clipboard.setData(
        ClipboardData(text: read.viewed.view?.text ?? mail.subject),
      );
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    }
  }

  String _labelOf(
    AppLocalizations texts,
    MailItem mail, {
    Map<String, String> names = const {},
  }) => [
    if (mail.isOwn)
      texts.mailOwn
    else if (mail.from case final from?)
      texts.mailFrom(texts.mailPerson(from))
    else
      texts.mailUnclear,
    if (_lanes.tabOf(_lanes.now.laneOf(mail.id)) case final tab?)
      if (_lanes.columnOf(mail) != null && names[tab.sender] != null)
        '\u2068${names[tab.sender]}\u2069',
    if (_lanes.hasSeveral)
      if (MailOrigin.of(mail) case final origin?) texts.mailOrigin(origin),
    texts.mailSubject(mail.subject),
    texts.moment(context, mail.time, clockTime()),
    ?texts.mailMark(mail.mark),
  ].join(', ');

  @override
  Widget build(BuildContext context) {
    ref.watch(laneTabsProvider);
    final texts = AppLocalizations.of(context);
    final media = MediaQuery.of(context);
    final isNarrow = AppSplit.isNarrow(context);
    final space = AppWindowSpace.of(context);
    final safe = media.padding.copyWith(top: space.top);
    final height = AppFloat.heightOf(context);
    final covered = safe.top + AppWindowRow.endOf(context, height);
    final talk =
        _talk ??
        ref.watch(
          mailTalksProvider.select(
            (talks) => talks.where((t) => t.id == widget.talkId).firstOrNull,
          ),
        );
    final hasName = (talk?.name ?? '').trim().isNotEmpty;
    final title = Row(
      children: [
        if (isNarrow) ...[
          AppGlass(isOnEdge: true, child: BackCorner(size: height)),
          const SizedBox(width: 8),
        ],
        if (talk != null)
          Flexible(
            child: Builder(
              builder: (pill) => AppTitlePill(
                avatar: (size) => MailAvatar(talk, size: size, isEnd: true),
                title: texts.mailTalkName(talk),
                subtitle: hasName && talk.address.isNotEmpty
                    ? texts.mailWith(readableAddress(talk.address))
                    : texts.mailService,
                pressHint: texts.mailActions,
                onPressed: () => _openTitleMenu(pill),
              ),
            ),
          ),
      ],
    );
    final isCovered = AppStage.isCovered(context);
    final focused = _open?.mails
        .where((mail) => mail.id == _focused)
        .firstOrNull;
    final leaves = switch (focused?.subscription) {
      final own? => (talkId: widget.talkId, subscription: own),
      null => ref.watch(unsubscribeTargetProvider),
    };
    VoidCallback? about(void Function(MailItem mail) go) =>
        isCovered || focused == null ? null : () => go(focused);
    final lanes = _lanes.now;
    final names = _lanes.namesIn(texts);
    final chosenLane = _chosenLane;
    // Beside the title there is only room for it in a wide window.
    final width = media.size.width - (isNarrow ? 0 : AppSplit.listWidth);
    final scale = media.textScaler.scale(1);
    final barWidth = 400 * scale;
    final hasBar = lanes.single != null;
    final hasBarInRow =
        hasBar && width - safe.horizontal - 28 > barWidth + 300 * scale;
    if (!hasBar || hasBarInRow) _laneBar = 0;
    final below = _laneBar == 0 ? covered : covered + 8 + _laneBar;
    return AppActions(
      handlers: {
        AppAction.showAllLanes: isCovered || lanes.filter.isAll
            ? null
            : () => _showLanes(null),
        AppAction.highlightLane: isCovered || chosenLane == null
            ? null
            : () => _press(chosenLane),
        AppAction.nextLane: isCovered ? null : _laneBeside(1),
        AppAction.previousLane: isCovered ? null : _laneBeside(-1),
        AppAction.laneMenu: isCovered || chosenLane == null
            ? null
            : () => _openLaneMenu(
                chosenLane,
                _tabs.currentState?.placeOf(chosenLane.sender) ?? Rect.zero,
              ),
        AppAction.focusComposer: isCovered ? null : _write,
        AppAction.previousMessage: isCovered ? null : _scroll.focusOlder,
        AppAction.nextMessage: isCovered ? null : _scroll.focusNewer,
        AppAction.scrollUp: isCovered ? null : _scroll.pageUp,
        AppAction.scrollDown: isCovered ? null : _scroll.pageDown,
        AppAction.scrollToTop: isCovered ? null : _scroll.toOldest,
        AppAction.toNewest: isCovered ? null : _scroll.toNewest,
        AppAction.reply: about(
          (mail) => mail.answersTo == null ? null : _choose(mail),
        ),
        AppAction.unsubscribe: isCovered || leaves == null
            ? null
            : () => openUnsubscribe(ref, leaves),
        AppAction.copyMessage: about((mail) => unawaited(_copy(mail))),
        AppAction.openAttachment: about(
          (mail) => openMailPage(context, mail, _read!, () => _check(mail)),
        ),
        AppAction.deleteMessage: about(
          (mail) => mail.sending == MailSendState.sent
              ? unawaited(
                  ref
                      .read(mailToastProvider.notifier)
                      .putAway(_talk!, MailShelf.trash, mailId: mail.id),
                )
              : null,
        ),
      },
      child: BackdropGroup(
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              bottom: media.viewInsets.bottom,
              child: ValueListenableBuilder(
                valueListenable: _bottom,
                builder: (context, bottom, _) => _content(
                  texts,
                  safe,
                  covered: below,
                  bottom: _belowMails(bottom, safe),
                  names: names,
                  chosenLane: chosenLane,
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
                child: hasBarInRow
                    ? Row(
                        children: [
                          Expanded(child: title),
                          const SizedBox(width: 12),
                          ConstrainedBox(
                            constraints: BoxConstraints(maxWidth: barWidth),
                            child: _laneBarOf(texts, names),
                          ),
                        ],
                      )
                    : title,
              ),
            ),
            if (hasBar && !hasBarInRow)
              Positioned(
                top: covered + 8,
                left: safe.left + 14,
                right: safe.right + 14,
                child: AppMeasured(
                  onHeight: (height) {
                    if (height != _laneBar) setState(() => _laneBar = height);
                  },
                  child: _laneBarOf(texts, names, isWide: true),
                ),
              ),
            if (_open?.mails case final mails? when mails.isNotEmpty)
              Positioned(
                left: safe.left + 14,
                right: safe.right + 14,
                bottom: 12 + media.viewInsets.bottom + safe.bottom,
                child: AppMeasured(
                  onHeight: _onBottom,
                  onLayout: _toTabs.moved,
                  child: _bottomOf(
                    texts,
                    names,
                    mails,
                    chosenLane,
                    math.max(
                      160,
                      (media.size.height - media.viewInsets.bottom - below) *
                          0.6,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The lane that is shown alone, or the one that the field writes to.
  SenderTab? get _chosenLane {
    final open = _open;
    if (open == null || open.mails.isEmpty) return null;
    return _lanes.now.single ??
        (_hasField(open.mails)
            ? _lanes.tabOf(_lanes.now.laneOf(_answered(open.mails)!.id))
            : null);
  }

  Widget _laneBarOf(
    AppLocalizations texts,
    Map<String, String> names, {
    bool isWide = false,
  }) {
    final only = _lanes.now.single!;
    final name = names[only.sender]!;
    final news = texts.mailHiddenNews(_lanes.now);
    return AppLaneBar(
      symbol: mailLaneSymbol(name),
      color: AppTheme.of(context).laneColor(only.isShared ? null : only.column),
      title: texts.mailLaneOnly('\u2068$name\u2069'),
      detail: [
        ?news,
        texts.mailLanesHidden(_lanes.now.tabs.length - 1),
      ].join(' · '),
      news: news,
      actionLabel: texts.laneShowAll,
      shortcut: isTouchPlatform
          ? const []
          : shortcutOf(context, AppAction.showAllLanes),
      isWide: isWide,
      onAction: () => _showLanes(null),
    );
  }

  /// The mails end above what floats at the bottom, and above the bends of the
  /// lanes into their tabs.
  double _belowMails(double height, EdgeInsets safe) {
    // Nothing floats there if nobody can be answered.
    final least = (height == 0 ? 14 : height + 24) + safe.bottom;
    if (_lanes.columns.isEmpty || !_hasTabs) return least;
    return math.max(
      least,
      height -
          AppLaneTabs.rimOf(context) +
          12 +
          safe.bottom +
          AppLaneLines.turnOf(mailBends(_lanes)),
    );
  }

  /// The tabs of the addresses, and below or beside them the way to answer.
  Widget _bottomOf(
    AppLocalizations texts,
    Map<String, String> names,
    List<MailItem> mails,
    SenderTab? chosenLane,
    double most,
  ) {
    final hasTabs = _hasTabs;
    final tabs = !ref.read(laneTabsProvider)
        ? const SizedBox()
        : mailLaneTabs(
            context,
            _lanes,
            names,
            key: _tabs,
            chosen: chosenLane,
            link: _toTabs,
            isStill: !_isStarted,
            onPressed: _press,
            onMenu: _openLaneMenu,
            onLook: _lookAt,
            onRest: _openOtherLanes,
          );
    if (_hasField(mails)) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          tabs,
          _field(
            texts,
            mails,
            hasTabs ? most - AppLaneTabs.heightOf(context) : most,
          ),
        ],
      );
    }
    // Most mail is only read, and some says that nobody reads answers.
    final to = _answered(mails)!.answersTo;
    final isDeaf =
        to == null ||
        isDeafAddress(hiddenSender(to.address)?.local ?? to.address);
    final answer = isDeaf
        ? null
        : AppGlass(
            radius: AppRadii.xxl,
            child: hasTabs && AppSplit.isNarrow(context)
                ? AppIconButton(
                    icon: AppIcon(AppIcons.reply),
                    label: texts.mailAnswer,
                    touch: true,
                    onPressed: _write,
                  )
                : AppButton(
                    label: texts.mailAnswer,
                    icon: AppIcon(AppIcons.reply),
                    kind: AppButtonKind.quiet,
                    onPressed: _write,
                  ),
          );
    if (!hasTabs) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [tabs, ?answer],
      );
    }
    return Row(
      children: [
        Expanded(child: tabs),
        if (answer != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(
              start: AppLaneTabs.gap,
              bottom: AppLaneTabs.gap,
            ),
            child: answer,
          ),
      ],
    );
  }

  /// Nobody can be answered where a mail has no clear sender. Each mail there
  /// says itself what is wrong.
  bool _hasField(List<MailItem> mails) =>
      _answered(mails)!.answersTo != null &&
      (_writes ||
          _focus.hasFocus ||
          _text.text.isNotEmpty ||
          chosen != null ||
          mails.any((mail) => mail.isOwn));

  Widget _field(AppLocalizations texts, List<MailItem> mails, double most) {
    final answered = _answered(mails)!;
    final to = answered.answersTo!;
    final talk = _talk;
    final others = answered.others.length;
    // A signature need not cover where answers go, so it is said.
    final isElsewhere =
        talk?.kind == ConversationKind.person &&
        !isSameHouse(to.address, talk!.address);
    final isToAll = _isToAll && others > 0;
    final address = readableAddress(to.address);
    final newest = _lanes.shown.first.id;
    final isNewest = answered.id == newest;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: AppComposer(
        controller: _text,
        focusNode: _focus,
        label: texts.mailWrite,
        sendLabel: texts.mailSendNow,
        onSend: _isSending || areFilesTooLarge
            ? null
            : () => unawaited(_sending = _send()),
        onAttach: _isSending ? null : attach,
        attachLabel: texts.attachButton,
        head: AppMailBar(
          to: isToAll
              ? texts.mailToMany(address, others)
              : texts.mailTo(address),
          subject: texts.mailSubject(answered.subject),
          onOpen:
              _focus.hasFocus ||
                  _text.text.isNotEmpty ||
                  isToAll ||
                  !isNewest ||
                  chosen != null
              ? null
              : _focus.requestFocus,
          warning:
              fileProblem(texts) ??
              (isElsewhere ? texts.mailAnswerOther : null),
          files: fileRows(texts),
          toAllLabel: others > 0 ? texts.mailToAll : null,
          isToAll: isToAll,
          onToAll: others > 0
              ? (isToAll) => setState(() => _isToAll = isToAll)
              : null,
          closeLabel: isNewest ? null : texts.mailAnswerNewest,
          onClose: isNewest ? null : () => setState(() => _target = newest),
        ),
      ),
    );
  }

  Widget _content(
    AppLocalizations texts,
    EdgeInsets safe, {
    required double covered,
    required double bottom,
    required Map<String, String> names,
    required SenderTab? chosenLane,
  }) {
    final theme = AppTheme.of(context);
    final failure = _failure;
    final open = _open;
    if (failure != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: AppNotice(
            icon: AppIcon(AppIcons.info),
            text: failure == MailFailure.gone
                ? texts.mailTalkGone
                : texts.mailFailure(failure),
            actions: [
              AppButton(
                label: failure == MailFailure.gone
                    ? texts.close
                    : texts.tryAgain,
                onPressed: failure == MailFailure.gone
                    ? () => ref.read(openChatProvider.notifier).open(null)
                    : () => unawaited(_begin()),
              ),
            ],
          ),
        ),
      );
    }
    if (open == null) return const Center(child: AppLateSpinner());
    _isStarted = true;
    final mails = _lanes.shown;
    // The oldest one of two that say they are the same.
    final byMessageId = {
      for (final mail in mails)
        if (mail.messageId case final id?) id: mail,
    };
    if (mails.isEmpty) {
      return Center(
        child: Text(
          texts.mailTalkGone,
          style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
        ),
      );
    }
    final now = clockTime();
    final talk = _talk!;
    (int, int, int) dayOf(MailItem mail) {
      final DateTime(:year, :month, :day) = mail.time.toLocal();
      return (year, month, day);
    }

    // The same whatever is shown, so that no mail changes its height.
    final isOnlyRead = !open.mails.any((mail) => mail.isOwn);
    final canLoad = open.hasOlder && !_isLoadingOlder && _olderFailure == null;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    bool startsDay(int i) =>
        i == mails.length - 1 || dayOf(mails[i]) != dayOf(mails[i + 1]);
    return FocusTraversalGroup(
      child: AppTimelineView(
        controller: _scroll,
        ids: [for (final mail in mails) mail.id],
        startAt: _firstNew,
        lanes: mailLaneLines(
          context,
          _lanes,
          names,
          mails: mails,
          chosen: chosenLane,
          link: _hasTabs ? _toTabs : null,
          edge: 14 + (isRtl ? safe.right : safe.left),
          top: covered,
          look: _look,
          motion: _motion,
          onFirst: (tab) {
            final first = mails
                .where((mail) => _lanes.now.laneOf(mail.id) == tab.lane)
                .lastOrNull;
            if (first != null) _scroll.show(first.id);
          },
          onMenu: _openLaneMenu,
          onChosen: _chooseLane,
        ),
        // The list says it where it stands beside this.
        notice:
            AppSplit.isNarrow(context) && ref.watch(mailToastProvider) != null
            ? const ListToast()
            : null,
        toNewestLabel: (arrived) =>
            arrived == 0 ? texts.toNewest : texts.mailsArrived(arrived),
        toNewestEnd: 14 + AppComposer.inside + safe.right,
        topPadding: covered + AppTopEdge.reach,
        topEdge: AppTopEdge(covered: covered, isOverBubbles: true),
        dayAt: (i) =>
            (text: texts.day(mails[i].time, now), isLabelled: startsDay(i)),
        bottomPadding: bottom,
        onSeen: _onSeen,
        onAtNewest: (isAtNewest) {
          _isAtNewest = isAtNewest;
          _checkRead();
          if (isAtNewest && _lanes.wantsRoom) setState(_makeRoom);
        },
        onFocus: (id) => setState(() => _focused = id),
        onActivate: (id, item) {
          final mail = mails.where((mail) => mail.id == id).firstOrNull;
          final box = item.findRenderObject();
          if (mail == null || box is! RenderBox) return;
          _openMenu(mail, box.localToGlobal(Offset.zero) & box.size);
        },
        onLeave: _write,
        onNearTop: canLoad && _emptyPages < _mostEmptyPages
            ? () => scheduleMicrotask(() => unawaited(_loadOlder()))
            : null,
        header: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: Center(
            child: _isLoadingOlder
                ? Semantics(
                    label: texts.loadingOlder,
                    child: const AppSpinner(),
                  )
                : _olderFailure != null
                ? AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    text: texts.mailFailure(_olderFailure!),
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () => unawaited(_loadOlder()),
                      ),
                    ],
                  )
                : canLoad && _emptyPages >= _mostEmptyPages
                ? AppTextLink(
                    label: texts.loadOlder,
                    onPressed: () {
                      _emptyPages = 0;
                      unawaited(_loadOlder());
                    },
                  )
                : const SizedBox(height: 20),
          ),
        ),
        itemBuilder: (context, i) {
          final mail = mails[i];
          final older = i == mails.length - 1 ? null : mails[i + 1];
          final isNew = mail.id == _firstNew;
          final answered = switch (byMessageId[mail.answeredId]) {
            final one? when one.id != mail.id => one,
            _ => null,
          };
          final origin = _lanes.hasSeveral ? MailOrigin.of(mail) : null;
          // As the name in a group.
          final startsOrigin =
              origin != null &&
              (isNew ||
                  startsDay(i) ||
                  older == null ||
                  MailOrigin.of(older) != origin);
          return Padding(
            padding: EdgeInsets.only(
              left: safe.left + 14,
              right: safe.right + 14,
              top: theme.space(older?.isOwn == mail.isOwn ? 6 : 10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (startsDay(i)) ...[
                  AppDayLabel(texts.day(mail.time, now)),
                  const SizedBox(height: 8),
                ],
                if (isNew) ...[
                  AppNewLabel(texts.mailNews),
                  const SizedBox(height: 8),
                ],
                if (startsOrigin)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: _originLine(texts, theme, mail, origin),
                    ),
                  ),
                MailItemView(
                  key: ValueKey(mail.id),
                  talk: talk,
                  mail: mail,
                  read: _read!,
                  showsSubject:
                      older == null ||
                      older.laneId != mail.laneId ||
                      older.subject != mail.subject &&
                          !_isAnswerTo(mail.subject, older.subject),
                  isShort: isOnlyRead,
                  answered: answered,
                  onAnswered: answered == null
                      ? null
                      : () => _scroll.show(answered.id),
                  saysMark:
                      !startsOrigin || texts.mailMark(origin.mark) == null,
                  isFocused: _focused == mail.id,
                  label: _labelOf(texts, mail, names: names),
                  ways: [
                    ..._waysOf(texts, talk, mail),
                    // The lines beside the mails say nothing to a screen reader.
                    if (_lanes.now.tabs.isNotEmpty) ...[
                      (
                        texts.mailLaneNext,
                        AppIcons.below,
                        () => _followLane(mail, -1),
                      ),
                      (
                        texts.mailLanePrevious,
                        AppIcons.above,
                        () => _followLane(mail, 1),
                      ),
                    ],
                  ],
                  onMenu: (place) => _openMenu(mail, place),
                  onCheck: () => _check(mail),
                  onTakeBack: () => unawaited(_takeBack(mail)),
                  onSendAgain: ({mayRepeat = false}) =>
                      unawaited(_sendAgain(mail, mayRepeat: mayRepeat)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _originLine(
    AppLocalizations texts,
    AppThemeData theme,
    MailItem mail,
    MailOrigin origin,
  ) {
    final doubt = texts.mailMark(origin.mark);
    final isFalse = origin.mark == SenderMark.isFalse;
    return AppMailOrigin(
      local: origin.local,
      domain: origin.domain,
      color: theme.laneText(theme.laneColor(_lanes.columnOf(mail))),
      way: switch (origin.via) {
        null => null,
        final via => texts.mailVia(via),
      },
      doubt: doubt,
      icon: isFalse ? AppIcons.warning : AppIcons.info,
      warns: isFalse,
      isBrief: mail.mark == SenderMark.notChecked,
      onDoubt: doubt == null
          ? null
          : () => explainSender(context, mail, () => _check(mail)),
    );
  }

  static final _answer = RegExp(
    r'^((re|aw|fwd?|wg)\s*:\s*)+',
    caseSensitive: false,
  );

  /// "Re: Hut" below "Hut" is no news.
  static bool _isAnswerTo(String one, String other) =>
      one.trim().replaceFirst(_answer, '') ==
      other.trim().replaceFirst(_answer, '');
}
