// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' show FoundService, ServiceDoubt;

import 'bridge_registry.dart';
import 'bridge_search.dart';
import 'bridge_sources.dart';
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

  static bool _isHere(BridgeCandidate one) =>
      partsOfUserId(one.bot)?.server == partsOfUserId(one.account)?.server;

  /// The bots that have marked one of [rooms] and that the user has not
  /// confirmed, without asking anybody.
  static Set<String> unanswered(
    Iterable<MarkedRoom> rooms,
    BridgeRegistry registry,
    String account,
  ) {
    final server = partsOfUserId(account)?.server;
    final confirmed = {for (final one in registry.bridges) one.bridge.bot};
    return {
      for (final room in rooms)
        for (final mark in room.marks)
          if (mark.sender == mark.bot &&
              mark.bot != account &&
              partsOfUserId(mark.bot)?.server == server &&
              !confirmed.contains(mark.bot))
            mark.bot,
    };
  }

  /// All that speaks against choosing [one] in advance.
  static Set<ServiceDoubt> doubtsOf(BridgeCandidate one) => {
    if (one.isAdded || !one.isKnownService) ServiceDoubt.unknownService,
    if (!one.isStrong && !one.isUsual) ServiceDoubt.unusualName,
    // The server has to have said it, or that it answers no such question.
    if (!one.isStrong &&
        one.nameState != NameState.refused &&
        one.nameState != NameState.ordinary)
      ServiceDoubt.notChecked,
    for (final warning in one.warnings)
      switch (warning) {
        CandidateWarning.ordinaryAccount => ServiceDoubt.ordinaryAccount,
        CandidateWarning.severalForService => ServiceDoubt.several,
        CandidateWarning.otherService => ServiceDoubt.otherService,
        CandidateWarning.identityChanged => ServiceDoubt.otherIdentity,
        CandidateWarning.otherServer ||
        CandidateWarning.notFound => ServiceDoubt.unusualName,
      },
  };

  /// How [one] is shown to the user.
  static FoundService describe(BridgeCandidate one) => FoundService(
    id: '${one.bot} ${one.service.value}',
    service: one.service.value,
    name: one.serviceName.value,
    bot: one.bot,
    isReserved: one.isStrong,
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
