// SPDX-License-Identifier: AGPL-3.0-or-later
import '../content/mail_head.dart' show MailDomain;
import 'company_names.dart';
import 'hidden_senders.dart';

/// Words before the @ that name an office and no person, in English and German.
const _offices = {
  'account',
  'accounts',
  'activity',
  'admin',
  'alert',
  'alerts',
  'anfrage',
  'angebote', //
  'antwort', 'benachrichtigung', 'benachrichtigungen', 'bestellung',
  'bestellungen', 'billing', 'booking', 'bookings', 'bot', 'buchhaltung',
  'buchung', 'calendar', 'comment', 'comments', 'customers', 'daemon', 'help',
  'care', 'community', 'confirm', 'confirmation', 'contact', 'customer',
  'customerservice', 'delivery', 'digest', 'donotreply', 'email', 'feedback',
  'hallo', 'hello', 'helpdesk', 'hilfe', 'info', 'information',
  'invitation',
  'invitations',
  'invite',
  'invites',
  'invoice',
  'invoices',
  'kontakt',
  'konto',
  'kundendienst',
  'kundenservice',
  'login', 'mail', 'mailer', 'mailing', 'marketing', 'member', 'members',
  'mention',
  'mentions',
  'message',
  'messages',
  'news',
  'newsletter',
  'noreply',
  'notice',
  'notification', 'notifications', 'notify', 'offer', 'offers', 'office',
  'order', 'orders', 'password', 'payment', 'payments', 'post', 'privacy',
  'promo', 'promotions', 'rechnung', 'rechnungen', 'register', 'registration',
  'reminder', 'reply', 'sales', 'secure', 'security', 'service', 'services',
  'share', 'shares', 'sharing', 'shipping', 'shop', 'sicherheit', 'social',
  'store', 'support', 'system', 'team',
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

/// These are also how people are called.
const _surnames = {'care', 'mail', 'post', 'shop', 'store', 'user'};

/// Whether an office stands at the beginning or the end of [local], whatever
/// else does, as in `news-berlin` or `reply+7f3a9c`. Enough to take it for an
/// address of programs, but not to call it after its domain.
bool namesOffice(String local) {
  final words = [
    for (final word in local.toLowerCase().split(_between))
      word.replaceFirst(_numberAtEnd, ''),
  ];
  return _offices.contains(words.first) ||
      _offices.contains(words.last) && !_surnames.contains(words.last);
}

/// Whether a part of [local] was made by chance or counts something: then it is
/// an address for one person or one case.
bool _isByChance(String local) => local
    .split(_between)
    .any(
      (word) =>
          _digit.allMatches(word).length >= 4 ||
          word.length >= 6 &&
              _digit.hasMatch(word.replaceFirst(_numberAtEnd, '')),
    );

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

/// Whether [name] says no more than which office it is, as "Info" or "Customer
/// Service". Every other house has one of each.
bool _isOfficeName(String name) {
  final words = foldName(name).split(_noLetters).where((w) => w.isNotEmpty);
  return words.every((w) => _offices.contains(w) || _besides.contains(w));
}

/// By which name a sender calls itself, so that two can be compared. Null
/// without a name or with that of an office, and [houseCaller] if it is that of
/// the owner of the domain: "Hut-Hosting", "HutHosting" and "hut-hosting.org"
/// from `hut-hosting.org`.
String? callerOf(String name, String address) {
  final real = realName(name);
  if (real == null) return null;
  final letters = _lettersOf(real);
  // Such as Hangul without letters, which nobody sees.
  if (letters.isEmpty) return null;
  final house = houseOf(address);
  if (house != null &&
      (letters == _lettersOf(_labelOf(house)) ||
          letters == _lettersOf(_readable(house)))) {
    return houseCaller;
  }
  return _isOfficeName(real) ? null : foldName(real);
}

/// What one mail says for [bondOf]: the [callerOf] of its sender, and whether
/// nothing in it says that a program has sent it.
typedef SaidByMail = ({String? caller, bool isPlain});

/// So many mails of an address, the oldest ones, say what it is.
const mailsForBond = 200;

/// What the mails of one address have in common with those of others that belong
/// into the same conversation, or null if it stands alone.
///
/// [oldest] are its first mails, in the order in which the server got them. What
/// they say is decided by the earliest ones that are enough: a mail that comes
/// later changes nothing any more, so nothing jumps to and fro. And it follows
/// only from which mails there are, not from the order in which this device has
/// got them.
///
/// An address is one of a program if it is called like an office, or once most of
/// its mails up to one of them say so. The programs of one house are one
/// conversation, with all products that have its name in theirs. With any other
/// name an address joins only those of the same house and name: platforms write
/// for many. For a person that is the only way too, so two people are one
/// only if they have one name at one company.
///
/// Each address has one name here. If it could join by each of several, somebody
/// who has used the name of his company once would bring all colleagues together.
///
/// [address] is the identity, and [own] are the houses of the user, where
/// colleagues write.
String? bondOf(
  String address,
  List<SaidByMail> oldest, {
  required Set<String> own,
}) {
  final house = houseOf(address);
  if (house == null || own.contains(house)) return null;
  final local = _localOf(address);
  final label = _lettersOf(_labelOf(house));

  final uses = <String, int>{};
  String? name;
  var isNamed = false, isMostlyMade = false;
  var made = 0;
  for (final (i, (:caller, :isPlain)) in oldest.indexed) {
    if (!isPlain) made++;
    if (made * 2 > i + 1) isMostlyMade = true;
    if (caller == null) continue;
    name ??= caller;
    final used = uses[caller] = (uses[caller] ?? 0) + 1;
    // The first one that was no exception.
    if (used == 2 && !isNamed) {
      name = caller;
      isNamed = true;
    }
  }

  final isStrictOffice =
      isOffice(local, house) ||
      isNobody(local) ||
      label.isNotEmpty && _lettersOf(local) == label;
  final isProgram = isStrictOffice || namesOffice(local) || isMostlyMade;
  String bond(String? name) =>
      '$house\n${name == null || name == houseCaller ? '' : name}';
  // One for each buyer or each case: two of them with the same first name are
  // two people.
  final isForOne = _isByChance(local) && !isMostlyMade;
  if (!isProgram) return name == null || isForOne ? null : bond(name);
  if (uses.keys.any((one) => _isOfHouse(one, label, isStrictOffice))) {
    return bond(null);
  }
  if (name == null) return isStrictOffice || isMostlyMade ? bond(null) : null;
  // The names of whoever has written something there.
  if (uses.length > 2) return bond(null);
  return isForOne ? null : bond(name);
}

/// Whether [caller] is the name of the house or of something that it makes.
/// "Lea via Example" from an address of her own is Lea.
bool _isOfHouse(String caller, String label, bool isOffice) {
  if (caller == houseCaller) return true;
  if (label.length < 3) {
    return label.isNotEmpty && caller.split(_noLetters).contains(label);
  }
  if (!_lettersOf(caller).contains(label)) return false;
  final through = _through.firstMatch(caller);
  return isOffice ||
      through == null ||
      !_lettersOf(through[1]!).startsWith(label);
}

final _through = RegExp(r'\S\s+(?:via|über|on|auf)\s+(.+)$');

/// By what the conversation with [address] could be taken for another one, see
/// `Together.alike`. [caller] and [bond] are its [callerOf] and [bondOf].
Set<String> likenessOf(
  String address, {
  required String? caller,
  required String? bond,
}) {
  final house = houseOf(address);
  final label = house == null ? '' : _lettersOf(_labelOf(house));
  // Also "Lantern Tea" and "Lantern Tea Ltd".
  final name = caller == null || caller == houseCaller
      ? ''
      : _lettersOf(shortCompanyName(caller));
  final isHouse = bond != null && bond.endsWith('\n');
  return {
    if (isHouse && label.length > 2) label,
    // A single word can be the first name of anybody.
    if (name.length > 2 && (isHouse || caller!.contains(' '))) name,
  };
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
    if (realName(name) case final real?) return shortCompanyName(real);
  }
  final house = houseOf(address);
  final local = _localOf(address);
  if (house != null && (isOffice(local, house) || isNobody(local))) {
    return house;
  }
  final hidden = hiddenSender(address);
  return hidden == null ? address : '${hidden.local}@${hidden.domain}';
}
