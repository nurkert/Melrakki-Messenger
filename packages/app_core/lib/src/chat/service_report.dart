// SPDX-License-Identifier: AGPL-3.0-or-later

/// What became of an own message at the service behind the chat.
enum ServiceAnswer {
  arrived,

  /// The bridge says itself that it tries once more. Never for long.
  trying,

  /// It may have arrived or not: nobody has answered in time.
  unsure,

  /// It is certainly not there.
  refused,
}

/// Why something did not get to a service. The app has a sentence of its own
/// for each, and one for what is not known.
enum ServiceFault {
  /// The bridge did not get the key for it.
  noKeys,

  /// The bridge does not trust the device that has sent it.
  untrustedDevice,
  tooLarge(helpsAgain: false),
  tooLong(helpsAgain: false),
  notSupported(helpsAgain: false),
  changeTooLate(helpsAgain: false),
  changedTooOften(helpsAgain: false),
  signedOut,
  notAllowed(helpsAgain: false),
  limited(neverLeft: false),
  unreachable(neverLeft: false),

  /// What was to be changed or deleted is not there either.
  notThere(helpsAgain: false);

  const ServiceFault({this.neverLeft = true, this.helpsAgain = true});

  /// Whether nothing can have got to the service. Only then it is certain that
  /// a second one stands there alone.
  final bool neverLeft;

  /// Whether the same can go through later.
  final bool helpsAgain;
}

/// What the bridge of a chat says about an own message, or about a change of it.
///
/// Such words are not encrypted: the server could invent them. So this is only
/// for a sign and a sentence. Nothing is sent, deleted or called safe by it.
final class ServiceReport {
  const ServiceReport(this.answer, {this.fault, this.words});

  final ServiceAnswer answer;

  /// Null if it is not known, and with [ServiceAnswer.arrived].
  final ServiceFault? fault;

  /// How the bridge puts it, as plain text. Only for "Technical".
  final String? words;

  /// Whether it did not arrive, as far as anybody knows.
  bool get isFailure =>
      answer == ServiceAnswer.unsure || answer == ServiceAnswer.refused;

  /// Whether sending the same once more can help.
  bool get helpsAgain => isFailure && (fault?.helpsAgain ?? true);

  @override
  bool operator ==(Object other) =>
      other is ServiceReport &&
      other.answer == answer &&
      other.fault == fault &&
      other.words == words;

  @override
  int get hashCode => Object.hash(answer, fault, words);
}
