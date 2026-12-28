// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../controls/app_spinner.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_mail_texts.dart';

/// The pictures of one mail. What lies in the web waits until somebody asks for
/// it, and is asked for once.
class AppMailPictures extends ChangeNotifier {
  AppMailPictures(this.open);

  /// Opens a picture of the mail. The caller of it disposes what it gets. For one
  /// with [ShownPicture.remote] it is called only after a press; it has to keep
  /// what it loaded, because a picture that comes back into view is opened again.
  /// It throws for anything that is no picture, or too large.
  final Future<ui.Image> Function(ShownPicture picture) open;

  final _wanted = <Uri>{};

  /// Whether [picture] may be opened: it came with the mail, or was asked for.
  bool mayOpen(ShownPicture picture) =>
      picture.remote == null || _wanted.contains(picture.remote);

  /// The picture itself was pressed, or the button for all of them.
  void ask(Iterable<ShownPicture> pictures) {
    final before = _wanted.length;
    _wanted.addAll(pictures.map((picture) => picture.remote).nonNulls);
    if (_wanted.length != before) notifyListeners();
  }
}

/// A picture of a mail in its place. It has a frame, so that no picture can look
/// like a note or a button of the app itself.
class AppMailPicture extends StatefulWidget {
  const AppMailPicture({
    super.key,
    required this.picture,
    required this.pictures,
    required this.texts,
    this.onLink,
  });

  final ShownPicture picture;
  final AppMailPictures pictures;
  final AppMailTexts texts;

  /// Null if it is no link.
  final VoidCallback? onLink;

  /// Neither wider nor higher than this.
  static const longest = 560.0;

  @override
  State<AppMailPicture> createState() => _AppMailPictureState();
}

class _AppMailPictureState extends State<AppMailPicture> {
  ui.Image? _image;
  bool _hasFailed = false;
  bool _isOpening = false;

  @override
  void initState() {
    super.initState();
    widget.pictures.addListener(_look);
    _look();
  }

  @override
  void didUpdateWidget(AppMailPicture old) {
    super.didUpdateWidget(old);
    if (old.pictures != widget.pictures) {
      old.pictures.removeListener(_look);
      widget.pictures.addListener(_look);
    }
    if (old.pictures != widget.pictures || old.picture != widget.picture) {
      _image?.dispose();
      _image = null;
      _hasFailed = false;
      _look();
    }
  }

  @override
  void dispose() {
    widget.pictures.removeListener(_look);
    _image?.dispose();
    super.dispose();
  }

  bool get _hasPlace {
    final ShownPicture(:path, :bytes, :remote) = widget.picture;
    return path != null || bytes != null || remote != null;
  }

  void _look() {
    if (_image != null || _isOpening || _hasFailed || !_hasPlace) return;
    if (widget.pictures.mayOpen(widget.picture)) unawaited(_open());
  }

  Future<void> _open() async {
    final AppMailPicture(:picture, :pictures) = widget;
    _isOpening = true;
    if (mounted) setState(() {});
    ui.Image? image;
    try {
      image = await pictures.open(picture);
    } on Object {
      // Nothing of the mail is said about why.
    }
    if (!mounted || picture != widget.picture || pictures != widget.pictures) {
      image?.dispose();
      _isOpening = false;
      // Another one has come into this place meanwhile.
      if (mounted) _look();
      return;
    }
    setState(() {
      _isOpening = false;
      _image = image;
      _hasFailed = image == null;
    });
  }

  void _press() {
    if (_hasFailed) {
      _hasFailed = false;
      unawaited(_open());
    } else {
      widget.pictures.ask([widget.picture]);
    }
  }

  Size _roomFor(double widest) {
    final most = widest < AppMailPicture.longest
        ? widest
        : AppMailPicture.longest;
    final image = _image;
    final ShownPicture(:width, :height) = widget.picture;
    final own = image != null
        ? Size(image.width + 0.0, image.height + 0.0)
        : width != null && height != null
        ? Size(width + 0.0, height + 0.0)
        : null;
    if (own == null) return Size(most < 280 ? most : 280, 0);
    // The sender says how large it is meant, for fine screens.
    final meant = width == null
        ? own
        : Size(width + 0.0, width / own.aspectRatio);
    var scale = 1.0;
    if (meant.width > most) scale = most / meant.width;
    if (meant.height * scale > AppMailPicture.longest) {
      scale = AppMailPicture.longest / meant.height;
    }
    return meant * scale;
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final image = _image;
    final texts = widget.texts;
    final alt = widget.picture.alt;
    return LayoutBuilder(
      builder: (context, box) {
        final room = _roomFor(box.maxWidth);
        final frame = BoxDecoration(
          border: Border.all(color: colors.separator),
          borderRadius: theme.radius(AppRadii.xs),
        );
        if (image != null) {
          final shown = Container(
            width: room.width,
            height: room.height,
            decoration: BoxDecoration(
              color: colors.fill,
              borderRadius: theme.radius(AppRadii.xs),
            ),
            foregroundDecoration: frame,
            clipBehavior: Clip.antiAlias,
            child: RawImage(
              image: image,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.medium,
            ),
          );
          final label = alt.isEmpty ? texts.picture : alt;
          final onLink = widget.onLink;
          return onLink == null
              ? Semantics(image: true, label: label, child: shown)
              : AppPressable(
                  onPressed: onLink,
                  label: label,
                  radius: AppRadii.xs,
                  shrinks: false,
                  builder: (_, _) => shown,
                );
        }
        final waits = !_isOpening && _hasPlace;
        final line = Container(
          width: room.width < 160
              ? (box.maxWidth < 280 ? box.maxWidth : 280)
              : room.width,
          constraints: BoxConstraints(
            minHeight: room.height.clamp(AppControlSizes.touch, 200),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: frame,
          alignment: Alignment.center,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_isOpening)
                const AppSpinner()
              else
                AppIcon(
                  _hasFailed ? AppIcons.warning : AppIcons.picture,
                  size: AppTextSizes.heading,
                  color: colors.textMuted,
                ),
              const SizedBox(height: 4),
              Text(
                alt.isEmpty ? texts.picture : alt,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.text(AppTextSizes.small, color: colors.textMuted),
              ),
              if (_hasFailed)
                Text(
                  texts.pictureFailed,
                  textAlign: TextAlign.center,
                  style: theme.text(AppTextSizes.small),
                ),
              if (waits)
                Text(
                  _hasFailed ? texts.retry : texts.loadPicture,
                  textAlign: TextAlign.center,
                  style: theme
                      .text(AppTextSizes.small, weight: FontWeight.w600)
                      .copyWith(decoration: TextDecoration.underline),
                ),
            ],
          ),
        );
        return waits
            ? AppPressable(
                onPressed: _press,
                radius: AppRadii.xs,
                shrinks: false,
                builder: (_, _) => line,
              )
            : line;
      },
    );
  }
}
