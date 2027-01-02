// SPDX-License-Identifier: AGPL-3.0-or-later

/// Mail accounts, sync, parsing and sending.
library;

export 'src/content/content_limits.dart';
export 'src/content/mail_content.dart';
export 'src/content/mail_head.dart';
export 'src/content/mail_reader.dart' hide readApart;
export 'src/content/mail_source.dart';
export 'src/content/run_apart.dart' show runApart;
export 'src/content/stored_content.dart';
export 'src/desk/vault_mail_desk.dart' show VaultMailDesk;
export 'src/orders/data_reader.dart' show readOrders;
export 'src/orders/order_limits.dart';
export 'src/orders/order_subjects.dart' show PatternClassifier;
export 'src/sender/key_records.dart';
export 'src/sender/sender_check.dart';
export 'src/sender/sender_limits.dart';
export 'src/sender/server_proposals.dart' show ServerProposal;
export 'src/sending/forwarded.dart';
export 'src/sending/mail_writer.dart' show forwardSubject, partsAround;
export 'src/store/known_schemas.dart';
export 'src/store/mail_box.dart';
export 'src/store/mail_checks.dart';
export 'src/store/mail_entries.dart';
export 'src/store/mail_limits.dart' show MailLimits;
export 'src/store/mail_logos.dart';
export 'src/store/mail_news.dart' hide checkUid;
export 'src/store/mail_ports.dart' hide guarded;
export 'src/store/mail_store.dart';
export 'src/store/mail_values.dart';
export 'src/store/unsubscribed.dart';
export 'src/talks/conversation_values.dart';
export 'src/talks/filing_rules.dart' show ConversationKind;
export 'src/talks/hidden_senders.dart';
export 'src/talks/mail_conversations.dart';
export 'src/talks/sender_lanes.dart';
export 'src/talks/sender_names.dart' show realName, talkName;
export 'src/talks/telling_address.dart';
export 'src/talks/together.dart' show HandsBefore;
export 'src/view/mail_view.dart' hide saysTheSame, viewContent, viewWithoutHtml;
export 'src/view/quoted_end.dart' show wordsOfQuote;
export 'src/view/view_limits.dart' hide TooMuchHtml;
export 'src/web/logo_finder.dart' hide iconsOf;
export 'src/web/web_pictures.dart';
