// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show previewOf;
import 'package:app_player/app_player.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';
import 'attachment_status.dart';
import 'playing.dart';

/// Makes the pictures of videos whose sender gave none, one after the other, so
/// that a chat full of them costs no more than one at a time. Everything stays
/// in memory until the vault has the picture.
final class VideoPictures {
  VideoPictures(this._player);

  /// Pixels at the longer side, as in the previews that are sent.
  static const _longest = 800;

  final AppPlayer _player;

  /// Broken, nothing but sound, or not to be kept. Not asked again as long as the
  /// vault is open.
  final _none = <AttachmentPlace>{};
  final _lengths = <AttachmentPlace, Duration>{};

  /// Whether those that wait, or are being looked at, are wanted still. Of each
  /// the one who has asked last knows it: a place that was scrolled away and
  /// back is another one.
  final _isWanted = <AttachmentPlace, bool Function()>{};
  Future<void> _last = Future.value();

  /// How long the video at [place] is, if it was looked at.
  Duration? lengthOf(AttachmentPlace place) => _lengths[place];

  /// Whether it makes sense to call [make].
  bool canMake(AttachmentPlace place) => !_none.contains(place);

  /// Gets the file from [load], which may give none, and hands the picture to
  /// [keep]. Before each step it asks whether it [isWanted] still.
  Future<void> make(
    AttachmentPlace place, {
    required Future<AttachmentFile?> Function() load,
    required Future<void> Function(Uint8List bytes) keep,
    required bool Function() isWanted,
  }) async {
    if (!canMake(place)) return;
    final isWaiting = _isWanted.containsKey(place);
    _isWanted[place] = isWanted;
    if (isWaiting) return;
    final before = _last;
    final done = Completer<void>();
    _last = done.future;
    await before;
    try {
      if (!_isWanted[place]!()) return;
      final file = await load();
      if (file == null || !_isWanted[place]!()) return;
      final type = file.type;
      final look = file.kind == AttachmentKind.video && type != null
          ? await _player.look(sourceOf(file, type), longest: _longest)
          : null;
      if (look?.duration case final length? when length > Duration.zero) {
        _lengths[place] = length;
      }
      final picture = look?.picture;
      // Also if it cannot be kept, as on a full disk: the same work again would
      // end the same.
      _none.add(place);
      if (picture == null) return;
      try {
        await keep((await previewOf(picture)).preview.bytes);
        _none.remove(place);
      } finally {
        picture.dispose();
      }
    } catch (_) {
      // The vault is closing, or the message has gone. What is there stays.
    } finally {
      _isWanted.remove(place);
      done.complete();
    }
  }
}

final videoPicturesProvider = Provider<VideoPictures>((ref) {
  ref.watch(userIdProvider);
  return VideoPictures(ref.watch(playerProvider));
});
