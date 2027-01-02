// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart';

import 'content_limits.dart';
import 'file_names.dart';
import 'mail_head.dart';

/// These may be there once at most (RFC 5322, section 3.6). `From` has a
/// warning of its own.
const _once = {
  'date', 'sender', 'reply-to', 'to', 'cc', 'bcc', 'message-id', //
  'in-reply-to', 'references', 'subject', 'mime-version',
};

/// Reads the headers of [raw] that [structure] has found. Letters without an
/// encoding that are no UTF-8 are read in [charset], that of the text.
MailHead readHead(Uint8List raw, NativeStructure structure, String charset) =>
    _HeadReader(raw, structure, charset).read();

final class _HeadReader {
  _HeadReader(this._raw, this._structure, this._charset) {
    for (final header in _headers) {
      (_byName[header.name.toLowerCase()] ??= []).add(header);
    }
  }

  final Uint8List _raw;
  final NativeStructure _structure;
  final String _charset;
  late final List<MailHeader> _headers = [
    for (final header in _structure.headers)
      MailHeader(header.name, header.start, header.valueStart, header.end),
  ];
  final _byName = <String, List<MailHeader>>{};
  final _warnings = <MailWarning>{};

  MailHead read() {
    final from = _people('from');
    final to = _people('to');
    final cc = _people('cc');
    final sender = _sender(from.people, from.count);
    final list = _list([...to.people, ...cc.people]);
    final unsubscribe = _unsubscribe();
    if (_structure.headerCount > _headers.length) {
      _warnings.add(MailWarning.moreInHead);
    }
    if (_once.any((name) => _of(name).length > 1)) {
      _warnings.add(MailWarning.repeatedHeader);
    }
    final subject = _text('subject');
    if (hidesSomething(subject)) _warnings.add(MailWarning.hiddenCharacters);
    return MailHead(
      headers: _headers,
      headerCount: _structure.headerCount,
      from: from.people,
      sender: sender,
      author: sender ?? _author(from.people),
      sentBy: _people('sender').people,
      replyTo: _people('reply-to').people,
      to: to.people,
      cc: cc.people,
      bcc: _people('bcc').people,
      peopleCount: to.count + cc.count,
      subject: cleanName(subject, longest: 1000),
      date: _first('date')?.date(),
      messageId: _ids('message-id').firstOrNull,
      inReplyTo: _ids('in-reply-to'),
      references: _ids('references'),
      list: list,
      unsubscribe: unsubscribe,
      isMachineMade: _isMachineMade(
        hasList: list != null || unsubscribe != null,
      ),
      warnings: _warnings,
    );
  }

  List<MailHeader> _of(String name) => _byName[name] ?? const [];

  MailField _field(MailHeader header, [int longest = ContentLimits.field]) {
    final value = header.valueIn(_raw);
    return MailField(
      value.length > longest ? Uint8List.sublistView(value, 0, longest) : value,
      charset: _charset,
    );
  }

  /// The topmost one, as most programs do.
  MailField? _first(String name) => switch (_of(name)) {
    [final header, ...] => _field(header),
    _ => null,
  };

  String _text(String name) => _first(name)?.text() ?? '';

  ({int count, List<MailPerson> people}) _people(String name) {
    final people = <MailPerson>[];
    var count = 0;
    for (final header in _of(name)) {
      final list = _field(
        header,
        ContentLimits.peopleField,
      ).addresses(most: ContentLimits.people - people.length);
      count += list.count;
      if (header.valueIn(_raw).length > ContentLimits.peopleField) count++;
      for (final (:name, :address) in list.people) {
        // What is left of a comment behind a group.
        if (name == null && address == null) {
          count--;
          continue;
        }
        people.add(personOf(name ?? '', address ?? ''));
      }
    }
    if (count > people.length) _warnings.add(MailWarning.moreInHead);
    return (count: count, people: people);
  }

  MailPerson? _sender(List<MailPerson> people, int count) {
    final fields = _of('from');
    if (people.isEmpty) {
      _warnings.add(MailWarning.noFrom);
      return null;
    }
    if (fields.length > 1) _warnings.add(MailWarning.severalFrom);
    if (count > 1) _warnings.add(MailWarning.severalAuthors);
    final read = {for (final person in people) person.address};
    if (people.any((person) => !person.isValid) ||
        _hasOddName() ||
        fields.any((field) => !_isPlain(field, read))) {
      _warnings.add(MailWarning.brokenFrom);
    }
    if (people.any(_namesAnother)) _warnings.add(MailWarning.addressInName);
    if (fields.any((field) => hidesSomething(_field(field).text()))) {
      _warnings.add(MailWarning.hiddenCharacters);
    }
    const unclear = {
      MailWarning.severalFrom,
      MailWarning.severalAuthors,
      MailWarning.brokenFrom,
    };
    return _warnings.any(unclear.contains) ? null : people.single;
  }

  bool _isMachineMade({required bool hasList}) {
    final submitted = _text('auto-submitted').trim().toLowerCase();
    // That of somebody who is away is from a person, whatever else it says.
    if (submitted.startsWith('auto-replied')) return false;
    return hasList ||
        submitted.startsWith('auto-generated') ||
        _bulk.hasMatch(_text('precedence')) ||
        _byName.keys.any(_ofPrograms.contains) ||
        // Where what cannot be delivered goes, to be counted there.
        _bounces.hasMatch(_text('return-path'));
  }

  /// The only address in the `From` that is there, however oddly it is written.
  /// What stands in quotes, in a comment or in front of the brackets is never
  /// taken for the address, but where it could be a second one there is none.
  MailPerson? _author(List<MailPerson> people) {
    final fields = _of('from');
    final odd = _structure.headers.where(
      (header) =>
          header.name.toLowerCase().replaceAll(_notLetter, '') == 'from',
    );
    // Some programs would show another one.
    if (fields.isEmpty || odd.length != fields.length) return null;
    MailPerson? result;
    for (final field in fields) {
      final person = _authorIn(field);
      if (person == null) return null;
      if (result != null && result.identity != person.identity) return null;
      result ??= person;
    }
    // What the parser of mails has found has to agree.
    return people.every(
          (one) => !one.isValid || one.identity == result!.identity,
        )
        ? result
        : null;
  }

  MailPerson? _authorIn(MailHeader field) {
    final value = field.valueIn(_raw);
    if (value.length > ContentLimits.peopleField) return null;
    final written = utf8.decode(value, allowMalformed: true);
    // One blank says as much as many, and the patterns below would try each
    // way to share them out.
    final bare = (_withoutQuotes(written) ?? written.replaceAll('"', ''))
        .replaceAll(_blanks, ' ');
    if (bare.contains('<') || bare.contains('>')) {
      final match = _lastInBrackets.firstMatch(bare);
      if (match == null) return null;
      // Two people, of whom one has no brackets.
      final before = match[1]!;
      if (before.contains(_separator) && before.contains(_atSign)) return null;
      final person = personOf(_nameBefore(field), match[2]!);
      return person.isValid ? person : null;
    }
    final alone = _alone.firstMatch(bare);
    if (alone == null) return null;
    final person = personOf('', alone[1]!);
    return person.isValid ? person : null;
  }

  /// What stands in front of the brackets, as people read it.
  String _nameBefore(MailHeader field) {
    final text = _field(field, ContentLimits.peopleField).text();
    final end = text.lastIndexOf('<');
    final name = text.substring(0, max(0, end)).trim();
    final quoted = _quoted.firstMatch(name);
    return quoted == null
        ? name
        : quoted[1]!.replaceAllMapped(_escaped, (match) => match[1]!);
  }

  /// Whether a `From` stands behind blanks, or its name is not only that: some
  /// programs see it, others do not.
  bool _hasOddName() => _structure.headers.any(
    (header) => header.name.toLowerCase() == 'from'
        ? header.valueStart - header.start != 'From:'.length ||
              header.start > 0 && _raw[header.start - 1] != 0x0A
        : header.name.toLowerCase().replaceAll(_notLetter, '') == 'from',
  );

  static bool _namesAnother(MailPerson person) =>
      _addressLike
          .allMatches(person.name)
          .any(
            (match) => match[0]!.toLowerCase() != person.address.toLowerCase(),
          ) ||
      // Anything can stand in quotes before the @.
      _addressLike.hasMatch(
        person.address.substring(0, max(0, person.address.lastIndexOf('@'))),
      ) ||
      // "Anna @ Hut" is a name, but "anna@ example.org" is made to be read as an
      // address, unless it is the domain that the mail comes from.
      _looseAddress.allMatches(person.name).any((match) {
        final domain = MailDomain.of(match[1]!);
        return domain.registrable != null &&
            domain.registrable != person.domain.registrable;
      });

  /// Whether [field] is written as programs write it: names and addresses in
  /// brackets, or addresses alone. Everything else is read differently by
  /// somebody, such as two pairs of brackets, or an address within a comment.
  bool _isPlain(MailHeader field, Set<String> read) {
    final value = field.valueIn(_raw);
    if (value.length > ContentLimits.peopleField) return false;
    final written = utf8.decode(value, allowMalformed: true);
    final bare = _withoutQuotes(written);
    if (bare == null) return false;
    return bare.split(',').every((one) {
      final match = _mailbox.firstMatch(one.trim());
      return match != null && read.contains(match[1] ?? match[2]);
    });
  }

  List<String> _ids(String name) {
    final ids = <String>[];
    for (final header in _of(name)) {
      ids.addAll(_field(header).ids(most: 10000).ids);
      if (ids.length > 10000) break;
    }
    ids.removeWhere(
      (id) => id.isEmpty || id.length > 998 || _notInIds.hasMatch(id),
    );
    const most = ContentLimits.references;
    return ids.length <= most
        ? ids
        : [ids.first, ...ids.skip(ids.length - most + 1)];
  }

  MailList? _list(List<MailPerson> received) {
    final written = _text('list-id');
    final match = _inBrackets.allMatches(written).lastOrNull;
    final id = (match?[1] ?? written).trim().toLowerCase();
    if (id.isEmpty || id.length > 255 || _notInIds.hasMatch(id)) return null;
    final name = match == null ? '' : written.substring(0, match.start);
    final post = _post();
    return MailList(
      id,
      cleanName(name.replaceAll('"', '')),
      post: post,
      // One that has no `List-Post` is at least written to.
      isForMany:
          post != null ||
          received.any(
            (one) =>
                one.isValid &&
                one.address.toLowerCase().replaceFirst('@', '.') == id,
          ),
    );
  }

  /// `List-Post` with one address, not the `NO` of a list to which nobody writes.
  MailPerson? _post() {
    final written = _inBrackets.firstMatch(_text('list-post'))?[1]?.trim();
    if (written == null || written.length > 1000) return null;
    final uri = Uri.tryParse(written);
    if (uri == null || !uri.isScheme('mailto')) return null;
    try {
      final person = personOf('', Uri.decodeComponent(uri.path));
      return person.isValid ? person : null;
    } on ArgumentError {
      // A percent sign that stands for nothing.
      return null;
    } on FormatException {
      // Bytes that are no letters.
      return null;
    }
  }

  Unsubscribe? _unsubscribe() {
    final web = <Uri>[];
    final mail = <Uri>[];
    final fields = _of('list-unsubscribe');
    final places = _inBrackets.allMatches(_text('list-unsubscribe'));
    for (final place in places.take(ContentLimits.unsubscribe)) {
      final uri = Uri.tryParse(place[1]!.replaceAll(RegExp(r'\s'), ''));
      if (uri == null || hidesSomething(place[1]!)) continue;
      if (uri.isScheme('https') &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty) {
        web.add(uri);
      } else if (uri.isScheme('mailto') && uri.path.isNotEmpty) {
        mail.add(uri);
      }
    }
    if (web.isEmpty && mail.isEmpty) return null;
    final post = _of('list-unsubscribe-post');
    return Unsubscribe(
      web: web,
      mail: mail,
      isOneClick:
          web.length == 1 &&
          fields.length == 1 &&
          post.length == 1 &&
          _field(post.single).text().trim().toLowerCase() ==
              'list-unsubscribe=one-click',
    );
  }
}

final _notLetter = RegExp('[^a-z]');
final _blanks = RegExp(r'\s+');
final _atSign = RegExp('[@\uFF20\uFE6B]');
final _separator = RegExp('[,;:]');

/// Whatever it says, as long as it is no second address.
const _anyComment = '\\([^()<>@\uFF20\uFE6B]*\\)';

/// One pair of brackets at the end, with nothing but a comment or a separator
/// behind it.
final _lastInBrackets = RegExp(
  '^([^<>]*)<\\s*([^<>\\s]+)\\s*>\\s*(?:$_anyComment)?\\s*[,;]?\\s*\$',
);

/// An address by itself, in a group of one or with a comment.
final _alone = RegExp(
  '^\\s*(?:[^<>@:;,"]*:)?\\s*([^\\s<>(),:;]+)(?:\\s*$_anyComment)?\\s*[,;]?\\s*\$',
);
final _bulk = RegExp(r'^\s*(bulk|list|junk)\s*$', caseSensitive: false);

/// Only programs that send to many write these.
const _ofPrograms = {
  'feedback-id', 'list-unsubscribe', 'list-unsubscribe-post', 'list-help', //
  'x-campaign', 'x-campaignid', 'x-csa-complaints', 'x-mailgun-sid',
  'x-mandrill-user', 'x-mc-user', 'x-sg-eid', 'x-ses-outgoing',
};
final _bounces = RegExp(
  r'^\s*<\s*>|[<+._-]?\bbounces?\b|<msprvs1=|<bounce',
  caseSensitive: false,
);
final _quoted = RegExp(r'^"((?:[^"\\]|\\.)*)"$');
final _escaped = RegExp(r'\\(.)');

/// Also with the wide and the small copy of its sign.
final _addressLike = RegExp(
  '[^\\s<>()"\',;:]+[@\uFF20\uFE6B][^\\s<>()"\',;:]+',
);
final _looseAddress = RegExp(
  '[^\\s<>()"\',;:]\\s*[@\uFF20\uFE6B]\\s*([^\\s<>()"\',;:@]+\\.[^\\s<>()"\',;:@.]{2,})',
);
final _inBrackets = RegExp('<([^<>]*)>');
final _notInIds = RegExp('[\\s\\u0000-\\u001F\\u007F-\\u009F<>]');
const _address = r'((?:"[^"]*"@)?[^\s<>():;"]+)';

/// The name can also stand behind an address in a comment, as it was usual once.
const _comment = '\\([^()<>@\uFF20\uFE6B,:;"\\\\]*\\)';
final _mailbox = RegExp(
  '^(?:[^<>@():;"]*<\\s*$_address\\s*>|$_address(?:\\s*$_comment)?)\$',
);

/// [written] with a letter for each quoted text in front of an address, or null
/// if a quote does not end.
String? _withoutQuotes(String written) {
  final result = StringBuffer();
  for (var at = 0; at < written.length; at++) {
    if (written[at] != '"') {
      result.write(written[at]);
      continue;
    }
    final start = at;
    for (at++; at < written.length && written[at] != '"'; at++) {
      if (written[at] == r'\') at++;
    }
    if (at >= written.length) return null;
    // The part before the @ can be quoted, too. It belongs to the address.
    final isAddress = at + 1 < written.length && written[at + 1] == '@';
    result.write(isAddress ? written.substring(start, at + 1) : 'x');
  }
  return result.toString();
}

/// Somebody with a name and an address as they were read from a mail.
MailPerson personOf(String name, String address) {
  final written = address.trim();
  final at = written.lastIndexOf('@');
  final local = at < 0 ? '' : written.substring(0, at);
  final domain = at < 0
      ? const MailDomain()
      : MailDomain.of(written.substring(at + 1));
  final isValid =
      domain.ascii != null &&
      written.length <= 320 &&
      _local.hasMatch(local) &&
      !hidesSomething(written);
  return MailPerson(
    name: cleanName(name),
    // What is no address is only ever shown.
    address: isValid ? written : cleanName(written, longest: 320),
    isValid: isValid,
    domain: domain,
  );
}

/// Before the @ (RFC 5321 and 6531): words with dots, or a quoted text. Not only
/// the 64 letters that the standard allows: "Hide My Email" makes a longer part
/// out of a whole address, and such mails do arrive.
final _local = RegExp(
  r'^(?:[^\s\u0000-\u001F\u007F-\u009F"(),:;<>@[\\\]]+'
  r'|"(?:[^"\\\u0000-\u001F\u007F-\u009F]|\\[ -~]){0,62}")$',
);
