// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show preparedPicture, typeOfPrepared;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/attachment_texts.dart';
import '../media/chosen_files.dart';
import '../media/system_files.dart';
import '../shared/action_button.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import '../start/local_store.dart';
import 'mail_item_view.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'mail_tile.dart';

final class _Unready implements Exception {
  const _Unready(this.name);

  final String name;
}

/// A conversation by mail. It looks like a chat and says at every moment that it
/// is none: below the name, and above the field.
class MailTalkView extends ConsumerStatefulWidget {
  const MailTalkView({super.key, required this.talkId});

  final String talkId;

  @override
  ConsumerState<MailTalkView> createState() => _MailTalkViewState();
}

class _MailTalkViewState extends ConsumerState<MailTalkView> {
  late final LocalStore _store = ref.read(localStoreProvider);
  late final _text = TextEditingController(
    text: _store[mailDraftName(widget.talkId)],
  );
  final _focus = FocusNode();
  final _scroll = AppTimelineController();
  final _bottom = ValueNotifier(120.0);
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<void>? _updates;
  OpenMailTalk? _open;
  MailsRead? _read;
  MailFailure? _failure;

  /// The last one that was known, for the moment in which the last mail goes.
  MailTalk? _talk;
  bool _isInFront = true;
  bool _isAtNewest = false;
  bool _isReading = false;
  bool _isLoadingOlder = false;
  bool _isSending = false;
  MailFailure? _olderFailure;
  String? _focused;

  /// The first mail that was unread when this was opened.
  String? _firstNew;

  /// The mail that is answered. Set by a press or with the first letter: what
  /// arrives afterwards must not change where a text goes.
  String? _target;

  /// The files of what was sent from here, for whoever takes it back.
  final _sent = <String, ChosenFiles>{};

  /// The file that could not be read or cleaned.
  String? _unready;
  late final WaitingFiles _waiting = ref.read(waitingFilesProvider);
  late final SystemFiles _system = ref.read(systemFilesProvider);
  bool _isToAll = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(_onText);
    _waiting.addListener(_onFiles);
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _isInFront = state == AppLifecycleState.resumed;
        _checkRead();
      },
    );
    unawaited(_begin());
  }

  @override
  void dispose() {
    unawaited(_updates?.cancel());
    unawaited(_open?.close());
    _waiting.removeListener(_onFiles);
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
    if (!mounted ||
        open == null ||
        _isReading ||
        !_isInFront ||
        !_isAtNewest ||
        !open.mails.any((mail) => mail.isUnread)) {
      return;
    }
    _isReading = true;
    unawaited(
      open
          .markRead()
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

  ChosenFiles? get _files =>
      _waiting.of(ref.read(userIdProvider), widget.talkId);

  void _onFiles() {
    if (mounted) setState(() => _unready = null);
  }

  void _attach(Rect place) {
    final texts = AppLocalizations.of(context);
    final sources = _system.sources;
    if (sources.length == 1) return unawaited(_pick(sources.single));
    unawaited(
      showAppContextMenu(
        context,
        place: place,
        label: texts.attachButton,
        closeLabel: texts.close,
        entries: [
          for (final source in sources)
            switch (source) {
              FileSource.photos => AppContextMenuEntry(
                texts.attachPhotos,
                AppIcons.picture,
                () => unawaited(_pick(source)),
              ),
              FileSource.camera => AppContextMenuEntry(
                texts.attachCamera,
                AppIcons.camera,
                () => unawaited(_pick(source)),
              ),
              FileSource.files => AppContextMenuEntry(
                texts.attachFilesEntry,
                AppIcons.file,
                () => unawaited(_pick(source)),
              ),
            },
        ],
      ),
    );
  }

  /// On phones this view is gone until the choice comes back, so the files wait
  /// outside of it.
  Future<void> _pick(FileSource source) async {
    final (waiting, userId) = (_waiting, ref.read(userIdProvider));
    final talkId = widget.talkId;
    try {
      final picked = await _system.pick(source);
      if (userId != null) waiting.put(userId, talkId, picked);
    } on SourceException {
      if (mounted) {
        ref.read(mailToastProvider.notifier).failed(MailFailure.unexpected);
      }
    }
  }

  /// As in a chat: a picture is drawn again, without the place, the device and
  /// the author that can be in it. One where that fails never goes out.
  static Future<MailFileToSend> _prepared(ChosenFile file) async {
    try {
      final bytes = await file.readAll();
      if (file.kind != AttachmentKind.picture) {
        return MailFileToSend(
          name: file.name,
          type: file.type ?? 'application/octet-stream',
          bytes: bytes,
        );
      }
      final picture = await preparedPicture(bytes, name: file.name);
      final all = BytesBuilder(copy: false);
      await picture.bytes.forEach(all.add);
      return MailFileToSend(
        name: picture.name,
        type: typeOfPrepared(picture),
        bytes: all.takeBytes(),
      );
    } on AccountException {
      throw _Unready(file.name);
    } on FileSystemException {
      // Somebody has moved or deleted it since.
      throw _Unready(file.name);
    }
  }

  static int _sizeOf(ChosenFiles? files) =>
      (files?.files ?? const []).fold(0, (all, file) => all + file.size);

  MailItem? _answered(List<MailItem> mails) =>
      mails.where((mail) => mail.id == _target).firstOrNull ??
      mails.firstOrNull;

  Future<void> _send() async {
    final open = _open;
    final answered = open == null ? null : _answered(open.mails);
    final text = _text.text.trim();
    if (answered == null || _isSending || text.isEmpty) return;
    setState(() => _isSending = true);
    final files = _files;
    try {
      final going = [
        for (final file in files?.files ?? const <ChosenFile>[])
          await _prepared(file),
      ];
      await open!.answer(
        answered.id,
        text,
        toAll: _isToAll && answered.others.isNotEmpty,
        files: going,
      );
      if (!mounted) return;
      if (files != null) {
        if (open.mails.firstOrNull case final sent?) _sent[sent.id] = files;
        _waiting.clear();
      }
      _text.clear();
      _scroll.toNewest();
      setState(() {
        _target = null;
        _isToAll = false;
      });
    } on MailException catch (e) {
      if (mounted) ref.read(mailToastProvider.notifier).failed(e.failure);
    } on _Unready catch (e) {
      if (mounted) setState(() => _unready = e.name);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  void _choose(MailItem mail) {
    setState(() {
      _target = mail.id;
      _isToAll = false;
    });
    _focus.requestFocus();
  }

  Future<void> _takeBack(MailItem mail) async {
    final talk = _talk;
    if (talk == null) return;
    try {
      final text = await ref
          .read(mailDeskProvider)!
          .takeBackMail(talk.accountId, mail.id);
      // It may have been the only mail, and its conversation has gone with it.
      if (!mounted) {
        return;
      }
      final now = _text.text.trim();
      _text.text = now.isEmpty ? text : '$text\n\n$now';
      // Its files too, unless others have been chosen since.
      if (_sent.remove(mail.id) case final files? when _files == null) {
        _waiting.change(files);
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
        () => openMailPage(context, mail, _read!),
      ),
      (texts.mailCopy, AppIcons.copy, () => unawaited(_copy(mail))),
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
                    ? texts.mailWith(shownAddress(talk.address))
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
    VoidCallback? about(void Function(MailItem mail) go) =>
        isCovered || focused == null ? null : () => go(focused);
    return AppActions(
      handlers: {
        AppAction.focusComposer: isCovered ? null : _focus.requestFocus,
        AppAction.previousMessage: isCovered ? null : _scroll.focusOlder,
        AppAction.nextMessage: isCovered ? null : _scroll.focusNewer,
        AppAction.scrollUp: isCovered ? null : _scroll.pageUp,
        AppAction.scrollDown: isCovered ? null : _scroll.pageDown,
        AppAction.scrollToTop: isCovered ? null : _scroll.toOldest,
        AppAction.toNewest: isCovered ? null : _scroll.toNewest,
        AppAction.reply: about(
          (mail) => mail.answersTo == null ? null : _choose(mail),
        ),
        AppAction.copyMessage: about((mail) => unawaited(_copy(mail))),
        AppAction.openAttachment: about(
          (mail) => openMailPage(context, mail, _read!),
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
                  bottom: bottom + 24 + safe.bottom,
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
    if (to == null) {
      return AppNotice(icon: AppIcon(AppIcons.info), text: texts.mailNoAnswer);
    }
    final talk = _talk;
    final others = answered.others.length;
    // A signature need not cover where answers go, so it is said.
    final isElsewhere =
        talk?.kind == ConversationKind.person &&
        to.address.toLowerCase() != talk!.address.toLowerCase();
    final isToAll = _isToAll && others > 0;
    final address = shownAddress(to.address);
    final isNewest = answered.id == mails.first.id;
    final files = _files;
    final isTooLarge = _sizeOf(files) > MailFileToSend.most;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: most),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // In very large letters it scrolls, so that the field keeps its room.
          Flexible(
            child: SingleChildScrollView(
              child: AppMailBar(
                to: isToAll
                    ? texts.mailToMany(address, others)
                    : texts.mailTo(address),
                subject: texts.mailSubject(answered.subject),
                warning: isTooLarge
                    ? texts.mailFilesTooLarge(
                        texts.fileSize(MailFileToSend.most),
                      )
                    : _unready != null
                    ? texts.mailFileUnready(foreignName(_unready!))
                    : isElsewhere
                    ? texts.mailAnswerOther
                    : null,
                files: [
                  for (final file in files?.files ?? const <ChosenFile>[])
                    AppFileRow(
                      icon: attachmentIcon(file.kind),
                      name: file.name,
                      text: texts.fileSize(file.size),
                      action: AppFileAction(
                        AppIcons.close,
                        texts.sendRemove(file.name),
                        () => _waiting.change(_files!.remove(file)),
                      ),
                    ),
                  if (files?.files.any(
                        (file) => file.kind == AttachmentKind.picture,
                      ) ??
                      false)
                    Text(
                      texts.sendCleaned,
                      style: AppTheme.of(context).text(
                        AppTextSizes.small,
                        color: AppTheme.of(context).colors.textMuted,
                      ),
                    ),
                ],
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
          ),
          const SizedBox(height: AppComposerArea.gap),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: most * 0.6),
            child: AppComposer(
              controller: _text,
              focusNode: _focus,
              label: texts.mailWrite,
              sendLabel: texts.mailSendNow,
              onSend: _isSending || isTooLarge
                  ? null
                  : () => unawaited(_send()),
              onAttach: _isSending ? null : _attach,
              attachLabel: texts.attachButton,
            ),
          ),
        ],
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
            arrived == 0 ? texts.toNewest : texts.arrived(arrived),
        toNewestEnd: 14 + AppComposer.inside + safe.right,
        topPadding: covered + AppTopEdge.reach,
        topEdge: AppTopEdge(covered: covered, isOverBubbles: true),
        dayAt: (i) =>
            (text: texts.day(mails[i].time, now), isLabelled: startsDay(i)),
        bottomPadding: bottom,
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
        onLeave: _focus.requestFocus,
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
                  isFocused: _focused == mail.id,
                  label: _labelOf(texts, mail),
                  ways: _waysOf(texts, talk, mail),
                  onMenu: (place) => _openMenu(mail, place),
                  onCheck: () => unawaited(
                    open
                        .checkSender(mail.id)
                        .then(
                          (_) {},
                          onError: (Object e) {
                            if (mounted && e is MailException) {
                              ref
                                  .read(mailToastProvider.notifier)
                                  .failed(e.failure);
                            }
                          },
                        ),
                  ),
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
