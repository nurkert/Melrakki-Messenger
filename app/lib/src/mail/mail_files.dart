// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io' show FileSystemException;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show preparedPicture, typeOfPrepared;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../media/attachment_texts.dart';
import '../media/chosen_files.dart';
import '../media/system_files.dart';
import '../shared/failure_text.dart';
import 'mail_providers.dart';

/// A file could not be read or cleaned, so nothing was sent.
final class FileUnready implements Exception {
  const FileUnready(this.name);

  final String name;
}

/// Files that go out with a mail: chosen, shown, and made ready.
mixin MailFiles<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  /// Whom they are for, as `WaitingFiles` names it.
  String get filesFor;

  late final WaitingFiles waiting = ref.read(waitingFilesProvider);
  late final SystemFiles _system = ref.read(systemFilesProvider);

  /// The file that could not be read or cleaned.
  String? _unready;

  ChosenFiles? get chosen => waiting.of(ref.read(userIdProvider), filesFor);

  bool get areFilesTooLarge => _sizeOf(chosen) > MailFileToSend.most;

  @override
  void initState() {
    super.initState();
    waiting.addListener(_onFiles);
  }

  @override
  void dispose() {
    waiting.removeListener(_onFiles);
    super.dispose();
  }

  void _onFiles() {
    if (!mounted) return;
    onFilesChanged([
      for (final file in chosen?.files ?? const <ChosenFile>[]) file.name,
    ], removed: _removed);
    setState(() => _unready = null);
  }

  /// The one that the user is just leaving out.
  String? _removed;

  void _remove(ChosenFile file) {
    _removed = file.name;
    waiting.change(chosen!.remove(file));
    _removed = null;
  }

  /// The files are [names] now. Without [removed] one that is missing went by
  /// itself: the app was locked, or files for somebody else took its place.
  void onFilesChanged(List<String> names, {String? removed}) {}

  /// Somebody is choosing files, or has done so.
  void onChoosing({required bool isOver}) {}

  /// Lets somebody choose, beside [place].
  void attach(Rect place) {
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
    final userId = ref.read(userIdProvider);
    final target = filesFor;
    onChoosing(isOver: false);
    try {
      final picked = await _system.pick(source);
      if (userId != null) waiting.put(userId, target, picked);
    } on SourceException {
      if (mounted) {
        ref.read(mailToastProvider.notifier).failed(MailFailure.unexpected);
      }
    } finally {
      if (mounted) onChoosing(isOver: true);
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
      throw FileUnready(file.name);
    } on FileSystemException {
      // Somebody has moved or deleted it since.
      throw FileUnready(file.name);
    }
  }

  static int _sizeOf(ChosenFiles? files) =>
      (files?.files ?? const []).fold(0, (all, file) => all + file.size);

  /// All that were chosen. Fails with [FileUnready], which [fileProblem] says.
  Future<List<MailFileToSend>> preparedFiles() async {
    try {
      return [
        for (final file in chosen?.files ?? const <ChosenFile>[])
          await _prepared(file),
      ];
    } on FileUnready catch (e) {
      if (mounted) setState(() => _unready = e.name);
      rethrow;
    }
  }

  String? fileProblem(AppLocalizations texts) => areFilesTooLarge
      ? texts.mailFilesTooLarge(texts.fileSize(MailFileToSend.most))
      : _unready != null
      ? texts.mailFileUnready(foreignName(_unready!))
      : null;

  /// Each with its size and the way to leave it out.
  List<Widget> fileRows(AppLocalizations texts) {
    final files = chosen?.files ?? const <ChosenFile>[];
    return [
      for (final file in files)
        AppFileRow(
          icon: attachmentIcon(file.kind),
          name: file.name,
          text: texts.fileSize(file.size),
          action: AppFileAction(
            AppIcons.close,
            texts.sendRemove(file.name),
            () => _remove(file),
          ),
        ),
      if (files.any((file) => file.kind == AttachmentKind.picture))
        Text(
          texts.sendCleaned,
          style: AppTheme.of(context).text(
            AppTextSizes.small,
            color: AppTheme.of(context).colors.textMuted,
          ),
        ),
    ];
  }
}
