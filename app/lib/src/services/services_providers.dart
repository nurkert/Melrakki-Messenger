// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/bridge_bots.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../identity/identity_texts.dart';
import '../scheduled/scheduled_providers.dart';

/// Connections to other services, as the account knows them.
final servicesProvider = NotifierProvider<Services, ServicesNow>(Services.new);

/// The IDs of the bots about which the user has answered or said "later".
final askedServicesProvider = NotifierProvider<AskedServices, Set<String>>(
  AskedServices.new,
);

final class AskedServices extends Notifier<Set<String>> {
  static const _name = 'services_asked';

  @override
  Set<String> build() {
    // The store belongs to one account and is empty for the next.
    ref.watch(userIdProvider);
    return {...?ref.watch(localStoreProvider)[_name]?.split(' ')};
  }

  void add(Iterable<String> bots) {
    state = {...state, ...bots};
    ref.read(localStoreProvider)[_name] = state.join(' ');
  }
}

final class Services extends Notifier<ServicesNow> {
  /// Those that were looked at since the unlock. Whoever names himself as such
  /// a bot causes that once.
  final _seen = <String>{};

  ChatServices get _services => ref.read(accountProvider).services;

  @override
  ServicesNow build() {
    ref.watch(userIdProvider);
    _seen.clear();
    final services = ref.watch(accountProvider).services;
    final updates = services.changes.listen((next) {
      state = next;
      _lookIfNew();
    });
    ref
      ..onDispose(updates.cancel)
      ..listen(accountStateProvider, (_, _) => _lookIfNew());
    scheduleMicrotask(() {
      if (ref.mounted) _lookIfNew();
    });
    return services.now;
  }

  /// Only for a question that was not asked yet, and only once: it asks the
  /// server.
  void _lookIfNew() {
    if (ref.read(accountStateProvider) != AccountState.online ||
        state.isLooking) {
      return;
    }
    final fresh = state.unanswered
        .difference(ref.read(askedServicesProvider))
        .difference(_seen);
    if (fresh.isEmpty) return;
    _seen.addAll(fresh);
    unawaited(look());
  }

  Future<void> look() => _services.look();

  /// Nobody is asked again about those that are known now, nor about [bot].
  void answered([String? bot]) => ref.read(askedServicesProvider.notifier).add({
    ...state.unanswered,
    for (final one in state.found ?? const <FoundService>[]) one.bot,
    ?bot,
  });

  Future<ServiceProblem?> show(FoundService service) => _services.show(service);

  Future<ServiceProblem?> showAgain(ShownService service) =>
      _services.showAgain(service);

  Future<ServiceProblem?> stopShowing(String id) => _services.stopShowing(id);

  void dismiss(SignedOutService service) =>
      unawaited(_services.dismiss(service));
}

/// The one thing about other services that stands above the chats now.
sealed class ServicesNews {
  const ServicesNews();
}

/// One of them does not hold any more.
final class StoppedNews extends ServicesNews {
  const StoppedNews(this.service);
  final ShownService service;
}

final class SignedOutNews extends ServicesNews {
  const SignedOutNews(this.service);
  final SignedOutService service;
}

/// Whether their chats may look like all others. Only those that are certain.
final class QuestionNews extends ServicesNews {
  const QuestionNews(this.services);
  final List<FoundService> services;
}

/// One thing after the other: without a session nothing can be done, and what
/// is wrong with messages or the identity comes first. Null if there is none.
final servicesNoteProvider = Provider<ServicesNews?>((ref) {
  final now = ref.watch(servicesProvider);
  final status = ref.watch(identityStatusProvider);
  if (ref.watch(accountStateProvider) == AccountState.passwordNeeded ||
      ref.watch(hasScheduledNoteProvider) ||
      status.state != IdentityState.confirmed ||
      status.lacksSecrets ||
      lacksBackup(status)) {
    return null;
  }
  if (now.stopped.firstOrNull case final stopped?) return StoppedNews(stopped);
  if (now.signedOut.firstOrNull case final out?) return SignedOutNews(out);
  if (!ref.watch(hidesBotsProvider)) return null;
  final asked = ref.watch(askedServicesProvider);
  final sure = [
    for (final one in now.found ?? const <FoundService>[])
      if (one.isSure) one,
  ];
  return sure.any((one) => !asked.contains(one.bot))
      ? QuestionNews(sure)
      : null;
});
