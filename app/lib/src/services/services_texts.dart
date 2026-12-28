// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';

extension ServicesTexts on AppLocalizations {
  /// How many of them are named before the rest is only counted.
  static const _named = 3;

  /// "WhatsApp, Signal, Telegram and 3 more".
  String serviceNames(Iterable<String> names) {
    final all = [for (final name in names) foreignName(name)];
    if (all.length < 2) return all.join();
    if (all.length > _named + 1) {
      return servicesMore(all.take(_named).join(', '), all.length - _named);
    }
    return servicesTwo(all.take(all.length - 1).join(', '), all.last);
  }

  /// What stands below the name of [service]: which account, and how many chats
  /// as far as that is proven. Null if neither is known.
  String? serviceDetails(FoundService service) {
    final FoundService(:accounts, :chats, :isAtLeast) = service;
    final parts = [
      for (final account in accounts) foreignName(account),
      if (chats != null)
        (isAtLeast ? servicesChatsAtLeast : servicesChats)(chats),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  String serviceDoubt(FoundService service, ServiceDoubt doubt) =>
      switch (doubt) {
        ServiceDoubt.unusualName => servicesDoubtName,
        ServiceDoubt.ordinaryAccount => servicesDoubtAccount,
        ServiceDoubt.notChecked => servicesDoubtUnchecked,
        ServiceDoubt.several => servicesDoubtSeveral(foreignName(service.name)),
        ServiceDoubt.otherService => servicesDoubtOther(
          serviceNames(service.otherNames),
        ),
        ServiceDoubt.otherIdentity => servicesDoubtIdentity,
        ServiceDoubt.unknownService => servicesDoubtUnknown,
      };

  /// Everything that is different about a service that has stopped.
  List<String> serviceStop(ServiceStop stop) => [
    if (stop.hasOtherIdentity)
      stop.hasIdentity ? servicesStopKey : servicesStopNoKey,
    if (stop.otherNames.isNotEmpty)
      servicesStopOther(serviceNames(stop.otherNames)),
    if (stop.hasOtherDescription) servicesStopDescription,
  ];

  String serviceProblem(ServiceProblem problem) => switch (problem) {
    ServiceProblem.changed => servicesChanged,
    ServiceProblem.noAnswer => servicesNoAnswer,
    ServiceProblem.failed => servicesFailed,
  };
}
