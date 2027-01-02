// SPDX-License-Identifier: AGPL-3.0-or-later

/// The interface to a bridge, the profiles of the bots that speak for bridges,
/// and what their messages mean.
library;

export 'src/account_list.dart' show AccountList;
export 'src/api_address.dart';
export 'src/api_connector.dart' hide ApiConnector;
export 'src/api_consent.dart';
export 'src/api_port.dart';
export 'src/bot_chats.dart';
export 'src/bot_command.dart';
export 'src/bot_message.dart';
export 'src/bot_profile.dart';
export 'src/bot_reply.dart';
export 'src/bot_room.dart';
export 'src/bot_talk.dart' show BotTalk;
export 'src/bridge_connections.dart';
export 'src/bridge_invitation.dart';
export 'src/bridge_logins.dart';
export 'src/bridge_numbers.dart';
export 'src/bridge_proof.dart';
export 'src/bridge_question.dart';
export 'src/bridge_registry.dart'
    show
        BridgeRegistry,
        BridgeStop,
        ConfirmedBridge,
        KnownBridge,
        NotConfirmed,
        NotConfirmedReason,
        ShownBridge;
export 'src/bridge_search.dart';
export 'src/bridge_settings.dart';
export 'src/bridge_shares.dart'
    show BridgePair, BridgeShares, SharedBridges, SharedStop, SharedYes;
export 'src/bridge_sources.dart';
export 'src/bridge_starts.dart';
export 'src/bridge_text.dart';
export 'src/call_words.dart';
export 'src/changing_connector.dart';
export 'src/chat_connector.dart';
export 'src/connector.dart';
export 'src/conversation_resolver.dart';
export 'src/entry.dart';
export 'src/fail_reason.dart';
export 'src/first_contact.dart';
export 'src/group_check.dart' show fitsGroupName;
export 'src/message_words.dart';
export 'src/person_names.dart';
export 'src/profile_book.dart';
export 'src/profile_reader.dart' show ProfileException;
export 'src/reply_reader.dart' show ReplyReader;
export 'src/room_words.dart';
export 'src/safe_pattern.dart';
export 'src/sign_in.dart';
export 'src/telephone_number.dart';
export 'src/typed_sign_outs.dart';
export 'src/user_id.dart' show partsOfUserId;
export 'src/web_page.dart'
    show
        WebCookie,
        WebFrame,
        WebPage,
        WebPlace,
        WebScripts,
        WebSource,
        WebValue;
