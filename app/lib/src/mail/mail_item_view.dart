// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/files.dart' show isProgram;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../media/attachment_texts.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/failure_text.dart';
import 'mail_attached.dart';
import 'mail_origin.dart';
import 'mail_parts.dart';
import 'mail_providers.dart';
import 'mail_reading.dart';
import 'mail_texts.dart';

/// One mail of a conversation: its words, its files, and below it what the app
/// says about it.
class MailItemView extends ConsumerStatefulWidget {
  const MailItemView({
    super.key,
    required this.talk,
    required this.mail,
    required this.read,
    required this.showsSubject,
    required this.isFocused,
    required this.label,
    required this.ways,
    this.saysMark = true,
    this.saysUnchecked = false,
    this.wayColor,
    required this.onMenu,
    required this.onCheck,
    required this.onTakeBack,
    required this.onSendAgain,
    this.isShort = false,
    this.answered,
    this.onAnswered,
    this.found,
    this.isCurrentHit = false,
  });

  /// What somebody searches in this conversation, to mark it, and whether this
  /// mail is the one of the search that is shown now.
  final SearchQuery? found;
  final bool isCurrentHit;

  /// The mail of this conversation that [mail] answers, if it is here, and the
  /// way to it.
  final MailItem? answered;
  final VoidCallback? onAnswered;

  /// Only the beginning, and a press opens the mail: most of what nobody answers
  /// is long and was written for many.
  final bool isShort;

  final MailTalk talk;
  final MailItem mail;
  final MailsRead read;
  final bool showsSubject;
  final bool isFocused;
  final String label;

  /// What the menu offers, for a screen reader.
  final List<(String, AppIconData, VoidCallback)> ways;

  /// False if the line above it says already what is known about the sender.
  final bool saysMark;

  /// Also says that nobody has looked at the sender yet, where the mail stands
  /// beside messages of which it is known who wrote them.
  final bool saysUnchecked;

  /// Of mail, where the mail stands between messages and no line says it.
  final Color? wayColor;
  final ValueChanged<Rect> onMenu;
  final VoidCallback onCheck;
  final VoidCallback onTakeBack;
  final void Function({bool mayRepeat}) onSendAgain;

  @override
  ConsumerState<MailItemView> createState() => _MailItemViewState();
}

class _MailItemViewState extends ConsumerState<MailItemView> {
  /// What is shown of a mail before "Show all".
  static const _letters = 700;
  static const _pieces = 14;

  /// More than this does not unfold within the conversation: laid out at once
  /// it would hold up the screen. The reading view has it.
  static const _unfolds = 60;

  ReadMailNow? _now;
  MailPictureSource? _source;
  MailFailure? _failure;

  /// Of [_failure], see [MailException.code].
  String? _code;
  bool _isOpening = false;
  bool _isWhole = false;

  @override
  void initState() {
    super.initState();
    if (!_isShort && widget.mail.size <= MailsRead.byItself) {
      // In its last form from the first frame on, if it was read already.
      if (widget.read.ready(widget.mail.id) case final now?) _take(now);
      unawaited(_load());
    }
    _waitToSend();
  }

  /// Once the time of a mail has come and it is still here, something else
  /// stands below it. Nothing tells of that.
  Timer? _sends;

  void _waitToSend() {
    _sends?.cancel();
    final left = widget.mail.sendsAt?.difference(clockTime());
    if (left == null || left.isNegative) return;
    // A timer counts in whole milliseconds and could be a little early.
    _sends = Timer(left + AppDurations.press, () => setState(() {}));
  }

  /// Only its beginning is shown, which is stored, so nothing has to be read.
  bool get _isShort =>
      widget.isShort &&
      !widget.isCurrentHit &&
      (widget.mail.preview ?? '').trim().isNotEmpty;

  @override
  void didUpdateWidget(MailItemView old) {
    super.didUpdateWidget(old);
    // It has come meanwhile.
    if (_failure == MailFailure.noConnection &&
        old.mail.preview == null &&
        widget.mail.preview != null) {
      unawaited(_load());
    }
    // Somebody has answered, so it is shown whole.
    if ((old.isShort && !widget.isShort ||
            !old.isCurrentHit && widget.isCurrentHit) &&
        _failure == null &&
        widget.mail.size <= MailsRead.byItself) {
      unawaited(_load());
    }
    if (old.mail.sendsAt != widget.mail.sendsAt) _waitToSend();
  }

  @override
  void dispose() {
    _sends?.cancel();
    _source?.pictures.dispose();
    super.dispose();
  }

  void _take(ReadMailNow now) {
    _now = now;
    _source = MailPictureSource(
      now.viewed.mail,
      now.raw,
      ref.read(loadMailPictureProvider),
    );
  }

  Future<void> _load() async {
    if (_isOpening || _now != null) return;
    _isOpening = true;
    _failure = null;
    ReadMailNow? now;
    MailFailure? failure;
    String? code;
    try {
      now = await widget.read.of(widget.mail.id);
    } on MailException catch (e) {
      failure = e.failure;
      code = e.code;
    }
    if (!mounted) return;
    setState(() {
      _isOpening = false;
      _failure = failure;
      _code = code;
      if (now != null) _take(now);
    });
  }

  void _askAgain() {
    setState(() {});
    unawaited(_load());
  }

  void _openPage() =>
      openMailPage(context, widget.mail, widget.read, widget.onCheck);

  static bool _isRemote(ShownPiece piece) => switch (piece.block) {
    ShownPicture(:final remote) => remote != null,
    _ => false,
  };

  /// What is shown, and whether there is more. What the mail quotes at its end
  /// stands further up in the conversation already.
  ({List<ShownPiece> pieces, bool hasMore, bool isLong}) _cut(
    MailView view,
    AppMailPictures pictures,
  ) {
    final base = view.own;
    final shown = <ShownPiece>[];
    var letters = 0;
    final start = _startIn(base);
    for (final piece in base.skip(start)) {
      // Nothing is loaded by itself, and an empty frame says nothing. The line
      // below counts them.
      if (_isRemote(piece) && !pictures.mayOpen(piece.block as ShownPicture)) {
        continue;
      }
      if (!_isWhole &&
          (shown.length >= _pieces || letters >= _letters) &&
          shown.isNotEmpty) {
        return (pieces: shown, hasMore: true, isLong: view.isCut);
      }
      letters += plainTextOf([piece.block]).length;
      shown.add(piece);
    }
    return (
      pieces: _isWhole ? view.pieces : shown,
      hasMore:
          start > 0 ||
          shown.length < base.where((p) => !_isRemote(p)).length ||
          view.quoted.isNotEmpty,
      isLong: view.isCut || view.pieces.length > _unfolds,
    );
  }

  /// Where to begin: nobody goes to a hit to look for it in a long mail. One
  /// piece stands before that with the first word that was found.
  int _startIn(List<ShownPiece> pieces) {
    final found = widget.found;
    if (!widget.isCurrentHit || _isWhole || found == null) return 0;
    var letters = 0;
    for (final (i, piece) in pieces.indexed) {
      final text = plainTextOf([piece.block]);
      if (found.marksInPart(text).isNotEmpty) {
        return i >= _pieces || letters >= _letters ? i - 1 : 0;
      }
      letters += text.length;
    }
    return 0;
  }

  void _explain() => explainSender(context, widget.mail, widget.onCheck);

  List<Widget> _notes(AppLocalizations texts) {
    final mail = widget.mail;
    final viewed = _now?.viewed;
    final view = viewed?.view;
    final pictures = _source?.pictures;
    final waiting = view == null || pictures == null
        ? const <ShownPicture>[]
        : [
            for (final piece in view.pieces)
              if (piece.block case final ShownPicture picture
                  when picture.remote != null && !pictures.mayOpen(picture))
                picture,
          ];
    Widget note(
      String text, {
      AppIconData? icon,
      bool warns = false,
      List<(String, VoidCallback)> ways = const [],
    }) => AppMessageNote(
      text: text,
      icon: icon,
      warns: warns,
      atEnd: mail.isOwn,
      actions: [
        for (final (label, go) in ways)
          AppTextLink(label: label, onPressed: go),
      ],
    );
    final hasSent = mail.sendsAt?.isAfter(clockTime()) ?? false;
    final others = [...mail.to, ...mail.cc]
        .where(
          (one) =>
              one.address.toLowerCase() != widget.talk.address.toLowerCase(),
        )
        .toList();
    final shown = [
      for (final one in mail.others.take(2))
        if (others.any((o) => o.address == one.address)) texts.mailPerson(one),
    ];
    final rest = mail.others.length - shown.length;
    final blind = [for (final one in mail.bcc.take(2)) texts.mailPerson(one)];
    return [
      // That nobody has looked yet is no news of this mail, and would stand below
      // nearly each. The opened mail says it, and checks.
      if (texts.mailMark(mail.mark) case final said?
          when widget.saysMark &&
              (mail.mark == SenderMark.isFalse ||
                  mail.mark == SenderMark.notConfirmed ||
                  widget.saysUnchecked))
        note(
          said,
          icon: mail.mark == SenderMark.isFalse
              ? AppIcons.warning
              : AppIcons.info,
          warns: mail.mark == SenderMark.isFalse,
          ways: [(texts.mailWhy, _explain)],
        ),
      if (viewed != null && viewed.mayHideText && !viewed.hidesOnlyPreview)
        note(
          texts.mailHasHidden,
          icon: AppIcons.eyeOff,
          ways: [(texts.mailOpen, _openPage)],
        ),
      if (waiting.isNotEmpty)
        note(
          texts.mailPicturesWaiting(
            {for (final one in waiting) one.remote}.length,
          ),
          icon: AppIcons.picture,
          ways: [
            (
              texts.mailPicturesLoad,
              () => setState(() => pictures!.ask(waiting)),
            ),
          ],
        ),
      if (shown.isNotEmpty)
        note(
          rest > 0
              ? texts.mailAlsoToMore(shown.join(', '), rest)
              : texts.mailAlsoTo(shown.join(', ')),
        ),
      // Only here: the mail itself does not say it.
      if (blind.isNotEmpty)
        note(
          texts.mailBlindCopyTo(
            mail.bcc.length > blind.length
                ? '${blind.join(', ')} +${mail.bcc.length - blind.length}'
                : blind.join(', '),
          ),
          icon: AppIcons.eyeOff,
        ),
      if (mail.isForwarded) note(texts.mailForwarded, icon: AppIcons.forward),
      ...switch (mail.sending) {
        MailSendState.sent => const <Widget>[],
        MailSendState.waiting => [
          note(
            hasSent ? texts.mailWaits : texts.mailWaitsLong,
            ways: [(texts.mailTakeBack, widget.onTakeBack)],
          ),
        ],
        MailSendState.onItsWay => [note(texts.mailOnItsWay)],
        MailSendState.notSent => [
          note(
            [
              texts.mailNotSent,
              if (mail.sendingProblem case final problem?)
                texts.mailFailure(problem),
            ].join('. '),
            icon: AppIcons.warning,
            warns: true,
            ways: [
              (texts.mailSendAgain, () => widget.onSendAgain(mayRepeat: false)),
              (texts.mailTakeBack, widget.onTakeBack),
            ],
          ),
        ],
        MailSendState.unknown => [
          note(
            texts.mailPerhapsSent,
            icon: AppIcons.warning,
            warns: true,
            ways: [(texts.mailWhy, _explainUnknown)],
          ),
        ],
      },
    ];
  }

  /// What this mail answers, as in a chat: the mail itself if it is in the
  /// conversation, otherwise the words that are quoted.
  Widget? _answered(AppLocalizations texts, MailView? view) {
    final isOwn = widget.mail.isOwn;
    if (widget.answered case final answered?) {
      final words = mailPreviewOf(
        answered.preview ?? '',
        subject: answered.subject,
        sender: answered.isOwn ? '' : answered.from?.name ?? '',
      );
      return AppQuote(
        sender: answered.isOwn
            ? texts.you
            : answered.from == null
            ? texts.mailUnclear
            : texts.mailPerson(answered.from!),
        text: words.isEmpty ? texts.mailSubject(answered.subject) : words,
        onAccent: isOwn,
        onPressed: widget.onAnswered,
      );
    }
    // All of it stands below then.
    if (_isWhole || view == null || view.quoted.isEmpty) return null;
    final words = wordsOfQuote(view.quoted);
    return words.isEmpty
        ? null
        : AppQuote(
            text: words,
            onAccent: isOwn,
            onPressed: view.isCut || view.pieces.length > _unfolds
                ? _openPage
                : () => setState(() => _isWhole = true),
          );
  }

  void _explainUnknown() {
    final texts = AppLocalizations.of(context);
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (context) => AppDialog(
          title: texts.mailPerhapsSent,
          closeLabel: texts.close,
          actions: [
            AppButton(
              label: texts.cancel,
              autofocus: true,
              onPressed: () => Navigator.pop(context),
            ),
            AppButton(
              label: texts.mailSendAgain,
              onPressed: () {
                Navigator.pop(context);
                widget.onSendAgain(mayRepeat: true);
              },
            ),
          ],
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              texts.mailPerhapsText,
              style: AppTheme.of(context).text(AppTextSizes.body),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final MailItemView(:mail, :talk) = widget;
    final now = _now;
    final source = _source;
    final view = now?.viewed.view;
    final cut = view == null || source == null
        ? null
        : _cut(view, source.pictures);
    final words = mailPreviewOf(
      mail.preview ?? '',
      subject: mail.subject,
      sender: mail.isOwn ? '' : mail.from?.name ?? '',
    );
    final failure = _failure;
    final (String?, (String, VoidCallback)?) inPlace = switch (now) {
      null when failure != null => (
        words.isEmpty
            ? texts.mailNotHere(texts.mailFailureWith(failure, _code))
            : words,
        (texts.tryAgain, _askAgain),
      ),
      null when !_isOpening => (
        words.isEmpty ? null : words,
        (texts.mailLoad(texts.fileSize(mail.size)), _askAgain),
      ),
      null => (words.isEmpty ? texts.mailReadingNow : words, null),
      _ when view == null => (
        switch (now.viewed.mail) {
          MailContent(seal: MailSeal.encrypted) => texts.mailEncryptedTitle,
          MailContent(seal: MailSeal.signedInside) => texts.mailPackedTitle,
          MailContent() when !now.viewed.mayHideText => texts.mailEmpty,
          _ => texts.mailUnreadableShort,
        },
        (texts.mailOpen, _openPage),
      ),
      _ => (null, null),
    };
    final isShort = _isShort;
    final files = isShort ? const <MailFile>[] : _filesOf(now);
    final found = widget.found;
    final subject = texts.mailSubject(mail.subject);
    final card = AppMailCard(
      isMine: mail.isOwn,
      way: widget.wayColor,
      subject:
          widget.showsSubject ||
              widget.isCurrentHit &&
                  (found?.marksInPart(subject).isNotEmpty ?? false)
          ? subject
          : null,
      sender:
          mail.isOwn ||
              talk.kind == ConversationKind.person && mail.from != null
          ? null
          : mail.from == null
          ? texts.mailUnclear
          : texts.mailSender(mail.from!),
      quote: isShort ? null : _answered(texts, view),
      pieces: isShort ? const [] : cut?.pieces ?? const [],
      isBeginning: now == null && _isOpening && words.isNotEmpty,
      preview: isShort ? words.replaceAll(RegExp(r'\s+'), ' ') : inPlace.$1,
      onOpen: isShort ? _openPage : null,
      texts: mailTextsOf(texts),
      pictures: source?.pictures ?? _noPictures,
      onLink: (link) => openMailLink(context, ref, link),
      more: isShort
          ? null
          : inPlace.$2 ??
                (_isWhole
                    ? (
                        texts.mailShowLess,
                        () => setState(() => _isWhole = false),
                      )
                    : cut?.hasMore ?? false
                    ? (
                        texts.mailShowAll,
                        cut!.isLong
                            ? _openPage
                            : () => setState(() => _isWhole = true),
                      )
                    : null),
      files: [
        for (final file in files)
          MailFileRow(file, raw: now!.raw, isSpam: mail.isSpam),
        if (isShort && (mail.fileCount ?? 0) > 0)
          _FileCount(texts.mailFileCount(mail.fileCount!)),
      ],
      corner: AppBubbleCorner(
        time: texts.clock(context, mail.time),
        places: mail.isOwn ? 1 : 0,
        keepsPlaces: mail.isOwn,
        sign: !mail.isOwn
            ? null
            : switch (mail.sending) {
                MailSendState.waiting ||
                MailSendState.onItsWay => AppBubbleSign.waiting,
                // Nobody hears whether a mail was read, and a sign would only
                // look like "not yet".
                MailSendState.sent => null,
                _ => AppBubbleSign.problem,
              },
      ),
      below: _notes(texts),
      isPending:
          mail.sending == MailSendState.waiting ||
          mail.sending == MailSendState.onItsWay,
      isFocused: widget.isFocused,
      isCurrentHit: widget.isCurrentHit,
      label: widget.label,
      menuHint: texts.messageMenu,
      onMenu: widget.onMenu,
      spokenActions: {for (final (label, _, go) in widget.ways) label: go},
    );
    return AppFoundWords(
      query: found,
      placesIn: (text) => [
        if (found != null)
          for (final (:start, :end) in found.marksInPart(text))
            TextRange(start: start, end: end),
      ],
      child: card,
    );
  }

  /// Before a mail was read nothing of it can ask for one.
  static final _noPictures = AppMailPictures(
    (_, _) async => throw const WebPictureFailure(),
  );
}

/// Why the sender of [mail] has its mark, and how to have a look taken.
/// Why there is a mark on a mail, and the way to have a look.
void explainSender(BuildContext context, MailItem mail, VoidCallback onCheck) {
  final texts = AppLocalizations.of(context);
  final MailItem(:mark, :reasons, :domain, :from, :mayCheck) = mail;
  // What was found to be false is shown only as it stands there.
  final passedOn =
      from != null &&
      mark != SenderMark.isFalse &&
      hiddenSender(from.address) != null;
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (context) {
        final theme = AppTheme.of(context);
        Widget said(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: Text(text, style: theme.text(AppTextSizes.body)),
        );
        return AppDialog(
          title: texts.mailMark(mark) ?? texts.mailWhy,
          closeLabel: texts.close,
          actions: [
            if (mayCheck)
              AppButton(
                label: texts.mailCheckNow,
                kind: AppButtonKind.primary,
                onPressed: () {
                  Navigator.pop(context);
                  onCheck();
                },
              ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (from != null) ...[
                AppFact(
                  label: texts.mailFromField,
                  value: passedOn
                      ? texts.mailNoticeSender(from)
                      : texts.mailSender(from),
                ),
                const SizedBox(height: 14),
                if (passedOn) ...[
                  AppFact(
                    label: texts.mailAddressWritten,
                    value: shownAddress(from.address),
                  ),
                  const SizedBox(height: 14),
                  said(texts.mailThroughRelay),
                ],
              ],
              for (final text in {
                for (final reason in reasons) texts.mailReason(reason, domain),
              })
                said(text),
              said(
                mark == SenderMark.notChecked
                    ? texts.mailCheckText
                    : texts.mailWhyText,
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// What the sender has attached. Pictures within the words stand there.
List<MailFile> _filesOf(ReadMailNow? now) => switch (now?.viewed.mail) {
  MailContent(:final files) => [
    for (final file in files)
      if (file.place == FilePlace.attached) file,
  ],
  _ => const [],
};

/// A file of the mail with the bytes [raw]. A press hands it out, and opens one
/// that is a mail itself. [depth] is how many of those were opened with it.
class MailFileRow extends ConsumerStatefulWidget {
  const MailFileRow(
    this.file, {
    super.key,
    required this.raw,
    this.depth = 1,
    this.isSpam = false,
  });

  final MailFile file;
  final Uint8List raw;
  final int depth;
  final bool isSpam;

  bool get isOpened =>
      file.kind == FileKind.mail && depth <= ContentLimits.mails;

  @override
  ConsumerState<MailFileRow> createState() => _MailFileRowState();
}

class _MailFileRowState extends ConsumerState<MailFileRow> {
  /// What became of it.
  String? _said;

  Future<void> _openMail(BuildContext row) async {
    final MailFileRow(:file, :raw, :depth, :isSpam) = widget;
    final Uint8List bytes;
    try {
      bytes = await readFile(raw, file);
    } on Exception {
      if (mounted) {
        setState(() => _said = AppLocalizations.of(context).mailFileMissing);
      }
      return;
    }
    if (!mounted) return;
    await openAttachedMail(
      context,
      bytes,
      depth: depth,
      isSpam: isSpam,
      onSave: () => unawaited(_open(row)),
    );
  }

  Future<void> _open(BuildContext row) async {
    final MailFileRow(:file, :raw) = widget;
    final texts = AppLocalizations.of(context);
    String? said;
    try {
      final bytes = await readFile(raw, file);
      if (!mounted || !row.mounted) return;
      final export = mailExport(texts, file, bytes);
      final isDanger = isProgram(
        export.name,
        Uint8List.sublistView(
          bytes,
          0,
          bytes.length < 512 ? bytes.length : 512,
        ),
      );
      if (isDanger && !await _mayKeepProgram(export.name)) return;
      if (!mounted || !row.mounted) return;
      said = await handOutMailFile(
        context,
        ref,
        export,
        // Where the menu of the system comes from.
        (row.findRenderObject()! as RenderBox).localToGlobal(Offset.zero) &
            (row.findRenderObject()! as RenderBox).size,
      );
    } on Exception {
      said = texts.mailFileMissing;
    }
    if (mounted) {
      setState(() => _said = said);
    }
  }

  Future<bool> _mayKeepProgram(String name) async {
    final texts = AppLocalizations.of(context);
    final answer = await showAppDialog<bool>(
      context,
      closeLabel: texts.close,
      builder: (context) => AppDialog(
        title: foreignName(name),
        closeLabel: texts.close,
        actions: [
          AppButton(
            label: texts.cancel,
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
          ),
          AppButton(
            label: texts.mailFileSave,
            kind: AppButtonKind.danger,
            onPressed: () => Navigator.pop(context, true),
          ),
        ],
        child: AppNotice(
          icon: AppIcon(AppIcons.warning),
          tone: AppNoticeTone.warning,
          text: texts.mailFileProgram,
        ),
      ),
    );
    return answer ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final file = widget.file;
    final size = texts.fileSize(file.decodedSize);
    final kind = switch (file.kind) {
      FileKind.mail => texts.mailFileMail,
      FileKind.invitation => texts.mailFileInvitation,
      FileKind.outlook => texts.mailFileOutlook,
      _ => null,
    };
    final name = file.name.isNotEmpty
        ? file.name
        : kind ?? texts.attachmentNameless;
    final about = kind == null || kind == name ? size : '$kind · $size';
    final warning = [
      if (file.hasOddName) texts.mailFileOddName,
      if (file.kind == FileKind.outlook) texts.mailFileOutlookText,
    ];
    return Builder(
      builder: (row) => AppPressable(
        onPressed: () =>
            unawaited(widget.isOpened ? _openMail(row) : _open(row)),
        label: [texts.mailFileRow(name, about), ...warning].join(' '),
        radius: AppRadii.m,
        shrinks: false,
        builder: (context, state) => AppFileRow(
          icon: switch (file.kind) {
            FileKind.picture => AppIcons.picture,
            FileKind.mail => AppIcons.mail,
            _ => AppIcons.file,
          },
          name: name,
          text: _said ?? about,
          warning: warning.isEmpty ? null : warning.join(' '),
        ),
      ),
    );
  }
}

class _FileCount extends StatelessWidget {
  const _FileCount(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = theme.colors.textMuted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppIcon(AppIcons.clip, size: AppTextSizes.body, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            text,
            style: theme.text(AppTextSizes.small, color: color),
          ),
        ),
      ],
    );
  }
}

/// Opens the whole mail in the reading view, with its original.
void openMailPage(
  BuildContext context,
  MailItem mail,
  MailsRead read,
  VoidCallback onCheck,
) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (_) => MailPage(mail: mail, read: read, onCheck: onCheck),
    ),
  );
}

/// The whole mail: who, to whom and when, then the reading view.
class MailPage extends StatelessWidget {
  const MailPage({
    super.key,
    required this.mail,
    required this.read,
    required this.onCheck,
  });

  final MailItem mail;
  final MailsRead read;

  /// Has a look taken at who sent it.
  final VoidCallback onCheck;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: null,
      pages: [mailDialogPage(texts, mail, read, onCheck: onCheck)],
    );
  }
}

/// A whole mail as a page of a dialog. With [hasBack] it lies on another one.
AppDialogPage mailDialogPage(
  AppLocalizations texts,
  MailItem mail,
  MailsRead read, {
  required VoidCallback onCheck,
  VoidCallback? onRead,
  bool hasBack = false,
  List<Widget> actions = const [],
}) => AppDialogPage(
  key: const ValueKey('mail'),
  title: texts.mailSubject(mail.subject),
  hasTitle: false,
  head: _MailHead(mail, hasBack: hasBack),
  isList: true,
  actions: actions,
  child: _MailBody(
    key: ValueKey(mail.id),
    mail: mail,
    read: read,
    onCheck: onCheck,
    onRead: onRead,
  ),
);

class _MailBody extends ConsumerStatefulWidget {
  const _MailBody({
    super.key,
    required this.mail,
    required this.read,
    required this.onCheck,
    required this.onRead,
  });

  final MailItem mail;
  final MailsRead read;
  final VoidCallback onCheck;

  /// Its words are there.
  final VoidCallback? onRead;

  @override
  ConsumerState<_MailBody> createState() => _MailBodyState();
}

class _MailBodyState extends ConsumerState<_MailBody> {
  ReadMailNow? _now;
  MailFailure? _failure;

  /// Of [_failure], see [MailException.code].
  String? _code;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    ReadMailNow? now;
    MailFailure? failure;
    String? code;
    try {
      now = await widget.read.of(widget.mail.id);
    } on MailException catch (e) {
      failure = e.failure;
      code = e.code;
    }
    if (!mounted) return;
    setState(() {
      _now = now;
      _failure = failure;
      _code = code;
    });
    if (now != null) widget.onRead?.call();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final mail = widget.mail;
    final now = _now;
    if (now == null) {
      return SizedBox(
        height: 240,
        child: Center(
          child: _failure == null
              ? const AppLateSpinner()
              : Padding(
                  padding: const EdgeInsets.all(20),
                  child: AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    text: texts.mailFailureWith(_failure!, _code),
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () {
                          setState(() => _failure = null);
                          unawaited(_load());
                        },
                      ),
                    ],
                  ),
                ),
        ),
      );
    }
    return MailReading(
      viewed: now.viewed,
      raw: now.raw,
      isSpam: mail.isSpam,
      loadPicture: ref.read(loadMailPictureProvider),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      below: [
        for (final file in _filesOf(now))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: MailFileRow(file, raw: now.raw, isSpam: mail.isSpam),
          ),
      ],
      above: [
        Text(
          texts.mailSubject(mail.subject),
          style: AppTheme.of(context)
              .text(AppTextSizes.title, weight: FontWeight.w700),
        ),
        if (mail.isSpam)
          AppNotice(icon: AppIcon(AppIcons.spam), text: texts.mailInSpam),
        if (texts.mailMark(mail.mark) case final said?
            // Nobody is ever asked for a mail in spam.
            when !mail.isSpam || mail.mark != SenderMark.notChecked)
          AppNotice(
            icon: AppIcon(
              mail.mark == SenderMark.notChecked
                  ? AppIcons.info
                  : AppIcons.warning,
            ),
            tone: mail.mark == SenderMark.notChecked
                ? AppNoticeTone.info
                : AppNoticeTone.warning,
            text: said,
            actions: [
              AppButton(
                label: texts.mailWhy,
                onPressed: () => explainSender(context, mail, widget.onCheck),
              ),
            ],
          ),
      ],
    );
  }
}

/// Who sent a mail and when, in one line. A press shows everybody who got it,
/// with the whole addresses.
class _MailHead extends StatefulWidget {
  const _MailHead(this.mail, {required this.hasBack});

  final MailItem mail;
  final bool hasBack;

  @override
  State<_MailHead> createState() => _MailHeadState();
}

class _MailHeadState extends State<_MailHead> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final mail = widget.mail;
    final from = mail.from;
    final origin = MailOrigin.of(mail);
    final name = from == null
        ? texts.mailUnclear
        : from.name.trim().isEmpty
        ? readableAddress(from.address)
        : texts.mailPerson(from);
    final time = texts.moment(context, mail.time, clockTime());
    final to = mail.isOwn && mail.to.isNotEmpty
        ? texts.mailTo(texts.mailPerson(mail.to.first))
        : mail.peopleCount > 1
        ? texts.mailToYouAnd(mail.peopleCount - 1)
        : texts.mailToYou;
    final quiet = theme.text(AppTextSizes.caption, color: colors.textMuted);
    final line = Row(
      children: [
        AppAvatar(
          id: (from?.address ?? '').toLowerCase(),
          // Without the signs around a name, which are no letters.
          name: from == null
              ? name
              : realName(from.name) ?? readableAddress(from.address),
          size: 36,
          icon: from == null ? AppIcons.warning : null,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.text(AppTextSizes.body, weight: FontWeight.w600),
              ),
              if (origin != null && origin.address != name)
                Semantics(
                  label: texts.mailOrigin(origin),
                  child: AppMailOrigin(
                    local: origin.local,
                    domain: origin.domain,
                    color: colors.text,
                    way: switch (origin.via) {
                      null => null,
                      final via => texts.mailVia(via),
                    },
                  ),
                ),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '$to · $time',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: quiet,
                    ),
                  ),
                  const SizedBox(width: 3),
                  AnimatedRotation(
                    turns: _isOpen ? 0.5 : 0,
                    duration: theme.duration(AppDurations.fast),
                    child: AppIcon(
                      AppIcons.chevronDown,
                      size: AppTextSizes.caption,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    String people(List<MailContact> all) =>
        all.map(texts.mailSender).join(', ');
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 12, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (widget.hasBack)
                Builder(
                  builder: (context) => AppIconButton(
                    icon: AppIcon(AppIcons.back, mirrored: true),
                    label: texts.back,
                    touch: isTouchPlatform,
                    onPressed: AppPageStack.backOf(context),
                  ),
                ),
              Expanded(
                child: MergeSemantics(
                  child: Semantics(
                    expanded: _isOpen,
                    child: AppPressable(
                      onPressed: () => setState(() => _isOpen = !_isOpen),
                      radius: AppRadii.m,
                      shrinks: false,
                      minSize: AppControlSizes.touch,
                      builder: (context, state) => Padding(
                        padding: const EdgeInsets.all(6),
                        child: line,
                      ),
                    ),
                  ),
                ),
              ),
              AppIconButton(
                icon: AppIcon(AppIcons.close),
                label: texts.close,
                touch: isTouchPlatform,
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          if (_isOpen)
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 6, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (from != null)
                    AppFact(
                      label: texts.mailFromField,
                      value: texts.mailSender(from),
                    ),
                  if (mail.to.isNotEmpty || mail.cc.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    AppFact(
                      label: texts.mailToField,
                      value: people([...mail.to, ...mail.cc]),
                    ),
                  ],
                  if (mail.bcc.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    AppFact(label: texts.mailBccField, value: people(mail.bcc)),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
