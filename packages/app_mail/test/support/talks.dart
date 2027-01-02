// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';

import 'invented.dart';

/// The headers of a mail as a server has them, for tests in which it matters who
/// answers whom. It is read as every mail is, so nothing here can differ from
/// what the app sees.
final class Letter {
  const Letter({
    this.from = 'Bob <bob@example.net>',
    this.to = 'anna@example.org',
    this.cc,
    this.replyTo,
    this.id,
    this.answers = const [],
    this.references = const [],
    this.list,
    this.post,
    this.unsubscribe,
    this.isNewsletter = false,
    this.subject = 'Invented',
    this.written,
  });

  final String? from;
  final String? to;
  final String? cc;
  final String? replyTo;
  final String? id;

  /// `In-Reply-To`.
  final List<String> answers;
  final List<String> references;
  final String? list;
  final String? post;
  final String? unsubscribe;

  /// A [list] to which nobody can write. All others get a `List-Post`.
  final bool isNewsletter;
  final String subject;
  final String? written;

  static String _ids(List<String> ids) =>
      ids.map((id) => '<$id>').join('\r\n ');

  /// [delivery] is the number that the server gives each mail that it takes.
  /// Mails with a higher one came later.
  NewMail toMail(int delivery, {DateTime? received}) {
    final raw = utf8.encode(
      [
        'Received: from mail.example.net by mx.example.org id $delivery',
        if (from != null) 'From: $from',
        if (to != null) 'To: $to',
        if (cc != null) 'Cc: $cc',
        if (replyTo != null) 'Reply-To: $replyTo',
        if (id != null) 'Message-ID: <$id>',
        if (answers.isNotEmpty) 'In-Reply-To: ${_ids(answers)}',
        if (references.isNotEmpty) 'References: ${_ids(references)}',
        if (list != null) 'List-Id: $list',
        if (post != null || list != null && !isNewsletter)
          'List-Post: ${post ?? '<mailto:all@lists.example>'}',
        if (unsubscribe != null) 'List-Unsubscribe: $unsubscribe',
        'Date: ${written ?? 'Tue, 01 Dec 2026 10:00:00 +0000'}',
        'Subject: $subject',
        '',
        '',
      ].join('\r\n'),
    );
    return readHeadOnly(raw)!.toNewMail(
      head: raw,
      size: raw.length + 100,
      received: received ?? start.add(Duration(minutes: delivery)),
    );
  }
}

/// All pages of the list.
Future<List<MailConversation>> conversationsOf(
  MailBox box, {
  int limit = 50,
}) async {
  final result = <MailConversation>[];
  ConversationCursor? after;
  do {
    final page = await box.conversations.page(after: after, limit: limit);
    result.addAll(page.conversations);
    after = page.next;
  } while (after != null);
  return result;
}

Future<List<MailLane>> lanesOf(MailBox box, int id, {int limit = 50}) async {
  final result = <MailLane>[];
  ConversationCursor? after;
  do {
    final page = await box.conversations.lanes(id, after: after, limit: limit);
    result.addAll(page.lanes);
    after = page.next;
  } while (after != null);
  return result;
}

/// All pages of a conversation, back from the newest mail.
Future<List<FiledMail>> filedIn(
  MailBox box,
  int id, {
  int? lane,
  int limit = 50,
}) async {
  final result = <FiledMail>[];
  FiledPage page;
  do {
    page = await box.conversations.mails(
      id,
      lane: lane,
      older: result.lastOrNull?.cursor,
      limit: limit,
    );
    result.addAll(page.mails);
  } while (page.hasOlder);
  return result;
}

/// What stands where, by the subjects: for each conversation its lanes, each
/// with its mails from the oldest on.
Future<Map<String, List<String>>> talksOf(MailBox box) async => {
  for (final one in await conversationsOf(box))
    '${one.kind.name} ${one.key}'.trim(): [
      for (final lane in await lanesOf(box, one.id))
        [
          for (final filed in (await filedIn(
            box,
            one.id,
            lane: lane.id,
          )).reversed)
            filed.mail.subject,
        ].join(' '),
    ]..sort(),
};
