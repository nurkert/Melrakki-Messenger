// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_matrix/files.dart';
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

/// Opens the pictures of one mail, in the conversation and in the reading view.
/// What was loaded from the web is kept as long as this, so that no server is
/// asked twice.
final class MailPictureSource {
  MailPictureSource(this._mail, this._raw, this._loadPicture);

  final ReadMail _mail;
  final Uint8List _raw;

  /// Loads what the mail names in the web, see [WebPictures.load]. Called only
  /// after a press. Null if nothing may be loaded.
  final Future<Uint8List> Function(Uri address)? _loadPicture;
  late final AppMailPictures pictures = AppMailPictures(
    _open,
    mayAsk: _loadPicture != null,
  );

  /// Larger ones are made smaller, and of one that moves only the beginning is
  /// shown. See [profilePicture] for the limits.
  static const _side = 1600;

  /// All pictures of one mail together. What was loaded is kept as long as the
  /// mail is open, so that no server is asked twice.
  static const _mostLoaded = 60 * 1000 * 1000;

  final _loaded = <Uri, Future<Uint8List>>{};
  var _size = 0;

  Future<ui.Image> _open(ShownPicture picture, int side) async {
    final ShownPicture(:path, :bytes, :remote) = picture;
    final Uint8List file;
    if (remote != null) {
      file = await (_loaded[remote] ??= _load(remote));
    } else if (bytes != null) {
      file = bytes;
    } else {
      final mail = _mail as MailContent;
      final part = mail.files.firstWhere((file) => file.path == path);
      if (part.decodedSize > WebPictureLimits.bytes) {
        throw const WebPictureFailure();
      }
      file = await readFile(_raw, part);
    }
    return profilePicture(file, side: min(side, _side), isWhole: true);
  }

  Future<Uint8List> _load(Uri address) async {
    try {
      final load = _loadPicture;
      if (load == null || _size > _mostLoaded) throw const WebPictureFailure();
      final bytes = await load(address);
      _size += bytes.length;
      return bytes;
    } on Object {
      // Another press may ask again.
      unawaited(_loaded.remove(address));
      rethrow;
    }
  }
}

/// Shows where a link of a mail leads. Only a press there opens it. With [isSpam]
/// it also says so, and the app goes nowhere by itself.
void openMailLink(
  BuildContext context,
  WidgetRef ref,
  ShownLink link, {
  bool isSpam = false,
}) {
  final texts = AppLocalizations.of(context);
  final address = link.target;
  final inside = ref.read(accountProvider).directory.readLink('$address');
  if (inside != null && !isSpam) {
    return unawaited(openMatrixLink(context, ref, inside));
  }
  final isWeb = address.isScheme('https') || address.isScheme('http');
  final warnings = [
    if (isSpam) texts.mailSpamLink,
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

/// Saves something of a mail, or shares it where that is the only way. Returns
/// what to say about it.
Future<String?> handOutMailFile(
  BuildContext context,
  WidgetRef ref,
  Export export,
  Rect? from,
) async {
  final texts = AppLocalizations.of(context);
  final system = ref.read(systemFilesProvider);
  final handout = system.canSave
      ? await system.save(
          export,
          mayReplace: (name) async =>
              context.mounted && await mayReplaceFile(context, texts, name),
        )
      : await system.share(export, from: from);
  return switch (handout) {
    Handout.failed || Handout.damaged => texts.exportFailed,
    Handout.done when system.canSave => texts.exportSaved,
    _ => null,
  };
}

/// A file of a mail under a name that is safe to save.
Export mailExport(AppLocalizations texts, MailFile file, Uint8List bytes) => (
  name: exportName(file.name, file.type, fallback: texts.attachmentNameless),
  type: file.type,
  file: MailBytesFile(bytes),
);

AppMailTexts mailTextsOf(AppLocalizations texts) => AppMailTexts(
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
final class MailBytesFile implements AttachmentFile {
  const MailBytesFile(this._bytes);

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
