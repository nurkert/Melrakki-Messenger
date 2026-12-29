// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'session_providers.dart';

@immutable
final class ChatSettingsView {
  const ChatSettingsView({
    this.state,
    this.problem,
    this.isLoadingMembers = false,
    this.membersProblem,
  });

  /// Null until it is open.
  final ChatSettingsState? state;

  /// Why it could not be opened.
  final AccountException? problem;
  final bool isLoadingMembers;
  final AccountException? membersProblem;

  /// IDs of the members whose name another one has too.
  Set<String> get namesakes => namesakesAmong([
    for (final member in state?.members ?? const <ChatMember>[]) member.person,
  ]);
}

/// The IDs of those among [people] whose name does not say who they are,
/// because somebody else has it too.
Set<String> namesakesAmong(Iterable<Person> people) {
  final byName = <String, Set<String>>{};
  for (final person in {...people}) {
    (byName[comparableName(person.shownName)] ??= {}).add(person.id);
  }
  return {
    for (final ids in byName.values)
      if (ids.length > 1) ...ids,
  };
}

/// What a chat is and who is in it, as long as somebody looks at it.
final chatSettingsProvider = NotifierProvider.autoDispose
    .family<ChatSettingsController, ChatSettingsView, String>(
      ChatSettingsController.new,
    );

final class ChatSettingsController extends Notifier<ChatSettingsView> {
  ChatSettingsController(this.chatId);

  final String chatId;
  ChatSettings? _settings;
  StreamSubscription<void>? _updates;
  Future<void>? _opening;

  @override
  ChatSettingsView build() {
    ref.onDispose(() {
      unawaited(_updates?.cancel());
      unawaited(_settings?.close());
    });
    // Not before the first state is there.
    unawaited(Future(open));
    return const ChatSettingsView();
  }

  /// Also tries again after a failure.
  Future<void> open() async {
    if (!ref.mounted || _settings != null) return;
    await (_opening ??= _open().whenComplete(() => _opening = null));
  }

  Future<void> _open() async {
    final ChatSettings settings;
    try {
      settings = await ref.read(accountProvider).openSettings(chatId);
    } on AccountException catch (e) {
      if (ref.mounted) state = ChatSettingsView(problem: e);
      return;
    }
    if (!ref.mounted) return unawaited(settings.close());
    _settings = settings;
    _updates = settings.states.listen(_show);
    _show(settings.state);
  }

  void _show(ChatSettingsState next) {
    state = ChatSettingsView(
      state: next,
      isLoadingMembers: state.isLoadingMembers,
      membersProblem: state.membersProblem,
    );
  }

  Future<void> loadMembers() async {
    // A page can ask before the chat is open.
    await open();
    final settings = _settings;
    if (!ref.mounted || settings == null || state.isLoadingMembers) return;
    if (settings.state.hasAllMembers) return;
    void show({required bool isLoading, AccountException? problem}) =>
        state = ChatSettingsView(
          state: settings.state,
          isLoadingMembers: isLoading,
          membersProblem: problem,
        );
    show(isLoading: true);
    final problem = await problemIn(settings.loadMembers);
    if (ref.mounted) show(isLoading: false, problem: problem);
  }

  /// Returns why it failed, or null.
  Future<AccountException?> change(
    Future<void> Function(ChatSettings settings) action,
  ) async {
    final settings = _settings;
    if (settings == null) {
      return const AccountException(AccountFailure.wrongState);
    }
    return problemIn(() => action(settings));
  }
}
