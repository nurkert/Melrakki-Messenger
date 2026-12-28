// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../home/link_dialog.dart';
import '../media/handing_out.dart';
import '../media/system_files.dart';
import '../people/matrix_link_dialog.dart';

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
    this.onAgain,
  });

  final ViewedMail viewed;
  final Uint8List raw;

  /// Loads what the mail names in the web, see [WebPictures.load]. Called only
  /// after a press.
  final Future<Uint8List> Function(Uri address) loadPicture;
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
  /// Larger ones are made smaller, and of one that moves only the beginning is
  /// shown. See [profilePicture] for the limits.
  static const _side = 1600;

  /// All pictures of one mail together. What was loaded is kept as long as the
  /// mail is open, so that no server is asked twice.
  static const _mostLoaded = 60 * 1000 * 1000;

  late AppMailPictures _pictures = AppMailPictures(_open);
  final _loaded = <Uri, Future<Uint8List>>{};
  var _size = 0;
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
    if (old.raw != widget.raw) {
      _pictures.dispose();
      _pictures = AppMailPictures(_open);
      _loaded.clear();
      _size = 0;
      _showsSource = _showsBytes = false;
      _readable = _unpacked();
      _said = null;
    }
  }

  @override
  void dispose() {
    _pictures.dispose();
    super.dispose();
  }

  Future<ui.Image> _open(ShownPicture picture, int side) async {
    final ShownPicture(:path, :bytes, :remote) = picture;
    final Uint8List file;
    if (remote != null) {
      file = await (_loaded[remote] ??= _load(remote));
    } else if (bytes != null) {
      file = bytes;
    } else {
      final mail = widget.viewed.mail as MailContent;
      final part = mail.files.firstWhere((file) => file.path == path);
      if (part.decodedSize > WebPictureLimits.bytes) {
        throw const WebPictureFailure();
      }
      file = await readFile(widget.raw, part);
    }
    return profilePicture(file, side: min(side, _side), isWhole: true);
  }

  Future<Uint8List> _load(Uri address) async {
    try {
      if (_size > _mostLoaded) throw const WebPictureFailure();
      final bytes = await widget.loadPicture(address);
      _size += bytes.length;
      return bytes;
    } on Object {
      // Another press may ask again.
      unawaited(_loaded.remove(address));
      rethrow;
    }
  }

  void _openLink(ShownLink link) {
    final texts = AppLocalizations.of(context);
    final address = link.target;
    final inside = ref.read(accountProvider).directory.readLink('$address');
    if (inside != null) {
      return unawaited(openMatrixLink(context, ref, inside));
    }
    final isWeb = address.isScheme('https') || address.isScheme('http');
    final warnings = [
      if (link.doubts.contains(LinkDoubt.otherPlace)) texts.mailLinkOther,
      if (link.doubts.contains(LinkDoubt.imitation)) texts.mailLinkImitation,
      if (link.doubts.contains(LinkDoubt.hiddenPlace)) texts.mailLinkHidden,
    ];
    final question = !isWeb
        ? texts.mailLinkOutside
        : address.isScheme('https')
        ? texts.linkText
        : texts.linkUnencrypted;
    unawaited(
      showAppDialog<void>(
        context,
        closeLabel: texts.close,
        builder: (_) =>
            LinkDialog(address: address, text: question, warnings: warnings),
      ),
    );
  }

  Future<void> _save(BuildContext button) async {
    final texts = AppLocalizations.of(context);
    final system = ref.read(systemFilesProvider);
    final export = (
      name: 'mail.eml',
      type: 'message/rfc822',
      file: _MailFile(widget.raw),
    );
    final handout = system.canSave
        ? await system.save(
            export,
            mayReplace: (name) async =>
                mounted && await mayReplaceFile(context, texts, name),
          )
        : await system.share(export, from: placeOnScreen(button));
    if (!mounted) return;
    setState(
      () => _said = switch (handout) {
        Handout.failed || Handout.damaged => texts.exportFailed,
        Handout.done when system.canSave => texts.exportSaved,
        _ => null,
      },
    );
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
        texts: _textsOf(texts),
        pictures: _pictures,
        onLink: _openLink,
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

AppMailTexts _textsOf(AppLocalizations texts) => AppMailTexts(
  content: texts.mailContent,
  hidden: texts.mailHidden,
  mayHide: texts.mailMayHide,
  source: texts.mailSource,
  formatted: texts.mailFormatted,
  plain: texts.mailPlain,
  twoVersions: texts.mailTwoVersions,
  versions: texts.mailVersions,
  waiting: texts.mailPicturesWaiting,
  pictures: texts.mailPictures,
  loadPictures: texts.mailLoadPictures,
  picture: texts.mailPicture,
  pictureFailed: texts.mailPictureFailed,
  retry: texts.tryAgain,
  showQuote: texts.mailQuoteShow,
  hideQuote: texts.mailQuoteHide,
  isCut: texts.mailIsCut,
  leadsTo: texts.mailLeadsTo,
  imitates: texts.mailImitates,
  close: texts.close,
);

/// The mail as a file for another program.
final class _MailFile implements AttachmentFile {
  const _MailFile(this._bytes);

  final Uint8List _bytes;

  @override
  AttachmentKind get kind => AttachmentKind.file;

  @override
  String? get type => null;

  @override
  int get size => _bytes.length;

  @override
  Future<Uint8List> read(int start, int length) async => Uint8List.sublistView(
    _bytes,
    min(start, size),
    min(start + length, size),
  );

  @override
  Future<Uint8List> readAll() async => _bytes;
}
