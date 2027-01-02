// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:meta/meta.dart';

import '../content/body_reader.dart' show readHeadOnly;
import '../content/run_apart.dart';
import '../setup/known_providers.dart';
import '../store/mail_values.dart';
import '../talks/filing_rules.dart';
import 'provider_word.dart';
import 'sender_limits.dart';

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

/// Whether the [name] of a server belongs to the owner of [host], or is one that
/// this provider uses as far as the app knows.
bool isOfProvider(String name, String host) {
  final owner = ownerOf('x@$name');
  if (owner == null) return false;
  if (owner == ownerOf('x@$host')) return true;
  final provider = KnownProvider.ofServer(host);
  return provider != null &&
      (provider.domains.contains(owner) ||
          identical(KnownProvider.ofReceiver(name), provider));
}

/// How one mail was marked.
typedef _Sighting = ({
  String? server,

  /// It says something by which a sender can be confirmed.
  bool isOfUse,
  int above,
  bool isTwice,
  String? owner,
});

/// Mails that are needed before anything is proposed, and of how many owners of
/// domains.
const fewestMails = 10, _owners = 5;

/// What the user can be asked about, from the header blocks of the newest mails
/// of the account. [host] is the server from which its mails are read.
///
/// The one server that is proposed marks nine of ten mails, and in none of them
/// its name stands twice. A server that leaves out some mails, or that keeps
/// what a sender has written under its name, would confirm forged ones. In half
/// of them at least it says something by which a sender can be confirmed:
/// otherwise the question would be for nothing.
///
/// The answer always comes. If it takes too long it is null, as if there were
/// nothing to ask: anybody can write what is read here.
Future<ServerProposal?> proposeServer(
  List<Uint8List> heads,
  String host, {
  @visibleForTesting Duration limit = SenderLimits.time,
}) async {
  final all = BytesBuilder(copy: false);
  heads.forEach(all.add);
  final work = _seek([for (final head in heads) head.length], host);
  return (await runApart(all.takeBytes(), work, limit)).answer?.$1;
}

/// Made here, so that nothing else goes to the other isolate with it.
(ServerProposal?,) Function(Uint8List) _seek(List<int> sizes, String host) =>
    (all) {
      final seen = <_Sighting>[];
      var at = 0;
      for (final size in sizes) {
        final one = _look(Uint8List.sublistView(all, at, at += size));
        if (one != null) seen.add(one);
      }
      return (_choose(seen, host),);
    };

/// The user reads the name in a question, so it has no words of its own.
final _name = RegExp(r'^[a-z0-9_]([a-z0-9._-]*[a-z0-9])?$');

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
    server: switch (first?.server) {
      final name? when name.length <= 255 && _name.hasMatch(name) => name,
      _ => null,
    },
    isOfUse:
        first != null &&
        first.results.any((one) => {'dkim', 'dmarc'}.contains(one.method)),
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
    if (all.length < fewestMails || all.length * 10 < seen.length * 9) continue;
    if (all.any((one) => one.isTwice)) continue;
    if (all.where((one) => one.isOfUse).length * 2 < all.length) continue;
    // The highest place at which it stands in mails of several senders. A forged
    // one can only stand lower.
    final places = {for (final one in all) one.above}.toList()..sort();
    for (final above in places) {
      final owners = {
        for (final one in all)
          if (one.above <= above) ?one.owner,
      };
      if (owners.length < _owners) continue;
      return ServerProposal(
        server: TrustedServer(name, receivedAbove: above),
        isOfProvider: isOfProvider(name, host),
        seen: all.length,
        mails: seen.length,
      );
    }
  }
  return null;
}
