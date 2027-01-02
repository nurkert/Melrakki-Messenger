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
import '../chats/session_providers.dart';
import 'mail_providers.dart';

/// What the user of this account has chosen on this device: whether those who
/// write mails are shown by the logo of their domain. On until somebody switches
/// it off. Then no website is asked either.
final senderLogosProvider = NotifierProvider<SenderLogosSetting, bool>(
  SenderLogosSetting.new,
);

final class SenderLogosSetting extends Notifier<bool> {
  static const _name = 'sender_logos';
  static const _off = 'off';

  @override
  bool build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return ref.watch(localStoreProvider)[_name] != _off;
  }

  void set({required bool isOn}) {
    state = isOn;
    ref.read(localStoreProvider)[_name] = isOn ? null : _off;
  }
}

/// The line in the settings, with who learns what.
class SenderLogosRow extends ConsumerWidget {
  const SenderLogosRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: AppSwitchRow(
        label: texts.senderLogos,
        hint: texts.senderLogosText,
        value: ref.watch(senderLogosProvider),
        onChanged: (isOn) =>
            ref.read(senderLogosProvider.notifier).set(isOn: isOn),
      ),
    );
  }
}

/// The logos that were seen last, opened. Everything goes with the lock.
final class LogoStore {
  LogoStore(this._desk);

  final MailDesk _desk;

  /// Each takes a hundred thousand bytes.
  static const _most = 120;

  /// As a logo is stored, see [drawnLogo].
  static const side = 160;

  /// The one that was used last at the end. Null for one that does not open.
  final _kept = <SenderLogo, ui.Image?>{};
  final _coming = <SenderLogo, Future<void>>{};
  var _isClosed = false;

  /// It was tried already, so nothing comes in a moment.
  bool isKnown(SenderLogo logo) => _kept.containsKey(logo);

  /// Whoever gets it disposes it.
  ui.Image? find(SenderLogo logo) {
    final kept = _kept.remove(logo);
    if (kept == null) return null;
    _kept[logo] = kept;
    return kept.clone();
  }

  /// Opens the logo of [talk], for [find].
  Future<void> open(MailTalk talk) {
    final logo = talk.logo!;
    return _coming[logo] ??= _open(talk, logo).whenComplete(() {
      unawaited(_coming.remove(logo));
    });
  }

  Future<void> _open(MailTalk talk, SenderLogo logo) async {
    ui.Image? picture;
    try {
      final bytes = await _desk.logo(talk);
      if (bytes != null) picture = await profilePicture(bytes, side: side);
    } on MailException {
      // The vault closes, or the account goes.
    } on AccountException {
      // The letters stay.
    }
    if (_isClosed) return picture?.dispose();
    _kept[logo] = picture;
    while (_kept.length > _most) {
      _kept.remove(_kept.keys.first)?.dispose();
    }
  }

  void close() {
    _isClosed = true;
    for (final picture in _kept.values) {
      picture?.dispose();
    }
    _kept.clear();
  }
}

/// Null without mail.
final logoStoreProvider = Provider<LogoStore?>((ref) {
  final desk = ref.watch(mailDeskProvider);
  if (desk == null) return null;
  final store = LogoStore(desk);
  ref.onDispose(store.close);
  return store;
});

/// A longer side of a picture from a website than this is no icon.
const _mostSide = 2048;

/// The smallest that fills a circle without a blur. A smaller one is shown small,
/// and below the second it is only a few points.
const _fillingSide = 48;
const _leastSide = 32;

/// Draws an icon from a website anew, to be stored as the logo of a sender: a
/// square without holes that fills a circle. Null for one that is too small, too
/// long, empty or none at all.
///
/// One that already fills the circle stays as it is. Any other stands on a calm
/// ground, a light one unless it is light itself.
Future<Uint8List?> drawnLogo(Uint8List file) async {
  ui.Image? icon, drawn;
  try {
    icon = await profilePicture(
      file,
      side: LogoStore.side,
      isWhole: true,
      mostPixels: _mostSide * _mostSide,
      mayBeIcon: true,
    );
    final ui.Image(:width, :height) = icon;
    final (long, short) = width > height ? (width, height) : (height, width);
    if (short < _leastSide || long > short * 1.25) return null;
    final data = await icon.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    final look = _lookOf(data!.buffer.asUint8List(), width, height);
    if (look == null) return null;
    final recorder = ui.PictureRecorder();
    const side = LogoStore.side * 1.0;
    final all = Offset.zero & const Size.square(side);
    // The corners of one with holes stay within the circle.
    final scale = short < _fillingSide
        ? side * 0.5 / long
        : look.isFull
        ? side / short
        : side * 0.68 / long;
    Canvas(recorder)
      ..drawRect(
        all,
        Paint()
          ..color = look.isLight
              ? AppColors.light.onLight
              : AppColors.light.window,
      )
      ..drawImageRect(
        icon,
        Offset.zero & Size(width * 1.0, height * 1.0),
        Rect.fromCenter(
          center: all.center,
          width: width * scale,
          height: height * scale,
        ),
        Paint()..filterQuality = FilterQuality.medium,
      );
    final picture = recorder.endRecording();
    drawn = await picture.toImage(LogoStore.side, LogoStore.side);
    picture.dispose();
    final png = await drawn.toByteData(format: ui.ImageByteFormat.png);
    return png!.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } on Object {
    // Whatever a stranger has put there.
    return null;
  } finally {
    icon?.dispose();
    drawn?.dispose();
  }
}

/// Whether an icon covers the circle within it, and whether what can be seen of
/// it is light. Null if nothing can be seen: no point, or one colour only.
({bool isFull, bool isLight})? _lookOf(
  Uint8List pixels,
  int width,
  int height,
) {
  final radius = (width < height ? width : height) / 2 - 1;
  var isFull = true;
  var seen = 0, light = 0.0;
  final least = [255, 255, 255], most = [0, 0, 0];
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final at = (y * width + x) * 4;
      final (dx, dy) = (x + 0.5 - width / 2, y + 0.5 - height / 2);
      final isInside = dx * dx + dy * dy < radius * radius;
      final alpha = pixels[at + 3];
      if (isInside && alpha < 250) isFull = false;
      if (alpha < 128) continue;
      seen++;
      for (var i = 0; i < 3; i++) {
        final value = pixels[at + i];
        if (value < least[i]) least[i] = value;
        if (value > most[i]) most[i] = value;
      }
      light +=
          0.2126 * pixels[at] +
          0.7152 * pixels[at + 1] +
          0.0722 * pixels[at + 2];
    }
  }
  if (seen < width * height * 0.02) return null;
  final isPlain = [for (var i = 0; i < 3; i++) most[i] - least[i]]
      .every((span) => span < 12);
  // A sign of one colour has its form, a full square of one has nothing.
  if (isPlain && isFull) return null;
  return (isFull: isFull, isLight: light / seen > 200);
}
