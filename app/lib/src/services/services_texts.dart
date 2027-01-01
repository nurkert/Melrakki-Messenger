// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;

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
        ServiceDoubt.otherServer => servicesDoubtServer,
        ServiceDoubt.noChats => servicesDoubtNoChats,
        ServiceDoubt.unusualName =>
          service.isReserved ? servicesDoubtNameKept : servicesDoubtName,
        ServiceDoubt.ordinaryAccount => servicesDoubtAccount,
        ServiceDoubt.notChecked => servicesDoubtUnchecked,
        ServiceDoubt.notSaid => servicesDoubtNotSaid,
        ServiceDoubt.several => servicesDoubtSeveral(foreignName(service.name)),
        ServiceDoubt.otherService => servicesDoubtOther(
          serviceNames(service.otherNames),
        ),
        ServiceDoubt.otherIdentity => servicesDoubtIdentity,
        ServiceDoubt.unknownService => servicesDoubtUnknown,
      };

  /// What speaks for [service] where the user has to decide about it. Null if
  /// nothing does.
  String? serviceFor(FoundService service) {
    final reasons = [
      if (service.isReserved)
        servicesForReserved
      else if (service.isUsual)
        servicesForUsual,
      if (service.isTyped) servicesForTyped,
    ];
    return reasons.isEmpty ? null : reasons.join(' ');
  }

  /// By what a connection is told apart from another one to the same service,
  /// above its address.
  String serviceApart(ShownService service, {required int chats}) {
    final parts = [
      for (final account in service.accounts) foreignName(account),
      if (chats > 0) servicesChats(chats),
    ];
    return parts.isEmpty ? servicesNever : parts.join(' · ');
  }

  /// Who can read the chats that [bot] brings to [user].
  String serviceReads(String bot, String? user) =>
      isElsewhere(bot, user) ? servicesReadsElsewhere : servicesReads;

  /// Everything that is different about a service that has stopped.
  List<String> serviceStop(ServiceStop stop) => [
    if (stop.isUnchecked)
      servicesStopUnchecked
    else if (stop.isProposal)
      servicesStopNotHere
    else if (stop.isNew)
      servicesStopNew,
    if (stop.isTold) servicesStopTold,
    if (stop.hasOtherIdentity)
      stop.hasIdentity ? servicesStopKey : servicesStopNoKey,
    if (stop.otherNames.isNotEmpty)
      servicesStopOther(serviceNames(stop.otherNames)),
    if (stop.hasOtherDescription)
      stop.isProposal ? servicesStopNoDescription : servicesStopDescription,
    for (final doubt in ServiceDoubt.values)
      if (stop.doubts.contains(doubt))
        switch (doubt) {
          ServiceDoubt.otherServer => servicesDoubtServer,
          ServiceDoubt.ordinaryAccount => servicesDoubtAccount,
          _ => servicesDoubtName,
        },
  ];

  /// What a service that does not count at the moment is called.
  String serviceStopTitle(ServiceStop stop, String name) => stop.isUnchecked
      ? servicesStopTitleUnchecked(name)
      : stop.isProposal
      ? servicesStopTitleNotHere(name)
      : stop.isOnlyNew
      ? servicesStopTitleNew(name)
      : servicesStopTitle(name);

  String serviceProblem(ServiceProblem problem) => switch (problem) {
    ServiceProblem.changed => servicesChanged,
    ServiceProblem.noAnswer => servicesNoAnswer,
    ServiceProblem.failed => servicesFailed,
  };
}

/// A sentence for every way in which signing in to a service can end or not
/// begin. Without a default, so that none can be forgotten.
extension SigningInTexts on AppLocalizations {
  String? serviceRisk(RiskLevel risk, String service) => switch (risk) {
    RiskLevel.low || RiskLevel.normal => null,
    RiskLevel.raised => serviceRiskRaised(service),
    RiskLevel.high => serviceRiskHigh(service),
  };

  String loginState(LoginState state) => switch (state) {
    LoginState.connecting => serviceStateConnecting,
    LoginState.importing => serviceStateImporting,
    LoginState.connected => serviceStateIn,
    LoginState.interrupted => serviceStateInterrupted,
    LoginState.signInAgain || LoginState.signedOut => serviceStateOut,
    LoginState.unknown => serviceStateUnknown,
  };

  /// What stands beside a state, or null where there is nothing to say.
  String? loginHelp(LoginHelp help, String service) => switch (help) {
    LoginHelp.nothing => null,
    LoginHelp.wait => serviceHelpWait,
    LoginHelp.signIn => serviceHelpSignIn,
    LoginHelp.openApp => serviceHelpOpenApp(service),
    LoginHelp.unknown => serviceHelpUnknown,
  };

  String stepWish(StepWish wish, WishWay way) => switch ((wish, way)) {
    (StepWish.back, WishWay.bridge) => serviceWishBack,
    (StepWish.back, WishWay.anew) => serviceWishBackAnew,
    (StepWish.sendAgain, WishWay.bridge) => serviceWishSendAgain,
    (StepWish.sendAgain, WishWay.anew) => serviceWishSendAgainAnew,
  };

  String contactProblem(ContactProblem problem) => switch (problem) {
    ContactProblem.notThere => serviceContactNotThere,
    ContactProblem.silent => serviceContactSilent,
    ContactProblem.cannotRead => serviceContactCannotRead,
    ContactProblem.wantsEncryption => serviceContactWantsEncryption,
    ContactProblem.answersReadable => serviceContactAnswersReadable,
    ContactProblem.declined => serviceContactDeclined,
    ContactProblem.deviceNotTrusted => serviceContactDeviceNotTrusted,
    ContactProblem.botNotChecked => serviceContactBotNotChecked,
    ContactProblem.notAlone => serviceContactNotAlone,
    ContactProblem.notConfirmed => serviceContactNotConfirmed,
    ContactProblem.isOpen => serviceContactIsOpen,
    ContactProblem.notAllowedHere => serviceContactNotAllowedHere,
    ContactProblem.notUnderstood => serviceContactNotUnderstood,
    ContactProblem.unreachable => serviceContactUnreachable,
  };

  String failReason(FailReason reason, String service) => switch (reason) {
    FailReason.wrongInput => serviceFailWrongInput,
    FailReason.captcha => serviceFailCaptcha(service),
    FailReason.expired => serviceFailExpired,
    FailReason.declined => serviceFailDeclined(service),
    FailReason.finishInApp => serviceFailFinishInApp(service),
    FailReason.cancelled => serviceFailCancelled,
    FailReason.busy => serviceFailBusy,
    FailReason.tooManyAccounts => serviceFailTooMany,
    FailReason.alreadySignedIn => serviceFailAlready,
    FailReason.notSignedIn => serviceFailNotSignedIn,
    FailReason.notAllowed => serviceFailNotAllowed,
    FailReason.notFound => serviceFailNotFound,
    FailReason.limitedByService => serviceFailLimited(service),
    FailReason.needsOtherMethod => serviceFailOtherWay,
    FailReason.notSupported => serviceFailNotSupported(service),
    FailReason.unknownCommand => serviceFailUnknownCommand,
    FailReason.deviceNotTrusted => serviceContactDeviceNotTrusted,
    FailReason.notReadable => serviceFailNotReadable,
    FailReason.bridgeError => serviceFailBridge(service),
    FailReason.lost => serviceFailLost,
    FailReason.noAnswer => serviceFailNoAnswer,
    FailReason.unreachable => serviceFailUnreachable,
    FailReason.chatNotSafe => serviceContactNotAlone,
    FailReason.otherBridge => serviceFailOtherBridge,
    FailReason.notConfirmed => serviceContactNotConfirmed,
    FailReason.notUnderstood => serviceFailNotUnderstood,
  };

  /// Why nothing was begun. The sentences of [failReason] are about signing in.
  String startProblem(FailReason reason, String service) => switch (reason) {
    FailReason.notFound => startNobody(service),
    FailReason.wrongInput => startRefused(service),
    FailReason.declined || FailReason.notAllowed => startNotAllowed(service),
    FailReason.limitedByService => startLimited(service),
    FailReason.notSignedIn => startNoAccount(service),
    FailReason.expired => startExpired,
    FailReason.noAnswer || FailReason.lost => startNoAnswer,
    FailReason.bridgeError || FailReason.notUnderstood => startFailed(service),
    FailReason.notSupported ||
    FailReason.unknownCommand ||
    FailReason.needsOtherMethod => startNotPossible,
    _ => failReason(reason, service),
  };

  String entryProblem(EntryProblem problem) => switch (problem) {
    EntryProblem.questionClosed => serviceEntryClosed,
    EntryProblem.missing => serviceEntryMissing,
    EntryProblem.notALine => serviceEntryNotALine,
    EntryProblem.isCommand => serviceEntryCommand,
    EntryProblem.needsConsent => serviceEntryConsent,
    EntryProblem.isOwnKey => serviceEntryOwnKey,
    EntryProblem.notAnOption => serviceEntryNotAnOption,
    EntryProblem.wrongForm => serviceEntryWrongForm,
  };
}

/// Whether [bot] is on another server than [user].
bool isElsewhere(String bot, String? user) =>
    user != null && partsOfUserId(bot)?.server != partsOfUserId(user)?.server;

/// Whether the user has said yes to another connection to the same service as
/// [service].
bool hasTwin(ServicesNow now, ShownService service) => now.shown.any(
  (one) => one.id != service.id && one.service == service.service,
);

/// Whether another try with the same can help. After the others it does harm or
/// leads to the same end.
bool canRepeat(FailReason reason) => switch (reason) {
  FailReason.wrongInput ||
  FailReason.expired ||
  FailReason.declined ||
  // Once it is finished there.
  FailReason.finishInApp ||
  FailReason.cancelled ||
  FailReason.notReadable ||
  FailReason.bridgeError ||
  FailReason.lost ||
  FailReason.unreachable ||
  FailReason.unknownCommand ||
  FailReason.notUnderstood => true,
  // These have a way on of their own.
  FailReason.busy ||
  FailReason.notFound ||
  FailReason.captcha ||
  FailReason.tooManyAccounts ||
  FailReason.alreadySignedIn ||
  FailReason.notSignedIn ||
  FailReason.notAllowed ||
  FailReason.limitedByService ||
  FailReason.needsOtherMethod ||
  FailReason.notSupported ||
  FailReason.deviceNotTrusted ||
  FailReason.noAnswer ||
  FailReason.chatNotSafe ||
  FailReason.otherBridge ||
  FailReason.notConfirmed => false,
};

/// Whether another way to sign in can lead further than the one that has ended.
bool hasOtherWay(FailReason reason) =>
    reason == FailReason.needsOtherMethod ||
    reason == FailReason.notSupported ||
    reason == FailReason.captcha;

/// Whether the words of the bridge say more than the sentence of the app.
bool saysMore(FailReason reason) =>
    reason == FailReason.bridgeError ||
    reason == FailReason.notUnderstood ||
    reason == FailReason.notSupported ||
    reason == FailReason.needsOtherMethod;
