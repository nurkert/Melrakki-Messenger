// SPDX-License-Identifier: AGPL-3.0-or-later
import 'bot_message.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'fail_reason.dart';
import 'profile_reader.dart' show commandGap;
import 'reply_reader.dart';

/// A message in the chat with a bot, from the bot or from the user.
typedef BotChatLine = ({bool isBot, BotMessage message, DateTime time});

/// What the lines say about the accounts of the user.
sealed class TypedWord {
  const TypedWord(this.time);

  /// When the bot said it.
  final DateTime time;
}

final class TypedSignOut extends TypedWord {
  const TypedSignOut(super.time, this.login);

  /// The account in the words of the bridge. Null where the bot has only one,
  /// so that nobody has to name it.
  final String? login;
}

final class TypedSignIn extends TypedWord {
  const TypedSignIn(super.time, this.name);

  /// What the account is called.
  final String name;
}

/// Finds out whether somebody has signed an account out, or in again, by typing
/// to the bot, for example in another app. Then the bridge says nothing that is
/// made for programs: only the command names the account, and only the sentence
/// of the bot says that it has worked.
final class TypedSignOuts {
  TypedSignOuts(this._reader) : _action = _reader.profile.actions['logout'];

  final ReplyReader _reader;
  final BotAction? _action;

  static final _space = RegExp(r'\s+');

  /// The account that [body] asks to sign out. Null if it asks for something
  /// else.
  ({String? login})? _wish(String body) {
    final action = _action;
    if (action == null) return null;
    final words = body.trim().split(_space);
    final asked = action.send.split(' ');
    // Outside the chat that the bot calls its own, the prefix comes first.
    if (words.length == asked.length + 1 && words.first.startsWith('!')) {
      words.removeAt(0);
    }
    if (words.length != asked.length) return null;
    String? login;
    for (final (i, part) in asked.indexed) {
      final gap = commandGap.matchAsPrefix(part)?[1];
      if (gap == null) {
        if (words[i].toLowerCase() != part) return null;
      } else if (action.params[gap]?.kind == ParamKind.account &&
          isPlainId(words[i])) {
        login = words[i];
      } else {
        return null;
      }
    }
    return (login: login);
  }

  /// [lines] with the oldest first. A bot answers in the order in which it was
  /// asked.
  List<TypedWord> read(Iterable<BotChatLine> lines) {
    final wishes = <({String? login})>[];
    final result = <TypedWord>[];
    for (final (:isBot, :message, :time) in lines) {
      final body = message.body;
      if (body == null || message.isImage || message.replaces != null) continue;
      if (!isBot) {
        if (_wish(body) case final wish?) wishes.add(wish);
        continue;
      }
      switch (_reader.read(message, action: _action)) {
        case DoneReply(isOwn: true) when wishes.isNotEmpty:
          result.add(TypedSignOut(time, wishes.removeAt(0).login));
        case DoneReply(isOwn: false, :final name?) when !name.isEmpty:
          result.add(TypedSignIn(time, name.value));
        case FailedReply(
              reason: FailReason.notSignedIn || FailReason.wrongInput,
            )
            when wishes.isNotEmpty:
          wishes.removeAt(0);
        case _:
      }
    }
    return result;
  }
}
