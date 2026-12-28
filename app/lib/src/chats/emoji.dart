// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart' show ChatAbilities;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// The symbols that are offered first.
const quickReactions = ['❤️', '👍', '😂', '😮', '😢', '🙏'];

/// Those of them that the service behind the chat takes. Perhaps none: then
/// there is still the way to all others.
List<String> quickReactionsIn(ChatAbilities abilities) => [
  for (final symbol in quickReactions)
    if (abilities.takesReaction(symbol)) symbol,
];

/// What two quick presses mean.
const heart = '❤️';

/// All emoji with their names in the language of the app. They come with the
/// app, see tool/generate_emoji.py; nothing is asked of a server. Only those that
/// [abilities] take.
Future<List<AppEmojiGroup>> loadEmoji(
  AppLocalizations texts, {
  ChatAbilities abilities = ChatAbilities.all,
}) async {
  final data = await rootBundle.load(
    'assets/emoji/${Locale(texts.localeName).languageCode}.txt',
  );
  final groups = readEmoji(utf8.decode(Uint8List.sublistView(data)), {
    'smileys': texts.emojiSmileys,
    'people': texts.emojiPeople,
    'nature': texts.emojiNature,
    'food': texts.emojiFood,
    'places': texts.emojiPlaces,
    'activities': texts.emojiActivities,
    'objects': texts.emojiObjects,
    'symbols': texts.emojiSymbols,
    'flags': texts.emojiFlags,
  });
  if (abilities.symbols == null) return groups;
  return [
    for (final AppEmojiGroup(:name, :emoji) in groups)
      if (emoji.where((one) => abilities.takesReaction(one.symbol)).toList()
          case final taken when taken.isNotEmpty)
        AppEmojiGroup(name, taken),
  ];
}

/// Lines with a symbol, its name and further words, below the name of each
/// group.
@visibleForTesting
List<AppEmojiGroup> readEmoji(String text, Map<String, String> groupNames) {
  final groups = <AppEmojiGroup>[];
  for (final line in const LineSplitter().convert(text)) {
    if (line.split('\t') case [final symbol, final name, final words]) {
      groups.last.emoji.add(AppEmoji(symbol, name, words));
    } else {
      groups.add(AppEmojiGroup(groupNames[line.substring(1)]!, []));
    }
  }
  return groups;
}
