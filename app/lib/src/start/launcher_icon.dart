// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../brand.g.dart';
import 'environment.dart';

/// One for the whole app: what belongs to an account gets the same.
final launcherIconProvider = Provider<LauncherIcon>((ref) {
  final icon = LauncherIcon(ref.read(environmentProvider).launcherIconFile);
  ref.onDispose(icon.dispose);
  return icon;
});

/// The icon under which the system shows the app, one of [names], and the way to
/// change it. `LauncherIcon` in the runners answers.
///
/// Phones keep the choice themselves. Computers show another icon only while the
/// app runs, so there it lies in a small file beside the vault, not in it: the
/// icon can be seen before the vault is open, and by everybody.
final class LauncherIcon extends ValueNotifier<String> {
  LauncherIcon(this._file) : super(main);

  /// Where a computer remembers it.
  final Future<File> Function() _file;

  /// The one that comes with the app.
  static const main = 'main';
  static const names = [main, ...Brand.otherIcons];

  static const _channel = MethodChannel('app/icon');

  /// Linux takes the icon from the entry in its list of apps, which belongs to
  /// the system. On Wayland a window has none of its own.
  static bool get canChange =>
      defaultTargetPlatform != TargetPlatform.linux &&
      defaultTargetPlatform != TargetPlatform.fuchsia;

  /// Whether the system remembers the choice, and shows it always.
  static bool get isKeptBySystem =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android;

  static String pictureOf(String name) => 'assets/icons/$name.png';

  Future<void> _changing = Future.value();

  /// The system shows one that this version no longer has, so also [main] has
  /// to be asked for.
  bool _isUnknown = false;

  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }

  void _say(String name) {
    if (!_isDisposed) value = name;
  }

  /// Finds out which one is chosen, and shows it where the system has forgotten
  /// it. Any other word is ignored, and so is a file that cannot be read.
  Future<void> restore() => _changing = _changing.then((_) => _restore());

  Future<void> _restore() async {
    if (!canChange) return;
    try {
      if (isKeptBySystem) {
        final name = await _channel.invokeMethod<String>('chosen');
        _isUnknown = !names.contains(name);
        if (!_isUnknown) _say(name!);
        return;
      }
      final file = await _file();
      if (!file.existsSync()) return;
      final name = file.readAsStringSync().trim();
      if (name != main && names.contains(name) && await _show(name)) {
        _say(name);
      }
    } on Object {
      return;
    }
  }

  /// False if the system did not take it: then everything stays as it was.
  Future<bool> choose(String name) {
    final done = _changing.then((_) => _choose(name));
    _changing = done;
    return done;
  }

  /// With everything else that is erased.
  Future<void> reset() async {
    if (canChange) await choose(main);
  }

  Future<bool> _choose(String name) async {
    if ((name != value || _isUnknown) && !await _show(name)) return false;
    _isUnknown = false;
    _say(name);
    if (isKeptBySystem) return true;
    // Also if it is shown already: the file can hold one that was refused.
    try {
      final file = await _file();
      if (name != main) {
        file.writeAsStringSync(name, flush: true);
      } else if (file.existsSync()) {
        file.deleteSync();
      }
    } on Object {
      // It still holds until the app is closed.
    }
    return true;
  }

  Future<bool> _show(String name) async {
    try {
      return await _channel.invokeMethod<bool>('choose', {
            'name': name,
            // The first one is in the program itself.
            if (!isKeptBySystem && name != main) 'picture': await _framed(name),
          }) ??
          false;
    } on Object {
      return false;
    }
  }

  /// The picture in the shape that icons have on this computer, as
  /// `tool/generate_app_icon.sh` gives it to the first one.
  static Future<Uint8List> _framed(String name) async {
    final (side, margin, radius) = defaultTargetPlatform == TargetPlatform.macOS
        ? (512.0, 100 / 1024, 185 / 1024)
        : (256.0, 32 / 1024, 210 / 1024);
    final data = await rootBundle.load(pictureOf(name));
    final codec = await ui.instantiateImageCodec(Uint8List.sublistView(data));
    final artwork = (await codec.getNextFrame()).image;
    final place = (ui.Offset.zero & ui.Size.square(side)).deflate(
      margin * side,
    );
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..clipRRect(
        ui.RRect.fromRectAndRadius(place, ui.Radius.circular(radius * side)),
      )
      ..drawImageRect(
        artwork,
        ui.Offset.zero &
            ui.Size(artwork.width.toDouble(), artwork.height.toDouble()),
        place,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    final picture = recorder.endRecording();
    final image = await picture.toImage(side.toInt(), side.toInt());
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    codec.dispose();
    artwork.dispose();
    picture.dispose();
    image.dispose();
    return bytes!.buffer.asUint8List();
  }
}
