// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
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
  AppMailPictures(this.open, {this.mayAsk = true});

  /// False of a mail of which nothing is loaded from the web at all, such as one
  /// in spam. Then nobody is offered it either.
  final bool mayAsk;

  /// Opens a picture of the mail, of which neither side has more than [side]
  /// points: a mail can hold hundreds of large ones in small places, and each
  /// takes memory for all of its points. The caller disposes what it gets. For one
  /// with [ShownPicture.remote] it is called only after a press; it has to keep
  /// what it loaded, because a picture that comes back into view is opened again.
  /// It throws for anything that is no picture, or too large.
  final Future<ui.Image> Function(ShownPicture picture, int side) open;

  final _wanted = <Uri>{};

  /// Whether [picture] may be opened: it came with the mail, or was asked for.
  bool mayOpen(ShownPicture picture) =>
      picture.remote == null || _wanted.contains(picture.remote);

  /// Somebody wants to see them.
  void ask(Iterable<ShownPicture> pictures) {
    if (!mayAsk) return;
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
    widget.pictures.addListener(_change);
  }

  @override
  void didUpdateWidget(AppMailPicture old) {
    super.didUpdateWidget(old);
    if (old.pictures != widget.pictures) {
      old.pictures.removeListener(_change);
      widget.pictures.addListener(_change);
    }
    if (old.pictures != widget.pictures || old.picture != widget.picture) {
      _image?.dispose();
      _image = null;
      _hasFailed = false;
    }
  }

  @override
  void dispose() {
    widget.pictures.removeListener(_change);
    _image?.dispose();
    super.dispose();
  }

  bool get _hasPlace {
    final ShownPicture(:path, :bytes, :remote) = widget.picture;
    return path != null || bytes != null || remote != null;
  }

  void _change() => setState(() {});

  /// Opens it if it may be opened. Called while its place is laid out.
  void _look(int side) {
    if (_image != null || _isOpening || _hasFailed || !_hasPlace) return;
    if (!widget.pictures.mayOpen(widget.picture)) return;
    _isOpening = true;
    unawaited(_open(side));
  }

  Future<void> _open(int side) async {
    final AppMailPicture(:picture, :pictures) = widget;
    ui.Image? image;
    try {
      image = await pictures.open(picture, side);
    } on Object {
      // Nothing of the mail is said about why.
    }
    if (!mounted) return image?.dispose();
    _isOpening = false;
    if (picture != widget.picture || pictures != widget.pictures) {
      // Another one has come into this place meanwhile.
      image?.dispose();
      return setState(() {});
    }
    setState(() {
      _image = image;
      _hasFailed = image == null;
    });
  }

  /// Somebody has asked for it before, so this needs no other question.
  void _retry() => setState(() => _hasFailed = false);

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

  /// The longer side of its place in points of the screen, as far as that is
  /// known before it is there.
  int _sideFor(BuildContext context, double widest) {
    const longest = AppMailPicture.longest;
    final ShownPicture(:width, :height) = widget.picture;
    final wide = math.min(math.min(width ?? longest, widest), longest);
    final side = width != null && height != null
        ? math.max(wide, math.min(height * wide / width, longest))
        // It can be higher than wide. In a narrow place that is not much.
        : wide < longest / 4
        ? wide * 3
        : longest;
    return math.max((side * MediaQuery.devicePixelRatioOf(context)).ceil(), 1);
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
        _look(_sideFor(context, box.maxWidth));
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
        if (!_isOpening && !_hasFailed) {
          final onLink = widget.onLink;
          // Only its words, if it has any: an empty frame says nothing, and the
          // line above the mail counts them.
          if (alt.isEmpty && onLink == null) return const SizedBox.shrink();
          final words = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                AppIcons.picture,
                size: AppTextSizes.body,
                color: colors.textMuted,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  alt.isEmpty ? texts.picture : alt,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: theme
                      .text(AppTextSizes.small, color: colors.textMuted)
                      .copyWith(
                        decoration: onLink != null
                            ? TextDecoration.underline
                            : null,
                      ),
                ),
              ),
            ],
          );
          return onLink == null
              ? words
              : AppPressable(
                  onPressed: onLink,
                  radius: AppRadii.xs,
                  shrinks: false,
                  builder: (_, _) => words,
                );
        }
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
              if (_hasFailed)
                Text(
                  texts.retry,
                  textAlign: TextAlign.center,
                  style: theme
                      .text(AppTextSizes.small, weight: FontWeight.w600)
                      .copyWith(decoration: TextDecoration.underline),
                ),
            ],
          ),
        );
        // Until it is there, the words for it are the link. All pictures wait
        // for one press above the mail, which says what follows from it.
        final onPressed = _hasFailed ? _retry : widget.onLink;
        return onPressed != null
            ? AppPressable(
                onPressed: onPressed,
                radius: AppRadii.xs,
                shrinks: false,
                builder: (_, _) => line,
              )
            : line;
      },
    );
  }
}
