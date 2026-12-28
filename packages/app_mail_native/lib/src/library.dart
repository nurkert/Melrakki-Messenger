// SPDX-License-Identifier: AGPL-3.0-or-later

/// The C interface of native/src/ask.rs.
library;

import 'dart:ffi';

final class Given extends Struct {
  external Pointer<Uint8> data;

  @Size()
  external int size;
  // Behind these the library keeps what is its own.
}

final class Room extends Opaque {}

@Native<Pointer<Room> Function()>(symbol: 'app_mail_open_room')
external Pointer<Room> openRoom();

@Native<Void Function(Pointer<Room>)>(symbol: 'app_mail_close_room')
external void closeRoom(Pointer<Room> room);

@Native<Pointer<Uint8> Function(Pointer<Room>, Size)>(
  symbol: 'app_mail_new_copy',
)
external Pointer<Uint8> newCopy(Pointer<Room> room, int size);

@Native<Void Function(Pointer<Room>, Pointer<Uint8>)>(
  symbol: 'app_mail_free_copy',
)
external void freeCopy(Pointer<Room> room, Pointer<Uint8> copy);

@Native<Pointer<Given> Function(Pointer<Room>)>(symbol: 'app_mail_new')
external Pointer<Given> newGiven(Pointer<Room> room);

@Native<
  Uint32 Function(
    Uint32,
    Pointer<Uint8>,
    Size,
    Pointer<Uint8>,
    Size,
    Pointer<Given>,
  )
>(symbol: 'app_mail_ask')
external int ask(
  int question,
  Pointer<Uint8> input,
  int size,
  Pointer<Uint8> extra,
  int extraSize,
  Pointer<Given> given,
);

@Native<Void Function(Pointer<Room>, Pointer<Given>)>(
  symbol: 'app_mail_give_back',
)
external void giveBack(Pointer<Room> room, Pointer<Given> given);
