// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import '../chat/chat.dart';
import '../chat/directory.dart';
import '../chat/message.dart';
import '../chat/scheduled.dart';
import '../mail/mail_desk.dart';
import '../mail/mail_words.dart';
import 'news.dart';
import 'notice.dart';

/// Decides about what the user is told outside the app, and takes it back when
/// it is over. It knows neither the system nor any words.
///
/// There is one notice for each chat, and one for each conversation by mail,
/// which is treated like a chat. Only what counts as unread in the list
/// can be in one, so everything that ends that ends the notice too: reading,
/// here or on another device, an own answer, deleting, muting, ignoring. Beside
/// them stand one for invitations and one for scheduled messages that did not go
/// out.
final class NoticeKeeper {
  NoticeKeeper({
    required this.show,
    required this.withdraw,
    this._now = DateTime.now,
  });

  final void Function(Notice notice, NoticeAlert alert) show;
  final void Function(String key) withdraw;
  final DateTime Function() _now;

  /// So that several messages at once, or one that is deleted or read on
  /// another device right away, do not become a notice each.
  static const pause = Duration(seconds: 1);

  /// After a lost connection older messages are no news any more. They are in
  /// the list.
  static const _longestDelay = Duration(minutes: 5);

  /// Nor is what a bridge brings along from years ago.
  static const _oldest = Duration(days: 1);

  /// More chats than this share one notice.
  static const mostChats = 5;

  /// One chat, and all together, make a sound only so often.
  static const _chatRest = Duration(seconds: 10);
  static const _mostAlerts = 6;
  static const _alertSpan = Duration(minutes: 1);

  var _chats = <String, Chat>{};
  final _unread = <String, List<Message>>{};

  /// The same of conversations by mail.
  final _mails = <String, List<MailItem>>{};

  /// What the user is or will be told about, by chat or conversation.
  final _news = <String, Set<String>>{};
  var _invitations = const <Invitation>[];
  final _newInvitations = <String>{};
  var _scheduled = const <ScheduledMessage>[];

  /// IDs of scheduled messages that the user is or will be told about.
  final _newScheduled = <String>{};

  /// Keys of the notices with something that was not told yet.
  final _untold = <String>{};
  final _shown = <String, Notice>{};
  final _lastAlert = <String, DateTime>{};
  final _alerts = <DateTime>[];
  Timer? _timer;

  NoticeLevel _level = NoticeLevel.off;
  NoticeLevel get level => _level;
  set level(NoticeLevel value) {
    if (value == _level) return;
    _level = value;
    value == NoticeLevel.off ? clear() : _update();
  }

  String? _watched;
  bool Function(Message message) _hides = _hidesNothing;

  static bool _hidesNothing(Message _) => false;

  /// The chat that is open while the app is in front. A message that it [hides],
  /// such as one of a lane that is not shown, is told as in any other chat. Call
  /// it again when that changes.
  ///
  /// It can say so too often of one that has only just come: it is asked again
  /// before anything is told.
  ///
  /// The messages of the chats [beside] it stand in the same conversation.
  void watch(
    String? chatId, {
    bool Function(Message message)? hides,
    Set<String> beside = const {},
  }) {
    _watched = chatId;
    _beside = chatId == null ? const {} : beside;
    _hides = hides ?? _hidesNothing;
    final seen = [..._beside.where(_news.containsKey)]..forEach(_forget);
    if (_forgetSeen() || seen.isNotEmpty) _update();
  }

  Set<String> _beside = const {};

  /// What somebody sees is no news, also if it is hidden later.
  bool _forgetSeen() {
    final id = _watched;
    final news = id == null ? null : _news[id];
    if (news == null) return false;
    final left = {
      for (final message in _unread[id] ?? const <Message>[])
        if (news.contains(message.id) && _hides(message)) message.id,
    };
    if (left.length == news.length) return false;
    left.isEmpty ? _forget(id!) : _news[id!] = left;
    return true;
  }

  /// All chats, as in the list.
  set chats(List<Chat> chats) {
    _chats = {for (final chat in chats) chat.id: chat};
    for (final id in [..._unread.keys]) {
      if (!_chats.containsKey(id)) {
        _unread.remove(id);
      }
      if (_chats[id]?.notices case null || ChatNotices.none) _forget(id);
    }
    _update();
  }

  set invitations(List<Invitation> invitations) {
    _invitations = invitations;
    _update();
  }

  /// The scheduled messages that wait for a decision of the user.
  set scheduled(List<ScheduledMessage> messages) {
    _scheduled = messages;
    if (_level != NoticeLevel.off) {
      for (final ScheduledMessage(:id, :isTold) in messages) {
        if (!isTold && _newScheduled.add(id)) _untold.add(ScheduledNotice.only);
      }
    }
    _update();
  }

  void take(AccountNews news) {
    for (final ChatNews(:chat, unread: all, :arrived) in news.chats) {
      final id = chat.id;
      final unread = [
        for (final message in all)
          if (chat.tellsOf(message)) message,
      ];
      _chats[id] = chat;
      _unread[id] = unread;
      if (_level == NoticeLevel.off) continue;
      final known = _news[id] ?? const <String>{};
      final next = <String>{
        for (final message in unread)
          if (known.contains(message.id) ||
              arrived.contains(message.id) &&
                  !_beside.contains(id) &&
                  (id != _watched || _hides(message)) &&
                  _isNews(message.time, news.arrival))
            // Of a muted chat nothing is kept: it would all come out once it
            // is loud again.
            if (_isWanted(chat, message) || _canBecomeWanted(chat, message))
              message.id,
      };
      _note(id, next);
    }
    if (_level != NoticeLevel.off && news.arrival != Arrival.first) {
      if (news.invitations.isNotEmpty) {
        _newInvitations.addAll(news.invitations);
        _untold.add(InvitationNotice.only);
      }
    }
    _update();
  }

  /// Conversations by mail of people who are muted. Of them nobody is told.
  set mutedMails(Set<String> ids) {
    _mutedMails = ids;
    final told = [...ids.where(_news.containsKey)]..forEach(_forget);
    if (told.isNotEmpty) _update();
  }

  Set<String> _mutedMails = const {};

  void takeMail(MailNews news) {
    for (final MailTalkNews(talkId: id, :unread, :arrived) in news.talks) {
      unread.isEmpty ? _mails.remove(id) : _mails[id] = unread;
      if (_level == NoticeLevel.off) continue;
      final known = _news[id] ?? const <String>{};
      _note(id, {
        for (final mail in unread)
          if (mail.mayStandWithPerson)
            if (known.contains(mail.id) ||
                arrived.contains(mail.id) &&
                    id != _watched &&
                    !_mutedMails.contains(id) &&
                    !_beside.contains(id) &&
                    _isNews(mail.time, news.arrival))
              mail.id,
      });
    }
    _update();
  }

  /// From now on the user is told of [next] in a chat.
  void _note(String id, Set<String> next) {
    final known = _news[id] ?? const <String>{};
    if (next.difference(known).isNotEmpty) _untold.add(id);
    next.isEmpty ? _forget(id) : _news[id] = next;
  }

  bool _isNews(DateTime time, Arrival arrival) {
    final age = _now().difference(time);
    return switch (arrival) {
      Arrival.first => false,
      Arrival.late => age <= _longestDelay,
      Arrival.live => age <= _oldest,
    };
  }

  /// The numbers in the list also follow rules that only the server knows,
  /// such as silence for bots.
  static bool _isWanted(Chat chat, Message message) => switch (chat.notices) {
    ChatNotices.none => false,
    ChatNotices.mentions => message.mentionsMe,
    ChatNotices.all => chat.unread > 0 || message.mentionsMe,
  };

  /// Its key may still come, and then it may name the user.
  static bool _canBecomeWanted(Chat chat, Message message) =>
      chat.notices == ChatNotices.mentions &&
      message.content is UndecryptableContent;

  /// The newest message that the user was told about in a chat. Null if there is
  /// none.
  String? newestIn(String chatId) => (_unread[chatId] ?? const <Message>[])
      .where((message) => _news[chatId]?.contains(message.id) ?? false)
      .firstOrNull
      ?.id;

  /// The user has opened the notice with this [key] or put it away. It is not
  /// withdrawn, because it is gone.
  void dismissed(String key) {
    if (_shown.remove(key) == null) return;
    switch (key) {
      case InvitationNotice.only:
        _newInvitations.clear();
        _untold.remove(key);
      case ScheduledNotice.only:
        _newScheduled.clear();
        _untold.remove(key);
      case ManyNotice.only:
        [..._news.keys].forEach(_forget);
      default:
        _forget(key);
    }
    _update();
  }

  /// Takes back everything, and tells nothing about it later.
  void clear() {
    _timer?.cancel();
    _timer = null;
    _news.clear();
    _newInvitations.clear();
    _newScheduled.clear();
    _untold.clear();
    _update();
  }

  /// Says nothing any more, not even to withdraw something.
  void close() {
    _level = NoticeLevel.off;
    _timer?.cancel();
    _shown.clear();
    _untold.clear();
  }

  void _forget(String chatId) {
    _news.remove(chatId);
    _untold.remove(chatId);
  }

  void _update() {
    final next = _notices();
    for (final key in [..._shown.keys]) {
      if (next.containsKey(key)) continue;
      _shown.remove(key);
      withdraw(key);
    }
    if (next.keys.any(_isUntold)) {
      _timer ??= Timer(pause, _tell);
    } else if (_timer == null) {
      _tell();
    }
  }

  bool _isUntold(String key) => key == ManyNotice.only
      ? _untold.any(
          (other) =>
              other != InvitationNotice.only && other != ScheduledNotice.only,
        )
      : _untold.contains(key);

  void _tell() {
    _timer = null;
    _forgetSeen();
    for (final MapEntry(:key, value: notice) in _notices().entries) {
      final before = _shown[key];
      final NoticeAlert alert;
      if (_isUntold(key)) {
        alert = _mayAlert(key) ? NoticeAlert.loud : NoticeAlert.quiet;
      } else if (before == null) {
        alert = NoticeAlert.quiet;
      } else if (before.looksLike(notice)) {
        continue;
      } else {
        alert = NoticeAlert.update;
      }
      _shown[key] = notice;
      show(notice, alert);
    }
    _untold.clear();
  }

  bool _mayAlert(String key) {
    final now = _now();
    // A clock that was set back does not silence anything for long.
    bool isWithin(DateTime time, Duration span) =>
        now.difference(time).abs() < span;
    _alerts.removeWhere((time) => !isWithin(time, _alertSpan));
    final last = _lastAlert[key];
    if (_alerts.length >= _mostAlerts ||
        last != null && isWithin(last, _chatRest)) {
      return false;
    }
    _lastAlert[key] = now;
    _alerts.add(now);
    return true;
  }

  Map<String, Notice> _notices() {
    if (_level == NoticeLevel.off) return const {};
    final isFull = _level == NoticeLevel.full;
    final byChat = <String, Notice>{};
    for (final MapEntry(key: id, value: news) in _news.entries) {
      if (_mails[id] case final mails?) {
        final told = [
          for (final mail in mails)
            if (news.contains(mail.id)) mail,
        ];
        final isProven = told.every((mail) => mail.mark == SenderMark.none);
        if (told.isNotEmpty) {
          byChat[id] = MailNotice(
            id,
            told.length,
            mail: isFull && isProven ? told.first : null,
          );
        }
        continue;
      }
      final chat = _chats[id];
      if (chat == null) continue;
      final messages = [
        for (final message in _unread[id] ?? const <Message>[])
          if (news.contains(message.id) && _isWanted(chat, message)) message,
      ];
      if (messages.isEmpty) continue;
      final newest = messages.first;
      byChat[id] = ChatNotice(
        id,
        messages.length,
        chat: isFull ? chat : null,
        message: isFull && _canBeQuoted(chat, newest) ? newest : null,
      );
    }
    final invitations = [
      for (final invitation in _invitations)
        if (_newInvitations.contains(invitation.chatId)) invitation,
    ];
    final scheduled = [
      for (final message in _scheduled)
        if (_newScheduled.contains(message.id)) message,
    ];
    return {
      if (scheduled.isNotEmpty)
        ScheduledNotice.only: ScheduledNotice(
          scheduled.length,
          areEarly: scheduled.every((m) => m.state == ScheduleState.sentEarly),
        ),
      if (byChat.length > mostChats)
        ManyNotice.only: ManyNotice(
          byChat.values.fold(0, (sum, notice) => sum + notice.count),
          byChat.length,
        )
      else
        ...byChat,
      if (invitations.isNotEmpty)
        InvitationNotice.only: InvitationNotice(
          invitations.length,
          inviterId: isFull && invitations.length == 1
              ? invitations.single.inviter.id
              : null,
        ),
    };
  }

  /// In an encrypted chat a message that nobody has proven to be from its
  /// sender carries a warning, for which a notice has no room. One that came
  /// through the confirmed bridge of its chat has none. The bridge is asked for
  /// too: when it has stopped, the list knows that before the messages do.
  static bool _canBeQuoted(Chat chat, Message message) =>
      switch (message.content) {
        TextContent() ||
        PollContent() ||
        StickerContent() ||
        PlaceContent() => true,
        _ => false,
      } &&
      (!chat.isEncrypted ||
          switch (message.protection) {
            Protection.confirmed => true,
            Protection.bridged => chat.bridge != null,
            _ => false,
          });
}
