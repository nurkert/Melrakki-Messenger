// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart' show ShownPicture;
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../timeline/app_bubble_corner.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'app_mail_card.dart';
import 'app_mail_pictures.dart';
import 'app_mail_texts.dart';

/// A mail in the list of a card.
typedef AppOrderMail = ({
  String subject,
  String time,

  /// What has to be said about its sender.
  String? doubt,

  /// What the card has from it.
  String? says,
  VoidCallback onOpen,
});

/// What a card says about an order. Every word of it is the claim of the shop.
@immutable
final class AppOrderFacts {
  const AppOrderFacts({
    required this.title,
    this.status,
    this.warns = false,
    this.items = const [],
    this.price,
    this.words,
  });

  /// With the number of the order.
  final String title;
  final String? status;

  /// [status] is none that somebody hopes for.
  final bool warns;

  /// Each on a line of its own.
  final List<String> items;
  final String? price;

  /// The subject of the newest mail, where nothing else is known.
  final String? words;
}

/// An order in the place of its newest mail: a picture, how far it is, what it
/// has and what it costs. Below that every mail that it was put together from.
class AppOrderCard extends StatelessWidget {
  const AppOrderCard({
    super.key,
    required this.facts,
    this.picture,
    required this.pictures,
    required this.texts,
    required this.mailsLabel,
    required this.mails,
    required this.isOpen,
    required this.onToggle,
    required this.time,
    this.below = const [],
    this.isFocused = false,
    required this.label,
    required this.onMenu,
    this.menuHint,
    this.spokenActions = const {},
  });

  final AppOrderFacts facts;

  /// Of the first thing that has one. Nothing is loaded before [pictures] was
  /// asked for it.
  final ShownPicture? picture;
  final AppMailPictures pictures;
  final AppMailTexts texts;

  /// Such as "3 mails". A press shows and hides [mails].
  final String mailsLabel;
  final List<AppOrderMail> mails;
  final bool isOpen;
  final VoidCallback onToggle;

  /// Of the newest mail.
  final String time;
  final List<Widget> below;
  final bool isFocused;
  final String label;
  final ValueChanged<Rect> onMenu;
  final String? menuHint;
  final Map<String, VoidCallback> spokenActions;

  @override
  Widget build(BuildContext context) => AppMailCard(
    isMine: false,
    pieces: const [],
    texts: texts,
    pictures: pictures,
    onLink: (_) {},
    files: [
      AppOrderSummary(facts: facts, picture: picture, pictures: pictures),
      _MailList(this),
    ],
    corner: AppBubbleCorner(time: time),
    below: below,
    isFocused: isFocused,
    label: label,
    onMenu: onMenu,
    menuHint: menuHint,
    spokenActions: spokenActions,
  );
}

/// The same without its mails, also where somebody looks at what a card would
/// be.
class AppOrderSummary extends StatelessWidget {
  const AppOrderSummary({
    super.key,
    required this.facts,
    this.picture,
    this.pictures,
  });

  final AppOrderFacts facts;
  final ShownPicture? picture;
  final AppMailPictures? pictures;

  static const width = 360.0;
  static const _side = 52.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final small = theme.text(AppTextSizes.small, color: colors.textMuted);
    final AppOrderFacts(:title, :status, :warns, :items, :price, :words) =
        facts;
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: theme.text(AppTextSizes.body, weight: FontWeight.w700),
        ),
        if (status != null)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (warns) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: AppIcon(
                    AppIcons.warning,
                    size: AppTextSizes.body,
                    color: colors.warning,
                  ),
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  status,
                  style: theme.text(
                    AppTextSizes.small,
                    weight: FontWeight.w600,
                    color: warns ? colors.warning : colors.text,
                  ),
                ),
              ),
            ],
          ),
        if (words != null)
          Text(
            words,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
      ],
    );
    final hasList = items.isNotEmpty || price != null;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: width),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: _side,
                height: _side,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: colors.quoteTheirs,
                  borderRadius: theme.radius(AppRadii.m),
                ),
                child: switch ((picture, pictures)) {
                  (final picture?, final pictures?) => _OrderPicture(
                    picture,
                    pictures,
                  ),
                  _ => const _Parcel(),
                },
              ),
              const SizedBox(width: 11),
              Expanded(child: head),
            ],
          ),
          if (hasList) SizedBox(height: theme.space(9)),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                item,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.text(AppTextSizes.small),
              ),
            ),
          if (price != null)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Text(
                price,
                style: theme
                    .text(AppTextSizes.body, weight: FontWeight.w600)
                    .copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Parcel extends StatelessWidget {
  const _Parcel();

  @override
  Widget build(BuildContext context) => Center(
    child: AppIcon(AppIcons.box, color: AppTheme.of(context).colors.textMuted),
  );
}

class _MailList extends StatelessWidget {
  const _MailList(this.card);

  final AppOrderCard card;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final small = theme.text(AppTextSizes.small);
    final quiet = theme.text(AppTextSizes.caption, color: colors.textMuted);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: AppOrderSummary.width),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ColoredBox(color: colors.separator, child: const SizedBox(height: 1)),
          AppPressable(
            onPressed: card.onToggle,
            selected: card.isOpen,
            radius: AppRadii.s,
            shrinks: false,
            minSize: isTouchPlatform ? AppControlSizes.touch : 28,
            builder: (context, state) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      card.mailsLabel,
                      style: theme
                          .text(AppTextSizes.small, weight: FontWeight.w600)
                          .copyWith(
                            decoration: state.hovered
                                ? TextDecoration.underline
                                : null,
                          ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: card.isOpen ? 0.5 : 0,
                    duration: theme.duration(AppDurations.fast),
                    child: AppIcon(
                      AppIcons.chevronDown,
                      size: AppTextSizes.title,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (card.isOpen)
            for (final (:subject, :time, :doubt, :says, :onOpen)
                in card.mails)
              AppPressable(
                onPressed: onOpen,
                radius: AppRadii.s,
                shrinks: false,
                minSize: isTouchPlatform ? AppControlSizes.touch : 28,
                builder: (context, state) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: state.hovered ? colors.hover : null,
                    borderRadius: theme.radius(AppRadii.s),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          subject,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: small,
                        ),
                        Text([time, ?doubt].join(' · '), style: quiet),
                        if (says != null) Text(says, style: quiet),
                      ],
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Fills its square. Until somebody has asked for it, and if it cannot be had,
/// a sign stands there.
class _OrderPicture extends StatefulWidget {
  const _OrderPicture(this.picture, this.pictures);

  final ShownPicture picture;
  final AppMailPictures pictures;

  @override
  State<_OrderPicture> createState() => _OrderPictureState();
}

class _OrderPictureState extends State<_OrderPicture> {
  ui.Image? _image;
  bool _hasBegun = false;

  @override
  void initState() {
    super.initState();
    widget.pictures.addListener(_look);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(_OrderPicture old) {
    super.didUpdateWidget(old);
    if (old.pictures == widget.pictures &&
        old.picture.remote == widget.picture.remote) {
      return;
    }
    old.pictures.removeListener(_look);
    widget.pictures.addListener(_look);
    _image?.dispose();
    _image = null;
    _hasBegun = false;
    _look();
  }

  @override
  void dispose() {
    widget.pictures.removeListener(_look);
    _image?.dispose();
    super.dispose();
  }

  void _look() {
    if (_hasBegun || !widget.pictures.mayOpen(widget.picture)) return;
    _hasBegun = true;
    unawaited(_open());
  }

  Future<void> _open() async {
    final (picture, pictures) = (widget.picture, widget.pictures);
    final side =
        (AppOrderSummary._side * 3 * MediaQuery.devicePixelRatioOf(context))
            .ceil();
    ui.Image? image;
    try {
      image = await pictures.open(picture, side);
    } on Object {
      // The sign stays.
    }
    if (!mounted ||
        pictures != widget.pictures ||
        picture.remote != widget.picture.remote) {
      return image?.dispose();
    }
    setState(() => _image = image);
  }

  @override
  Widget build(BuildContext context) => switch (_image) {
    null => const _Parcel(),
    final image => RawImage(
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    ),
  };
}

/// In the place of an older mail of an order: to which it belongs and what it is
/// called. A press opens the mail.
class AppOrderLine extends StatelessWidget {
  const AppOrderLine({
    super.key,
    required this.title,
    required this.subject,
    required this.time,
    this.isFocused = false,
    required this.label,
    required this.onOpen,
    required this.onMenu,
    this.spokenActions = const {},
  });

  final String title;
  final String subject;
  final String time;
  final bool isFocused;
  final String label;
  final VoidCallback onOpen;
  final ValueChanged<Rect> onMenu;
  final Map<String, VoidCallback> spokenActions;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: Builder(
        builder: (context) {
          void open() {
            final box = context.findRenderObject()! as RenderBox;
            onMenu(box.localToGlobal(Offset.zero) & box.size);
          }

          return GestureDetector(
            excludeFromSemantics: true,
            onSecondaryTapUp: (_) => open(),
            onLongPressStart: isTouchPlatform
                ? (_) {
                    AppHaptics.of(context).mark();
                    open();
                  }
                : null,
            supportedDevices: const {
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            },
            child: AppFocusRing(
              isVisible: isFocused,
              radius: AppRadii.m,
              child: AppPressable(
                onPressed: onOpen,
                label: label,
                spokenActions: spokenActions,
                radius: AppRadii.m,
                shrinks: false,
                minSize: isTouchPlatform ? AppControlSizes.touch : 28,
                builder: (context, state) {
                  final color = state.hovered
                      ? theme.colors.text
                      : theme.colors.textMuted;
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AppIcon(
                          AppIcons.box,
                          size: AppTextSizes.body,
                          color: color,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            [title, subject, time].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.text(AppTextSizes.small, color: color),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}
