// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'message.dart';

/// How large the picture of a person or chat is needed.
enum ProfileSize {
  /// Beside a name.
  small(96),

  /// The same on a screen with many pixels, or at the head of a page.
  medium(320),

  /// To look at it.
  large(1600);

  const ProfileSize(this.pixels);

  /// About so many on each side.
  final int pixels;

  /// The smallest that is sharp on so many [pixels] of the screen.
  static ProfileSize forPixels(double pixels) => values.firstWhere(
    // A little too few pixels cannot be seen, and cost a tenth.
    (size) => size.pixels * 1.05 >= pixels,
    orElse: () => large,
  );
}

/// The pictures of people and chats. Each is named by a `pictureId`, such as
/// [Person.pictureId]: the same ID is always the same picture.
///
/// All of them come from strangers. What is handed out here is not decoded
/// yet, only small enough and no other kind of file.
///
/// They are not encrypted, and never were: the server of the user has them, or
/// gets them from the server of the other person. Nobody but the user's own
/// server learns that one is loaded here.
abstract interface class ProfilePictures {
  /// Whether it is on this device in [size] or larger. Answers at once.
  bool has(String pictureId, ProfileSize size);

  /// Reads it from this device. Null if it is not here. [chatId] says in which
  /// chat it is shown, null outside of all: with the last of its chats it goes.
  Future<Uint8List?> read(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  });

  /// Asks the server for it, the last wish first. Goes on trying, with growing
  /// pauses, until it is here or nobody wants it any more.
  ProfileWish load(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  });

  /// It turned out to be no picture. It is deleted and not asked for again
  /// before a long time.
  Future<void> refuse(String pictureId);

  /// The user, with the name and the picture that others see. Null while nobody
  /// is signed in.
  Person? get me;

  /// Only when something of [me] has changed.
  Stream<Person?> get meUpdates;

  /// Shows [file] to everybody as the picture of the user, or none. It is drawn
  /// again first, so that nothing hidden in it leaves the device. Needs a
  /// connection. [onProgress] hears how much was sent, from 0 to 1.
  Future<void> setMine(
    Uint8List? file, {
    void Function(double share)? onProgress,
  });

  /// Takes a change back: [pictureId] is the one from before.
  Future<void> putMineBack(String? pictureId);
}

/// Somebody waits for a picture.
abstract interface class ProfileWish {
  /// Never fails. It does not end if the wish was cancelled, or as long as the
  /// server does not give it out.
  Future<Uint8List> get picture;

  /// Nobody looks any more, for example because it was scrolled away.
  void cancel();
}
