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

@Native<Pointer<Given> Function()>(symbol: 'app_mail_new')
external Pointer<Given> newGiven();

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

@Native<Void Function(Pointer<Given>)>(symbol: 'app_mail_give_back')
external void giveBack(Pointer<Given> given);
