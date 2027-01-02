// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../media/handing_out.dart';
import 'mail_parts.dart';

/// Shows [viewed], the mail with the bytes [raw]: what the sender wrote, or its
/// source, or that it is encrypted. Its source is one press away on every mail.
class MailReading extends ConsumerStatefulWidget {
  const MailReading({
    super.key,
    required this.viewed,
    required this.raw,
    required this.loadPicture,
    this.padding = EdgeInsets.zero,
    this.above = const [],
    this.below = const [],
    this.isSpam = false,
    this.onAgain,
  });

  final ViewedMail viewed;
  final Uint8List raw;

  /// Loads what the mail names in the web, see [WebPictures.load]. Called only
  /// after a press, and never of spam.
  final Future<Uint8List> Function(Uri address) loadPicture;

  /// Nothing is loaded from the web, and links say that it is spam.
  final bool isSpam;
  final EdgeInsets padding;

  /// What else is said about the mail, such as who sent it, and its files.
  final List<Widget> above;
  final List<Widget> below;

  /// Reads the mail once more, if that took too long.
  final VoidCallback? onAgain;

  @override
  ConsumerState<MailReading> createState() => _MailReadingState();
}

class _MailReadingState extends ConsumerState<MailReading> {
  late MailPictureSource _source = _newSource();
  MailPictureSource _newSource() => MailPictureSource(
    widget.viewed.mail,
    widget.raw,
    widget.isSpam ? null : widget.loadPicture,
  );
  bool _showsSource = false;
  bool _showsBytes = false;

  /// The HTML of the mail, unpacked and with everything written out that hides
  /// something.
  late List<MailSource> _readable = _unpacked();
  List<MailSource> _unpacked() => [
    if (widget.viewed.mail case MailContent(:final body))
      for (final part in body)
        if (part case HtmlPart(:final html)) MailSource(utf8.encode(html)),
  ];

  /// What became of saving it.
  String? _said;

  @override
  void didUpdateWidget(MailReading old) {
    super.didUpdateWidget(old);
    if (old.raw != widget.raw || old.isSpam != widget.isSpam) {
      _source.pictures.dispose();
      _source = _newSource();
      _showsSource = _showsBytes = false;
      _readable = _unpacked();
      _said = null;
    }
  }

  @override
  void dispose() {
    _source.pictures.dispose();
    super.dispose();
  }

  Future<void> _save(BuildContext button) async {
    final said = await handOutMailFile(context, ref, (
      name: 'mail.eml',
      type: 'message/rfc822',
      file: MailBytesFile(widget.raw),
    ), placeOnScreen(button));
    if (mounted) setState(() => _said = said);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final ViewedMail(:mail, :view, :mayHideText) = widget.viewed;
    final seal = mail is MailContent ? mail.seal : null;
    final MailReading(:padding, :above, :below) = widget;

    Widget notice(
      String text, {
      String? title,
      AppIconData? icon,
      List<Widget> actions = const [],
    }) => AppNotice(
      icon: AppIcon(icon ?? AppIcons.info),
      title: title,
      text: text,
      actions: actions,
    );
    // Most mails are packed for their way, so that nobody can read them as they
    // came. Then the HTML is shown as it was before.
    final readable = _readable;
    final isReadable = readable.isNotEmpty && !_showsBytes;
    final shown = isReadable ? readable : [MailSource(widget.raw)];
    final pages = [
      for (final one in shown)
        for (var page = 0; page < one.pageCount; page++) (one, page),
    ];
    Widget source(List<Widget> before) => AppMailSource(
      key: ValueKey(isReadable),
      pageCount: pages.length,
      textOf: (page) => pages[page].$1.pageText(pages[page].$2),
      label: texts.mailSourceLabel,
      above: [
        ...before,
        if (readable.isNotEmpty) ...[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AppSegmented<bool>(
              touch: isTouchPlatform,
              options: {
                false: texts.mailSourceReadable,
                true: texts.mailSourceBytes,
              },
              value: _showsBytes,
              onChanged: (bytes) => setState(() => _showsBytes = bytes),
            ),
          ),
        ],
      ],
      padding: padding,
    );

    if (_showsSource) {
      return source([
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: AppButton(
            label: texts.mailSourceBack,
            autofocus: true,
            onPressed: () => setState(() => _showsSource = false),
          ),
        ),
      ]);
    }
    if (view != null) {
      return AppMailView(
        pieces: view.pieces,
        plain: view.plain,
        mayHideText: mayHideText && !widget.viewed.hidesOnlyPreview,
        isCut: view.isCut,
        texts: mailTextsOf(texts),
        pictures: _source.pictures,
        onLink: (link) =>
            openMailLink(context, ref, link, isSpam: widget.isSpam),
        onSource: () => setState(() => _showsSource = true),
        above: [...above, if (seal != null) notice(texts.mailSigned)],
        below: below,
        padding: padding,
      );
    }
    final showSource = AppButton(
      label: texts.mailSource,
      onPressed: () => setState(() => _showsSource = true),
    );
    // Nothing of it can be opened here, so there is no text to forge.
    if (seal == MailSeal.encrypted || seal == MailSeal.signedInside) {
      final isEncrypted = seal == MailSeal.encrypted;
      return ListView(
        padding: padding,
        children: [
          ...above,
          notice(
            isEncrypted ? texts.mailEncryptedText : texts.mailPackedText,
            title: isEncrypted
                ? texts.mailEncryptedTitle
                : texts.mailPackedTitle,
            icon: isEncrypted ? AppIcons.lock : AppIcons.file,
            actions: [
              Builder(
                builder: (context) => AppButton(
                  label: texts.mailSave,
                  kind: AppButtonKind.primary,
                  onPressed: () => unawaited(_save(context)),
                ),
              ),
              showSource,
            ],
          ),
          if (_said case final said?) ...[
            const SizedBox(height: 8),
            notice(said),
          ],
          ...below,
        ],
      );
    }
    if (mail is MailContent && !mayHideText) {
      return ListView(
        padding: padding,
        children: [
          ...above,
          notice(texts.mailEmpty, actions: [showSource]),
          ...below,
        ],
      );
    }
    final tookLong =
        mail is SourceOnly && mail.reason == SourceReason.tookTooLong;
    return source([
      ...above,
      notice(
        tookLong
            ? texts.mailTookLong
            : mayHideText
            ? texts.mailMayHide
            : texts.mailUnreadable,
        actions: [
          if (tookLong && widget.onAgain != null)
            AppButton(label: texts.tryAgain, onPressed: widget.onAgain),
        ],
      ),
    ]);
  }
}
