// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../controls/app_button.dart';
import '../controls/app_pressable.dart';
import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_input.dart' show isTouchPlatform;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The head of the field of a conversation by mail, always: that the text goes
/// out as a mail, to whom, and below which subject. See `AppComposer.head`.
class AppMailBar extends StatelessWidget {
  const AppMailBar({
    super.key,
    required this.to,
    required this.subject,
    this.warning,
    this.agreeLabel,
    this.onAgree,
    this.toAllLabel,
    this.isToAll = false,
    this.onToAll,
    this.closeLabel,
    this.onClose,
    this.files = const [],
    this.from,
    this.onFrom,
    this.copies,
    this.onCopies,
    this.onOpen,
  }) : assert((onToAll == null) == (toAllLabel == null)),
       assert((onAgree == null) == (agreeLabel == null)),
       assert((onClose == null) == (closeLabel == null)),
       assert(onFrom == null || from != null),
       assert(onCopies == null || copies != null);

  /// Such as "Mail to anna@example.org". The address is never cut.
  final String to;
  final String subject;

  /// What is unusual about the address.
  final String? warning;

  /// Below [warning] where nothing can go out before the user agrees, such as
  /// "Answer anna@example.org".
  final String? agreeLabel;
  final VoidCallback? onAgree;

  /// For a mail that went to several people.
  final String? toAllLabel;
  final bool isToAll;
  final ValueChanged<bool>? onToAll;

  /// Lets go of a mail that was chosen to be answered.
  final String? closeLabel;
  final VoidCallback? onClose;

  /// From which address it goes out, if the user has several, and the way to
  /// another one. It gets the place of the words on the screen.
  final String? from;
  final ValueChanged<Rect>? onFrom;

  /// Who gets a copy, or that somebody can, and the way to change it.
  final String? copies;
  final VoidCallback? onCopies;

  /// Set while nobody writes: then it is one quiet line, and a press shows all.
  final VoidCallback? onOpen;

  /// What goes along, see `AppFileRow`.
  final List<Widget> files;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final quiet = theme.text(AppTextSizes.caption, color: colors.textMuted);
    if (onOpen case final onOpen?) {
      return AppPressable(
        label: [to, if (subject.isNotEmpty) subject].join(', '),
        onPressed: onOpen,
        shrinks: false,
        radius: AppRadii.m,
        builder: (context, state) => Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 14, 0),
          child: Row(
            children: [
              AppIcon(
                AppIcons.mail,
                size: AppTextSizes.body,
                color: colors.mail,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  to,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: quiet,
                ),
              ),
            ],
          ),
        ),
      );
    }
    final toAll = switch (onToAll) {
      null => null,
      final onToAll => Semantics(
        toggled: isToAll,
        child: AppButton(
          label: toAllLabel!,
          icon: isToAll ? AppIcon(AppIcons.check) : null,
          onPressed: () => onToAll(!isToAll),
        ),
      ),
    };
    return LayoutBuilder(
      builder: (context, box) {
        // The address needs the room of a line first.
        final isBeside =
            box.maxWidth / MediaQuery.textScalerOf(context).scale(1) > 480;
        return Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 4, 0),
          child: Row(
            children: [
              AppIcon(
                AppIcons.mail,
                size: AppTextSizes.body,
                color: colors.mail,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      to,
                      style: theme.text(
                        AppTextSizes.caption,
                        weight: FontWeight.w600,
                      ),
                    ),
                    if (subject.isNotEmpty)
                      Text(
                        subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    Wrap(
                      spacing: 16,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (from case final from?) _Way(from, onFrom),
                        if (copies case final copies?)
                          _Way(
                            copies,
                            onCopies == null ? null : (_) => onCopies!(),
                          ),
                      ],
                    ),
                    if (warning case final warning?)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          warning,
                          style: theme.text(
                            AppTextSizes.small,
                            weight: FontWeight.w600,
                            color: colors.warning,
                          ),
                        ),
                      ),
                    if (onAgree case final onAgree?)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: AppButton(
                          label: agreeLabel!,
                          onPressed: onAgree,
                        ),
                      ),
                    for (final file in files)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: file,
                      ),
                    if (toAll != null && !isBeside)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: toAll,
                      ),
                  ],
                ),
              ),
              if (toAll != null && isBeside) ...[
                const SizedBox(width: 8),
                toAll,
              ],
              if (onClose case final onClose?)
                AppIconButton(
                  icon: AppIcon(AppIcons.close),
                  label: closeLabel!,
                  touch: isTouchPlatform,
                  onPressed: onClose,
                ),
            ],
          ),
        );
      },
    );
  }
}

/// Words in the head of the field that lead to what they say.
class _Way extends StatelessWidget {
  const _Way(this.text, this.onPressed);

  final String text;

  /// Gets the place of the words on the screen.
  final ValueChanged<Rect>? onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final style = theme.text(AppTextSizes.caption, color: colors.textMuted);
    return switch (onPressed) {
      null => Text(text, style: style),
      final onPressed => AppPressable(
        onPressed: () {
          final box = context.findRenderObject()! as RenderBox;
          onPressed(box.localToGlobal(Offset.zero) & box.size);
        },
        minSize: isTouchPlatform ? AppControlSizes.touch : 22,
        builder: (context, state) => Text(
          text,
          style: style.copyWith(
            color: state.hovered ? colors.text : null,
            decoration: TextDecoration.underline,
            decorationColor: state.hovered ? colors.text : colors.textMuted,
          ),
        ),
      ),
    };
  }
}
