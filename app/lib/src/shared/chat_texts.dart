// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../media/attachment_texts.dart';
import '../place/place_texts.dart';
import 'chat_names.dart';
import 'failure_text.dart';

/// Whether a message is something that its sender said. How sure that is, and
/// whether there is a newer version, is told about those.
bool saysSomething(MessageContent content) => switch (content) {
  TextContent() ||
  AttachmentContent() ||
  PollContent() ||
  PollEndedContent() ||
  StickerContent() ||
  PlaceContent() ||
  LivePlaceContent() => true,
  CallContent() ||
  RedactedContent() ||
  UndecryptableContent() ||
  UnsupportedContent() => false,
};

/// Chats, messages and times in words.
extension ChatTexts on AppLocalizations {
  /// The name alone on its line. Several are kept apart by marks, see
  /// [foreignName].
  String chatName(Chat? chat) {
    final name = chat?.shownName ?? '';
    if (name.isNotEmpty) return name;
    final people = chat == null ? const <String>[] : chatPeople(chat);
    return switch (people) {
      [] => switch (chat?.personId) {
        // Nobody could tell whose name that is.
        final id? => personName(Person(id, '')),
        null => chatNameless,
      },
      [final one] => one,
      _ => people.map(foreignName).join(', '),
    };
  }

  /// The same in a row of the list, which is narrow. The end of an ID tells two
  /// people apart, so it must not be cut off. The service is said beside it.
  String chatRowName(Chat chat) => switch (chat) {
    Chat(looksDirect: true, nameless: [final mark])
        when chat.shownName.isEmpty =>
      personShort(foreignId(mark.tail)),
    _ => chatName(chat),
  };

  /// The others in a chat, by name or by what stands for one.
  List<String> chatPeople(Chat chat) => [
    ...chat.shownPeople,
    for (final mark in chat.nameless) _unnamed(mark),
  ];

  /// A chat that is gone, by the name it had.
  String endedName(ChatEnding ending) {
    return groupTitle(ending.name);
  }

  /// The name that somebody gave a group which the user is not in.
  String groupTitle(String? name) {
    final clean = cleanPersonName(name ?? '', null);
    return clean.isEmpty ? chatNameless : clean;
  }

  /// The members below the name of a group, or null if none is known.
  String? members(Chat chat) {
    final people = chatPeople(chat);
    return people.isEmpty ? null : people.map(foreignName).join(', ');
  }

  /// What stands for somebody without a name.
  String _unnamed(PersonMark mark) => switch (mark.service) {
    null => personUnnamed(foreignId(mark.tail)),
    final service => personAtService(
      foreignName(service),
      foreignId(mark.tail),
    ),
  };

  /// What tells somebody from others of the same name, beside or below it: their
  /// ID, if a person can read it. The whole ID of everybody stands on the page
  /// about them.
  String personAddress(Person person) => switch (person.mark) {
    null => foreignId(person.id),
    PersonMark(:final tail, :final service?) =>
      '${foreignName(service)} ·${foreignId(tail)}',
    // With the server: it must not look like somebody at a service.
    PersonMark(:final tail) => foreignId(
      ['@…$tail', ...person.id.split(':').skip(1)].join(':'),
    ),
  };

  /// Somebody by name and by what tells them apart. The name is only what they
  /// call themselves.
  String person(Person person) {
    final name = person.shownName;
    return name.isEmpty
        ? personName(person)
        : name == person.id
        ? foreignId(name)
        : '${foreignName(name)} (${personAddress(person)})';
  }

  /// Who wrote a message. More than the name stands there where that does not
  /// say it.
  String sender(Message message) => personName(
    message.sender,
    isShared: _needsId(message, message.sender.shownName),
  );

  /// Whether [name] does not say who wrote it: somebody else has it as well, or
  /// it is the word for the user, who can have written at the service.
  bool _needsId(Message message, String name) =>
      message.isNameShared || comparableName(name) == comparableName(you);

  /// The same in [chat], where the user can have written at the service itself.
  String senderIn(Chat? chat, Message message) =>
      chat?.bridge?.own.contains(message.senderId) ?? false
      ? you
      : sender(message);

  /// The same for the first line of a bubble, which has little room: what tells
  /// somebody apart comes only where the name does not say who it is, and alone
  /// where there is none. Every name beside a message is asked for here.
  ({String name, String? id}) nameInBubble(Chat? chat, Message message) {
    final own = chat?.bridge?.own.contains(message.senderId) ?? false;
    if (own) return (name: you, id: null);
    final person = message.sender;
    final name = person.shownName;
    final isShared = _needsId(message, name);
    // Whoever has a sign for that has it in the name already.
    if (person.mark?.service != null || name.isEmpty && person.mark != null) {
      return (name: personName(person, isShared: isShared), id: null);
    }
    final id = person.mark == null ? shortId(person.id) : personAddress(person);
    return name.isEmpty || name == person.id
        ? (name: '', id: id)
        : (
            name: foreignName(name),
            id: isShared || isNumberLike(name) ? id : null,
          );
  }

  /// Whether a message needs the name of its sender. In a chat with one person
  /// it does not, unless somebody else wrote it, who has left since.
  bool namesSender(Chat chat, Message message) => chat.namesSenderOf(message);

  /// A call at a service. Only for a moment, [isNow], somebody can still take it.
  String call(CallContent call, {bool isNow = false}) => [
    switch (call) {
      CallContent(step: CallStep.missed, isVideo: true) =>
        contentCallMissedVideo,
      CallContent(step: CallStep.missed) => contentCallMissed,
      CallContent(isVideo: true) => contentCallVideo,
      _ => contentCall,
    },
    if (isNow) callAnswerIn(foreignName(call.service)),
    ?call.length,
  ].join(' · ');

  /// A message on a line anywhere: in the list, a quote, a notice. Where
  /// somebody is belongs only into the conversation, see [contentInFull].
  String content(MessageContent content) => switch (content) {
    TextContent(:final words) => words,
    final AttachmentContent file => attachment(file),
    PollContent(:final question) => contentPoll(_oneLine(question)),
    final CallContent call => this.call(call),
    PollEndedContent(isConfirmed: false) => contentPollEndClaimed,
    PollEndedContent(:final question?) => contentPollEndedOf(
      _oneLine(question),
    ),
    PollEndedContent() => contentPollEnded,
    StickerContent(:final name) =>
      name.isEmpty ? contentSticker : contentStickerNamed(_oneLine(name)),
    PlaceContent(:final isOwnPlace) => isOwnPlace ? contentPlace : placeOther,
    LivePlaceContent() => contentPlaceLive(Brand.shortName),
    RedactedContent() => contentDeleted,
    UndecryptableContent() => contentLocked,
    UnsupportedContent() => contentUnsupported(Brand.shortName),
  };

  /// The same in the conversation, with the coordinates of a place and how exact
  /// they are. What its sender calls it stands after them and can be false.
  String contentInFull(MessageContent content) => switch (content) {
    final PlaceContent place => _placeAt(
      place,
      [
        placeCoordinates(place.point),
        ?placeAccuracy(place.point),
        if (place.description case final name?) _oneLine(name),
      ].join(' · '),
    ),
    _ => this.content(content),
  };

  /// "Location" only for where somebody says they are, "Place" for any other.
  String _placeAt(PlaceContent place, String words) =>
      place.isOwnPlace ? contentPlaceAt(words) : placeOtherAt(words);

  /// The words of the sender that stand somewhere in [contentInFull]. Null if
  /// all of it is from this app.
  static String? wordsIn(MessageContent content) => switch (content) {
    TextContent(:final text) => text,
    AttachmentContent(:final caption) => caption,
    PollContent(:final question) => question,
    StickerContent(:final name) => name,
    PlaceContent(:final description) => description,
    _ => null,
  };

  /// What was found, with a word about what it is if that is no text. The
  /// second value is where [text] begins.
  (String, int) hit(MessageContent? content, String text) {
    // As it is, also with a space at its end: its places count.
    final own = '\u2068$text\u2069';
    final line = switch (content) {
      PollContent() => contentPoll(own),
      StickerContent() => contentStickerNamed(own),
      final PlaceContent place => _placeAt(place, own),
      _ => text,
    };
    return (line, line.lastIndexOf(text));
  }

  /// Somebody by name alone, inside a sentence. With what tells them apart if
  /// others have the name too: if it [isShared], or one of the [shared] ones,
  /// which are given as [comparableName] returns them. A telephone number that
  /// somebody has only given themselves is no name either.
  String personName(
    Person person, {
    Set<String> shared = const {},
    bool isShared = false,
  }) {
    final name = person.shownName;
    final mark = person.mark;
    if (name.isEmpty) {
      return mark == null ? foreignId(person.id) : _unnamed(mark);
    }
    final service = mark?.service;
    return !isShared &&
            !shared.contains(comparableName(name)) &&
            (service != null || !isNumberLike(name))
        ? foreignName(name)
        : service == null
        ? this.person(person)
        : '${foreignName(name)} ·${foreignId(mark!.tail)}';
  }

  String personNames(
    Iterable<Person> people, {
    Set<String> shared = const {},
  }) => people.map((p) => personName(p, shared: shared)).join(', ');

  /// The name of somebody whose [personAddress] can stand beside or below it.
  String personHeading(Person person) => person.shownName.isNotEmpty
      ? person.shownName
      : switch (person.mark) {
          null => contactTitle,
          final mark => _unnamed(mark),
        };

  /// Below [personHeading]. Null where the name is enough, and where the heading
  /// says it already.
  String? personDetail(Person person, {bool isShared = false}) =>
      person.shownName.isEmpty
      ? (person.mark == null ? foreignId(person.id) : null)
      : isShared || person.mark?.service == null && isNumberLike(person.name)
      ? personAddress(person)
      : null;

  /// The text in the conversation. A deleted message says who deleted it, if
  /// that was not its sender, and why.
  String words(Message message, {required String? ownId}) =>
      _deletion(message, ownId: ownId) ?? contentInFull(message.content);

  String? _deletion(Message message, {required String? ownId}) {
    if (message.content case RedactedContent(
      :final byId,
      :final byName,
      :final byMark,
      :final reason,
    )) {
      final deleted = byId == null || byId == message.senderId
          ? contentDeleted
          : byId == ownId
          ? deletedByYou
          : deletedBy(personName(Person(byId, byName ?? '', mark: byMark)));
      final why = _oneLine(reason ?? '');
      return why.isEmpty ? deleted : deletedReason(deleted, why);
    }
    return null;
  }

  /// What somebody else wrote, inside a sentence.
  static String _oneLine(String text) {
    final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.isEmpty ? '' : '\u2068$line\u2069';
  }

  String said(String reason) => _oneLine(reason);

  /// A quoted message.
  String quoted(MessageReference reference, {required String? ownId}) =>
      switch (reference.state) {
        ReferenceState.notLoaded => quoteLoading,
        ReferenceState.missing => quoteMissing,
        ReferenceState.found =>
          (_deletion(reference.message!, ownId: ownId) ??
                  content(reference.message!.content))
              .replaceAll(RegExp(r'\s+'), ' '),
      };

  /// A foreign symbol cannot turn the words around it either.
  String _symbol(String symbol) => foreignName(symbol);

  String reaction(
    Reaction reaction, {
    required String? ownId,
    Set<String> shared = const {},
  }) {
    final symbol = _symbol(reaction.symbol);
    final others = personNames(
      reaction.people.where(
        (p) => p.id != ownId && !reaction.ownAtService.contains(p.id),
      ),
      shared: shared,
    );
    return !reaction.isOwn
        ? reactionTheirs(others, symbol)
        : others.isEmpty
        ? reactionOnlyMine(symbol)
        : reactionMine(others, symbol);
  }

  /// Who chose the same symbol, for a glance.
  String reactors(
    Reaction reaction, {
    required String? ownId,
    Set<String> shared = const {},
  }) => [
    if (reaction.isOwn) you,
    ...reaction.people
        .where((p) => p.id != ownId && !reaction.ownAtService.contains(p.id))
        .take(12)
        .map((p) => personName(p, shared: shared)),
    if (reaction.count > 13) '+${reaction.count - 13}',
  ].join(', ');

  String failedChange(PendingChange change) => switch (change.kind) {
    ChangeKind.edit => changeFailedEdit,
    ChangeKind.reaction => changeFailedReaction(_symbol(change.text ?? '')),
    ChangeKind.takeBackReaction => changeFailedTakeBack(
      _symbol(change.text ?? ''),
    ),
    ChangeKind.delete => changeFailedDelete,
    ChangeKind.pin => changeFailedPin,
    ChangeKind.unpin => changeFailedUnpin,
    ChangeKind.vote => changeFailedVote,
  };

  /// Who is writing, or null.
  String? typing(
    List<Person> people, {
    required bool isDirect,
    Set<String> shared = const {},
  }) => switch (people) {
    [] => null,
    [_] when isDirect => typingDirect,
    [final one] => typingOne(personName(one, shared: shared)),
    [final one, final two] => typingTwo(
      personName(one, shared: shared),
      personName(two, shared: shared),
    ),
    _ => typingMany,
  };

  String author(Message message) => message.isMine ? you : sender(message);

  /// Whoever has no name yet can get one in a moment. Until then the text alone
  /// says more than what would stand for them.
  static bool _hasWriter(Chat chat, Message message) =>
      message.sender.shownName.isNotEmpty ||
      message.sender.mark == null ||
      (chat.bridge?.own.contains(message.senderId) ?? false);

  /// The last message for the list, on one line.
  String preview(Chat chat) {
    final message = chat.lastMessage;
    if (chat.isWithBot) return bridgeBotChat;
    if (message == null) {
      return chat.isLastUnknown ? chatNotLooked : conversationEmpty;
    }
    if (message.delivery == Delivery.failed) return sendFailed;
    final isLocked = message.content is UndecryptableContent;
    final text = isLocked
        ? previewLocked
        : content(message.content).replaceAll(RegExp(r'\s+'), ' ');
    return message.unreached != null ||
            message.report?.answer == ServiceAnswer.refused &&
                message.content is! RedactedContent
        ? previewNotReached(text)
        : isLocked
        ? text
        : message.delivery != null
        ? previewOwn(text)
        : namesSender(chat, message) && _hasWriter(chat, message)
        ? previewFrom(senderIn(chat, message), text)
        : text;
  }

  /// Whether the whole chat says that its senders are not confirmed: its bridge,
  /// which the user has confirmed, does not identify itself. Then it is not said
  /// again at each message, see [Message.isBridgeUnsigned].
  static bool saysUnsigned(BridgeCheck? bridge) =>
      bridge?.service != null && bridge!.trust == BridgeTrust.unsigned;

  /// What is known about who wrote [message]. The bridge is that of the chat.
  String origin(Message message, BridgeCheck? bridge) =>
      switch (message.protection) {
        Protection.none => protectionNone,
        Protection.unconfirmed => protectionUnconfirmed,
        Protection.restored => protectionRestored,
        Protection.bridged => _bridged(
          message,
          bridge?.service ?? anotherService,
        ),
        Protection.confirmed => protectionConfirmed,
      };

  String _bridged(Message message, String service) => !message.isMine
      ? protectionBridged(service)
      : message.edit?.isBridged ?? false
      ? protectionBridgedChange(service)
      : protectionBridgedOwn(service);

  /// That a message was changed, and where if that was not here.
  String editedMark(Message message, BridgeCheck? bridge) =>
      message.isMine && (message.edit?.isBridged ?? false)
      ? editedAt(bridge?.service ?? anotherService)
      : edited;

  /// Whom an own message has not reached, through [bridge] if the chat has one.
  String? notReached(Message message, BridgeCheck? bridge) =>
      switch (message.unreached) {
        null => null,
        Unreached.everybody when bridge == null => notReachedNobody,
        Unreached.change => notReachedChange,
        _ => switch (bridge?.service) {
          final service? => notReachedService(service),
          null => notReachedBridge,
        },
      };

  /// What became of an own message at its service, or of its deletion. Null
  /// where it has arrived, which its sign says.
  String? reported(Message message, BridgeCheck? bridge) {
    final service = bridge?.service ?? anotherService;
    final isDeleted = message.content is RedactedContent;
    return switch (message.report?.answer) {
      null || ServiceAnswer.arrived => null,
      ServiceAnswer.trying => serviceTrying(service),
      ServiceAnswer.unsure =>
        isDeleted ? serviceKeptUnsure(service) : serviceUnsure(service),
      ServiceAnswer.refused =>
        isDeleted ? serviceKept(service) : serviceRefused(service),
    };
  }

  /// The same for a [change] that the server has, or why it has it not.
  String changeProblem(PendingChange change, BridgeCheck? bridge) =>
      switch (change.report?.answer) {
        null => failedChange(change),
        ServiceAnswer.unsure => serviceChangeUnsure(
          bridge?.service ?? anotherService,
        ),
        _ => serviceChangeRefused(bridge?.service ?? anotherService),
      };

  /// Why, and what helps. Never a guess: what is not known is not said.
  String whyNotThere(ServiceReport report, String service) => [
    switch (report.fault) {
      ServiceFault.noKeys => whyNoKeys(service),
      ServiceFault.untrustedDevice => whyUntrustedDevice(service),
      ServiceFault.tooLarge => whyTooLarge(service),
      ServiceFault.tooLong => whyTooLong(service),
      ServiceFault.notSupported => whyNotSupported(service),
      ServiceFault.signedOut => whySignedOut(service),
      ServiceFault.notAllowed => whyNotAllowed(service),
      ServiceFault.limited => whyLimited(service),
      ServiceFault.unreachable => whyUnreachable(service),
      ServiceFault.changeTooLate ||
      ServiceFault.changedTooOften ||
      ServiceFault.notThere ||
      // Then it is not sure either that it did not.
      null =>
        report.answer == ServiceAnswer.unsure ? null : whyUnknown(service),
    },
    if (report.answer == ServiceAnswer.unsure) whyLookFirst(service),
  ].nonNulls.join(' ');

  String whyNotChanged(ServiceReport report, String service) => [
    switch (report.fault) {
      ServiceFault.changeTooLate => whyChangeTooLate(service),
      ServiceFault.changedTooOften => whyChangedTooOften(service),
      ServiceFault.notThere => whyChangeNowhere(service),
      ServiceFault.noKeys => whyNoKeys(service),
      ServiceFault.signedOut => whySignedOut(service),
      ServiceFault.unreachable => whyUnreachable(service),
      _ => report.answer == ServiceAnswer.unsure ? null : whyChange(service),
    },
    if (report.answer == ServiceAnswer.unsure) whyChangeUnsure(service),
  ].nonNulls.join(' ');

  /// Whether a clock here goes to 24: the system can ask for it, and some
  /// languages always do.
  bool countsTo24(BuildContext context) =>
      MediaQuery.alwaysUse24HourFormatOf(context) ||
      !DateFormat.jm(localeName).pattern!.contains('a');

  String clock(BuildContext context, DateTime time) =>
      (countsTo24(context)
              ? DateFormat.Hm(localeName)
              : DateFormat.jm(localeName))
          .format(time.toLocal());

  /// The time today, otherwise the day: short enough for the list.
  String listTime(BuildContext context, DateTime time, DateTime now) =>
      switch (_daysAgo(time, now)) {
        <= 0 => clock(context, time),
        1 => yesterday,
        < 7 => DateFormat.EEEE(localeName).format(time.toLocal()),
        _ => listDate(time, now),
      };

  /// The time, with the day if that was not today.
  String moment(BuildContext context, DateTime time, DateTime now) =>
      _daysAgo(time, now) <= 0
      ? clock(context, time)
      : '${day(time, now)}, ${clock(context, time)}';

  /// The day within a year, before that only the month.
  @visibleForTesting
  String listDate(DateTime time, DateTime now) =>
      (_daysAgo(time, now) < 365
              ? DateFormat.MMMd(localeName)
              : DateFormat.yM(localeName))
          .format(time.toLocal());

  /// The whole date where [listTime] leaves something out. Read aloud.
  String? listTimeSpoken(DateTime time, DateTime now) => _daysAgo(time, now) < 7
      ? null
      : DateFormat.yMMMMd(localeName).format(time.toLocal());

  String day(DateTime time, DateTime now) {
    final local = time.toLocal();
    return switch (_daysAgo(time, now)) {
      0 => today,
      1 => yesterday,
      > 1 && < 7 => DateFormat.EEEE(localeName).format(local),
      _ when local.year == now.toLocal().year => DateFormat.MMMMd(
        localeName,
      ).format(local),
      _ => DateFormat.yMMMMd(localeName).format(local),
    };
  }

  /// Calendar days, also across a change of the clock.
  static int _daysAgo(DateTime time, DateTime now) {
    final (a, b) = (time.toLocal(), now.toLocal());
    return DateTime.utc(
      b.year,
      b.month,
      b.day,
    ).difference(DateTime.utc(a.year, a.month, a.day)).inDays;
  }
}
