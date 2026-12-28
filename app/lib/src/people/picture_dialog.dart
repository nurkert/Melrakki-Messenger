// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_settings_controller.dart';
import '../chats/session_providers.dart';
import '../media/avatar_store.dart';
import '../media/chosen_files.dart';
import '../media/system_files.dart';
import '../shared/avatars.dart';
import '../shared/failure_text.dart';
import 'avatar_viewer.dart';

/// Shows, changes and removes the picture of the user, or that of the chat
/// [chatId].
class PictureDialog extends ConsumerStatefulWidget {
  const PictureDialog({super.key, this.chatId, this.picture});

  final String? chatId;

  /// Chosen before, while the app was covered.
  final Uint8List? picture;

  @override
  ConsumerState<PictureDialog> createState() => _PictureDialogState();
}

class _PictureDialogState extends ConsumerState<PictureDialog> {
  /// The one that was chosen, small enough for the screen.
  ui.Image? _picture;
  Uint8List? _file;
  AppCut _cut = const AppCut();
  bool _isBusy = false;

  /// How much was sent, from 0 to 1.
  double? _share;
  AccountException? _problem;
  bool _isUnreadable = false;

  /// What was just done, and the picture from before.
  ({String said, String? before})? _done;

  String? get _chatId => widget.chatId;

  @override
  void initState() {
    super.initState();
    if (widget.picture case final file?) unawaited(_open(file));
  }

  @override
  void dispose() {
    _picture?.dispose();
    super.dispose();
  }

  String? _now() => switch (_chatId) {
    null => ref.read(meProvider)?.pictureId,
    final id => ref.read(chatSettingsProvider(id)).state?.pictureId,
  };

  Future<void> _choose({bool isTaken = false}) async {
    final userId = ref.read(userIdProvider);
    final waiting = ref.read(waitingPictureProvider);
    Uint8List? file;
    if (isTaken) {
      try {
        final picked = await ref
            .read(systemFilesProvider)
            .pick(FileSource.camera);
        file = await picked.files.firstOrNull?.readAll();
      } on SourceException {
        if (mounted) setState(() => _isUnreadable = true);
        return;
      }
    } else {
      file = await ref.read(pickPictureProvider)();
    }
    if (file == null) return;
    if (!mounted) {
      // On a phone the chooser covers the app, which closes what is open.
      if (userId != null) {
        waiting.put((userId: userId, chatId: _chatId, file: file));
      }
      return;
    }
    await _open(file);
  }

  /// Decodes it with the limits for own pictures.
  Future<void> _open(Uint8List file) async {
    ui.Image? picture;
    try {
      picture = (await ownPicture(
        ChosenFile.ofBytes('', file),
        longest: 1024,
      )).image;
    } on AccountException {
      // It is said below.
    }
    if (!mounted) return picture?.dispose();
    setState(() {
      _picture?.dispose();
      _picture = picture;
      _file = picture == null ? null : file;
      _isUnreadable = picture == null;
      _cut = const AppCut();
      _problem = null;
      _done = null;
    });
  }

  void _back() => setState(() {
    _picture?.dispose();
    _picture = null;
    _file = null;
    _problem = null;
  });

  Future<void> _use() async {
    final (file, picture) = (_file, _picture);
    if (file == null || picture == null) return;
    final section = _cut.sectionOf(
      Size(picture.width.toDouble(), picture.height.toDouble()),
    );
    final Uint8List cut;
    setState(() => _isBusy = true);
    try {
      cut = await cutPicture(file, section);
    } on AccountException catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _problem = e;
        });
      }
      return;
    }
    if (mounted) await _set(cut);
  }

  Future<void> _set(Uint8List? file) => _run(
    file == null
        ? (texts) => texts.pictureRemoved
        : (texts) => texts.pictureChanged,
    (onProgress) => switch (_chatId) {
      null => problemIn(
        () => ref
            .read(accountProvider)
            .pictures
            .setMine(file, onProgress: onProgress),
      ),
      final id =>
        ref
            .read(chatSettingsProvider(id).notifier)
            .change((s) => s.setPicture(file, onProgress: onProgress)),
    },
  );

  Future<void> _undo() async {
    final done = _done;
    if (done == null || _isBusy) return;
    await _run(
      null,
      (_) => switch (_chatId) {
        null => problemIn(
          () => ref.read(accountProvider).pictures.putMineBack(done.before),
        ),
        final id =>
          ref
              .read(chatSettingsProvider(id).notifier)
              .change((s) => s.putPictureBack(done.before)),
      },
    );
  }

  Future<void> _run(
    String Function(AppLocalizations texts)? said,
    Future<AccountException?> Function(void Function(double share) onProgress)
    work,
  ) async {
    final texts = AppLocalizations.of(context);
    final before = _now();
    setState(() {
      _isBusy = true;
      _share = null;
      _problem = null;
    });
    final problem = await work((share) {
      if (mounted) setState(() => _share = share);
    });
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _share = null;
      _problem = problem;
      if (problem != null) return;
      _done = said == null ? null : (said: said(texts), before: before);
      _picture?.dispose();
      _picture = null;
      _file = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final picture = _picture;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : _back,
      pages: [_main(texts), if (picture != null) _cutter(texts, picture)],
    );
  }

  Widget _problems(AppLocalizations texts) {
    final text = switch (_problem) {
      AccountException(reason: RefusalReason.invalidInput) =>
        texts.pictureUnreadable,
      final problem? => texts.problem(problem),
      null => _isUnreadable ? texts.pictureUnreadable : null,
    };
    return text == null
        ? const SizedBox()
        : Padding(
            padding: const EdgeInsets.only(top: 14),
            child: AppNotice(
              icon: AppIcon(AppIcons.warning),
              tone: AppNoticeTone.warning,
              text: text,
            ),
          );
  }

  AppDialogPage _main(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final chatId = _chatId;
    final title = chatId == null
        ? texts.pictureTitleOwn
        : texts.pictureTitleChat;
    final Widget face;
    final String? pictureId;
    final bool canSet;
    if (chatId == null) {
      final me = ref.watch(meProvider);
      pictureId = me?.pictureId;
      canSet = me != null;
      face = me == null
          ? const SizedBox()
          : PersonAvatar(me, chatId: null, size: 120);
    } else {
      final state = ref.watch(chatSettingsProvider(chatId)).state;
      pictureId = state?.pictureId;
      canSet = state?.rights.canSetPicture ?? false;
      face = PictureAvatar(
        id: chatId,
        name: '',
        pictureId: pictureId,
        chatId: chatId,
        icon: AppIcons.group,
        size: 120,
      );
    }
    final canTake = ref
        .read(systemFilesProvider)
        .sources
        .contains(FileSource.camera);
    final done = _done;
    return AppDialogPage(
      key: const ValueKey('picture'),
      title: title,
      actions: [
        if (pictureId != null && canSet)
          AppButton(
            label: texts.pictureRemove,
            onPressed: _isBusy ? null : () => unawaited(_set(null)),
          ),
        if (canTake && canSet)
          AppButton(
            label: texts.pictureTake,
            onPressed: _isBusy ? null : () => unawaited(_choose(isTaken: true)),
          ),
        if (canSet)
          AppButton(
            label: texts.pictureChoose,
            kind: AppButtonKind.primary,
            onPressed: _isBusy ? null : () => unawaited(_choose()),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: pictureId == null
                ? face
                : AvatarButton(
                    label: texts.pictureShow,
                    pictureId: pictureId,
                    chatId: chatId,
                    title: title,
                    child: face,
                  ),
          ),
          const SizedBox(height: 16),
          Text(
            chatId == null ? texts.pictureOwnText : texts.pictureChatText,
            textAlign: TextAlign.center,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
          if (done != null)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: AppActions(
                handlers: {
                  AppAction.undo: _isBusy ? null : () => unawaited(_undo()),
                },
                child: AppNotice(
                  icon: AppIcon(AppIcons.check),
                  text: done.said,
                  actions: [
                    AppButton(
                      label: texts.undo,
                      busy: _isBusy,
                      onPressed: _isBusy ? null : () => unawaited(_undo()),
                    ),
                  ],
                ),
              ),
            ),
          _problems(texts),
        ],
      ),
    );
  }

  AppDialogPage _cutter(AppLocalizations texts, ui.Image picture) {
    final theme = AppTheme.of(context);
    final share = _share;
    return AppDialogPage(
      key: const ValueKey('cut'),
      title: texts.pictureCutTitle,
      actions: [
        AppButton(label: texts.cancel, onPressed: _isBusy ? null : _back),
        AppButton(
          label: texts.pictureUse,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: _isBusy ? null : () => unawaited(_use()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppPictureCut(
            picture: picture,
            cut: _cut,
            texts: (
              label: texts.pictureCutLabel,
              zoom: (zoom) => texts.pictureCutZoom((zoom * 100).round()),
              left: texts.pictureCutLeft,
              right: texts.pictureCutRight,
              up: texts.pictureCutUp,
              down: texts.pictureCutDown,
            ),
            onChanged: _isBusy ? null : (cut) => setState(() => _cut = cut),
          ),
          const SizedBox(height: 14),
          Text(
            share == null
                ? texts.pictureCutText
                : texts.pictureSending((share * 100).round()),
            textAlign: TextAlign.center,
            style: theme.text(
              AppTextSizes.small,
              color: theme.colors.textMuted,
            ),
          ),
          _problems(texts),
        ],
      ),
    );
  }
}
