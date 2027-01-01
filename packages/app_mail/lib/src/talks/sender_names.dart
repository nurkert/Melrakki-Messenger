// SPDX-License-Identifier: AGPL-3.0-or-later
import '../content/mail_head.dart' show MailDomain;
import 'hidden_senders.dart';

/// Words before the @ that name an office and no person, in English and German.
const _offices = {
  'account', 'accounts', 'admin', 'alert', 'alerts', 'anfrage', 'angebote', //
  'antwort', 'benachrichtigung', 'benachrichtigungen', 'bestellung',
  'bestellungen', 'billing', 'booking', 'bookings', 'buchhaltung', 'buchung',
  'care', 'community', 'confirm', 'confirmation', 'contact', 'customer',
  'customerservice', 'delivery', 'digest', 'donotreply', 'email', 'feedback',
  'hallo', 'hello', 'help', 'helpdesk', 'hilfe', 'info', 'information',
  'invoice', 'invoices', 'kontakt', 'konto', 'kundendienst', 'kundenservice',
  'login', 'mail', 'mailer', 'mailing', 'marketing', 'member', 'members',
  'message', 'messages', 'news', 'newsletter', 'noreply', 'notice',
  'notification', 'notifications', 'notify', 'offer', 'offers', 'office',
  'order', 'orders', 'password', 'payment', 'payments', 'post', 'privacy',
  'promo', 'promotions', 'rechnung', 'rechnungen', 'register', 'registration',
  'reminder', 'reply', 'sales', 'secure', 'security', 'service', 'services',
  'shipping', 'shop', 'sicherheit', 'social', 'store', 'support', 'team',
  'ticket', 'tickets', 'update', 'updates', 'verification', 'verify',
  'versand', 'vertrieb', 'welcome', 'willkommen',
};

/// These say something only beside another one, as in `do-not-reply`.
const _besides = {'auto', 'bitte', 'do', 'dont', 'no', 'not', 'please'};

/// What such an address is called by people who did not think of a name.
const _noNames = {
  'noreply', 'donotreply', 'dontreply', 'noreplyplease', 'nichtantworten', //
  'bittenichtantworten',
};

final _between = RegExp('[._+-]+');
final _numberAtEnd = RegExp(r'(?<=[a-z])\d{1,3}$');

/// Whether [local], the part before the @, names an office such as `no-reply`
/// or `support`, where nobody in particular writes. The name of the [house] may
/// stand beside it, as in `hut-news`. With anything else, such as the name of a
/// person or the number of a case, it does not.
bool isOffice(String local, String house) {
  final own = _lettersOf(_labelOf(house));
  var isOne = false;
  for (final word in local.toLowerCase().split(_between)) {
    if (_offices.contains(word.replaceFirst(_numberAtEnd, ''))) {
      isOne = true;
    } else if (!_besides.contains(word) && word != own) {
      return false;
    }
  }
  return isOne;
}

/// Whether nobody at [local] reads an answer, by its own words: `no-reply`, also
/// with something behind it. Some services give each mail an address of its own,
/// such as `no-reply-7f3a9c`.
bool isNobody(String local) {
  final words = local.toLowerCase().split(_between);
  return _noNames.contains(words.first) ||
      words.length > 1 && _noNames.contains(words.take(2).join()) ||
      words.length > 2 && _noNames.contains(words.take(3).join());
}

String _localOf(String address) =>
    hiddenSender(address)?.local ??
    address.substring(0, address.lastIndexOf('@').clamp(0, address.length));

/// A domain in the letters that people see.
String _readable(String domain) => MailDomain.of(domain).unicode ?? domain;

/// The part of the domain of a house that its owner has chosen.
String _labelOf(String house) => _readable(house).split('.').first;

final _unseen = RegExp(
  '[\u00AD\u034F\u061C\u115F\u1160\u17B4\u17B5\u180B-\u180F\u200B-\u200F'
  '\u202A-\u202E\u2060-\u206F\u2800\u3164\uFE00-\uFE0F\uFEFF\uFFA0]',
);
final _blanks = RegExp(r'\s+');
final _noLetters = RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _digit = RegExp('[0-9]');

/// Also cut off, as some relays do.
final _address = RegExp('\\S[@\uFF20\uFE6B]\\S+\\.\\S|^\\S*_at_\\S*\$');

/// [name] without what makes no difference to a reader: capitals, the number of
/// blanks, and characters that nobody sees. Letters that only look alike stay
/// different.
String foldName(String name) =>
    name.replaceAll(_unseen, '').replaceAll(_blanks, ' ').trim().toLowerCase();

String _lettersOf(String name) => foldName(name).replaceAll(_noLetters, '');

/// [name] as one that can stand for somebody, or null: one that is or holds an
/// address, such as a relay puts there, one without any letter, and one that says
/// no more than `noreply`.
String? realName(String name) {
  var bare = name.trim();
  for (final quote in const ['"', "'"]) {
    if (bare.length > 1 && bare.startsWith(quote) && bare.endsWith(quote)) {
      bare = bare.substring(1, bare.length - 1).trim();
    }
  }
  return !_letter.hasMatch(bare) ||
          _address.hasMatch(bare) ||
          _noNames.contains(_lettersOf(bare))
      ? null
      : bare;
}

/// The same for the name of a list. Programs put numbers and random letters
/// there.
String? realListName(String name) {
  final bare = realName(name);
  if (bare == null || _letter.allMatches(bare).length < 2) return null;
  final isCode =
      !bare.contains(' ') &&
      bare.length >= 8 &&
      _digit.allMatches(bare).length >= 3;
  return isCode ? null : bare;
}

/// Stands for the name of the house itself, in whichever way it is written.
const houseCaller = '=';

/// By which name a sender calls itself, so that two can be compared. Null
/// without a name, and [houseCaller] if it is that of the owner of the domain:
/// "Hut-Hosting", "HutHosting" and "hut-hosting.org" from `hut-hosting.org`.
String? callerOf(String name, String address) {
  final real = realName(name);
  if (real == null) return null;
  final letters = _lettersOf(real);
  // Such as Hangul without letters, which nobody sees.
  if (letters.isEmpty) return null;
  final house = houseOf(address);
  return house != null &&
          (letters == _lettersOf(_labelOf(house)) ||
              letters == _lettersOf(_readable(house)))
      ? houseCaller
      : foldName(real);
}

/// What the mails of one address have in common with those of others that belong
/// into the same conversation, or null if it stands alone.
///
/// Several people of one company never share one. So an address joins only if all
/// its mails have one name, and if it is none of a person: either an office such
/// as `no-reply`, or one of which every mail was sent by a program or that nobody
/// reads, such as `no-reply-7f3a9c`. In the second case the name has to be that of the house or to hold it, because a platform
/// can write for each of its users from an address of his own.
///
/// [address] is the identity, [first] and [last] are the first and the last of
/// its [callerOf] in the order of the alphabet, and [own] the houses of the user,
/// where colleagues write.
String? bondOf(
  String address, {
  required String? first,
  required String? last,
  required bool isAllMachineMade,
  required Set<String> own,
}) {
  if (first != last) return null;
  final house = houseOf(address);
  if (house == null || own.contains(house)) return null;
  final local = _localOf(address);
  final label = _lettersOf(_labelOf(house));
  final isByOffice =
      isOffice(local, house) || label.isNotEmpty && _lettersOf(local) == label;
  final holdsHouse =
      first == houseCaller ||
      first != null && label.length > 2 && _lettersOf(first).contains(label);
  final isByNobody = isNobody(local);
  if (!isByOffice &&
      !(holdsHouse && (isAllMachineMade || isByNobody)) &&
      !(first == null && isByNobody)) {
    return null;
  }
  return '$house\n${first == houseCaller ? '' : first ?? ''}';
}

/// The name under which a conversation stands everywhere: in the list, above
/// it, in its circle, in a notice and for the search.
///
/// [chosen] is the name that the user has given. [names] are those that the
/// senders claim, in the order in which they count, and [address] is where the
/// newest mail is from. Without a real name an office is called by its domain,
/// and everybody else by the address. Of "Hide My Email" that is the one that it
/// stands for.
String talkName({
  String? chosen,
  Iterable<String> names = const [],
  required String address,
}) {
  if (chosen != null && chosen.trim().isNotEmpty) return chosen;
  for (final name in names) {
    if (realName(name) case final real?) return real;
  }
  final house = houseOf(address);
  final local = _localOf(address);
  if (house != null && (isOffice(local, house) || isNobody(local))) {
    return house;
  }
  final hidden = hiddenSender(address);
  return hidden == null ? address : '${hidden.local}@${hidden.domain}';
}
