// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'identity_guard.dart';

/// The content of an entry on the server, null if there is none.
typedef Entry = Map<String, Object?>;

/// What the description of a key says to tell it from others.
typedef KeyCheck = ({String iv, String mac});

/// A key that another one has replaced: how to know it again, and the
/// [SharedKey.markOf] of its entry.
typedef FormerKey = ({KeyCheck check, String mark});

/// The key that encrypts what the devices of an account share: a second key of
/// the secret storage. It is a secret itself, stored for the recovery key, and
/// full devices give it to each other. Everything cryptographic is done by the
/// SDK.
final class SharedKey {
  const SharedKey({
    required this.id,
    required this.bytes,
    required this.check,
    required this.entry,
    this.isStored = true,
    this.replaces,
  });

  final String id;
  final Uint8List bytes;

  /// The part of its public description that shows whether a key is this one.
  final KeyCheck check;

  /// The entry in which it lies on the server. That shows whether it is the one
  /// that counts, also to a device that has no recovery key to open the entry.
  /// If the server loses the entry, it can be put back.
  final Entry entry;

  /// Whether the server is known to have taken [entry].
  final bool isStored;

  /// The [markOf] of what [entry] is to replace, as long as it is not stored.
  final String? replaces;

  String get mark => markOf(entry)!;

  /// As it is given to other devices.
  String get secret => base64.encode(bytes);

  /// Tells one entry of the key from another. Null if there is none, and empty
  /// for `{}`, which says that sharing was turned off.
  static String? markOf(Entry? content) {
    if (content == null) return null;
    if (content.isEmpty) return '';
    if (content['encrypted'] case final Map<String, Object?> all
        when all.isNotEmpty) {
      return ([
        for (final MapEntry(key: id, value: one) in all.entries)
          if (one is Map) '$id ${one['iv']} ${one['ciphertext']} ${one['mac']}',
      ]..sort()).join('\n');
    }
    return jsonEncode(content);
  }

  /// The IDs of the recovery keys for which [content] is.
  static Set<String> recoveryKeysOf(Entry? content) => {
    if (content?['encrypted'] case final Map<String, Object?> all) ...all.keys,
  };

  SharedKey stored() =>
      SharedKey(id: id, bytes: bytes, check: check, entry: entry);

  /// Makes a new key for the recovery key that [recovery] has opened. Its
  /// public description goes to the server, but nothing refers to it yet.
  static Future<SharedKey> create(
    Client client,
    SharedTypes types,
    OpenSSSS recovery, {
    required String? replaces,
  }) async {
    final permit = IdentityPermit.sharing();
    try {
      final made = await permit.run(
        () => client.encryption!.ssss.createKey(null, types.keyName),
      );
      final bytes = made.privateKey!;
      return SharedKey(
        id: made.keyId,
        bytes: bytes,
        check: (iv: made.keyData.iv!, mac: made.keyData.mac!),
        entry: await _seal(
          base64.encode(bytes),
          recovery.privateKey!,
          types.key,
          recovery.keyId,
        ),
        isStored: false,
        replaces: replaces,
      );
    } finally {
      permit.end();
    }
  }

  /// The key in [content], or null if the opened [recovery] key does not open
  /// it or nothing describes it.
  static Future<SharedKey?> read(
    Client client,
    SharedTypes types,
    Entry content,
    OpenSSSS recovery,
  ) async {
    try {
      final secret = await _open(
        content,
        recovery.privateKey!,
        types.key,
        recovery.keyId,
      );
      return secret == null ? null : await find(client, types, secret, content);
    } catch (_) {
      return null; // the server has changed it
    }
  }

  /// The key [secret] if a description on the server fits. That proves nothing
  /// about who made it: the server can describe any key as ours.
  static Future<SharedKey?> find(
    Client client,
    SharedTypes types,
    String secret,
    Entry entry,
  ) async {
    const prefix = 'm.secret_storage.key.';
    final ssss = client.encryption!.ssss;
    final Uint8List bytes;
    try {
      bytes = base64.decode(secret);
    } on FormatException {
      return null;
    }
    if (bytes.length != ssssKeyLength) return null;
    // In the same order everywhere, should the server have copied one.
    final ids = [
      for (final MapEntry(key: type, value: data) in client.accountData.entries)
        if (type.startsWith(prefix) && data.content['name'] == types.keyName)
          type.substring(prefix.length),
    ]..sort();
    for (final id in ids) {
      if (!ssss.isKeyValid(id)) continue;
      try {
        final described = ssss.getKey(id)!;
        if (await ssss.checkKey(bytes, described)) {
          return SharedKey(
            id: id,
            bytes: bytes,
            check: (iv: described.iv!, mac: described.mac!),
            entry: entry,
          );
        }
      } catch (_) {} // a description that is none
    }
    return null;
  }

  static Future<Entry> _seal(
    String text,
    Uint8List key,
    String type,
    String id,
  ) async {
    final sealed = await SSSS.encryptAes(text, key, type);
    return {
      'encrypted': {
        id: {
          'iv': sealed.iv,
          'ciphertext': sealed.ciphertext,
          'mac': sealed.mac,
        },
      },
    };
  }

  /// Null if it is not for this key.
  static Future<String?> _open(
    Entry content,
    Uint8List key,
    String type,
    String id,
  ) async {
    final all = content['encrypted'];
    if (all is! Map || !all.containsKey(id)) return null;
    if (all[id]
        case {
          'iv': final String iv,
          'ciphertext': final String ciphertext,
          'mac': final String mac,
        }
        when ciphertext.length <= _longest) {
      return SSSS.decryptAes(
        EncryptedContent(iv: iv, ciphertext: ciphertext, mac: mac),
        key,
        type,
      );
    }
    throw const FormatException('Not an encrypted entry');
  }

  /// Many times what any version should write. Opening it takes the interface
  /// a few milliseconds.
  static const _longest = 512 * 1024;

  /// [state] as it goes to the server under the name [type].
  Future<Entry> seal(String type, SharedState state) =>
      _seal(packShared(state), bytes, type, id);

  /// The state in [content], empty if there is none and null if it is for
  /// another key. Throws whatever comes to it if it is damaged.
  Future<SharedState?> open(String type, Entry? content) async {
    if (content == null || content.isEmpty) return const SharedState();
    final text = await _open(content, bytes, type, id);
    return text == null ? null : unpackShared(text);
  }
}

/// As JSON, filled up to the next 4 KiB, so that the size does not follow each
/// word.
String packShared(SharedState state) {
  final json = state.toJson();
  const step = 4096;
  final length = utf8.encode(jsonEncode({...json, 'pad': ''})).length;
  final pad = ' ' * ((step - length % step) % step);
  return jsonEncode({...json, 'pad': pad});
}

/// What [packShared] has made, after it was encrypted and opened.
///
/// The SDK gives back one character for each byte, so everything but ASCII is
/// broken and is put together here. Once that is repaired the text is whole.
///
/// It has to stay as strict as it is: the check of the SDK does not cover the
/// start value of the encryption, and what the server makes of an entry by
/// changing that is refused only here.
SharedState unpackShared(String opened) =>
    SharedState.fromJson(jsonDecode(_repaired(opened)));

String _repaired(String text) {
  try {
    return utf8.decode(latin1.encode(text));
  } on ArgumentError {
    return text; // characters that are no bytes
  } on FormatException {
    return text; // bytes that are no UTF-8
  }
}

/// What a device knows about the sharing key. Kept as one value, so that all of
/// it changes at once.
final class SharingNote {
  const SharingNote({
    this.key,
    this.identity,
    this.former = const [],
    this.isOff = false,
  });

  factory SharingNote.fromJson(String? json) {
    if (json == null) return const SharingNote();
    try {
      final all = jsonDecode(json) as Map<String, Object?>;
      return SharingNote(
        key: switch (all['key']) {
          {
                'id': final String id,
                'secret': final String secret,
                'iv': final String iv,
                'mac': final String mac,
                'entry': final Map<String, Object?> entry,
              } &&
              final Map<Object?, Object?> key =>
            SharedKey(
              id: id,
              bytes: base64.decode(secret),
              check: (iv: iv, mac: mac),
              entry: entry,
              isStored: key['open'] != 1,
              replaces: key['replaces'] as String?,
            ),
          _ => null,
        },
        identity: all['identity'] as String?,
        former: [
          for (final one in all['former'] as List? ?? const [])
            if (one case {
              'iv': final String iv,
              'mac': final String mac,
              'mark': final String mark,
            })
              (check: (iv: iv, mac: mac), mark: mark),
        ],
        isOff: all['off'] == 1,
      );
    } catch (_) {
      return const SharingNote(); // it can be asked for again
    }
  }

  /// Null while there is none here.
  final SharedKey? key;

  /// The identity of the user for which [key] was made or given. With another
  /// one the key ends: its loss can be the reason for the new identity.
  final String? identity;

  /// Keys that another one has replaced, and their entries. They never count
  /// again, whatever the server shows: whoever has a lost device, or an old
  /// recovery key, could read on.
  final List<FormerKey> former;

  /// Whether the user has stopped it on this device.
  final bool isOff;

  /// Not by the ID, under which the server can describe any key.
  Future<bool> wasReplaced(Client client, SharedKey key) async {
    for (final (:check, mark: _) in former) {
      final description = SecretStorageKeyContent()
        ..algorithm = AlgorithmTypes.secretStorageV1AesHmcSha2
        ..iv = check.iv
        ..mac = check.mac;
      if (await client.encryption!.ssss.checkKey(key.bytes, description)) {
        return true;
      }
    }
    return false;
  }

  bool isFormerEntry(String? mark) => former.any((one) => one.mark == mark);

  /// With [next] in the place of the key, which never comes back.
  SharingNote replaced(SharedKey? next, {String? identity}) => SharingNote(
    key: next,
    identity: identity,
    former: [
      ...former,
      if (key case final old? when old.secret != next?.secret)
        (check: old.check, mark: old.mark),
    ],
  );

  /// The same key can come back.
  SharingNote turnedOff() => SharingNote(former: former, isOff: true);
  SharingNote turnedOn() =>
      SharingNote(key: key, identity: identity, former: former);
  SharingNote stored() =>
      SharingNote(key: key?.stored(), identity: identity, former: former);

  String toJson() => jsonEncode({
    if (key case final key?)
      'key': {
        'id': key.id,
        'secret': key.secret,
        'iv': key.check.iv,
        'mac': key.check.mac,
        'entry': key.entry,
        if (!key.isStored) 'open': 1,
        if (!key.isStored) 'replaces': ?key.replaces,
      },
    'identity': ?identity,
    if (former.isNotEmpty)
      'former': [
        for (final (:check, :mark) in former)
          {'iv': check.iv, 'mac': check.mac, 'mark': mark},
      ],
    if (isOff) 'off': 1,
  });
}
