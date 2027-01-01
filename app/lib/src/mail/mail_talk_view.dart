// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show hiddenSender, isSameHouse;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/chosen_files.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../start/local_store.dart';
import 'mail_avatar.dart';
import 'mail_files.dart';
import 'mail_item_view.dart';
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

class _MailTalkViewState extends ConsumerState<MailTalkView> with MailFiles {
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
  final _bottom = ValueNotifier(120.0);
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
  void dispose() {
    _seenSoon?.cancel();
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
      setState(() => _talk = open!.talk ?? _talk);
      _checkRead();
    });
  }

  void _onText() {
    final text = _text.text;
    _store[mailDraftName(widget.talkId)] = text;
    if (_target == null && text.trim().isNotEmpty) {
      setState(() => _target = _open?.mails.firstOrNull?.id);
    }
  }

  void _checkRead() {
    final open = _open;
    if (!mounted || open == null || _isReading || _staysUnread || !_isInFront) {
      return;
    }
    final seenTo = _isAtNewest ? null : _seenTo;
    if (!_isAtNewest && seenTo == null) return;
    final seen = seenTo == null
        ? open.mails
        : open.mails.skipWhile((mail) => mail.id != seenTo);
    if (!seen.any((mail) => mail.isUnread)) return;
    _isReading = true;
    unawaited(
      open
          .markRead(upTo: seenTo)
          .then((_) {}, onError: (_) {})
          .whenComplete(() => _isReading = false),
    );
  }

  Future<void> _loadOlder() async {
    if (_isLoadingOlder) return;
    setState(() {
      _isLoadingOlder = true;
      _olderFailure = null;
    });
    MailFailure? failure;
    try {
      await _open?.loadOlder();
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return;
    setState(() {
      _isLoadingOlder = false;
      _olderFailure = failure;
    });
  }

  MailItem? _answered(List<MailItem> mails) =>
      mails.where((mail) => mail.id == _target).firstOrNull ??
      mails.firstOrNull;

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
    final (talk, open) = (_talk, _open);
    if (talk == null || open == null) return;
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

  String _labelOf(AppLocalizations texts, MailItem mail) => [
    if (mail.isOwn)
      texts.mailOwn
    else if (mail.from case final from?)
      texts.mailFrom(texts.mailPerson(from))
    else
      texts.mailUnclear,
    texts.mailSubject(mail.subject),
    texts.moment(context, mail.time, clockTime()),
    ?texts.mailMark(mail.mark),
  ].join(', ');

  @override
  Widget build(BuildContext context) {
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
    return AppActions(
      handlers: {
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
                  covered: covered,
                  // Nothing floats there if nobody can be answered.
                  bottom: (bottom == 0 ? 14 : bottom + 24) + safe.bottom,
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
                child: title,
              ),
            ),
            if (_open?.mails case final mails? when mails.isNotEmpty)
              Positioned(
                left: safe.left + 14,
                right: safe.right + 14,
                bottom: 12 + media.viewInsets.bottom + safe.bottom,
                child: AppMeasured(
                  onHeight: (height) => _bottom.value = height,
                  child: _field(
                    texts,
                    mails,
                    math.max(
                      160,
                      (media.size.height - media.viewInsets.bottom - covered) *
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

  Widget _field(AppLocalizations texts, List<MailItem> mails, double most) {
    final answered = _answered(mails)!;
    final to = answered.answersTo;
    // Each mail there says itself what is wrong.
    if (to == null) return const SizedBox();
    final talk = _talk;
    final others = answered.others.length;
    // A signature need not cover where answers go, so it is said.
    final isElsewhere =
        talk?.kind == ConversationKind.person &&
        !isSameHouse(to.address, talk!.address);
    final isToAll = _isToAll && others > 0;
    final hidden = hiddenSender(to.address);
    final address = readableAddress(to.address);
    final isNewest = answered.id == mails.first.id;
    final writes =
        _writes ||
        _focus.hasFocus ||
        _text.text.isNotEmpty ||
        chosen != null ||
        mails.any((mail) => mail.isOwn);
    // Most mail is only read.
    if (!writes) {
      return isDeafAddress(hidden?.local ?? to.address)
          ? const SizedBox()
          : Align(
              alignment: AlignmentDirectional.centerEnd,
              child: AppGlass(
                radius: AppRadii.xxl,
                child: AppButton(
                  label: texts.mailAnswer,
                  icon: AppIcon(AppIcons.reply),
                  kind: AppButtonKind.quiet,
                  onPressed: _write,
                ),
              ),
            );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: AppComposer(
        controller: _text,
        focusNode: _focus,
        label: texts.mailWrite,
        sendLabel: texts.mailSendNow,
        onSend: _isSending || areFilesTooLarge
            ? null
            : () => unawaited(_send()),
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
          onClose: isNewest
              ? null
              : () => setState(() => _target = mails.first.id),
        ),
      ),
    );
  }

  Widget _content(
    AppLocalizations texts,
    EdgeInsets safe, {
    required double covered,
    required double bottom,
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
    final mails = open.mails;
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

    final isOnlyRead = !mails.any((mail) => mail.isOwn);
    bool startsDay(int i) =>
        i == mails.length - 1 || dayOf(mails[i]) != dayOf(mails[i + 1]);
    return FocusTraversalGroup(
      child: AppTimelineView(
        controller: _scroll,
        ids: [for (final mail in mails) mail.id],
        startAt: _firstNew,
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
        },
        onFocus: (id) => setState(() => _focused = id),
        onActivate: (id, item) {
          final mail = mails.where((mail) => mail.id == id).firstOrNull;
          final box = item.findRenderObject();
          if (mail == null || box is! RenderBox) return;
          _openMenu(mail, box.localToGlobal(Offset.zero) & box.size);
        },
        onLeave: _write,
        onNearTop: open.hasOlder && !_isLoadingOlder && _olderFailure == null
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
                : const SizedBox(height: 20),
          ),
        ),
        itemBuilder: (context, i) {
          final mail = mails[i];
          final older = i == mails.length - 1 ? null : mails[i + 1];
          final isNew = mail.id == _firstNew;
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
                  isFocused: _focused == mail.id,
                  label: _labelOf(texts, mail),
                  ways: _waysOf(texts, talk, mail),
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

  static final _answer = RegExp(
    r'^((re|aw|fwd?|wg)\s*:\s*)+',
    caseSensitive: false,
  );

  /// "Re: Hut" below "Hut" is no news.
  static bool _isAnswerTo(String one, String other) =>
      one.trim().replaceFirst(_answer, '') ==
      other.trim().replaceFirst(_answer, '');
}
