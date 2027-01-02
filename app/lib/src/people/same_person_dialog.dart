// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/address_book.dart';
import '../address_book/book_texts.dart';
import '../address_book/contacts_dialog.dart';
import '../address_book/person_entry.dart';
import '../chats/chat_actions.dart';
import '../chats/session_providers.dart';
import '../mail/mail_avatar.dart';
import '../mail/mail_providers.dart';
import '../mail/mail_texts.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'person_mail.dart';

/// Whether somebody can be joined with the person of [chat]: in a chat with one
/// person, and on a device that keeps what the user says about people.
bool canJoin(WidgetRef ref, Chat chat) =>
    chat.isDirect &&
    chat.contactId != null &&
    !chat.isWithBot &&
    chat.goesOnIn == null &&
    ref.read(accountProvider).keptChats == null;

Future<void> openSamePerson(BuildContext context, String chatId) =>
    showAppDialog<void>(
      context,
      closeLabel: AppLocalizations.of(context).close,
      builder: (_) => SamePersonDialog(chatId: chatId),
    );

/// The same, beginning with a conversation by mail. Of somebody who is joined
/// already it shows all ways.
Future<void> openSamePersonOfMail(
  BuildContext context,
  WidgetRef ref,
  MailTalk talk,
) {
  final line = ref.read(linesOfMailProvider)[talk.id];
  return line != null
      ? openSamePerson(context, line.joined.first.id)
      : showAppDialog<void>(
          context,
          closeLabel: AppLocalizations.of(context).close,
          builder: (_) => SamePersonDialog.ofMail(talkId: talk.id),
        );
}

/// Whether [talk] can be one with a chat here, see [canJoinWithChat].
bool canJoinMailWithChat(WidgetRef ref, MailTalk talk) =>
    canJoinWithChat(talk) && ref.read(accountProvider).keptChats == null;

extension WayTexts on AppLocalizations {
  /// Why somebody is perhaps the same person, in a few words.
  String likeness(LikeReason reason) => switch (reason) {
    LikeReason.contact => likeContact,
    LikeReason.number => likeNumber,
    LikeReason.name => sameNameOnly,
    LikeReason.spelling => likeSpelling,
    LikeReason.order => likeOrder,
    LikeReason.handle => likeHandle,
    LikeReason.part => likePart,
    LikeReason.slip => likeSlip,
  };

  /// Through what a chat reaches the person.
  String way(Chat chat) => switch (chat.bridge?.name) {
    null => wayMatrix,
    final service => foreignName(service),
  };

  /// The same for several at once, and then for [mails]. Two of one service are
  /// told apart by a number.
  List<String> wayNames(List<Chat> chats, {List<MailTalk> mails = const []}) {
    final names = [...chats.map(way), for (final _ in mails) mailService];
    final said = <String, int>{};
    return [
      for (final name in names)
        if ((said[name] = (said[name] ?? 0) + 1) case final number)
          names.where((other) => other == name).length == 1
              ? name
              : '$name $number',
    ];
  }

  /// The same with what tells the person there from all others.
  String wayInFull(Chat chat) => [
    way(chat),
    if (chat.contact case final person?) personAddress(person),
  ].join(' · ');
}

/// In which ways the person of a chat is reached, and the place to say that
/// somebody else in the list is the same one.
class SamePersonDialog extends ConsumerStatefulWidget {
  const SamePersonDialog({super.key, required String this.chatId})
    : talkId = null;

  /// For somebody who only writes mails so far.
  const SamePersonDialog.ofMail({super.key, required String this.talkId})
    : chatId = null;

  final String? chatId;
  final String? talkId;

  @override
  ConsumerState<SamePersonDialog> createState() => _SamePersonDialogState();
}

class _SamePersonDialogState extends ConsumerState<SamePersonDialog> {
  final _search = TextEditingController();

  /// Who is about to be joined, a [Chat] or a [MailTalk]. Nothing happens before
  /// the page is confirmed.
  Object? _other;

  /// The user looks for the entry of the address book.
  bool _isChoosing = false;

  /// What they think is the person.
  BookEntry? _entry;
  bool _isBusy = false;
  AccountException? _problem;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<void> Function() action) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = null;
    });
    final problem = await problemIn(action);
    if (!mounted) return false;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    return problem == null;
  }

  Future<void> _join(Chat chat, List<String> others) async {
    final toasts = ref.read(chatToastProvider.notifier);
    final turn = ref.read(toastTurnsProvider).begin();
    Future<void> Function()? undo;
    final isDone = await _run(
      () async => undo = await ref.read(accountProvider).joins.join([
        chat.contactId!,
        ...others,
      ]),
    );
    if (!isDone || !mounted) return;
    toasts.show(
      ChatToast(ChatNote.joined, chat: chat, onAction: undo),
      turn: turn,
    );
    ref.read(soughtChatProvider.notifier).seek(chat.id);
    Navigator.pop(context);
  }

  Future<void> _separate(Chat shown, List<String> contacts) async {
    final toasts = ref.read(chatToastProvider.notifier);
    final turn = ref.read(toastTurnsProvider).begin();
    Future<void> Function()? undo;
    final isDone = await _run(
      () async => undo = await ref
          .read(accountProvider)
          .joins
          .separate(contacts.first, along: contacts.skip(1)),
    );
    if (isDone) {
      toasts.show(
        ChatToast(ChatNote.separated, chat: shown, onAction: undo),
        turn: turn,
      );
    }
  }

  /// By which [talk] belongs to the person.
  List<String> _joinedBy(MailTalk talk) {
    final person = ref.read(joinedPeopleProvider).ofMail(talk);
    return [
      for (final contact in contactsOfMail(talk))
        if (person?.contacts.contains(contact) ?? false) contact,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final chats = ref.watch(chatsProvider);
    final chat = chats.where((chat) => chat.id == widget.chatId).firstOrNull;
    final talk = ref
        .watch(mailTalksProvider)
        .where((talk) => talk.id == widget.talkId)
        .firstOrNull;
    final other = _other;
    final entry = _entry;
    return PopScope(
      canPop: !_isBusy,
      child: AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: _isBusy || other == null && !_isChoosing && entry == null
            ? null
            : () => setState(() {
                if (_entry != null) {
                  _entry = null;
                } else if (_isChoosing) {
                  _isChoosing = false;
                } else {
                  _other = null;
                }
                _problem = null;
              }),
        pages: [
          if (talk != null) ...[
            _chatsFor(texts, talk, chats),
            if (other is Chat) _question(texts, other, talk),
          ] else if (chat == null || !canJoin(ref, chat))
            AppDialogPage(
              key: const ValueKey('none'),
              title: texts.samePerson,
              child: AppNotice(
                icon: AppIcon(AppIcons.info),
                text: texts.detailsOut,
              ),
            )
          else ...[
            _ways(texts, chat, chats),
            if (other != null) _question(texts, chat, other),
            if (_isChoosing)
              AppDialogPage(
                key: const ValueKey('entries'),
                title: texts.contacts,
                isList: true,
                child: EntrySearch(
                  chat: chat,
                  onChosen: (entry) => setState(() => _entry = entry),
                ),
              ),
            if (entry != null)
              AppDialogPage(
                key: const ValueKey('entry'),
                title: texts.contactsAsk,
                actions: [
                  AppButton(
                    label: texts.contactsYes,
                    kind: AppButtonKind.primary,
                    onPressed: () {
                      ref
                          .read(addressBookProvider.notifier)
                          .choose(chat, entry);
                      setState(() {
                        _entry = null;
                        _isChoosing = false;
                      });
                    },
                  ),
                ],
                child: EntryQuestion(chat: chat, entry: entry),
              ),
          ],
        ],
      ),
    );
  }

  Widget? _trouble(AppLocalizations texts) => switch (_problem) {
    null => null,
    final problem => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        text: texts.problem(problem),
      ),
    ),
  };

  /// So many stand before all others at most.
  static const _mostLikely = 5;

  Iterable<String> get _words =>
      SearchText.fold(_search.text)
          .split(RegExp(r'\s+'))
          .where((word) => word.isNotEmpty);

  static bool _isCalled(Chat chat, Iterable<String> words) => words.every(
    SearchText.fold(
      [...chat.allNames, if (chat.bridge == null) ?chat.contactId].join(' '),
    ).contains,
  );

  /// Who is probably the same person, and everybody else by the newest message.
  /// It only sorts: a name proves nothing.
  _Found _found(Chat chat, List<Chat> chats) {
    final words = _words;
    // The contacts above offer these already, see [PersonEntry].
    final offered = {
      if (words.isEmpty && chat.entry != null)
        for (final one in ref.read(bookProposalsProvider))
          if (one.entry.id == chat.entry!.id) ...[
            for (final way in one.ways) way.contactId,
            for (final talk in one.talks) ...contactsOfMail(talk),
          ],
    };
    // Whoever looks for somebody finds them, also who was taken apart.
    final withApart = words.isNotEmpty;
    final people = _likelyPeople(chats);
    return _split(
      [
        for (final one in people.forPersonOf(chat, withApart: withApart))
          if (!offered.contains(one.chat.contactId) &&
              _isCalled(one.chat, words))
            (who: one.chat, likeness: one.likeness),
      ],
      [
        for (final one in people.mailsForPersonOf(
          chat,
          _talks(),
          withApart: withApart,
        ))
          if (!contactsOfMail(one.talk).any(offered.contains) &&
              words.every(
                SearchText.fold(
                  [
                    ?one.talk.shownName,
                    ?one.talk.claimedName,
                    ...one.talk.addresses,
                    one.talk.address,
                  ].join(' '),
                ).contains,
              ))
            (who: one.talk, likeness: one.likeness),
      ],
      chats,
    );
  }

  LikelyPeople _likelyPeople(List<Chat> chats) => LikelyPeople(
    chats,
    ref.read(joinedPeopleProvider),
    now: ref.read(clockProvider)(),
  );

  Iterable<MailTalk> _talks() => ref
      .watch(mailTalksProvider)
      .where((talk) => canJoinMailWithChat(ref, talk));

  /// Both by how likely they are, and the rest by what was written last.
  static _Found _split(
    List<_Candidate> people,
    List<_Candidate> mails,
    List<Chat> chats,
  ) {
    int scoreOf(_Candidate one) => one.likeness!.score;
    final likely = [
      for (final one in [...people, ...mails])
        if (one.likeness?.isLikely ?? false) one,
    ];
    final order = {for (final (i, one) in likely.indexed) one: i};
    likely.sort((a, b) {
      final byScore = scoreOf(b) - scoreOf(a);
      return byScore != 0 ? byScore : order[a]! - order[b]!;
    });
    final first = likely.take(_mostLikely).toList();
    // By the newest message, also those who are likely but had no room.
    final places = {for (final (i, one) in chats.indexed) one.id: i};
    final rest =
        [
          for (final one in people)
            if (!first.contains(one)) one,
        ]..sort(
          (a, b) => places[(a.who as Chat).id]!.compareTo(
            places[(b.who as Chat).id]!,
          ),
        );
    final talks = [
      for (final one in mails)
        if (!first.contains(one)) one.who as MailTalk,
    ]..sort((a, b) => b.newest.time.compareTo(a.newest.time));
    final byId = {
      for (final one in [...rest, ...mails]) rowId(one.who): one,
    };
    return (
      likely: first,
      others: [
        for (final row in mixMail(
          [for (final one in rest) one.who],
          talks,
          (row) => row is Chat ? row.lastMessage?.time : null,
        ))
          byId[rowId(row)]!,
      ],
    );
  }

  AppDialogPage _ways(AppLocalizations texts, Chat chat, List<Chat> chats) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final people = ref.watch(joinedPeopleProvider);
    final ways = people.chatsWith(chat, chats);
    final person = people.of(chat.personId);
    final mails = person == null
        ? const <MailTalk>[]
        : people.mailsWith(person, ref.watch(personMailsProvider));
    final found = _found(chat, chats);
    // Only those in sight are built: a bridge can bring thousands.
    final rows = <Widget Function()>[
      // Whoever looks for somebody wants to see them.
      if (_search.text.trim().isEmpty)
        () => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (ways.length == 1 && mails.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                child: Text(
                  texts.samePersonText(texts.chatName(chat)),
                  style: quiet,
                ),
              )
            else ...[
              for (final way in ways)
                AppPersonRow(
                  key: ValueKey('way ${way.id}'),
                  avatar: ChatAvatar(chat: way, size: 32),
                  title: texts.chatName(way),
                  text: [
                    texts.wayInFull(way),
                    ?texts.nameThere(way),
                  ].join('\n'),
                  isWhole: true,
                  end: AppButton(
                    label: texts.separatePerson,
                    onPressed: _isBusy
                        ? null
                        : () => unawaited(_separate(way, [way.personId!])),
                  ),
                ),
              for (final talk in mails)
                AppPersonRow(
                  key: ValueKey('way ${talk.id}'),
                  avatar: MailAvatar(talk, size: 32),
                  title: texts.mailClaimedName(talk),
                  text: texts.mailInFull(talk, _accounts),
                  isWhole: true,
                  end: AppButton(
                    label: texts.separatePerson,
                    onPressed: _isBusy
                        ? null
                        : () => unawaited(_separate(chat, _joinedBy(talk))),
                  ),
                ),
            ],
            PersonEntry(
              chat: chat,
              onChoose: () => setState(() => _isChoosing = true),
              onJoin: _isBusy
                  ? null
                  : (others) => unawaited(_join(chat, others)),
            ),
          ],
        ),
      ..._candidates(texts, found, quiet),
      if (ref.watch(mailNowProvider.select((now) => now.hasMore)))
        () => AppRow(
          icon: AppIcons.mail,
          title: texts.mailOlder,
          leads: false,
          onPressed: () => unawaited(_loadMail()),
        ),
    ];
    return _list(texts, rows);
  }

  /// Chats with the person who writes the mails of [talk]. Other mails are
  /// joined elsewhere, see `MailJoinDialog`.
  AppDialogPage _chatsFor(
    AppLocalizations texts,
    MailTalk talk,
    List<Chat> chats,
  ) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final words = _words;
    final found = _split(
      [
        for (final one in _likelyPeople(
          chats,
        ).forMail(talk, withApart: words.isNotEmpty))
          if (_isCalled(one.chat, words))
            (who: one.chat, likeness: one.likeness),
      ],
      const [],
      chats,
    );
    return _list(texts, [
      if (words.isEmpty)
        () => Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
          child: Text(
            texts.samePersonMailText(texts.mailTalkName(talk)),
            style: quiet,
          ),
        ),
      ..._candidates(texts, found, quiet),
    ]);
  }

  List<Widget Function()> _candidates(
    AppLocalizations texts,
    _Found found,
    TextStyle quiet,
  ) => [
    if (found.likely.isNotEmpty) ...[
      () => AppSectionLabel(texts.likelyPeople),
      for (final one in found.likely) () => _candidate(texts, one),
      if (found.others.isNotEmpty) () => AppSectionLabel(texts.otherPeople),
    ],
    for (final one in found.others) () => _candidate(texts, one),
    if (found.likely.isEmpty && found.others.isEmpty)
      () => Padding(
        padding: const EdgeInsets.all(8),
        child: Semantics(
          liveRegion: true,
          child: Text(texts.forwardNothing, style: quiet),
        ),
      ),
  ];

  Future<void> _loadMail() async {
    try {
      await ref.read(mailDeskProvider)?.loadMoreTalks();
    } on MailException {
      // The row is still there for another press.
    }
  }

  List<OwnMailAccount> get _accounts => ref.read(mailNowProvider).accounts;

  AppDialogPage _list(AppLocalizations texts, List<Widget Function()> rows) {
    return AppDialogPage(
      key: const ValueKey('ways'),
      title: texts.samePerson,
      isList: true,
      head: Padding(
        padding: const EdgeInsets.fromLTRB(26, 0, 26, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?_trouble(texts),
            AppSearchField(
              controller: _search,
              label: texts.samePersonSearch,
              clearLabel: texts.searchClear,
              touch: isTouchPlatform,
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
        itemCount: rows.length,
        itemBuilder: (context, i) => rows[i](),
      ),
    );
  }

  Widget _avatar(Object who, double size) => switch (who) {
    final MailTalk talk => MailAvatar(talk, size: size),
    _ => ChatAvatar(chat: who as Chat, size: size),
  };

  String _name(AppLocalizations texts, Object who) => switch (who) {
    final MailTalk talk => texts.mailTalkName(talk),
    _ => texts.chatName(who as Chat),
  };

  String _inFull(AppLocalizations texts, Object who) => switch (who) {
    final MailTalk talk => texts.mailInFull(talk, _accounts),
    _ => texts.wayInFull(who as Chat),
  };

  Widget _candidate(AppLocalizations texts, _Candidate one) {
    final (:who, :likeness) = one;
    return AppPersonRow(
      key: ValueKey(rowId(who)),
      avatar: _avatar(who, 32),
      title: _name(texts, who),
      text: [
        _inFull(texts, who),
        if (who is Chat) ?texts.nameThere(who),
        if (likeness != null && likeness.isLikely)
          texts.likeness(likeness.reason),
      ].join('\n'),
      isWhole: true,
      onPressed: () => setState(() {
        _other = who;
        _problem = null;
      }),
    );
  }

  AppDialogPage _question(AppLocalizations texts, Chat chat, Object other) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    return AppDialogPage(
      key: const ValueKey('question'),
      title: texts.joinPersonTitle,
      actions: [
        AppButton(
          label: texts.joinPerson,
          kind: AppButtonKind.primary,
          busy: _isBusy,
          onPressed: () => unawaited(
            _join(chat, switch (other) {
              final MailTalk talk => contactsOfMail(talk),
              _ => [(other as Chat).contactId!],
            }),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?_trouble(texts),
          for (final one in [chat, other])
            AppPersonRow(
              avatar: _avatar(one, 40),
              title: _name(texts, one),
              text: _inFull(texts, one),
              isWhole: true,
            ),
          const SizedBox(height: 12),
          if (other is MailTalk) ...[
            Text(texts.joinMailText, style: quiet),
            const SizedBox(height: 8),
          ],
          Text(texts.joinPersonText, style: quiet),
        ],
      ),
    );
  }
}

/// Somebody who can be the same person: a [Chat] or a [MailTalk].
typedef _Candidate = ({Object who, Likeness? likeness});
typedef _Found = ({List<_Candidate> likely, List<_Candidate> others});
