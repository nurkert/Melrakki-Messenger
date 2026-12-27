// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ffi';
import 'dart:io';

/// The keys that the tests press, as the system names them.
enum RealKey {
  a('a', 'a', 0),
  tab('Tab', '\t', 48),
  enter('Return', '\r', 36),
  escape('Escape', '\u001B', 53);

  const RealKey(this.onLinux, this.text, this.onMac);

  final String onLinux, text;
  final int onMac;
}

/// Presses [key] in the window of the app, where it goes to whatever has the
/// keyboard: Flutter or the view of an engine. The keys of a widget test only
/// ever reach Flutter.
Future<void> pressReal(RealKey key) async {
  if (Platform.isMacOS) return _onMac(key);
  final made = await Process.run('sh', [
    '-c',
    r'xdotool windowfocus --sync "$(xdotool search --onlyvisible --pid "$1" | head -n 1)" key "$2"',
    'sh',
    '$pid',
    key.onLinux,
  ]);
  if (made.exitCode != 0) throw StateError('no key: ${made.stderr}');
}

typedef _Id = Pointer<Void>;

/// An event of our own window, for which nobody has to allow anything.
void _onMac(RealKey key) {
  final all = DynamicLibrary.process();
  final malloc = all.lookupFunction<_Id Function(Size), _Id Function(int)>(
    'malloc',
  );
  final free = all.lookupFunction<Void Function(_Id), void Function(_Id)>(
    'free',
  );
  T named<T>(String name, T Function(Pointer<Uint8> text) use) {
    final text = malloc(name.length + 1).cast<Uint8>();
    for (final (i, unit) in [...name.codeUnits, 0].indexed) {
      text[i] = unit;
    }
    try {
      return use(text);
    } finally {
      free(text.cast());
    }
  }

  final classNamed = all
      .lookupFunction<
        _Id Function(Pointer<Uint8>),
        _Id Function(Pointer<Uint8>)
      >('objc_getClass');
  final selNamed = all
      .lookupFunction<
        _Id Function(Pointer<Uint8>),
        _Id Function(Pointer<Uint8>)
      >('sel_registerName');
  final send = all.lookup<Void>('objc_msgSend');
  _Id sel(String name) => named(name, selNamed);
  final get = send
      .cast<NativeFunction<_Id Function(_Id, _Id)>>()
      .asFunction<_Id Function(_Id, _Id)>();
  final number = send
      .cast<NativeFunction<Long Function(_Id, _Id)>>()
      .asFunction<int Function(_Id, _Id)>();
  final give = send
      .cast<NativeFunction<Void Function(_Id, _Id, _Id)>>()
      .asFunction<void Function(_Id, _Id, _Id)>();
  final textOf = send
      .cast<NativeFunction<_Id Function(_Id, _Id, Pointer<Uint8>)>>()
      .asFunction<_Id Function(_Id, _Id, Pointer<Uint8>)>();
  final make = send
      .cast<
        NativeFunction<
          _Id Function(
            _Id,
            _Id,
            UnsignedLong,
            Double,
            Double,
            UnsignedLong,
            Double,
            Long,
            _Id,
            _Id,
            _Id,
            Bool,
            UnsignedShort,
          )
        >
      >()
      .asFunction<
        _Id Function(
          _Id,
          _Id,
          int,
          double,
          double,
          int,
          double,
          int,
          _Id,
          _Id,
          _Id,
          bool,
          int,
        )
      >();
  final app = get(named('NSApplication', classNamed), sel('sharedApplication'));
  final window = get(get(app, sel('windows')), sel('firstObject'));
  final text = named(
    key.text,
    (text) => textOf(
      named('NSString', classNamed),
      sel('stringWithUTF8String:'),
      text,
    ),
  );
  for (final type in const [10, 11]) {
    give(
      window,
      sel('sendEvent:'),
      make(
        named('NSEvent', classNamed),
        sel(
          'keyEventWithType:location:modifierFlags:timestamp:windowNumber:'
          'context:characters:charactersIgnoringModifiers:isARepeat:keyCode:',
        ),
        type,
        0,
        0,
        0,
        0,
        number(window, sel('windowNumber')),
        nullptr,
        text,
        text,
        false,
        key.onMac,
      ),
    );
  }
}
