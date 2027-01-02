// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../chats/session_providers.dart';
import '../identity/identity_providers.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_texts.dart';
import '../scheduled/scheduled_note.dart';
import '../scheduled/scheduled_providers.dart';
import '../services/signed_out_chats.dart';
import '../shared/apart.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import '../shared/device_help.dart';
import '../start/local_store.dart';
import 'system_notices.dart';

// Like the providers of the chats, these exist only while the vault is open.

final systemNoticesProvider = Provider<SystemNotices>(
  (_) => throw StateError('the vault is locked'),
);

/// What this device shows outside the app.
final noticeLevelProvider = NotifierProvider<NoticeLevelSetting, NoticeLevel>(
  NoticeLevelSetting.new,
);

final class NoticeLevelSetting extends Notifier<NoticeLevel> {
  static const _name = 'notice_level';

  @override
  NoticeLevel build() {
    ref.watch(userIdProvider);
    return NoticeLevel.values.asNameMap()[ref.watch(
          localStoreProvider,
        )[_name]] ??
        NoticeLevel.neutral;
  }

  void set(NoticeLevel level) {
    state = level;
    ref.read(localStoreProvider)[_name] = level.name;
  }
}

/// What the system says about notices, null until it has answered.
final noticePermissionProvider =
    NotifierProvider<NoticePermissionState, NoticePermission?>(
      NoticePermissionState.new,
    );

final class NoticePermissionState extends Notifier<NoticePermission?> {
  static const _name = 'notice_asked';

  @override
  NoticePermission? build() {
    ref.watch(userIdProvider);
    // Somebody may come back from the settings of the system.
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(_look()));
    ref.onDispose(lifecycle.dispose);
    final system = _system..onChanged = () => unawaited(_look());
    ref.onDispose(() => system.onChanged = null);
    unawaited(_look());
    return null;
  }

  SystemNotices get _system => ref.read(systemNoticesProvider);
  LocalStore get _store => ref.read(localStoreProvider);

  Future<void> _look() => _take(_system.permission());

  Future<void> _take(Future<NoticePermission> answer) async {
    final next = await answer;
    if (!ref.mounted) return;
    // Android does not tell "never asked" from "refused for good".
    state = next == NoticePermission.open && _store[_name] == _asked
        ? NoticePermission.refused
        : next;
  }

  static const _asked = 'asked';
  static const _later = 'later';

  /// Whether to offer it above the chats.
  bool get isDue => state == NoticePermission.open && _store[_name] == null;

  /// The system asks, which it does only once.
  Future<void> ask() {
    _store[_name] = _asked;
    return _take(_system.ask());
  }

  Future<void> openSettings() => _system.openSettings();

  /// Not now. It stays possible in the settings.
  void later() {
    _store[_name] = _later;
    ref.notifyListeners();
  }
}

/// Shows and withdraws notices as long as it lives, which is while somebody is
/// signed in and the vault is open.
final noticeCenterProvider = Provider<NoticeCenter?>((ref) {
  final isOver = ref.watch(
    accountStateProvider.select(
      (state) => state == AccountState.signedOut || state == AccountState.ended,
    ),
  );
  if (ref.watch(userIdProvider) == null || isOver) return null;
  final center = NoticeCenter._(ref);
  ref.onDispose(center._close);
  return center;
});

final class NoticeCenter {
  NoticeCenter._(this._ref) {
    _system;
    void watch<T>(ProviderListenable<T> provider, void Function(T) action) =>
        _ref.listen(provider, (_, next) => action(next), fireImmediately: true);
    // The system keeps what it has shown, so nothing of the address book goes
    // there.
    watch(serviceChatsProvider, (chats) => _keeper.chats = chats);
    // What is shown of a chat goes when the chat goes out of the list.
    _ref.listen(asideChatsProvider, (last, next) {
      for (final id in next.difference(last ?? const {})) {
        _withdraw(id);
        _keeper.dismissed(id);
      }
    });
    watch(requestsProvider, (requests) => _keeper.invitations = requests);
    watch(openChatProvider, (_) => _updateWatched());
    watch(identityPageProvider, (_) => _updateWatched());
    watch(hiddenLanesProvider, (_) => _updateWatched());
    watch(waysBesideProvider, (_) => _updateWatched());
    watch(mailWayProvider, (_) => _updateWatched());
    watch(hiddenWaysProvider, (_) => _updateWatched());
    watch(noticeLevelProvider, (_) => _updateLevel());
    watch(noticePermissionProvider, (_) => _updateLevel());
    watch(scheduledTroubleProvider, (_) => _updateScheduled());
    watch(linesOfMailProvider, (lines) {
      _keeper.mutedMails = {
        for (final MapEntry(key: id, value: line) in lines.entries)
          if (line.notices == ChatNotices.none) id,
      };
    });
    _lifecycle = AppLifecycleListener(onStateChange: (_) => _updateWatched());
    unawaited(DeviceHelp.stayAttentive(on: true));
    _news = _ref
        .read(accountProvider)
        .news
        .listen((news) => _keeper.take(_called(news)));
    _mail = _ref.read(mailDeskProvider)?.news.listen(_keeper.takeMail);
  }

  final Ref _ref;
  late final SystemNotices _system = _ref.read(systemNoticesProvider);
  late final AppLifecycleListener _lifecycle;
  late final StreamSubscription<void> _news;
  late final StreamSubscription<void>? _mail;
  late final _keeper = NoticeKeeper(show: _show, withdraw: _withdraw);
  late final _ids = _NoticeIds(_ref.read(localStoreProvider));

  /// The words of the language that the app shows.
  AppLocalizations? texts;

  /// Whether somebody hears of new messages here at all.
  bool get isHeard => _keeper.level != NoticeLevel.off;

  static const _goesOn = '+goes-on';
  static const _goesOnTold = 'goes_on_told';
  bool _saysGoesOn = false;

  /// [news] with the names that the user gives, as [serviceChatsProvider] has
  /// them, and without the address book.
  AccountNews _called(AccountNews news) {
    final people = _ref.read(joinedPeopleProvider);
    if (people.names.isEmpty) return news;
    return AccountNews(
      news.arrival,
      invitations: news.invitations,
      chats: [
        for (final ChatNews(:chat, :unread, :arrived) in news.chats)
          ChatNews(
            people.called([chat]).single,
            unread: unread,
            arrived: arrived,
          ),
      ],
    );
  }

  /// The window is gone and nothing else shows that the app goes on, so a
  /// notice says it, once.
  void sayGoesOn() {
    final texts = this.texts;
    final store = _ref.read(localStoreProvider);
    if (texts == null || store[_goesOnTold] != null) return;
    store[_goesOnTold] = 'yes';
    _saysGoesOn = true;
    final title = texts.windowGoesOnTitle(Brand.shortName);
    unawaited(
      _system.show(_ids.show(_goesOn), (
        title: title,
        text: texts.windowGoesOnText,
        plain: title,
        kind: texts.noticeKind,
      ), NoticeAlert.loud),
    );
  }

  /// The open chat is on the screen, or right behind what lies on it.
  void _updateWatched() {
    final isInFront = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.resumed || null => true,
      _ => false,
    };
    if (isInFront && _saysGoesOn) {
      _saysGoesOn = false;
      _withdraw(_goesOn);
    }
    final open = !isInFront || _ref.read(identityPageProvider)
        ? null
        : _ref.read(openChatProvider);
    // Only the mails of a person can be shown, and not the chat. Then the field
    // writes one.
    final chatId = _ref.read(hiddenWaysProvider).contains(open)
        ? _ref.read(mailWayProvider)
        : open;
    // A lane that is hidden is as far away as another chat.
    final hidden = _ref.read(hiddenLanesProvider);
    _keeper.watch(
      chatId,
      hides: hidden?.chatId == chatId ? hidden?.hides : null,
      beside: switch (_ref.read(waysBesideProvider)) {
        final beside? when beside.chatId == open => beside.ids,
        _ => const {},
      },
    );
  }

  void _updateLevel() {
    _keeper.level =
        _ref.read(noticePermissionProvider) == NoticePermission.granted
        ? _ref.read(noticeLevelProvider)
        : NoticeLevel.off;
    _updateScheduled();
  }

  /// Each is told once, also over a restart. Whoever wants no notices reads it
  /// above the chats.
  void _updateScheduled() {
    // Nothing is told before the system has answered.
    if (_ref.read(noticePermissionProvider) == null) return;
    final trouble = _ref.read(scheduledTroubleProvider);
    _keeper.scheduled = trouble;
    final news = [
      for (final message in trouble)
        if (!message.isTold) message.id,
    ];
    if (news.isEmpty) return;
    unawaited(
      failureIn(() => _ref.read(accountProvider).scheduled.markTold(news)),
    );
  }

  void _show(Notice notice, NoticeAlert alert) {
    final texts = this.texts;
    if (texts == null) return;
    final names = notice is ChatNotice && notice.chat != null
        ? _ref.read(serviceNamesakesProvider)
        : const <String, Apart>{};
    unawaited(
      _system.show(
        _ids.show(notice.key),
        texts.notice(notice, names),
        alert,
        picture: switch (notice) {
          // Only where names are shown too, and never loaded for a notice.
          ChatNotice(chat: Chat(:final pictureId?, :final id)) =>
            () => _picture(pictureId, id),
          _ => null,
        },
      ),
    );
  }

  Future<NoticePicture?> _picture(String pictureId, String chatId) async {
    final pictures = _ref.read(accountProvider).pictures;
    for (final size in [ProfileSize.small, ProfileSize.medium]) {
      if (!pictures.has(pictureId, size)) continue;
      final bytes = await pictures.read(pictureId, size, chatId: chatId);
      return bytes == null ? null : await roundPicture(bytes, side: 96);
    }
    return null;
  }

  void _withdraw(String key) {
    if (_ids.end(key) case final id?) unawaited(_system.withdraw(id));
  }

  /// What the notice with this [id] was for: the ID of a chat or [MailTalk],
  /// [InvitationNotice.only], [ManyNotice.only], [ScheduledNotice.only], or null
  /// if it is unknown. Of a chat also the newest message it was about.
  ({String key, String? messageId})? open(String id) {
    final key = _ids.keyOf(id);
    if (key == null) return null;
    final messageId = _keeper.newestIn(key);
    _ids.end(key);
    unawaited(_system.withdraw(id));
    _keeper.dismissed(key);
    return (key: key, messageId: messageId);
  }

  /// These chats are not on this device any more. The system may still show
  /// their names and what was written.
  void forget(Set<String> chats) {
    chats.forEach(_withdraw);
    _ids.forget(chats);
  }

  void _close() {
    unawaited(DeviceHelp.stayAttentive(on: false));
    unawaited(_news.cancel());
    unawaited(_mail?.cancel());
    _lifecycle.dispose();
    _keeper.close();
    unawaited(_system.withdrawAll());
  }
}

/// Where they are in the store.
const noticeIdsName = 'notice_ids';

/// Names for the system that say nothing: only when the first notice of a chat
/// was shown, which the system knows anyway. What they stand for lies in the
/// vault, so that a notice from before the lock still leads somewhere.
final class _NoticeIds {
  _NoticeIds(this._store) {
    if (_store[noticeIdsName] case final text?) {
      _keys.addAll((jsonDecode(text) as Map).cast<String, String>());
    }
  }

  static const _most = 40;

  final LocalStore _store;

  /// By ID, the one that was not used for the longest time first.
  final _keys = <String, String>{};

  /// IDs that the system has now. They stay known, however many come.
  final _shown = <String>{};

  String? keyOf(String id) => _keys[id];

  String? _idOf(String key) => [
    for (final MapEntry(key: id, value: other) in _keys.entries)
      if (other == key) id,
  ].firstOrNull;

  /// The ID for a notice that is shown now.
  String show(String key) {
    final id = _idOf(key) ?? _newId();
    _shown.add(id);
    if (_keys.keys.lastOrNull == id) return id;
    _keys
      ..remove(id)
      ..[id] = key;
    if (_keys.length > _most) {
      final unused = _keys.keys.where((id) => !_shown.contains(id)).firstOrNull;
      _keys.remove(unused);
    }
    _store[noticeIdsName] = jsonEncode(_keys);
    return id;
  }

  void forget(Set<String> keys) =>
      _keys.removeWhere((_, key) => keys.contains(key));

  /// The ID of a notice that is over. A click on it may still be on its way.
  String? end(String key) {
    final id = _idOf(key);
    _shown.remove(id);
    return id;
  }

  String _newId() {
    var time = clockTime().microsecondsSinceEpoch;
    while (_keys.containsKey(time.toRadixString(36))) {
      time++;
    }
    return time.toRadixString(36);
  }
}

extension NoticeTexts on AppLocalizations {
  /// What the system shows. Nothing in it can be longer than a line or two,
  /// hide something or turn the direction of the text.
  NoticeWords notice(Notice notice, Map<String, Apart> namesakes) {
    final plain = switch (notice) {
      InvitationNotice() => noticeInvitations(notice.count),
      ScheduledNotice(:final areEarly) => scheduledTrouble(
        notice.count,
        areEarly: areEarly,
      ),
      MailNotice() => noticeMails(notice.count),
      ChatNotice() || ManyNotice() => noticeMessages(notice.count),
    };
    final (title, text) = switch (notice) {
      ChatNotice(chat: null) => (plain, ''),
      ChatNotice(:final count, :final chat?, :final message) => (
        _counted(_name(chat, apart(namesakes[chat.id])), count),
        message == null ? plain : _said(chat, message),
      ),
      // The address always stands beside the name that somebody has chosen.
      MailNotice(:final count, mail: MailItem(:final from?, :final subject)) =>
        (
          _counted(mailNoticeSender(from), count),
          mailSubject(cleanName(subject, longest: 200)),
        ),
      MailNotice() => (plain, ''),
      InvitationNotice(:final inviterId) => (
        plain,
        inviterId == null ? '' : personAddress(Person(inviterId, '')),
      ),
      ManyNotice(:final chats) => (plain, noticeChats(chats)),
      ScheduledNotice() => (plain, ''),
    };
    return (title: title, text: text, plain: plain, kind: noticeKind);
  }

  /// With what tells it apart from another chat of the same name.
  String _name(Chat chat, String? apart) {
    final name = chatName(chat);
    return apart == null ? name : '$name ($apart)';
  }

  String _counted(String name, int count) =>
      count == 1 ? name : noticeCounted(count, name);

  String _said(Chat chat, Message message) {
    final text = cleanName(content(message.content), longest: 200);
    // Nothing of it could be seen.
    if (text.isEmpty) return noticeMessages(1);
    final said = namesSender(chat, message)
        ? previewFrom(senderIn(chat, message), text)
        : text;
    // Only here, where also the words are allowed.
    return message.threadId == null ? said : noticeInThread(said);
  }
}
