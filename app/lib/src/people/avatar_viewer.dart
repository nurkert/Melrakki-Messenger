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
import '../address_book/book_pictures.dart';

/// Makes the picture of a person or chat a button that shows it large.
class AvatarButton extends StatefulWidget {
  const AvatarButton({
    super.key,
    required this.label,
    required this.pictureId,
    required this.chatId,
    required this.title,
    required this.child,
  });

  /// Read aloud.
  final String label;
  final String pictureId;
  final String? chatId;

  /// Above it in large.
  final String title;
  final Widget child;

  @override
  State<AvatarButton> createState() => _AvatarButtonState();
}

class _AvatarButtonState extends State<AvatarButton> {
  final _place = GlobalKey();

  Rect? _placeOf() {
    final box = _place.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  @override
  Widget build(BuildContext context) => AppPressable(
    label: widget.label,
    onPressed: () => unawaited(
      showAppViewer(
        context,
        builder: (_) => AvatarViewer(
          pictureId: widget.pictureId,
          chatId: widget.chatId,
          title: widget.title,
          placeOf: _placeOf,
        ),
      ),
    ),
    builder: (context, _) => KeyedSubtree(key: _place, child: widget.child),
  );
}

/// The picture of a person or chat in large, through the viewer of all
/// pictures. It lies on the layer of the dialogs, so it is gone with the lock.
class AvatarViewer extends ConsumerStatefulWidget {
  const AvatarViewer({
    super.key,
    required this.pictureId,
    required this.chatId,
    required this.title,
    required this.placeOf,
  });

  final String pictureId;
  final String? chatId;
  final String title;

  /// Where it is on the screen below.
  final Rect? Function() placeOf;

  @override
  ConsumerState<AvatarViewer> createState() => _AvatarViewerState();
}

class _AvatarViewerState extends ConsumerState<AvatarViewer> {
  final _controller = AppViewerController();
  late final ProfilePictures _pictures = ref.read(shownPicturesProvider);
  late final ProfileWish _wish = _pictures.load(
    widget.pictureId,
    ProfileSize.large,
    chatId: widget.chatId,
  );

  /// The small one, until the large one is here.
  ui.Image? _picture;
  bool _isLarge = false;

  @override
  void initState() {
    super.initState();
    unawaited(_wish.picture.then(_show));
    unawaited(_showSmall());
  }

  @override
  void dispose() {
    _wish.cancel();
    _picture?.dispose();
    super.dispose();
  }

  Future<void> _showSmall() async {
    final size = _pictures.has(widget.pictureId, ProfileSize.medium)
        ? ProfileSize.medium
        : ProfileSize.small;
    try {
      final bytes = await _pictures.read(
        widget.pictureId,
        size,
        chatId: widget.chatId,
      );
      if (bytes != null && mounted) await _show(bytes, isLarge: false);
    } on AccountException {
      return; // the large one is on its way
    }
  }

  Future<void> _show(Uint8List bytes, {bool isLarge = true}) async {
    final ui.Image picture;
    try {
      picture = await profilePicture(bytes, side: 2048, isWhole: true);
    } on AccountException {
      return; // the small one stays
    }
    if (!mounted || _isLarge && !isLarge) return picture.dispose();
    setState(() {
      _picture?.dispose();
      _picture = picture;
      _isLarge = isLarge;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final picture = _picture;
    // All sizes fill the same room, so that nothing jumps when a sharper one
    // comes.
    final room = MediaQuery.sizeOf(context).shortestSide;
    final pixels = picture == null
        ? Size.square(room)
        : Size(picture.width / picture.height * room, room);
    return AppActions(
      handlers: {
        AppAction.zoomIn: _controller.zoomIn,
        AppAction.zoomOut: _controller.zoomOut,
        AppAction.zoomToFit: _controller.zoomToFit,
      },
      child: AppViewer(
        controller: _controller,
        current: AppViewerPicture(
          id: widget.pictureId,
          pixels: pixels,
          builder: (_) => AppPicture(image: picture, isCut: false),
        ),
        onMove: (_) {},
        placeOf: (_) => widget.placeOf(),
        title: widget.title,
        closeLabel: texts.close,
        status: picture == null ? const AppLateSpinner() : null,
      ),
    );
  }
}
