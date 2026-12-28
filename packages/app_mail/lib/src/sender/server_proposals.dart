// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:isolate';
import 'dart:typed_data';

import '../content/body_reader.dart' show readHeadOnly;
import '../store/mail_values.dart';
import '../talks/filing_rules.dart';
import 'provider_word.dart';

/// A server that writes `Authentication-Results` into the mails of an account.
/// It is a question for the user and never trusted by itself: whoever sends many
/// mails can make a name look usual.
final class ServerProposal {
  const ServerProposal({
    required this.server,
    required this.isOfProvider,
    required this.seen,
    required this.mails,
  });

  /// With the place in which it was seen, to be stored if the user agrees.
  final TrustedServer server;

  /// Its name belongs to the same owner as the server of the account. If not,
  /// the question has to say so: large providers use several names.
  final bool isOfProvider;

  /// In how many of the last [mails] it was the topmost one.
  final int seen;
  final int mails;
}

/// How one mail was marked.
typedef _Sighting = ({String? server, int above, bool isTwice, String? owner});

/// Mails that are needed before anything is proposed, and of how many owners of
/// domains.
const _mails = 10, _owners = 5;

/// What the user can be asked about, from the header blocks of the newest mails
/// of the account. [host] is the server from which its mails are read.
///
/// The one server that is proposed marks nine of ten mails, and in none of them
/// its name stands twice. A server that leaves out some mails, or that keeps
/// what a sender has written under its name, would confirm forged ones.
Future<ServerProposal?> proposeServer(List<Uint8List> heads, String host) {
  final sent = TransferableTypedData.fromList(heads);
  final sizes = [for (final head in heads) head.length];
  return Isolate.run(() {
    final all = sent.materialize().asUint8List();
    final seen = <_Sighting>[];
    var at = 0;
    for (final size in sizes) {
      final one = _look(Uint8List.sublistView(all, at, at += size));
      if (one != null) seen.add(one);
    }
    return _choose(seen, host);
  });
}

_Sighting? _look(Uint8List raw) {
  final head = readHeadOnly(raw);
  if (head == null) return null;
  var above = 0;
  ProviderWord? first;
  var hasLooked = false, isTwice = false;
  for (final header in head.headers) {
    switch (header.name.trim().toLowerCase()) {
      case 'received':
        if (!hasLooked) above++;
      case 'authentication-results':
        final word = ProviderWord.read(header.valueIn(raw));
        if (!hasLooked) {
          first = word;
          hasLooked = true;
        } else if (word != null && word.server == first?.server) {
          isTwice = true;
        }
    }
  }
  return (
    server: first?.server,
    above: above,
    isTwice: isTwice,
    owner: switch (head.sender) {
      null => null,
      final sender => ownerOf(sender.address),
    },
  );
}

ServerProposal? _choose(List<_Sighting> seen, String host) {
  final names = <String, List<_Sighting>>{};
  for (final one in seen) {
    if (one.server case final server?) (names[server] ??= []).add(one);
  }
  for (final MapEntry(key: name, value: all) in names.entries) {
    if (all.length < _mails || all.length * 10 < seen.length * 9) continue;
    if (all.any((one) => one.isTwice)) continue;
    // The highest place at which it stands in mails of several senders. A forged
    // one can only stand lower.
    final places = {for (final one in all) one.above}.toList()..sort();
    for (final above in places) {
      final owners = {
        for (final one in all)
          if (one.above <= above) ?one.owner,
      };
      if (owners.length < _owners) continue;
      final provider = ownerOf('x@$host');
      return ServerProposal(
        server: TrustedServer(name, receivedAbove: above),
        isOfProvider: provider != null && ownerOf('x@$name') == provider,
        seen: all.length,
        mails: seen.length,
      );
    }
  }
  return null;
}
