// SPDX-License-Identifier: AGPL-3.0-or-later

/// Reads mails with established Rust libraries: mail-parser for the structure
/// and the headers, encoding_rs for character sets, idna and psl for domains.
///
/// Every call works until it is done, so call it on an isolate of its own. If that
/// one may be ended meanwhile, it needs a [NativeRoom].
library;

export 'src/key_records.dart'
    hide mostTxtRecords, readRecordData, readRecords, readServer;
export 'src/looks.dart';
export 'src/mail_domain.dart';
export 'src/mail_field.dart';
export 'src/native_mail.dart';
export 'src/questions.dart' show NativeRefusal, NativeRoom, RefusalKind;
