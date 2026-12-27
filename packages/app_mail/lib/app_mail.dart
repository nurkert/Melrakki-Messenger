// SPDX-License-Identifier: AGPL-3.0-or-later

/// Mail accounts, sync, parsing and sending.
library;

export 'src/store/mail_box.dart';
export 'src/store/mail_entries.dart';
export 'src/store/mail_limits.dart' show MailLimits;
export 'src/store/mail_news.dart' hide checkUid;
export 'src/store/mail_ports.dart' hide guarded;
export 'src/store/mail_store.dart';
export 'src/store/mail_values.dart';
