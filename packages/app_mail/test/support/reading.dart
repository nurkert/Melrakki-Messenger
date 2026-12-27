// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

/// Lines without CR get one. A mail with other bytes is built by hand.
Uint8List mailOf(String text) => utf8.encode(text.replaceAll('\n', '\r\n'));

MailContent contentOf(String text) => contentOfBytes(mailOf(text));

MailContent contentOfBytes(Uint8List raw) {
  final read = readContent(raw);
  if (read is SourceOnly) fail('only the source: ${read.reason.name}');
  return read as MailContent;
}

SourceOnly sourceOf(String text) => readContent(mailOf(text)) as SourceOnly;

String htmlOf(MailContent content) => [
  for (final part in content.body)
    if (part is HtmlPart) part.html,
].join('\n');

String textOf(MailContent content) => [
  for (final part in content.body)
    if (part is TextPart) part.text,
].join('\n');

/// Text and HTML, without what the markup would make of it.
String shownWords(MailContent content) =>
    '${textOf(content)}\n${htmlOf(content).replaceAll(RegExp('<[^>]*>'), '')}'
        .replaceAll(RegExp('^>[> ]*', multiLine: true), '');

/// What a mark covers.
List<(TextMarkKind, String)> marked(TextPart part) => [
  for (final mark in part.marks)
    (mark.kind, part.text.substring(mark.start, mark.end)),
];
