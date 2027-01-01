// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/bridge_bots.dart';
import '../chats/session_providers.dart';
import '../identity/identity_note.dart' show hasIdentityNoteProvider;
import '../identity/identity_providers.dart';
import '../scheduled/scheduled_providers.dart';
import 'signed_out_chats.dart';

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
  /// Those that were looked at since the unlock, or since the server could be
  /// reached again if it had not said all. Whoever names himself as such a bot
  /// causes no more than that.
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
      ..listen(accountStateProvider, (_, next) {
        if (next == AccountState.online) _seen.removeAll(_unclear);
        _lookIfNew();
      });
    scheduleMicrotask(() {
      if (ref.mounted) _lookIfNew();
    });
    return services.now;
  }

  /// Those about which the server had no answer.
  Set<String> get _unclear {
    final clear = {
      for (final one in state.found ?? const <FoundService>[])
        if (!one.doubts.contains(ServiceDoubt.notChecked)) one.bot,
    };
    return state.unanswered.difference(clear);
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

  /// The user has seen the question about [services], so it does not come again.
  /// Whatever was not in it is still a question of its own.
  void answered(Iterable<FoundService> services) => ref
      .read(askedServicesProvider.notifier)
      .add([for (final one in services) one.bot]);

  /// The user decides about each of them in the settings, so nobody has to ask
  /// about those that stand there, nor about [bot].
  void decides([String? bot]) => ref.read(askedServicesProvider.notifier).add({
    for (final one in state.found ?? const <FoundService>[]) one.bot,
    ?bot,
  });

  Future<void> search() => _services.search();

  Future<TypedAddress> typed(String address, {String? service}) =>
      _services.typed(address, service: service);

  /// [service] once the user has said yes to it. Not from [state], which hears
  /// of it a little later.
  ShownService? shownAs(FoundService service) => _services.now.shown
      .where((one) => one.bot == service.bot && one.service == service.service)
      .firstOrNull;

  Future<ServiceProblem?> show(FoundService service) => _services.show(service);

  Future<ServiceProblem?> showAgain(ShownService service) =>
      _services.showAgain(service);

  Future<ServiceProblem?> stopShowing(String id) => _services.stopShowing(id);

  void dismiss(SignedOutService service) =>
      unawaited(_services.dismiss(service));

  void dismissUnreadable(UnreadableService service) =>
      unawaited(_services.dismissUnreadable(service));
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

/// Its bot has written something that cannot be read here.
final class UnreadableNews extends ServicesNews {
  const UnreadableNews(this.service);
  final UnreadableService service;
}

/// An account there is signed out, as the user knows, and its chats are still in
/// the list.
final class DeadChatsNews extends ServicesNews {
  const DeadChatsNews(this.service, this.count);
  final ShownService service;
  final int count;
}

/// Whether their chats may look like all others. Only those that are certain.
final class QuestionNews extends ServicesNews {
  const QuestionNews(this.services);
  final List<FoundService> services;
}

/// Whether something else above the chats waits for the user: what is wrong with
/// messages or the identity comes first. It can stand there for weeks, so what
/// is wrong with a service is still said then, in one line below it.
final servicesNoteIsSecondProvider = Provider<bool>((ref) {
  return ref.watch(hasScheduledNoteProvider) ||
      ref.watch(hasIdentityNoteProvider) ||
      ref.watch(identityStatusProvider).state != IdentityState.confirmed;
});

/// One thing after the other. Null if there is none, and without a session,
/// where nothing can be done.
final servicesNoteProvider = Provider<ServicesNews?>((ref) {
  final now = ref.watch(servicesProvider);
  if (ref.watch(accountStateProvider) == AccountState.passwordNeeded) {
    return null;
  }
  // What is only not checked yet may be so in a moment, and what is only new
  // here is asked below or stands in the settings.
  final stopped = now.stopped.where((one) => !one.stop!.isQuiet).firstOrNull;
  if (stopped != null) return StoppedNews(stopped);
  if (now.signedOut.firstOrNull case final out?) return SignedOutNews(out);
  if (ref.watch(servicesNoteIsSecondProvider)) return null;
  // Until all is restored its key can still come.
  final isRestoring = ref.watch(
    identityStatusProvider.select((s) => s.backup == BackupState.restoring),
  );
  if (now.unreadable.firstOrNull case final service? when !isRestoring) {
    return UnreadableNews(service);
  }
  final heard = ref.watch(signedOutChatsProvider.select((s) => s.asked));
  for (final one in now.shown) {
    if (one.stop != null) continue;
    final gone = now.out[one.id]?.accounts ?? const <String>{};
    if (gone.every((login) => heard[one.id]?.containsKey(login) ?? false)) {
      continue;
    }
    final count = ref.watch(deadChatsProvider(one.id)).length;
    if (count > 0) return DeadChatsNews(one, count);
  }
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
