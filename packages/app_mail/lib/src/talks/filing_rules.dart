// SPDX-License-Identifier: AGPL-3.0-or-later
import '../content/head_reader.dart';
import '../content/mail_head.dart' show MailDomain;
import 'personal_domains.g.dart';

/// Whom or what a conversation is with. The names are in the database.
enum ConversationKind {
  /// One address, however its domain and the capitals from A to Z are written.
  /// Whether two addresses are one person only the user can say.
  person,

  /// A mailing list, by its `List-Id`.
  list,

  /// The user wrote it and named nobody else.
  self,

  /// Mails of which nobody can say who wrote them: without one clear address,
  /// or with one that was shown to be false. Each stands alone.
  unclear,
}

/// To which conversation a mail belongs. [key] is an address or the ID of a
/// list, and empty for the two kinds of which there is only one.
typedef TalkPlace = ({ConversationKind kind, String key});

const selfPlace = (kind: ConversationKind.self, key: '');
const unclearPlace = (kind: ConversationKind.unclear, key: '');

/// How a mail stands to a Message-ID. The numbers are in the database.
abstract final class KnotKind {
  /// It is the ID of a mail that somebody else wrote.
  static const id = 0;

  /// It is the ID of a mail of the user.
  static const ownId = 1;

  /// A mail of the user names it.
  static const ownReference = 2;

  /// Any other mail names it. Also what stands in a mail that says it is from
  /// the user, but was found to be unconfirmed.
  static const other = 3;

  static const all = [id, ownId, ownReference, other];
}

/// How a mail is shown. The numbers are in the database.
abstract final class FiledState {
  static const shown = 0;

  /// Another copy of the same own mail is shown for it.
  static const copy = 1;

  /// Only in spam, trash or drafts.
  static const hidden = 2;
}

/// The identities behind addresses, each worked out once.
final class Identities {
  final _known = <String, String?>{};

  /// The same for every way to write the domain and the capitals from A to Z, or
  /// null if [address] is none. Dots, plus signs and the letters of other
  /// alphabets count: nobody but the server there knows what they mean. Only for
  /// comparing, one writes to an address as it was written.
  String? of(String address) =>
      _known[address] ??= switch (personOf('', address).identity) {
        null => null,
        final identity => identity.replaceAllMapped(
          _capitals,
          (match) => match[0]!.toLowerCase(),
        ),
      };

  static final _capitals = RegExp('[A-Z]');
}

/// The addresses of the user as they are compared.
Set<String> ownIn(Iterable<String> addresses) {
  final identities = Identities();
  return {for (final address in addresses) ?identities.of(address)};
}

/// The part of a domain that belongs to somebody, or null.
String? ownerOf(String address) => personOf('', address).domain.registrable;

/// Groups of things that belong together.
final class Groups {
  final _parents = <int>[];

  int add() {
    _parents.add(_parents.length);
    return _parents.length - 1;
  }

  /// The same number for all of one group: that of its first member.
  int of(int one) {
    var root = one;
    while (_parents[root] != root) {
      root = _parents[root];
    }
    var at = one;
    while (_parents[at] != root) {
      final next = _parents[at];
      _parents[at] = root;
      at = next;
    }
    return root;
  }

  void join(int a, int b) {
    final (first, second) = (of(a), of(b));
    if (first < second) {
      _parents[second] = first;
    } else {
      _parents[first] = second;
    }
  }
}

/// The same as [ownerOf], as networks write it and as people see it.
({String ascii, String unicode})? registrableOf(String address) {
  final ascii = ownerOf(address);
  if (ascii == null) return null;
  return (ascii: ascii, unicode: MailDomain.of(ascii).unicode ?? ascii);
}

final Set<String> _personal = personalDomainLines.trim().split('\n').toSet();

/// Whether addresses at [domain] belong to people who have nothing to do with
/// each other. Only a list, so it can miss one.
bool isPersonalDomain(String domain) => _personal.contains(domain);
