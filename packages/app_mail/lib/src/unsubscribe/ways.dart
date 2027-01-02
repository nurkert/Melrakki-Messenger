// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../content/file_names.dart' show hidesSomething;
import '../content/head_reader.dart' show personOf;
import '../content/mail_head.dart';
import '../sending/mail_writer.dart' show addressOnWire;
import '../web/open_web.dart' show isOpenName;

/// How much a sender may put into what the user sends or opens. What is longer
/// is refused and never cut: half a token would take nobody off a list.
abstract final class UnsubscribeLimits {
  static const address = 4000;
  static const subject = 500;
  static const text = 2000;
}

/// The ways that [written] names, the best first, and only those that could be
/// gone without harm to anybody. Whether the mail can be believed is another
/// question, see `Unsubscriber`.
List<UnsubscribeWay> waysIn(Unsubscribe? written) {
  if (written == null) return const [];
  final page = written.web.map(_openPage).nonNulls.firstOrNull;
  return [
    if (written.isOneClick && page != null) UnsubscribeByClick(page),
    ?written.mail.map(_mail).nonNulls.firstOrNull,
    if (page != null) UnsubscribeOnPage(page),
  ];
}

final _top = RegExp(r'\.(?:[a-z]{2,63}|xn--[a-z0-9-]+)$');

/// [address] with its host as networks write it, or null if it is not `https`
/// at a name that somebody owns. Numbers are none: behind them could be the
/// router of the user, and no sender of newsletters needs them.
Uri? _openPage(Uri address) {
  if (!address.isScheme('https') ||
      address.port != 443 ||
      address.userInfo.isNotEmpty ||
      '$address'.length > UnsubscribeLimits.address) {
    return null;
  }
  final domain = MailDomain.of(_decoded(address.host) ?? '');
  final host = domain.ascii;
  if (host == null ||
      domain.registrable == null ||
      !_top.hasMatch(host) ||
      !isOpenName(host)) {
    return null;
  }
  return address.replace(host: host).removeFragment();
}

/// Of a `mailto:` only the one address, the subject and the text count. What
/// else it asks for, such as copies or files, is as if it were not there.
UnsubscribeByMail? _mail(Uri written) {
  final address = _decoded(written.path);
  if (address == null ||
      !personOf('', address).isValid ||
      addressOnWire(address) == null) {
    return null;
  }
  final fields = <String, String>{};
  for (final field in written.query.split('&')) {
    final at = field.indexOf('=');
    if (at < 0) continue;
    final name = _decoded(field.substring(0, at))?.toLowerCase();
    if (name != 'subject' && name != 'body') continue;
    // A plus sign is one here (RFC 6068).
    final value = _decoded(field.substring(at + 1));
    // Programs differ in which one of two they take.
    if (value == null || fields.containsKey(name)) return null;
    fields[name!] = value.replaceAll('\r\n', '\n');
  }
  final subject = (fields['subject'] ?? '').trim();
  final text = (fields['body'] ?? '').trim();
  if (subject.length > UnsubscribeLimits.subject ||
      text.length > UnsubscribeLimits.text ||
      // A line end in a subject has only one use: another header behind it.
      _isOdd(subject) ||
      text.split('\n').any(_isOdd)) {
    return null;
  }
  return UnsubscribeByMail(
    address,
    subject: subject.isEmpty ? 'unsubscribe' : subject,
    text: text,
  );
}

final _control = RegExp('[\u0000-\u0008\u000A-\u001F\u007F-\u009F]');

/// The user is to see what goes out in their name.
bool _isOdd(String line) => _control.hasMatch(line) || hidesSomething(line);

String? _decoded(String text) {
  try {
    return Uri.decodeComponent(text);
  } on ArgumentError {
    // A percent sign that stands for nothing.
    return null;
  } on FormatException {
    // Bytes that are no letters.
    return null;
  }
}
