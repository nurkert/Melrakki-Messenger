// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bridge_text.dart';
import 'profile_reader.dart';
import 'safe_pattern.dart';

/// What kind of bot answers.
final class RecognisedBot {
  const RecognisedBot({
    required this.profile,
    required this.serviceName,
    required this.isGeneral,
  });

  final BotProfile profile;

  /// From the profile, or else from the greeting.
  final BridgeText serviceName;

  /// Whether only the general profile fits: signing in works, but the app knows
  /// nothing about the service.
  final bool isGeneral;

  /// See [BotProfile.isAdded].
  bool get isAdded => profile.isAdded;
}

/// All profiles of this device.
final class ProfileBook {
  ProfileBook._(this.profiles, this.problems, this._sources);

  /// Reads the profiles that come with the app and those that the user added,
  /// both by the name of their file. One that is broken does not stop the
  /// others, and none can take the place of one that comes with the app, nor
  /// call itself like the service of one: ID and name decide how it looks.
  ///
  /// Throws [BridgesUnavailable] if this device cannot run any pattern. Chats
  /// have nothing to do with that and go on.
  factory ProfileBook.read(
    Map<String, String> bundled, {
    Map<String, String> added = const {},
  }) {
    SafePattern.probe();
    final reader = ProfileReader();
    final problems = <String, ProfileException>{};
    final json = <String, Map<String, Object?>>{};
    void decode(String file, String text) {
      try {
        json[file] = ProfileReader.decode(text);
      } on ProfileException catch (problem) {
        problems[file] = problem;
      }
    }

    bundled.forEach(decode);
    // Only a profile of the app can be extended.
    final bases = {for (final own in json.values) own['id']: own};
    final profiles = <String, BotProfile>{};
    final sources = <BotProfile, String>{};
    final known = <String>{};
    void read(String file, {bool isAdded = false}) {
      final own = json[file];
      if (own == null) return;
      try {
        final profile = reader.read(
          own,
          base: bases[own['extends']],
          isAdded: isAdded,
        );
        if (profiles.containsKey(profile.id)) {
          throw const ProfileException('id', 'taken');
        }
        if (isAdded) _checkOwnName(profile, known);
        profiles[profile.id] = profile;
        if (isAdded) sources[profile] = jsonEncode(own);
      } on ProfileException catch (problem) {
        problems[file] = problem;
      }
    }

    bundled.keys.forEach(read);
    for (final BotProfile(:service, :serviceName, :signs) in profiles.values) {
      final names = {?service?.value, ?serviceName, ...signs.called};
      known.addAll(names.map(_lookOf));
    }
    for (final MapEntry(key: file, value: text) in added.entries) {
      if (bundled.containsKey(file)) {
        problems[file] = const ProfileException('', 'taken');
        continue;
      }
      decode(file, text);
      read(file, isAdded: true);
    }
    return ProfileBook._(
      List.unmodifiable(profiles.values),
      Map.unmodifiable(problems),
      sources,
    );
  }

  static void _checkOwnName(BotProfile profile, Set<String> known) {
    final BotProfile(:service, :serviceName) = profile;
    // Without one the bot would say what it is called.
    if (service == null || serviceName == null) {
      throw const ProfileException('service', 'missing');
    }
    // Letters of other alphabets can look the same.
    if (!_plainName.hasMatch(serviceName)) {
      throw const ProfileException('service/name', 'not allowed');
    }
    for (final (where, name) in [
      ('id', service.value),
      ('name', serviceName),
    ]) {
      final look = _lookOf(name);
      if (known.any(
        (one) => one.length < 5 ? look == one : look.contains(one),
      )) {
        throw ProfileException('service/$where', 'taken');
      }
    }
  }

  static final _plainName = RegExp(r'^[ -~]*[A-Za-z0-9][ -~]*$');

  /// The same for names that are easily taken for each other.
  static String _lookOf(String name) => name
      .toLowerCase()
      .replaceAll(RegExp('[1i|!]'), 'l')
      .replaceAll('0', 'o')
      .replaceAll(RegExp(r'[5$]'), 's')
      .replaceAll('@', 'a')
      .replaceAll(RegExp('[^a-z0-9]'), '')
      .replaceAll('rn', 'm')
      .replaceAll('vv', 'w');

  /// Those of the app first.
  final List<BotProfile> profiles;

  /// Why a file could not be used.
  final Map<String, ProfileException> problems;

  final Map<BotProfile, String> _sources;

  /// Whether [name] looks like that of a service that a profile describes.
  bool isLikeKnown(String name) => _knownNames.contains(_folded(name));

  late final _knownNames = {
    for (final profile in profiles)
      for (final name in [
        profile.service?.value,
        profile.serviceName,
        ...profile.signs.called,
        ...profile.signs.protocols,
      ])
        if (name != null) _folded(name),
  };

  /// Only its letters and digits, without the letters that show nothing.
  static String _folded(String name) =>
      name.toLowerCase().replaceAll(_noLetter, '');

  static final _noLetter = RegExp(
    r'[^\p{L}\p{N}]|[\u115F\u1160\u3164\uFFA0]',
    unicode: true,
  );

  /// What stands in the file of [profile] if the user added it, without the
  /// spaces between its parts. Null for one of the app.
  String? sourceOf(BotProfile profile) => _sources[profile];

  BotProfile? operator [](String id) {
    for (final profile in profiles) {
      if (profile.id == id) return profile;
    }
    return null;
  }

  /// The profile for a bot that greets with [greeting]. A hint for a choice of
  /// the user: anybody can copy the words. Those of the app are tried first.
  /// Null if nothing fits.
  RecognisedBot? recognise(String greeting, {BotVersion? version}) {
    if (greeting.length > 2000) return null;
    RecognisedBot? general;
    for (final profile in profiles) {
      final signs = profile.signs;
      final parts = signs.welcome?.read(greeting);
      if (parts == null) continue;
      final named = parts['service'];
      if (profile.service == null) {
        if (named == null || general != null) continue;
        general = RecognisedBot(
          profile: profile,
          serviceName: BridgeText(named, max: 40),
          isGeneral: true,
        );
        continue;
      }
      final isNamed = named == null || signs.called.contains(named);
      final isProgram =
          version == null ||
          signs.programs.isEmpty ||
          signs.programs.contains(version.program);
      if (isNamed && isProgram) {
        return RecognisedBot(
          profile: profile,
          serviceName: BridgeText(profile.serviceName!, max: 40),
          isGeneral: false,
        );
      }
    }
    return general;
  }
}
