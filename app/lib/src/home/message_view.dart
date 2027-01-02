// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/emoji.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../chats/timeline_rows.dart';
import '../lanes/lane_lines.dart';
import '../lanes/lane_tabs.dart' show MessageLane;
import '../media/attachment_status.dart';
import '../media/attachment_texts.dart';
import '../media/heard_voices.dart';
import '../media/message_media.dart';
import '../media/sound_views.dart';
import '../messages/link_previews.dart';
import '../messages/link_view.dart';
import '../messages/place_view.dart';
import '../messages/poll_view.dart';
import '../messages/sticker_view.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import 'locked_line.dart';

/// What can be done with the messages of a conversation.
abstract interface class MessageActions {
  /// Of an album all of it is meant, unless the menu is for [one] picture.
  void openMenu(Message message, Rect place, {bool one = false});

  /// Its picture in large, or what can be done with its file.
  void openAttachment(Message message);

  /// Hands its file out at once, as this system keeps files.
  void keepAttachment(Message message);

  /// What a warning about its file means.
  void explainAttachment(Message message);

  /// For own pictures that the server refused because of their size.
  void sendSmaller(List<Message> messages);

  /// Only the symbols, beside the message.
  void openReactions(Message message, Rect place);
  void openDetails(Message message);

  /// The page of whoever wrote it.
  void openSender(Message message);
  void openLink(Uri address, {Set<LinkDoubt> doubts});

  /// Puts the code of a message into the clipboard.
  void copyCode(String code);

  /// The way to a map, which first says where it leads.
  void openPlace(PlaceContent place);

  /// Chooses an answer of a poll, or takes it back.
  void chooseAnswer(Message message, String optionId);
  void showVotes(Message message);

  /// To the poll that a message ends.
  void showPoll(String pollId);
  void reply(Message message);

  /// Writes to the thread that begins with this message.
  void replyInThread(Message message);
  void showAnswered(Message message);

  /// To the newer (-1) or older (1) message of its lane.
  void followLane(Message message, int by);

  /// Adds the symbol, or takes the own one back.
  void toggleReaction(Message message, String symbol, {Rect? from});

  /// For a message or one of its changes.
  void retry(String id);

  /// Once more what has reached nobody. Oldest first.
  void sendAgain(List<Message> messages);

  /// Why its service has not taken a message, or its change [changeId].
  void explain(Message message, {String? changeId});
  void takeBack(String id);
}

extension on AttachmentKind {
  /// Shown as a picture, on which nothing else says how far it is.
  bool get isSeen =>
      this == AttachmentKind.picture || this == AttachmentKind.video;
}

/// Whether another size can help a picture that was too large. An animation
/// keeps its size.
bool canBeSmaller(Message message) => switch (message.content) {
  AttachmentContent(kind: AttachmentKind.picture, :final type) =>
    type != 'image/gif',
  _ => false,
};

/// One message or album with everything that belongs to it.
class MessageView extends ConsumerWidget {
  const MessageView({
    super.key,
    required this.chatId,
    required this.row,
    required this.gone,
    this.chosen,
    required this.startsNew,
    this.newFrom,
    required this.endsBlock,
    required this.now,
    required this.chat,
    required this.ownId,
    required this.sharedNames,
    required this.isMember,
    required this.canReply,
    this.canStartThread = false,
    this.wayLabel,
    this.lane,
    this.showsLane = true,
    this.startsLane = false,
    this.startsChat = false,
    this.spokenWay,
    this.wayColor,
    this.beside,
    this.silence,
    this.saysSent = true,
    this.isSeenHere = false,
    this.showsReaders = true,
    this.readEdge,
    required this.canReact,
    this.poll,
    required this.arriving,
    this.found,
    this.isCurrentHit = false,
    required this.actions,
  });

  final String chatId;
  final MessageRow row;

  /// IDs of what is deleted for the eye, while that can still be undone.
  final Set<String> gone;

  /// In an album, the key of the message that the keyboard is at.
  final String? chosen;

  /// The line above the first unread message, and the end before it.
  final bool startsNew;

  /// The key of that message.
  final String? newFrom;
  final bool endsBlock;
  final DateTime now;
  final Chat? chat;
  final String? ownId;

  /// Names that do not say who somebody is, see [TimelineView.sharedNames].
  final Set<String> sharedNames;

  /// Who is out of the chat can only read.
  final bool isMember;
  final bool canReply;

  /// Whether a thread can branch off here, or goes on from here.
  final bool canStartThread;

  /// Stands above it where another way to the same person goes on.
  final Widget? wayLabel;

  /// The thread it stands in. Null in the main lane.
  final MessageLane? lane;

  /// Whether it may be written above. A screen reader always hears it.
  final bool showsLane;

  /// The oldest message here of its thread. Further on the line beside the
  /// messages says which thread they are in, if there is one.
  final bool startsLane;

  /// Nothing came before it in this chat.
  final bool startsChat;

  /// The service through which it came, for a screen reader: it does not see the
  /// line beside it. Null where there is only one.
  final String? spokenWay;

  /// Of the service, where no line says it, see [AppBubble.way].
  final Color? wayColor;

  /// What the lanes do beside it. Null where none are shown.
  final RowLanes? beside;

  /// How long nobody had written before it, in any lane.
  final Duration? silence;

  /// Whether an own message still says that it is out, see [unreadOwn].
  final bool saysSent;

  /// Whether the other person has seen everything up to here, while only one
  /// lane is shown. That can be another message than in the whole chat.
  final bool isSeenHere;

  /// Whether those who have read up to here stand beside its time.
  final bool showsReaders;

  /// The colour of the service on which they have, if somebody is here in
  /// several ways. They can have read up to another place in each.
  final Color? readEdge;
  final bool canReact;

  /// Only of a poll.
  final PollWays? poll;

  /// The reaction that is flying here.
  final String? arriving;

  /// What somebody searches for in this chat now.
  final SearchQuery? found;

  /// The hit that the search is at.
  final bool isCurrentHit;
  final MessageActions actions;

  /// What it leaves free on both sides: as much as the field below.
  static const side = 14.0;

  /// Between two people, and between messages of the same person. That is a thin
  /// line, the same with every density.
  static const _gap = 8.0, _near = 1.0;

  /// More would hide the conversation behind them.
  static const _mostReactions = 8;

  Widget _locked(AppLocalizations texts) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: side),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (row.startsDay) AppDayLabel(texts.day(row.message.time, now)),
        ?wayLabel,
        for (final (i, part) in _lockedParts.indexed) ...[
          if (startsNew && i == _lockedParts.length - 1)
            AppNewLabel(texts.newMessages),
          LockedLine(
            chatId: chatId,
            messages: part,
            sharedNames: sharedNames,
            now: now,
          ),
        ],
      ],
    ),
  );

  /// Nobody has written it, so it is no bubble.
  Widget _call(BuildContext context, AppLocalizations texts, CallContent call) {
    final message = row.message;
    final chat = this.chat;
    final names =
        chat != null && !message.isMine && texts.namesSender(chat, message);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: side),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (row.startsDay) AppDayLabel(texts.day(message.time, now)),
          ?wayLabel,
          if (startsNew) AppNewLabel(texts.newMessages),
          AppEventLine(
            text: [
              if (names) texts.senderIn(chat, message),
              texts.call(
                call,
                isNow: !message.isMine && call.isRinging(message.time, now),
              ),
              texts.clock(context, message.time),
            ].join(' · '),
            onPressed: () => actions.openDetails(message),
          ),
        ],
      ),
    );
  }

  /// Those before the first new one, if there are any, and the others.
  List<List<Message>> get _lockedParts {
    final all = row.messages;
    final first = startsNew ? all.indexWhere((m) => m.key == newFrom) : 0;
    return [if (first > 0) all.sublist(0, first), all.sublist(max(0, first))];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final message = row.message;
    final chat = this.chat;
    if (row.isLocked) return _locked(texts);
    if (message.content case final CallContent call
        when !gone.contains(message.id)) {
      return _call(context, texts, call);
    }
    final isMine = message.isMine;
    final isFirst = row.isFirst || startsNew;
    final isLast = row.isLast || endsBlock;
    final messages = row.messages;
    final isAlbum = row.album.isNotEmpty;
    final isGone = messages.every((m) => gone.contains(m.id));
    final file = switch (message.content) {
      final AttachmentContent content when !isGone => content,
      _ => null,
    };
    final place = switch (message.content) {
      final PlaceContent content when !isGone => content,
      _ => null,
    };
    final sticker = switch (message.content) {
      final StickerContent content when !isGone => content,
      _ => null,
    };
    final poll = switch (message.content) {
      final PollContent content when !isGone => content,
      _ => null,
    };
    // Only what is known to be this poll leads there.
    final endedPoll = switch (message.content) {
      PollEndedContent(:final pollId, isConfirmed: true) when !isGone => pollId,
      _ => null,
    };
    final isResultShown = ref.watch(
      shownResultsProvider.select((shown) => shown.contains(message.key)),
    );
    final isText = file != null || message.content is TextContent && !isGone;
    final isSaid = !isGone && saysSomething(message.content);
    final isPlain = isText || isSaid && message.content.isNews;
    final isDeleted = isGone || message.content is RedactedContent;
    // Of a chat that is not known yet, nobody can say that it is not encrypted.
    final preview = switch (message.content) {
      TextContent(:final preview?)
          when !isGone &&
              ref
                  .watch(linkPreviewsProvider)
                  .isShown(isEncrypted: chat?.isEncrypted ?? true) =>
        preview,
      _ => null,
    };
    final refused = [
      for (final m in messages)
        if (m.delivery == Delivery.failed) m,
    ];
    final failed = refused.isNotEmpty;
    // What waits is about this device. In a chat that has ended nothing does.
    final changes = {
      if (isMember)
        for (final m in messages)
          for (final change in m.pending)
            if (change.delivery == Delivery.sending) change.kind,
    };
    final isSending =
        isMember && messages.any((m) => m.delivery == Delivery.sending);
    final isGoing = isGone || changes.contains(ChangeKind.delete);
    final time = texts.clock(context, message.time);
    // Among others that came from people themselves it has to say this.
    final origin = row.isLoneBackup ? texts.messageRestored : null;
    final shownTime = [?origin, time].join(' · ');
    // In a chat without encryption the header says it once for all, and a text
    // that is deleted or locked already says what is wrong with it.
    final bridge = ref.watch(
      timelineProvider(chatId).select((view) => view.state.bridge),
    );
    final doubt = !isSaid
        ? null
        : switch (message.protection) {
            Protection.none when chat?.isEncrypted ?? true =>
              texts.messageUnencrypted,
            // Another device of the user says it in the details only. What a
            // bridge calls theirs may not look like that.
            Protection.unconfirmed
                when (!isMine || message.isAtService) &&
                    !(message.isBridgeUnsigned &&
                        ChatTexts.saysUnsigned(bridge)) =>
              texts.messageUnconfirmed,
            _ => null,
          };
    final hidden = isSaid && (message.edit?.hidesNewer ?? false)
        ? texts.editHidden
        : null;
    // The sticker itself has no room for these words.
    final open = sticker?.picture.cameUnencrypted ?? false
        ? texts.attachmentUnencrypted
        : null;
    final problems = {
      if (file != null || sticker != null)
        for (final m in refused)
          m: ref
              .watch(
                attachmentStatusProvider((
                  chatId: chatId,
                  messageKey: m.key,
                  part: AttachmentPart.full,
                )),
              )
              ?.problem,
    };
    // The same again would end the same.
    final tooLarge = [
      for (final MapEntry(key: m, value: problem) in problems.entries)
        if (problem == AttachmentProblem.tooLarge) m,
    ];
    final share = isSending ? _share(ref, texts) : null;
    final state = failed
        ? problems[refused.first] == null
              ? texts.sendFailed
              : texts.sendProblem(problems[refused.first])
        : isGoing
        ? texts.deleteWaits
        : isSending
        ? share ?? texts.sending
        : null;
    final text = isGone
        ? texts.contentDeleted
        : file?.caption ?? texts.words(message, ownId: ownId);
    final formatted = switch (message.content) {
      TextContent(:final formatted?) when !isGone => formatted.blocks,
      _ => null,
    };
    // What was found, where the words of the sender begin at [start].
    List<TextRange> marksFrom(int start) => [
      if (isSaid)
        for (final mark
            in found?.marksIn(ChatTexts.wordsIn(message.content) ?? '') ??
                const <TextMark>[])
          TextRange(start: start + mark.start, end: start + mark.end),
    ];
    // What a screen reader says instead of the pictures.
    final spoken = file == null
        ? text
        : [
            if (isAlbum)
              texts.album(messages)
            else if (file.kind == AttachmentKind.file)
              texts.fileName(file),
            if (file.kind == AttachmentKind.voice)
              [
                texts.attachmentVoice,
                if (file.duration case final time?) texts.spokenLength(time),
                if (ref.watch(
                  heardVoicesProvider.select((h) => h.isUnheard(message)),
                ))
                  texts.playUnheard,
              ].join(', ')
            else if (!isAlbum)
              texts.fileFacts(file),
            if (text.isNotEmpty) text,
            if (messages.any(_cameUnencrypted)) texts.attachmentUnencrypted,
          ].join('. ');
    final answered = isDeleted ? null : message.replyTo;
    final quoted = answered == null
        ? null
        : texts.quoted(answered, ownId: ownId);
    final quotedMessage = answered?.message;
    final edit = isSaid ? message.edit : null;
    final mark = edit == null
        ? null
        : changes.contains(ChangeKind.edit)
        ? texts.editWaits
        : texts.editedMark(message, bridge);
    final reactions = isDeleted ? const <Reaction>[] : _merged(messages);
    // Below a message of somebody else in a chat with one person, or with
    // their own, it would say nothing new.
    final contact = chat != null && chat.looksDirect
        ? chat.personId ?? chat.id
        : null;
    final readers = <Person>{
      for (final receipt in messages.expand((m) => m.readBy))
        if (receipt.person.id != message.senderId &&
            (isMine ||
                !(chat?.looksDirect ?? false) ||
                chat!.isUnexpected(receipt.person.id)) &&
            (showsReaders || (chat?.isUnexpected(receipt.person.id) ?? false)))
          receipt.person,
      if (isSeenHere && isMine && contact != null) Person(contact, ''),
    };
    // They are called and look here as at the top, whatever a service says.
    final contactName = contact != null && readers.any((r) => r.id == contact)
        ? ref.watch(
            personLineProvider(chatId)
                .select((line) => texts.chatName(line ?? chat)),
          )
        : null;
    String nameOf(Person reader) => contactName != null && reader.id == contact
        ? contactName
        : texts.personNames([reader], shared: sharedNames);
    final read = readers.isEmpty || isGone
        ? null
        : texts.readBy(
            readers.length == 1
                ? nameOf(readers.single)
                : texts.personNames(readers, shared: sharedNames),
          );
    // In place of anything that could look as if it had arrived.
    final missed = messages.where((m) => m.unreached != null).toList();
    final unreached = missed.isEmpty || isGone
        ? null
        : texts.notReached(missed.first, bridge);
    final canSendAgain =
        unreached != null &&
        ref.watch(
          timelineProvider(chatId)
              .select((view) => missed.every(view.canSendAgain)),
        );
    // What the bridge has said comes after what is known for certain.
    final reported = failed || isSending || unreached != null || isGone
        ? null
        : messages.where((m) => texts.reported(m, bridge) != null).firstOrNull;
    final answer = reported?.report?.answer;
    final atService = reported == null
        ? null
        : texts.reported(reported, bridge);
    final canTryAgain =
        answer == ServiceAnswer.refused &&
        ref.watch(
          timelineProvider(chatId)
              .select((view) => messages.every(view.canTryAgain)),
        );
    // What needs words stands below the bubble. Everything else is at the end of
    // its last line.
    final reasons = [
      if (failed) ?state,
      ?unreached,
      ?atService,
      ?doubt,
      ?hidden,
      ?open,
    ];
    final isOnlyTrying = answer == ServiceAnswer.trying && reasons.length == 1;
    final note = reasons.isEmpty
        ? null
        : AppMessageNote(
            text: reasons.join(' · '),
            icon: isOnlyTrying ? AppIcons.clock : AppIcons.warning,
            warns: !isOnlyTrying,
            atEnd: isMine,
            actions: [
              if (canTryAgain)
                AppTextLink(
                  label: texts.retry,
                  onPressed: () => actions.sendAgain(messages),
                ),
              if (reported != null && answer != ServiceAnswer.trying)
                AppTextLink(
                  label: texts.whyButton,
                  onPressed: () => actions.explain(reported),
                ),
              if (canSendAgain)
                AppTextLink(
                  label: texts.retry,
                  onPressed: () => actions.sendAgain(missed),
                ),
              if (failed)
                ..._again(
                  texts,
                  [for (final m in refused) m.id],
                  texts.takeBack,
                  again: [
                    for (final m in refused)
                      if (!tooLarge.contains(m)) m.id,
                  ],
                  smaller: tooLarge.where(canBeSmaller).toList(),
                ),
            ],
          );
    final isGroup = chat != null && !chat.looksDirect;
    final corner = AppBubbleCorner(
      places: isGroup
          ? AppReaders.most
          : isMine
          ? 1
          : 0,
      keepsPlaces: isMine,
      readHere: read == null
          ? null
          : AppReadHere(
              [
                for (final reader in readers)
                  AppReader(
                    reader.id,
                    nameOf(reader),
                    edge: readEdge,
                    picture: (size) => reader.id == contact
                        ? _ContactFace(chatId, chat: chat, size: size)
                        : PersonAvatar(reader, chatId: chatId, size: size),
                  ),
              ],
              names: read,
              onPressed: () => actions.openDetails(message),
            ),
      mark: mark,
      onMark: edit == null ? null : () => actions.openDetails(message),
      time: isGoing
          ? texts.deleteWaits
          // A file says it itself.
          : file == null || file.kind.isSeen
          ? share ?? shownTime
          : shownTime,
      sign:
          failed || unreached != null || (reported?.report?.isFailure ?? false)
          ? AppBubbleSign.problem
          : isSending || isGoing || answer == ServiceAnswer.trying
          ? AppBubbleSign.waiting
          // In a chat that has ended some have never left.
          : saysSent && messages.every((m) => m.delivery == Delivery.sent)
          ? AppBubbleSign.sent
          : null,
    );
    final sender =
        chat != null && texts.namesSender(chat, message) && !isMine && isFirst
        ? texts.nameInBubble(chat, message)
        : null;
    // What a bridge calls theirs has no page of its own.
    final leadsToSender =
        chat != null &&
        !chat.isDirect &&
        sender != null &&
        !(chat.bridge?.own.contains(message.senderId) ?? false);
    final silence = beside == null || this.silence == null
        ? null
        : texts.silence(this.silence!);
    final own = beside?.own;
    final isInThread = !(own?.lane?.isMain ?? message.threadId == null);
    final hasLine = beside != null && beside!.isDrawn && beside!.column != null;
    final hasLaneLine =
        lane != null && isFirst && showsLane && (startsLane || !hasLine);
    final label = [
      if (row.startsDay) texts.day(message.time, now),
      ?silence,
      if (row.startsBackup ||
          startsChat && isSaid && message.protection == Protection.restored)
        texts.backupStarts,
    ];
    final hasFailedChange =
        !isGone &&
        messages.any(
          (m) => m.pending.any((c) => c.delivery == Delivery.failed),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: side),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label.isNotEmpty)
            AppDayLabel(label.join(' · '), isSilence: silence != null),
          ?wayLabel,
          if (startsNew) AppNewLabel(texts.newMessages),
          AppBubble(
            // A place or a poll stands above it, and a sticker is a picture.
            text: place == null && poll == null && sticker == null ? text : '',
            isMine: isMine,
            isQuiet: !isPlain,
            isFirst: isFirst,
            joinsAbove: row.joinsOlder && !isFirst,
            joinsBelow: row.joinsNewer && !isLast,
            isPending: isSending || isGoing,
            isFocused: AppTimelineView.isFocused(context),
            isCurrentHit: isCurrentHit,
            quote: quoted == null
                ? null
                : AppQuote(
                    sender: quotedMessage == null
                        ? null
                        : texts.author(quotedMessage),
                    text: quoted,
                    isQuiet: switch (quotedMessage?.content) {
                      TextContent() ||
                      PollContent() ||
                      StickerContent() ||
                      PlaceContent() => false,
                      _ => true,
                    },
                    onAccent: isMine && isPlain && sticker == null,
                    onPressed: () => actions.showAnswered(message),
                  ),
            media: isDeleted
                ? null
                : place != null
                ? placeMedia(
                    message,
                    place,
                    now: now,
                    found: marksFrom(0),
                    onOpen: () => actions.openPlace(place),
                  )
                : sticker != null
                ? stickerMedia(message, sticker, chatId: chatId)
                : poll != null
                ? pollMedia(
                    message,
                    poll,
                    chatId: chatId,
                    ways:
                        this.poll ??
                        (canVote: false, lacksRight: false, answer: null),
                    onChoose: (id) => actions.chooseAnswer(message, id),
                    onVotes: () => actions.showVotes(message),
                    onDetails: () => actions.openDetails(message),
                    found: found,
                  )
                : mediaOf(
                    row,
                    chatId: chatId,
                    gone: gone,
                    chosen: chosen,
                    hasText: text.isNotEmpty,
                    presses: (
                      onOpen: actions.openAttachment,
                      onRetry: (m) => actions.retry(m.id),
                      onTakeBack: (m) => actions.takeBack(m.id),
                      onKeep: actions.keepAttachment,
                      onExplain: actions.explainAttachment,
                    ),
                    onMenu: (m) {
                      final place = AppBubble.placeBelow(context);
                      if (place != null) {
                        actions.openMenu(m, place, one: true);
                      }
                    },
                  ),
            card: preview == null
                ? null
                : LinkView(
                    chatId: chatId,
                    preview: preview,
                    onAccent: isMine,
                    onOpen: () => actions.openLink(preview.link),
                  ),
            corner: corner,
            gapAbove: isFirst ? theme.space(_gap) : _near,
            isInGroup: isGroup,
            found: [
              if (place == null && poll == null && sticker == null)
                if (ChatTexts.wordsIn(message.content) case final words?
                    when text.contains(words))
                  ...marksFrom(text.lastIndexOf(words)),
            ],
            formatted: formatted == null
                ? null
                : AppFormatted(
                    blocks: formatted,
                    onLink: (link) =>
                        actions.openLink(link.target, doubts: link.doubts),
                    onCopy: actions.copyCode,
                    placesIn: found == null
                        ? null
                        : (words) => [
                            for (final mark in found!.marksIn(words))
                              TextRange(start: mark.start, end: mark.end),
                          ],
                  ),
            links: [
              if (isText)
                for (final link in linksIn(text))
                  AppBubbleLink(
                    link.start,
                    link.end,
                    () => actions.openLink(link.address),
                  ),
              if (endedPoll != null)
                AppBubbleLink(
                  0,
                  text.length,
                  () => actions.showPoll(endedPoll),
                ),
            ],
            tools: [
              if (canReact)
                Builder(
                  builder: (context) => AppIconButton(
                    icon: AppIcon(AppIcons.smile),
                    label: texts.actionReact,
                    onPressed: () {
                      final box = context.findRenderObject()! as RenderBox;
                      actions.openReactions(
                        message,
                        box.localToGlobal(Offset.zero) & box.size,
                      );
                    },
                  ),
                ),
              if (canReply)
                AppIconButton(
                  icon: AppIcon(AppIcons.reply),
                  label: texts.actionReply,
                  onPressed: () => actions.reply(message),
                ),
              if (canStartThread)
                AppIconButton(
                  icon: AppIcon(AppIcons.thread),
                  label: texts.actionReplyInThread,
                  onPressed: () => actions.replyInThread(message),
                ),
            ],
            onMenu: isGone ? null : (place) => actions.openMenu(message, place),
            menuHint: texts.messageMenu,
            onReply: canReply ? () => actions.reply(message) : null,
            // In a poll two quick presses are two choices.
            onDoublePress: canReact && file == null && poll == null
                ? () => actions.toggleReaction(message, heart)
                : null,
            spokenActions: {
              if (leadsToSender)
                texts.actionOpenPerson(texts.sender(message)): () =>
                    actions.openSender(message),
              if (canReply) texts.actionReply: () => actions.reply(message),
              if (canStartThread)
                texts.actionReplyInThread: () => actions.replyInThread(message),
              if (lane case final lane?) texts.laneToFirst: lane.onPressed,
              if (own != null || spokenWay != null) ...{
                spokenWay != null
                    ? texts.wayNext
                    : isInThread
                    ? texts.threadNext
                    : texts.laneMainNext: () =>
                    actions.followLane(message, -1),
                spokenWay != null
                    ? texts.wayPrevious
                    : isInThread
                    ? texts.threadPrevious
                    : texts.laneMainPrevious: () =>
                    actions.followLane(message, 1),
              },
              if (file != null && !isAlbum)
                (file.kind == AttachmentKind.video
                    ? texts.playPlay
                    : texts.attachmentOpen): () =>
                    actions.openAttachment(message),
              if (poll != null && canShowResult(poll, isShown: isResultShown))
                texts.pollShowResult: () =>
                    ref.read(shownResultsProvider.notifier).show(message.key),
              if (endedPoll != null)
                texts.pollShow: () => actions.showPoll(endedPoll),
              if (quoted != null)
                texts.actionShowAnswered: () => actions.showAnswered(message),
              if (preview != null)
                texts.openLinkOf(preview): () => actions.openLink(preview.link),
              if (edit != null)
                texts.versionsTitle: () => actions.openDetails(message),
            },
            sender: sender == null
                ? null
                : AppBubbleSender(
                    sender.name,
                    id: sender.id,
                    color: theme.personText(message.senderId),
                    onPressed: leadsToSender
                        ? () => actions.openSender(message)
                        : null,
                  ),
            lane: switch (lane) {
              final lane? when hasLaneLine => AppBubbleLane(
                text: lane.text,
                color: lane.color,
                onPressed: lane.onPressed,
              ),
              _ => null,
            },
            way: wayColor,
            tint: switch (beside) {
              RowLanes(isDrawn: true, :final column?) when column > 0 =>
                theme.laneColor(column),
              _ => null,
            },
            semanticLabel: [
              // With every message, not only above the first: a screen reader
              // can begin at any of them.
              ?spokenWay,
              ?lane?.text,
              texts.messageSpoken(
                isMine ? texts.you : texts.senderIn(chat, message),
                time,
                spoken,
              ),
              if (quoted != null)
                quotedMessage == null
                    ? quoted
                    : texts.quoteSpoken(texts.author(quotedMessage), quoted),
              if (preview != null) texts.linkPreview(preview),
              ?mark,
              ?state,
              ?unreached,
              ?atService,
              if (!isDeleted &&
                  unreached == null &&
                  messages.every(
                    (m) => m.report?.answer == ServiceAnswer.arrived,
                  ))
                texts.serviceArrived(bridge?.service ?? texts.anotherService),
              ?read,
              ?doubt,
              ?hidden,
              ?origin,
              ?open,
              if (beside?.startsThread ?? false) texts.threadStartsHere,
              if (beside?.endsThread ?? false) texts.threadEndsHere,
            ].join('. '),
            reactions: reactions.isEmpty
                ? null
                : _reactions(
                    texts,
                    messages,
                    reactions,
                    gapBelow: isLast && note == null ? theme.space(_gap) : 0,
                    liesOnNext: !isLast && !hasFailedChange,
                  ),
          ),
          for (final change in messages.expand((m) => m.pending))
            if (change.delivery == Delivery.failed && !isGone)
              AppMessageNote(
                text: texts.changeProblem(change, bridge),
                icon: AppIcons.warning,
                warns: true,
                atEnd: isMine,
                actions: isMember
                    ? [
                        ..._again(
                          texts,
                          [change.id],
                          texts.changeDrop,
                          again: [
                            if (change.report?.helpsAgain ?? true) change.id,
                          ],
                        ),
                        if (change.report != null)
                          AppTextLink(
                            label: texts.whyButton,
                            onPressed: () =>
                                actions.explain(message, changeId: change.id),
                          ),
                      ]
                    : const [],
              ),
          if (note != null && isLast)
            Align(
              alignment: isMine
                  ? AlignmentDirectional.centerEnd
                  : AlignmentDirectional.centerStart,
              child: note,
            ),
        ],
      ),
    );
  }

  List<Widget> _again(
    AppLocalizations texts,
    List<String> ids,
    String drop, {
    List<String>? again,
    List<Message> smaller = const [],
  }) => [
    if (again ?? ids case final again when again.isNotEmpty)
      AppTextLink(
        label: texts.retry,
        onPressed: () => again.forEach(actions.retry),
      ),
    if (smaller.isNotEmpty)
      AppTextLink(
        label: texts.sendSmaller,
        onPressed: () => actions.sendSmaller(smaller),
      ),
    AppTextLink(label: drop, onPressed: () => ids.forEach(actions.takeBack)),
  ];

  /// How far the first one is that is on its way. Files take a while.
  String? _share(WidgetRef ref, AppLocalizations texts) {
    for (final m in row.messages) {
      if (m.delivery != Delivery.sending ||
          m.content is! AttachmentContent && m.content is! StickerContent) {
        continue;
      }
      final status = ref.watch(
        attachmentStatusProvider((
          chatId: chatId,
          messageKey: m.key,
          part: AttachmentPart.full,
        )),
      );
      if (shareOf(status?.progress) case final share?) {
        return texts.attachmentSendingShare((share * 100).floor());
      }
    }
    return null;
  }

  static bool _cameUnencrypted(Message m) => switch (m.content) {
    AttachmentContent(:final cameUnencrypted) => cameUnencrypted,
    _ => false,
  };

  /// What was said to any picture of an album.
  static List<Reaction> _merged(List<Message> messages) {
    if (messages.length == 1) return messages.first.reactions;
    final merged = <String, Reaction>{};
    for (final reaction in messages.expand((m) => m.reactions)) {
      final before = merged[reaction.symbol];
      merged[reaction.symbol] = before == null
          ? reaction
          : Reaction(
              reaction.symbol,
              {
                for (final p in [...before.people, ...reaction.people]) p.id: p,
              }.values.toList(),
              isMine: before.isMine || reaction.isMine,
              ownAtService: {...before.ownAtService, ...reaction.ownAtService},
            );
    }
    return merged.values.toList();
  }

  Widget _reactions(
    AppLocalizations texts,
    List<Message> messages,
    List<Reaction> reactions, {
    required double gapBelow,
    required bool liesOnNext,
  }) {
    // An own one is taken back where it is, a new one goes to the first.
    Message about(String symbol) => messages.firstWhere(
      (m) => m.reactions.any((r) => r.symbol == symbol && r.isMine),
      orElse: () => messages.first,
    );
    final waiting = {
      if (isMember)
        for (final change in messages.expand((m) => m.pending))
          if (change.kind == ChangeKind.reaction &&
              change.delivery == Delivery.sending)
            change.text,
    };
    final more = reactions.length - _mostReactions;
    return AppReactions(
      arriving: arriving,
      gapBelow: gapBelow,
      liesOnNext: liesOnNext,
      onDetails: () => actions.openDetails(messages.first),
      more: more > 0 ? more : 0,
      moreLabel: texts.reactionsMore(more),
      reactions: [
        for (final reaction in reactions.take(_mostReactions))
          AppReaction(
            symbol: reaction.symbol,
            count: reaction.count,
            isMine: reaction.isOwn,
            isPending: waiting.contains(reaction.symbol),
            label: switch (texts.reaction(
              reaction,
              ownId: ownId,
              shared: sharedNames,
            )) {
              final label when waiting.contains(reaction.symbol) =>
                texts.reactionWaits(label),
              final label => label,
            },
            people: texts.reactors(reaction, ownId: ownId, shared: sharedNames),
            onPressed: canReact
                ? () => actions.toggleReaction(
                    about(reaction.symbol),
                    reaction.symbol,
                  )
                : null,
          ),
      ],
    );
  }
}

/// The picture of the other person of [chatId] as it is at the top, also if they
/// are here in several ways.
class _ContactFace extends ConsumerWidget {
  const _ContactFace(this.chatId, {required this.chat, required this.size});

  final String chatId;
  final Chat? chat;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ChatAvatar(
    chat: ref.watch(personLineProvider(chatId)) ?? chat,
    size: size,
    showsServices: false,
  );
}
