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
    required this.onMenu,
    required this.onCheck,
    required this.onTakeBack,
    required this.onSendAgain,
  });

  final MailTalk talk;
  final MailItem mail;
  final MailsRead read;
  final bool showsSubject;
  final bool isFocused;
  final String label;

  /// What the menu offers, for a screen reader.
  final List<(String, AppIconData, VoidCallback)> ways;
  final ValueChanged<Rect> onMenu;
  final VoidCallback onCheck;
  final VoidCallback onTakeBack;
  final void Function({bool mayRepeat}) onSendAgain;

  @override
  ConsumerState<MailItemView> createState() => _MailItemViewState();
}

class _MailItemViewState extends ConsumerState<MailItemView> {
  /// A larger one is loaded after a press: a phone may be on the road.
  static const _byItself = 3 * 1000 * 1000;

  /// What is shown of a mail before "Show all".
  static const _letters = 700;
  static const _pieces = 14;

  /// More than this does not unfold within the conversation: laid out at once
  /// it would hold up the screen. The reading view has it.
  static const _unfolds = 60;

  ReadMailNow? _now;
  MailPictureSource? _source;
  MailFailure? _failure;
  bool _isOpening = false;
  bool _isWhole = false;

  /// What became of a file, by its path.
  (String, String)? _said;

  @override
  void initState() {
    super.initState();
    if (widget.mail.size <= _byItself) unawaited(_load());
  }

  @override
  void didUpdateWidget(MailItemView old) {
    super.didUpdateWidget(old);
    // Another try, once there is a connection again.
    if (_failure == MailFailure.noConnection &&
        old.mail != widget.mail &&
        widget.mail.preview != null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    _source?.pictures.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (_isOpening || _now != null) return;
    _isOpening = true;
    _failure = null;
    ReadMailNow? now;
    MailFailure? failure;
    try {
      now = await widget.read.of(widget.mail.id);
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return;
    setState(() {
      _isOpening = false;
      _now = now;
      _failure = failure;
      if (now != null) {
        _source = MailPictureSource(
          now.viewed.mail,
          now.raw,
          ref.read(loadMailPictureProvider),
        );
      }
    });
  }

  void _askAgain() {
    setState(() {});
    unawaited(_load());
  }

  void _openPage() => openMailPage(context, widget.mail, widget.read);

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
    final own = [...view.pieces];
    while (own.isNotEmpty && own.last.quotes > 0) {
      own.removeLast();
    }
    // A mail that is nothing but a quote is shown.
    final base = own.isEmpty ? view.pieces : own;
    final shown = <ShownPiece>[];
    var letters = 0;
    for (final piece in base) {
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
          shown.length < base.where((p) => !_isRemote(p)).length ||
          own.length < view.pieces.length,
      isLong: view.isCut || view.pieces.length > _unfolds,
    );
  }

  Future<void> _openFile(MailFile file, BuildContext row) async {
    final texts = AppLocalizations.of(context);
    String? said;
    try {
      final bytes = await readFile(_now!.raw, file);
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
      setState(() => _said = said == null ? null : (file.path, said));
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

  Widget _fileRow(AppLocalizations texts, MailFile file) => Builder(
    builder: (row) => AppPressable(
      onPressed: () => unawaited(_openFile(file, row)),
      label: texts.mailFileRow(
        file.name.isEmpty ? texts.attachmentNameless : file.name,
        texts.fileSize(file.decodedSize),
      ),
      radius: AppRadii.m,
      shrinks: false,
      builder: (context, state) => AppFileRow(
        icon: switch (file.kind) {
          FileKind.picture => AppIcons.picture,
          FileKind.mail => AppIcons.mail,
          _ => AppIcons.file,
        },
        name: file.name.isEmpty ? texts.attachmentNameless : file.name,
        text: _said?.$1 == file.path
            ? _said!.$2
            : texts.fileSize(file.decodedSize),
        warning: file.hasOddName ? texts.mailFileOddName : null,
      ),
    ),
  );

  void _explain() {
    final texts = AppLocalizations.of(context);
    final MailItem(:mark, :reasons, :domain, :from, :mayCheck) = widget.mail;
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
                    widget.onCheck();
                  },
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (from != null) ...[
                  AppFact(
                    label: texts.mailFromField,
                    value: texts.mailSender(from),
                  ),
                  const SizedBox(height: 14),
                ],
                for (final text in {
                  for (final reason in reasons)
                    texts.mailReason(reason, domain),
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
    return [
      if (texts.mailMark(mail.mark) case final said?)
        note(
          said,
          icon: mail.mark == SenderMark.notChecked
              ? AppIcons.info
              : AppIcons.warning,
          warns: mail.mark != SenderMark.notChecked,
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
    final words = (mail.preview ?? '').trim();
    final failure = _failure;
    final (String?, (String, VoidCallback)?) inPlace = switch (now) {
      null when failure != null => (
        words.isEmpty ? texts.mailNotHere(texts.mailFailure(failure)) : words,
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
    final files = switch (now?.viewed.mail) {
      MailContent(:final files) => [
        for (final file in files)
          if (file.place == FilePlace.attached) file,
      ],
      _ => const <MailFile>[],
    };
    return AppMailCard(
      isMine: mail.isOwn,
      subject: widget.showsSubject ? texts.mailSubject(mail.subject) : null,
      sender:
          mail.isOwn ||
              talk.kind == ConversationKind.person && mail.from != null
          ? null
          : mail.from == null
          ? texts.mailUnclear
          : texts.mailSender(mail.from!),
      pieces: cut?.pieces ?? const [],
      preview: inPlace.$1,
      texts: mailTextsOf(texts),
      pictures: source?.pictures ?? _noPictures,
      onLink: (link) => openMailLink(context, ref, link),
      more:
          inPlace.$2 ??
          (_isWhole
              ? (texts.mailShowLess, () => setState(() => _isWhole = false))
              : cut?.hasMore ?? false
              ? (
                  texts.mailShowAll,
                  cut!.isLong
                      ? _openPage
                      : () => setState(() => _isWhole = true),
                )
              : null),
      files: [for (final file in files) _fileRow(texts, file)],
      corner: AppBubbleCorner(
        time: texts.clock(context, mail.time),
        sign: !mail.isOwn
            ? null
            : switch (mail.sending) {
                MailSendState.waiting ||
                MailSendState.onItsWay => AppBubbleSign.waiting,
                MailSendState.sent => AppBubbleSign.sent,
                _ => AppBubbleSign.problem,
              },
      ),
      below: _notes(texts),
      isPending:
          mail.sending == MailSendState.waiting ||
          mail.sending == MailSendState.onItsWay,
      isFocused: widget.isFocused,
      label: widget.label,
      menuHint: texts.messageMenu,
      onMenu: widget.onMenu,
      spokenActions: {for (final (label, _, go) in widget.ways) label: go},
    );
  }

  /// Before a mail was read nothing of it can ask for one.
  static final _noPictures = AppMailPictures(
    (_, _) async => throw const WebPictureFailure(),
  );
}

/// Opens the whole mail in the reading view, with its original.
void openMailPage(BuildContext context, MailItem mail, MailsRead read) {
  final texts = AppLocalizations.of(context);
  unawaited(
    showAppDialog<void>(
      context,
      closeLabel: texts.close,
      builder: (_) => MailPage(mail: mail, read: read),
    ),
  );
}

/// The whole mail: who, to whom and when, then the reading view.
class MailPage extends ConsumerStatefulWidget {
  const MailPage({super.key, required this.mail, required this.read});

  final MailItem mail;
  final MailsRead read;

  @override
  ConsumerState<MailPage> createState() => _MailPageState();
}

class _MailPageState extends ConsumerState<MailPage> {
  ReadMailNow? _now;
  MailFailure? _failure;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    ReadMailNow? now;
    MailFailure? failure;
    try {
      now = await widget.read.of(widget.mail.id);
    } on MailException catch (e) {
      failure = e.failure;
    }
    if (!mounted) return;
    setState(() {
      _now = now;
      _failure = failure;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final mail = widget.mail;
    final now = _now;
    String people(List<MailContact> all) =>
        all.map(texts.mailSender).join(', ');
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: null,
      pages: [
        AppDialogPage(
          key: const ValueKey('mail'),
          title: texts.mailSubject(mail.subject),
          isList: true,
          child: now == null
              ? Center(
                  child: _failure == null
                      ? const AppLateSpinner()
                      : Padding(
                          padding: const EdgeInsets.all(20),
                          child: AppNotice(
                            icon: AppIcon(AppIcons.warning),
                            text: texts.mailFailure(_failure!),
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
                )
              : MailReading(
                  viewed: now.viewed,
                  raw: now.raw,
                  loadPicture: ref.read(loadMailPictureProvider),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                  above: [
                    if (mail.from case final from?)
                      AppFact(
                        label: texts.mailFromField,
                        value: texts.mailSender(from),
                      ),
                    if (mail.to.isNotEmpty || mail.cc.isNotEmpty)
                      AppFact(
                        label: texts.mailToField,
                        value: people([...mail.to, ...mail.cc]),
                      ),
                    AppFact(
                      label: texts.mailSentAt,
                      value: texts.moment(context, mail.time, clockTime()),
                    ),
                    if (texts.mailMark(mail.mark) case final said?)
                      AppNotice(
                        icon: AppIcon(AppIcons.warning),
                        tone: AppNoticeTone.warning,
                        text: said,
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
