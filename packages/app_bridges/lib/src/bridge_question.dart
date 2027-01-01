// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' show FoundService, ServiceDoubt;

import 'bridge_search.dart';
import 'bridge_sources.dart';
import 'room_words.dart';
import 'user_id.dart';

/// Decides about which of the bots that were found the user is asked, and
/// which may be chosen for them in advance.
///
/// The question is one for all bridges, so whatever is chosen here gets the
/// same yes as all others. That needs three things together: the bot itself has
/// marked rooms on the user's own server, its name is kept for it by the server
/// or is exactly the usual one of such a bot, and nothing at all speaks against
/// it. Everything else is a question of its own.
abstract final class BridgeQuestion {
  /// Those of [found] about which the user can be asked: they have made chats
  /// here, and the user has not said yes to them.
  static List<BridgeCandidate> among(Iterable<BridgeCandidate> found) => [
    for (final one in found)
      if (one.confirmed == null &&
          one.evidence.contains(Evidence.markedRoom) &&
          _isHere(one))
        one,
  ];

  /// Those of [found] that have made no chat here, so that only their names
  /// speak for them. Never chosen in advance, whatever the server says: each
  /// needs a yes of its own.
  static List<BridgeCandidate> byName(Iterable<BridgeCandidate> found) => [
    for (final one in found)
      if (one.confirmed == null &&
          !one.evidence.contains(Evidence.markedRoom) &&
          _isHere(one))
        one,
  ];

  /// Whether [one] has a name that such bots usually have, on any server.
  static bool _hasUsualName(BridgeCandidate one) =>
      !one.isAdded &&
      (one.profile?.signs.bots.contains(partsOfUserId(one.bot)?.name) ?? false);

  static bool _isHere(BridgeCandidate one) =>
      partsOfUserId(one.bot)?.server == partsOfUserId(one.account)?.server;

  /// The bots on the server of [account] that have written one of [marks]
  /// themselves, without asking anybody.
  static Set<String> botsIn(Iterable<BridgeMark> marks, String account) {
    final server = partsOfUserId(account)?.server;
    return {
      for (final mark in marks)
        if (mark.sender == mark.bot &&
            mark.bot != account &&
            partsOfUserId(mark.bot)?.server == server)
          mark.bot,
    };
  }

  /// All that speaks against choosing [one] in advance.
  static Set<ServiceDoubt> doubtsOf(BridgeCandidate one) => {
    if (one.isAdded || !one.isKnownService) ServiceDoubt.unknownService,
    if (!one.evidence.contains(Evidence.markedRoom)) ServiceDoubt.noChats,
    // A server keeps names for the people of a service too, so without a chat
    // that alone does not make it a bot.
    if (!_hasUsualName(one) &&
        (!one.isStrong || !one.evidence.contains(Evidence.markedRoom)))
      ServiceDoubt.unusualName,
    // The server has to have said it, or that it answers no such question. It
    // cannot say anything about a name on another one.
    if (_isHere(one) &&
        !one.isStrong &&
        one.nameState != NameState.refused &&
        one.nameState != NameState.ordinary)
      ServiceDoubt.notChecked,
    if (one.nameState == NameState.refused &&
        !one.evidence.contains(Evidence.markedRoom))
      ServiceDoubt.notSaid,
    for (final warning in one.warnings) doubtFor(warning),
  };

  /// What [warning] is called where the user reads it.
  static ServiceDoubt doubtFor(CandidateWarning warning) => switch (warning) {
    CandidateWarning.ordinaryAccount => ServiceDoubt.ordinaryAccount,
    CandidateWarning.severalForService => ServiceDoubt.several,
    CandidateWarning.otherService => ServiceDoubt.otherService,
    CandidateWarning.identityChanged => ServiceDoubt.otherIdentity,
    CandidateWarning.otherServer => ServiceDoubt.otherServer,
    CandidateWarning.notFound => ServiceDoubt.unusualName,
  };

  /// How [one] is shown to the user.
  static FoundService describe(BridgeCandidate one) => FoundService(
    id: '${one.bot} ${one.service.value}',
    service: one.service.value,
    name: one.serviceName.value,
    bot: one.bot,
    isReserved: one.isStrong,
    isUsual: one.isUsual,
    isTyped: one.evidence.contains(Evidence.typedByUser),
    doubts: doubtsOf(one),
    otherNames: one.otherNames,
    chats: switch (one.use) {
      BridgeUse(:final chats) when chats > 0 => chats,
      _ => null,
    },
    isAtLeast: one.use?.isAtLeast ?? false,
    accounts: [for (final account in one.accounts) account.value],
  );
}
