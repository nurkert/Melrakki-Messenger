// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'account_list.dart';
import 'bot_chats.dart';
import 'bot_message.dart';
import 'bot_profile.dart';
import 'bot_reply.dart';
import 'bot_room.dart';
import 'bot_talk.dart';
import 'bridge_registry.dart';
import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'profile_book.dart';
import 'reply_reader.dart';
import 'user_id.dart';

sealed class FirstContact {
  const FirstContact();

  /// How long a bot that has not greeted may take to answer its first question,
  /// and one that was asked before or has greeted.
  static const silence = Duration(seconds: 10);
  static const patience = Duration(seconds: 20);

  /// Opens the chat with the bot of [bridge], which the user has chosen, and
  /// asks what is there: version, accounts and ways to sign in. Starts no
  /// sign-in. Never throws.
  static Future<FirstContact> make({
    required ConfirmedBridge bridge,
    required BridgeRegistry registry,
    required BotProfile profile,
    required ProfileBook book,
    required BotChats chats,
    required bool Function(String entry) looksLikeOwnKey,
    bool mayBeReadable = false,
    DateTime Function()? now,
  }) async {
    bool holds() => registry.holds(bridge);
    await registry.review();
    final reader = ReplyReader(
      profile,
      server: partsOfUserId(bridge.bot)!.server,
    );
    final BotChatOpening opening;
    try {
      opening = await chats.open(
        bridge.bot,
        mayBeReadable: mayBeReadable,
        isComplaint: (message) => isComplaint(reader, message),
        holds: holds,
      );
    } catch (_) {
      return const NoContact(ContactProblem.unreachable);
    }
    switch (opening) {
      case BotChatNotOpened(:final problem, :final devices):
        return NoContact(problem, devices: devices);
      case BotChatOpened(
        :final room,
        :final greeting,
        :final isNew,
        :final hasSpoken,
        :final answersReadable,
      ):
        final talk = BotTalk(
          profile: profile,
          room: room,
          bot: bridge.bot,
          holds: holds,
          now: now,
          looksLikeOwnKey: looksLikeOwnKey,
        );
        final body = greeting?.body;
        final recognised = body == null ? null : book.recognise(body);
        if (recognised != null) registry.introduced(bridge, recognised);
        try {
          await talk.learn().timeout(isNew && !hasSpoken ? silence : patience);
          final accounts = await talk.accounts();
          return Contact(
            talk: talk,
            room: room,
            greeting: recognised,
            accounts: accounts,
            methods: await talk.signInMethods(),
          );
        } catch (error) {
          unawaited(talk.close());
          final problem = problemOf(error);
          return NoContact(switch (problem) {
            ContactProblem.silent when answersReadable() =>
              ContactProblem.answersReadable,
            ContactProblem.cannotRead when mayBeReadable =>
              ContactProblem.wantsEncryption,
            _ => problem,
          }, text: error is BridgeFailure ? error.text : null);
        }
    }
  }

  /// Whether [message] only says that the bot could not read what was sent, or
  /// does not trust who has sent it. Believing a false one does no harm: it
  /// ends what was asked.
  static bool isComplaint(ReplyReader reader, BotMessage message) =>
      !message.isImage &&
      switch (reader.read(message)) {
        FailedReply(:final reason) => const {
          FailReason.deviceNotTrusted,
          FailReason.notReadable,
          FailReason.notAllowed,
        }.contains(reason),
        _ => false,
      };

  /// What it means for the contact that a question to the bot failed.
  static ContactProblem problemOf(Object error) => switch (error) {
    TimeoutException() => ContactProblem.silent,
    BridgeFailure(:final reason) => switch (reason) {
      FailReason.noAnswer => ContactProblem.silent,
      FailReason.notReadable => ContactProblem.cannotRead,
      FailReason.notAllowed => ContactProblem.declined,
      FailReason.deviceNotTrusted => ContactProblem.deviceNotTrusted,
      FailReason.chatNotSafe => ContactProblem.notAlone,
      FailReason.notConfirmed => ContactProblem.notConfirmed,
      FailReason.unreachable => ContactProblem.unreachable,
      _ => ContactProblem.notUnderstood,
    },
    _ => ContactProblem.unreachable,
  };
}

/// The bot answers. Accounts that are there already are shown, and then nobody
/// has to sign in.
final class Contact extends FirstContact {
  const Contact({
    required this.talk,
    required this.room,
    required this.accounts,
    required this.methods,
    this.greeting,
  });

  final BotTalk talk;
  final BotRoom room;
  final RecognisedBot? greeting;
  final AccountList accounts;

  /// The best one first.
  final List<SignInMethod> methods;
}

final class NoContact extends FirstContact {
  const NoContact(this.problem, {this.text, this.devices = const []});

  final ContactProblem problem;

  /// What the bot said to it, to be shown as its words.
  final BridgeText? text;

  /// See [BotChatNotOpened.devices].
  final List<BotDevice> devices;
}
