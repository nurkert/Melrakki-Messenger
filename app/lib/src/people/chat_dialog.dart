// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/book_texts.dart';
import '../address_book/person_entry.dart';
import '../chats/chat_actions.dart';
import '../chats/chat_settings_controller.dart';
import '../chats/partings.dart';
import '../chats/session_providers.dart';
import '../chats/timeline_controller.dart';
import '../home/identity_dialog.dart';
import '../home/kept_entries.dart';
import '../home/reach_note.dart';
import '../identity/identity_providers.dart';
import '../identity/person_dialog.dart';
import '../media/recording.dart';
import '../scheduled/scheduled_dialog.dart';
import '../scheduled/scheduled_providers.dart';
import '../search/chat_finder.dart';
import '../services/service_dialog.dart';
import '../services/service_providers.dart';
import '../shared/ability_texts.dart';
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';
import 'avatar_viewer.dart';
import 'chat_rename_dialog.dart';
import 'contact_dialog.dart';
import 'member_pages.dart';
import 'people_chooser.dart';
import 'person_mail.dart';
import 'picture_dialog.dart';
import 'same_person_dialog.dart';

/// A page above the first one. [_Member] and [_Out] say whom they are about.
sealed class _Page {
  const _Page();
}

enum _Plain {
  edit,
  notices,
  access,
  history,
  encryption,
  link,
  members,
  technical,
}

final class _Simple extends _Page {
  const _Simple(this.kind);
  final _Plain kind;
}

final class _Invite extends _Page {
  const _Invite();
}

final class _Leave extends _Page {
  const _Leave();
}

final class _Member extends _Page {
  const _Member(this.userId);
  final String userId;
}

/// Whether ignoring somebody counts at their service too.
final class _Block extends _Page {
  const _Block(this.userId);
  final String userId;
}

final class _Out extends _Page {
  const _Out(this.userId, {required this.isBan});
  final String userId;
  final bool isBan;
}

/// Everything about a chat but its messages. Shows only what the user may do.
class ChatDialog extends ConsumerStatefulWidget {
  const ChatDialog({
    super.key,
    required this.chatId,
    this.asksToLeave = false,
    this.person,
  });

  final String chatId;

  /// Begins with the page of this person, as a message of theirs shows them, and
  /// ends with it.
  final Person? person;

  /// Begins with the question whether to leave, and ends with it.
  final bool asksToLeave;

  @override
  ConsumerState<ChatDialog> createState() => _ChatDialogState();
}

class _ChatDialogState extends ConsumerState<ChatDialog> {
  /// What the others call it, wherever the user calls it otherwise: each
  /// service of a person, or the group itself.
  List<String> _realNames(AppLocalizations texts, Chat chat) {
    if (!chat.looksDirect) {
      return [
        if (chat.givenName != null)
          texts.renameGroupReal(foreignName(texts.chatName(chat.called(null)))),
      ];
    }
    final ways = ref.watch(waysProvider(chat.id));
    return ways.isEmpty
        ? [?texts.nameThere(chat)]
        : [
            for (final way in ways)
              if (texts.nameThere(way) case final name?)
                '${texts.way(way)}: $name',
          ];
  }

  bool _hasMail(Chat chat) => ref.watch(
    linesOfMailProvider.select(
      (lines) => lines.values.any((line) => line.holds(chat.id)),
    ),
  );

  late final _pages = <_Page>[
    if (widget.asksToLeave) const _Leave(),
    if (widget.person case final person?) _Member(person.id),
  ];

  /// The way back from the page it began with closes it.
  late final _hasStart = _pages.isNotEmpty;

  /// Whom to invite, in the order they were chosen.
  Map<String, Person> _invited = const {};

  /// Who could not be, together with [_problem].
  String? _problemAbout;
  bool _isBusy = false;
  AccountException? _problem;

  /// What was done on this page, said once.
  String? _done;

  /// Whether [_done] says that nobody knows.
  bool _isDoubtful = false;

  // What is chosen or typed on a page and not saved yet.
  ChatAccess? _access;
  ChatHistory? _history;
  TextEditingController? _name;
  TextEditingController? _topic;
  String _search = '';
  Uri? _link;

  ChatSettingsController get _settings =>
      ref.read(chatSettingsProvider(widget.chatId).notifier);

  /// Outlives this dialog, so that nothing typed is lost by going back.
  late final ChatEdit _edits = ref
      .read(chatEditsProvider)
      .putIfAbsent(widget.chatId, ChatEdit.new);

  @override
  void initState() {
    super.initState();
    if (_hasStart) unawaited(Future(_settings.loadMembers));
  }

  @override
  void dispose() {
    _name?.dispose();
    _topic?.dispose();
    super.dispose();
  }

  void _go(_Page page) => setState(() {
    _pages.add(page);
    _problem = _problemAbout = null;
    _done = null;
    _access = null;
    _history = null;
    if (page case _Simple(kind: _Plain.members) || _Leave()) {
      unawaited(Future(_settings.loadMembers));
    }
  });

  void _back() {
    if (_hasStart && _pages.length == 1) {
      return Navigator.pop(context);
    }
    setState(_goBack);
  }

  void _goBack() {
    if (_pages.removeLast() case _Simple(kind: _Plain.edit)) {
      _name?.dispose();
      _topic?.dispose();
      _name = _topic = null;
    }
    _problem = _problemAbout = null;
    _done = null;
  }

  /// Runs [action] and goes back, or says why it failed.
  Future<bool> _run(
    Future<void> Function() action, {
    int pagesBack = 1,
    String? done,
  }) async {
    if (_isBusy) return false;
    setState(() {
      _isBusy = true;
      _problem = _problemAbout = null;
      _done = null;
      _isDoubtful = false;
    });
    final problem = await problemIn(action);
    if (!mounted) return problem == null;
    setState(() {
      _isBusy = false;
      _problem = problem;
    });
    if (problem != null) return false;
    for (var i = 0; i < pagesBack && _pages.isNotEmpty; i++) {
      // What was done is said on the page below, also on the first one.
      done == null ? _back() : setState(_goBack);
    }
    if (done != null) setState(() => _done = done);
    return true;
  }

  Future<bool> _change(
    Future<void> Function(ChatSettings settings) action, {
    int pagesBack = 1,
    String? done,
  }) => _run(
    () async {
      final problem = await _settings.change(action);
      if (problem != null) throw problem;
    },
    pagesBack: pagesBack,
    done: done,
  );

  /// Ignores somebody here, and only if [there] at the service as well.
  Future<void> _block(String userId, String service, {bool there = false}) {
    final texts = AppLocalizations.of(context);
    final account = ref.read(accountProvider);
    return _askThere(service, () async {
      if (!account.ignoredPeople.contains(userId)) await account.ignore(userId);
      return !there ||
          await ref
              .read(timelineProvider(widget.chatId).notifier)
              .blockThere(isBlocked: true);
    }, done: there ? texts.blockThereDone(foreignName(service)) : null);
  }

  /// [action] is false if nobody knows whether it counts at the service.
  Future<void> _askThere(
    String service,
    Future<bool> Function() action, {
    int pagesBack = 1,
    String? done,
  }) async {
    var isSo = true;
    if (await _run(() async => isSo = await action(), pagesBack: pagesBack) &&
        mounted) {
      final texts = AppLocalizations.of(context);
      setState(() {
        _done = isSo ? done : texts.thereUnknown(foreignName(service));
        _isDoubtful = !isSo;
      });
    }
  }

  Future<void> _leave() async {
    final account = ref.read(accountProvider);
    final open = ref.read(openChatProvider.notifier);
    final isOpen = ref.read(openChatProvider) == widget.chatId;
    // Only what the question has named goes with it.
    final losesScheduled = _scheduledHere(read: true) > 0;
    if (await _run(
      () => account.leave(widget.chatId, losesScheduled: losesScheduled),
      pagesBack: 0,
    )) {
      if (isOpen) open.open(null);
      if (mounted) Navigator.pop(context);
    }
  }

  /// How many messages would still go out here, or did not.
  int _scheduledHere({bool read = false}) =>
      (read ? ref.read(scheduledProvider) : ref.watch(scheduledProvider))
          .where((message) => message.chatId == widget.chatId)
          .length;

  /// The identity of the other person, and the way to be sure of it. Null where
  /// there is nobody or more than one to compare with.
  Widget? _identity(AppLocalizations texts, ChatSettingsState state) {
    // What was compared or proven meanwhile.
    ref.watch(identityStatusProvider);
    final person = ref
        .read(accountProvider)
        .ownIdentity
        .personIn(widget.chatId);
    if (person == null) return null;
    final id = person.userId;
    // It can change while somebody looks at this.
    final isNew = ref
        .watch(timelineProvider(widget.chatId))
        .changedIdentities
        .any((i) => i.userId == id);
    final known =
        ref.watch(contactsProvider)[id] ??
        state.members.where((m) => m.person.id == id).firstOrNull?.person;
    return AppRow(
      icon: isNew
          ? AppIcons.warning
          : person.isCompared
          ? AppIcons.shield
          : AppIcons.shieldOpen,
      title: texts.personKey,
      text: isNew ? texts.identityNew : null,
      value: isNew
          ? null
          : person.key == null
          ? texts.identityNone
          : person.isCompared
          ? texts.identityCompared
          : texts.identityNotCompared,
      warns: isNew,
      onPressed: () async {
        await showAppDialog<void>(
          context,
          closeLabel: texts.close,
          // A new identity has to be accepted before it can be compared.
          builder: (_) => isNew
              ? IdentityDialog(chatId: widget.chatId, userId: id)
              : PersonDialog(
                  chatId: widget.chatId,
                  name: texts.personName(known ?? Person(id, '')),
                ),
        );
        if (mounted) setState(() {});
      },
    );
  }

  /// How many who have joined are not among the people that are shown.
  static int _hiddenJoined(Chat chat, ChatSettingsState state) => [
    for (final person in chat.bridge?.hidden ?? const <Person>[])
      if (state.members
              .where((m) => m.person.id == person.id)
              .firstOrNull
              ?.state !=
          MemberState.invited)
        person,
  ].length;

  Future<void> _setOwn(
    String userId, {
    required bool isOwn,
    required ChatBridge bridge,
  }) async {
    final texts = AppLocalizations.of(context);
    await _run(
      () => ref
          .read(accountProvider)
          .setOwnAtService(widget.chatId, userId, isOwn: isOwn),
      pagesBack: isOwn ? 1 : 0,
      done: isOwn ? texts.serviceIsMeDone(bridge.name) : null,
    );
  }

  /// Through what the chat reaches its service, and who is in it without being
  /// named among the people.
  List<Widget> _connection(AppLocalizations texts, ChatBridge bridge) => [
    AppFact(label: texts.technicalService, value: bridge.name),
    const SizedBox(height: 10),
    AppFact(
      label: texts.technicalBot,
      value: '${texts.personHeading(bridge.bot)}\n${foreignId(bridge.bot.id)}',
    ),
    if (bridge.hidden.isNotEmpty) ...[
      const SizedBox(height: 10),
      AppFact(
        label: texts.technicalHidden,
        value: [
          for (final person in bridge.hidden)
            '${texts.personHeading(person)}\n${foreignId(person.id)}',
        ].join('\n'),
      ),
      const SizedBox(height: 4),
      _Quiet(
        ref.watch(
              timelineProvider(widget.chatId)
                  .select((view) => view.state.bridge?.isDeaf ?? false),
            )
            ? texts.technicalHiddenDeaf(bridge.name)
            : texts.technicalHiddenText(bridge.name),
        padding: 4,
      ),
    ],
    for (final person in bridge.hidden)
      if (bridge.own.contains(person.id))
        AppRow(
          icon: AppIcons.person,
          title: texts.serviceNotMe,
          text: texts.person(person),
          leads: false,
          onPressed: _isBusy
              ? null
              : () =>
                    unawaited(_setOwn(person.id, isOwn: false, bridge: bridge)),
        ),
    if (bridge.botChatId case final chatId? when chatId != widget.chatId)
      AppRow(
        icon: AppIcons.chat,
        title: texts.technicalOpenBot,
        onPressed: () {
          Navigator.pop(context);
          ref.read(openChatProvider.notifier).open(chatId);
        },
      ),
  ];

  /// What the service of [chat] lets somebody do. Everything without a bridge
  /// that the user has confirmed, and in the chat with a bot.
  ChatAbilities _abilitiesOf(Chat chat) {
    final abilities = ref.watch(
      timelineProvider(widget.chatId).select((view) => view.abilities),
    );
    return chat.bridge == null || chat.isWithBot
        ? ChatAbilities.all
        : abilities;
  }

  /// What can be seen from here of the settings of the bridge.
  List<Widget> _encryptionOf(AppLocalizations texts, BridgeCheck check) => [
    AppFact(
      label: texts.technicalSigned,
      value: switch (check.trust) {
        BridgeTrust.signed => texts.technicalSignedYes,
        BridgeTrust.compared => texts.technicalSignedCompared,
        BridgeTrust.unsigned => texts.technicalSignedNo,
        BridgeTrust.noDevice => texts.technicalSignedNone,
        null => texts.technicalUnknown,
      },
    ),
    if (check.trust == BridgeTrust.compared)
      AppRow(
        icon: AppIcons.lock,
        title: texts.compareBridgeUndo,
        text: texts.compareBridgeUndoText,
        onPressed: () => unawaited(
          ref.read(timelineProvider(widget.chatId).notifier).distrustBridge(),
        ),
      ),
    if (check.isDeaf)
      AppRow(
        icon: AppIcons.warning,
        title: texts.unreachedHelp,
        warns: true,
        onPressed: () => unawaited(
          showAppDialog<void>(
            context,
            closeLabel: texts.close,
            builder: (_) => ReachDialog(chatId: widget.chatId),
          ),
        ),
      ),
    const SizedBox(height: 10),
    AppFact(
      label: texts.technicalEncrypts,
      value: switch (check.encrypts) {
        true => texts.technicalYes,
        false => texts.technicalNo,
        null => texts.technicalUnknown,
      },
    ),
    const SizedBox(height: 10),
    AppFact(
      label: texts.technicalStarts,
      value: check.startsEncryption ? texts.technicalYes : texts.technicalNo,
    ),
  ];

  Future<void> _loadLink() async {
    final directory = ref.read(accountProvider).directory;
    Uri? link;
    await _run(
      () async =>
          link = directory.writeLink(await directory.linkTo(widget.chatId)),
      pagesBack: 0,
    );
    if (mounted && link != null) setState(() => _link = link);
  }

  /// One after the other. Who could not be invited stays chosen.
  Future<void> _invite() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _problem = _problemAbout = null;
      _done = null;
    });
    final texts = AppLocalizations.of(context);
    final left = {..._invited};
    AccountException? problem;
    for (final id in _invited.keys) {
      final now = await _settings.change((s) => s.invite(id));
      if (!mounted) return;
      if (now == null) left.remove(id);
      problem ??= now;
      // The others would wait for the same.
      if (now?.failure == AccountFailure.unreachable) break;
    }
    final invited = [
      for (final person in _invited.values)
        if (!left.containsKey(person.id)) person,
    ];
    setState(() {
      _isBusy = false;
      _invited = left;
      if (problem == null) {
        _pages.removeLast();
        _done = invited.length == 1
            ? texts.inviteDone(texts.person(invited.single))
            : texts.inviteDoneMany(invited.length);
      } else {
        _problem = problem;
        _problemAbout = texts.inviteFailed(
          left.values.map(texts.person).join(', '),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final view = ref.watch(chatSettingsProvider(widget.chatId));
    ref.listen(chatSettingsProvider(widget.chatId), (_, next) {
      // A field that nobody has touched shows what holds now.
      final (name, topic) = (next.state?.name ?? '', next.state?.topic ?? '');
      if (_edits.name.text == null && _name?.text != name) _name?.text = name;
      if (_edits.topic.text == null && _topic?.text != topic) {
        _topic?.text = topic;
      }
    });
    Chat? find(List<Chat> chats) =>
        chats.where((c) => c.id == widget.chatId).firstOrNull;
    final chat =
        ref.watch(chatsProvider.select(find)) ??
        ref.watch(chatsWithBotsProvider.select(find));
    final state = view.state;
    if (state == null || !state.isMember || chat == null) {
      return AppDialog.pages(
        closeLabel: texts.close,
        backLabel: texts.back,
        onBack: null,
        pages: [
          AppDialogPage(
            key: const ValueKey('none'),
            title: texts.actionChatDetails,
            child: state == null && view.problem == null
                ? const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: AppLateSpinner()),
                  )
                : AppNotice(
                    icon: AppIcon(AppIcons.info),
                    text: state == null
                        ? texts.problem(view.problem!)
                        : texts.detailsOut,
                    actions: [
                      if (state == null)
                        AppButton(
                          label: texts.tryAgain,
                          onPressed: () => unawaited(_settings.open()),
                        ),
                    ],
                  ),
          ),
        ],
      );
    }
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : _back,
      pages: [
        _main(texts, chat, view, state),
        for (final page in _pages) _page(texts, page, chat, view, state),
      ],
    );
  }

  /// [child] with what went wrong or was done, if [isTop].
  Widget _with(AppLocalizations texts, Widget child, {required bool isTop}) =>
      !isTop || _problem == null && _done == null
      ? child
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _problem == null
                  ? _isDoubtful
                        ? _InSight(
                            child: AppNotice(
                              icon: AppIcon(AppIcons.warning),
                              tone: AppNoticeTone.warning,
                              text: _done!,
                            ),
                          )
                        : AppNotice(icon: AppIcon(AppIcons.check), text: _done!)
                  : AppNotice(
                      icon: AppIcon(AppIcons.warning),
                      tone: AppNoticeTone.warning,
                      text: [
                        ?_problemAbout,
                        texts.problem(_problem!),
                      ].join('\n'),
                    ),
            ),
            child,
          ],
        );

  AppDialogPage _main(
    AppLocalizations texts,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
  ) {
    final theme = AppTheme.of(context);
    final rights = state.rights;
    final abilities = _abilitiesOf(chat);
    final canEdit =
        rights.canSetName && abilities.allows(GroupChange.name) ||
        rights.canSetTopic && abilities.allows(GroupChange.topic) ||
        rights.canSetPicture && abilities.allows(GroupChange.picture);
    final contactId = chat.contactId;
    ref.watch(watchedChatProvider);
    final isUnread = ref.read(chatToastProvider.notifier).isUnread(chat);
    void go(_Plain kind) => _go(_Simple(kind));
    final bridge = chat.bridge;
    final head = Row(
      children: [
        if (chat.pictureId case final id?)
          AvatarButton(
            label: texts.pictureShow,
            pictureId: id,
            chatId: chat.id,
            title: texts.chatName(chat),
            child: ChatAvatar(chat: chat, size: 60),
          )
        else
          ChatAvatar(chat: chat, size: 60),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                texts.chatName(chat),
                style: theme.text(
                  AppTextSizes.heading,
                  weight: FontWeight.w700,
                ),
              ),
              if ([
                    ?chat.isDirect && chat.bridge != null
                        ? chat.bridge!.name
                        : switch ((chat.contact, state.address)) {
                            (final person?, _) => texts.personAddress(person),
                            (_, final id?) => foreignId(id),
                            _ => null,
                          },
                    ..._realNames(texts, chat),
                  ]
                  case final about when about.isNotEmpty)
                Text(
                  about.join('\n'),
                  style: theme.text(
                    AppTextSizes.small,
                    color: theme.colors.textMuted,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    return AppDialogPage(
      key: const ValueKey('main'),
      title: texts.actionChatDetails,
      child: _with(
        texts,
        isTop: _pages.isEmpty,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: head,
            ),
            EntryOffer(chat: chat),
            if (state.topic case final topic?)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
                child: Text(topic, style: theme.text(AppTextSizes.body)),
              ),
            const SizedBox(height: 12),
            AppRow(
              icon: state.isEncrypted ? AppIcons.lock : AppIcons.unlocked,
              title: !state.isEncrypted
                  ? texts.chatUnencrypted
                  : bridge != null
                  ? texts.encryptedBridged
                  : texts.encrypted,
              text: state.isEncrypted
                  ? bridge != null
                        ? texts.encryptedBridgedText(bridge.name)
                        : texts.encryptedText
                  : rights.canTurnOnEncryption
                  ? texts.encryptionOffer
                  : texts.unencryptedText,
              warns: !state.isEncrypted,
              onPressed: rights.canTurnOnEncryption
                  ? () => go(_Plain.encryption)
                  : null,
            ),
            ?_identity(texts, state),
            AppRow(
              icon: AppIcons.search,
              title: texts.actionSearchChat,
              leads: false,
              onPressed: () {
                Navigator.pop(context);
                if (ref.read(openChatProvider) != chat.id) {
                  ref.read(openChatProvider.notifier).open(chat.id);
                }
                ref.read(chatFinderProvider.notifier).open(chat.id);
              },
            ),
            AppRow(
              icon: AppIcons.thread,
              title: texts.actionOpenThreads,
              leads: false,
              onPressed: () {
                Navigator.pop(context);
                ref.read(threadsAskedProvider.notifier).ask(chat.id);
              },
            ),
            AppRow(
              icon: chat.notices == ChatNotices.none
                  ? AppIcons.bellOff
                  : AppIcons.bell,
              title: texts.noticesTitle,
              value: texts.notices(chat.notices),
              onPressed: () => go(_Plain.notices),
            ),
            AppRow(
              icon: isUnread ? AppIcons.check : AppIcons.unread,
              title: isUnread ? texts.menuMarkRead : texts.menuMarkUnread,
              leads: false,
              onPressed: () {
                unawaited(
                  ref.read(chatToastProvider.notifier).toggleRead(chat),
                );
                Navigator.pop(context);
              },
            ),
            for (final place in KeptPlace.values)
              AppRow(
                icon: keptIcon(place),
                title: texts.keepAt(place, isThere: chat.kept == place),
                leads: false,
                onPressed: () {
                  unawaited(
                    ref
                        .read(chatToastProvider.notifier)
                        .toggleKept(chat.id, place),
                  );
                  Navigator.pop(context);
                },
              ),
            if (canRename(ref, chat))
              AppRow(
                icon: AppIcons.edit,
                title: texts.mailRename,
                text: texts.renameRow,
                value: chat.givenName,
                onPressed: () => unawaited(openChatRename(context, chat.id)),
              ),
            if (canJoin(ref, chat))
              AppRow(
                icon: AppIcons.person,
                title: texts.samePerson,
                text: switch ({
                  ...ref.watch(waysProvider(chat.id)).map(texts.way),
                  if (_hasMail(chat)) ...[texts.way(chat), texts.mailService],
                }) {
                  final ways when ways.isEmpty => texts.samePersonHint,
                  final ways => ways.join(', '),
                },
                onPressed: () => unawaited(openSamePerson(context, chat.id)),
              ),
            for (final one
                in ref.watch(falseMailsProvider(chat.id)).value ??
                    const <FalseMails>[])
              AppRow(
                icon: AppIcons.warning,
                title: texts.falseMails(one.mailIds.length),
                text: texts.falseMailsText,
                onPressed: () {
                  final jump = ref.read(jumpProvider.notifier);
                  Navigator.pop(context);
                  jump.open(one.talkId, messageId: one.mailIds.first);
                },
              ),
            AppRow(
              icon: AppIcons.group,
              title: texts.membersTitle,
              value: switch (state.memberCount) {
                null => null,
                final count => '${count - _hiddenJoined(chat, state)}',
              },
              onPressed: () => go(_Plain.members),
            ),
            // At a service a private chat does not become a group.
            if (rights.canInvite &&
                (bridge == null ||
                    contactId == null && abilities.allows(GroupChange.invite)))
              AppRow(
                icon: AppIcons.invite,
                title: texts.inviteTitle,
                text: contactId == null ? null : texts.inviteToDirect,
                onPressed: () => _go(const _Invite()),
              ),
            if (contactId == null) ...[
              if (canEdit)
                AppRow(
                  icon: AppIcons.edit,
                  title: texts.editChat,
                  onPressed: () => go(_Plain.edit),
                ),
              // These speak of the room at the own server, and not of the group.
              // One that is open to strangers says so wherever it is.
              if (bridge == null || state.access == ChatAccess.everybody)
                AppRow(
                  icon: AppIcons.globe,
                  title: texts.accessTitle,
                  value: texts.access(state.access),
                  onPressed: rights.accesses.length > 1
                      ? () => go(_Plain.access)
                      : null,
                ),
              if (bridge == null ||
                  state.history == ChatHistory.readableByEverybody)
                AppRow(
                  icon: AppIcons.clock,
                  title: texts.historyTitle,
                  value: texts.history(state.history),
                  onPressed: rights.histories.length > 1
                      ? () => go(_Plain.history)
                      : null,
                ),
              if (bridge == null)
                AppRow(
                  icon: AppIcons.link,
                  title: texts.linkShare,
                  onPressed: () {
                    _link = null;
                    go(_Plain.link);
                    unawaited(_loadLink());
                  },
                ),
            ] else
              AppRow(
                icon: AppIcons.person,
                title: texts.contactMore,
                onPressed: () => _go(_Member(contactId)),
              ),
            if (ref.watch(chatServiceProvider(chat.id)) case final service?)
              AppRow(
                key: const ValueKey('service'),
                icon: AppIcons.link,
                title: texts.serviceOfChat(foreignName(service.name)),
                text: ref.watch(outServiceProvider(chat.id)) != null
                    ? texts.serviceNotConnectedRow
                    : texts.serviceOfChatText,
                onPressed: () => unawaited(
                  openService(context, service, login: bridge?.account),
                ),
              ),
            AppRow(
              icon: AppIcons.info,
              title: texts.technical,
              onPressed: () => go(_Plain.technical),
            ),
            AppRow(
              icon: AppIcons.leave,
              title: texts.leave,
              warns: true,
              onPressed: () => _go(const _Leave()),
            ),
          ],
        ),
      ),
    );
  }

  AppDialogPage _page(
    AppLocalizations texts,
    _Page page,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
  ) {
    final isTop = page == _pages.last;
    AppDialogPage built(
      Object key,
      String title,
      Widget child, [
      List<Widget> actions = const [],
    ]) => AppDialogPage(
      key: ValueKey(key),
      title: title,
      actions: actions,
      child: _with(texts, child, isTop: isTop),
    );
    AppButton save(VoidCallback? action, {String? label}) => AppButton(
      label: label ?? texts.save,
      kind: AppButtonKind.primary,
      busy: _isBusy,
      onPressed: action,
    );
    ChatMember? member(String id) =>
        state.members.where((m) => m.person.id == id).firstOrNull;
    switch (page) {
      case _Simple(kind: _Plain.notices):
        return built(
          _Plain.notices,
          texts.noticesTitle,
          AppChoices<ChatNotices>(
            label: texts.noticesTitle,
            value: chat.notices,
            choices: [
              for (final notices in ChatNotices.values)
                (
                  value: notices,
                  title: texts.notices(notices),
                  text: texts.noticesText(notices, chat),
                ),
            ],
            onChanged: (notices) => unawaited(
              _run(
                () => ref
                    .read(chatToastProvider.notifier)
                    .setNotices(widget.chatId, chat.notices, notices),
              ),
            ),
          ),
        );
      case _Simple(kind: _Plain.access):
        final access = _access ?? state.access;
        return built(
          _Plain.access,
          texts.accessTitle,
          AppChoices<ChatAccess>(
            label: texts.accessTitle,
            value: access,
            choices: texts.accessChoices({
              state.access,
              ...state.rights.accesses,
            }),
            onChanged: (value) => setState(() => _access = value),
          ),
          [
            save(
              access == state.access
                  ? null
                  : () => unawaited(_change((s) => s.setAccess(access))),
            ),
          ],
        );
      case _Simple(kind: _Plain.history):
        final history = _history ?? state.history;
        return built(
          _Plain.history,
          texts.historyTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppChoices<ChatHistory>(
                label: texts.historyTitle,
                value: history,
                choices: [
                  for (final h in ChatHistory.values)
                    if (h == state.history ||
                        state.rights.histories.contains(h))
                      (value: h, title: texts.history(h), text: null),
                ],
                onChanged: (value) => setState(() => _history = value),
              ),
              _Quiet(
                state.isEncrypted
                    ? texts.historyEncrypted
                    : texts.historyOnlyLater,
              ),
            ],
          ),
          [
            save(
              history == state.history
                  ? null
                  : () => unawaited(_change((s) => s.setHistory(history))),
            ),
          ],
        );
      case _Simple(kind: _Plain.encryption):
        return built(
          _Plain.encryption,
          texts.encryptionTurnOn,
          _Words(texts.encryptionTurnOnText),
          [
            AppButton(label: texts.cancel, onPressed: _back),
            save(
              () => unawaited(_change((s) => s.turnOnEncryption())),
              label: texts.encryptionTurnOn,
            ),
          ],
        );
      case _Simple(kind: _Plain.technical):
        return built(
          _Plain.technical,
          texts.technical,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (chat.bridge case final bridge?) ...[
                ..._connection(texts, bridge),
                if (!chat.isWithBot) ...[
                  const SizedBox(height: 10),
                  AppFact(
                    label: texts.technicalAbilities,
                    value: texts.abilitiesFrom(_abilitiesOf(chat)),
                  ),
                ],
                const SizedBox(height: 14),
              ],
              if (ref.watch(
                    timelineProvider(widget.chatId)
                        .select((view) => view.state.bridge),
                  )
                  case final check?) ...[
                ..._encryptionOf(texts, check),
                const SizedBox(height: 14),
              ],
              AppFact(
                label: texts.actionOpenScheduled,
                value: switch (ref.watch(scheduleLimitsProvider)) {
                  null => texts.technicalNone,
                  ScheduleLimits(:final longest, :final most) =>
                    texts.technicalScheduled(math.max(1, longest.inDays), most),
                },
              ),
            ],
          ),
        );
      case _Simple(kind: _Plain.link):
        final link = _link;
        return built(
          _Plain.link,
          texts.linkShare,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (link == null)
                if (_problem == null)
                  const SizedBox(
                    height: 60,
                    child: Center(child: AppLateSpinner()),
                  )
                else
                  AppButton(
                    label: texts.tryAgain,
                    onPressed: () => unawaited(_loadLink()),
                  )
              else ...[
                AppFact(label: texts.linkAddress, value: '$link'),
                const SizedBox(height: 10),
                _Quiet(texts.linkShareText(state.access)),
              ],
            ],
          ),
          [
            save(
              link == null
                  ? null
                  : () {
                      unawaited(
                        Clipboard.setData(ClipboardData(text: '$link')),
                      );
                      setState(() => _done = texts.linkCopied);
                    },
              label: texts.copy,
            ),
          ],
        );
      case _Simple(kind: _Plain.edit):
        return _edit(texts, chat, view, state, built, save);
      case _Simple(kind: _Plain.members):
        return built(
          _Plain.members,
          texts.membersTitle,
          MembersView(
            chatId: widget.chatId,
            view: view,
            hidden: {...?chat.bridge?.hidden.map((p) => p.id)},
            footer: switch (chat.bridge) {
              final bridge? when bridge.hidden.isNotEmpty => AppRow(
                icon: AppIcons.info,
                title: texts.membersHidden(bridge.name),
                onPressed: () => _go(const _Simple(_Plain.technical)),
              ),
              _ => null,
            },
            search: _search,
            onSearch: (text) => setState(() => _search = text),
            isBusy: _isBusy,
            onMember: (id) => _go(_Member(id)),
            onLetIn: (id) =>
                unawaited(_change((s) => s.invite(id), pagesBack: 0)),
            onRefuse: (id) =>
                unawaited(_change((s) => s.remove(id), pagesBack: 0)),
            onTryAgain: () => unawaited(_settings.loadMembers()),
          ),
        );
      case _Invite():
        final names = {
          for (final m in state.members)
            if (m.state != MemberState.asking) m.person.id: m,
        };
        return built(
          'invite',
          texts.inviteTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (chat.contactId != null) ...[
                _Words(texts.inviteToDirect),
                const SizedBox(height: 14),
              ],
              PeopleChooser(
                people: _invited,
                onChanged: (next) => setState(() => _invited = next),
                noteOf: (id) => switch (names[id]?.state) {
                  null => null,
                  final s => texts.memberState(s),
                },
                // Whoever is in it or banned cannot be invited.
                canChoose: (id) => !names.containsKey(id) && !_isBusy,
              ),
            ],
          ),
          [
            save(
              _invited.isEmpty ? null : () => unawaited(_invite()),
              label: texts.inviteSend,
            ),
          ],
        );
      case _Leave():
        final manages = state.role.index <= ChatRole.admin.index;
        final isUnchecked = manages && !state.hasAllMembers;
        return built(
          'leave',
          texts.leaveTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // First: it is why a swipe leads here.
              if (_scheduledHere() case final count when count > 0) ...[
                AppNotice(
                  icon: AppIcon(AppIcons.clock),
                  tone: AppNoticeTone.warning,
                  text: texts.leaveScheduled(count),
                  actions: [
                    AppButton(
                      label: texts.scheduledShow,
                      onPressed: _isBusy
                          ? null
                          : () => unawaited(
                              openScheduled(context, chatId: widget.chatId),
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              _Words(texts.leaveText(state.access, chat)),
              if (hasUnsent(ref.read(accountProvider), chat) ||
                  ref.watch(
                    recordingProvider.select(
                      (view) => view.kept.containsKey(widget.chatId),
                    ),
                  )) ...[
                const SizedBox(height: 14),
                AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: texts.leavingUnsent,
                ),
              ],
              if (state.isOnlyAdmin) ...[
                const SizedBox(height: 14),
                AppNotice(
                  icon: AppIcon(AppIcons.warning),
                  tone: AppNoticeTone.warning,
                  text: texts.leaveOnlyAdmin,
                  actions: [
                    AppButton(
                      label: texts.leaveChooseAdmin,
                      onPressed: () => setState(() {
                        _pages.last = const _Simple(_Plain.members);
                      }),
                    ),
                  ],
                ),
              ] else if (isUnchecked) ...[
                const SizedBox(height: 14),
                if (view.membersProblem case final problem?)
                  AppNotice(
                    icon: AppIcon(AppIcons.warning),
                    tone: AppNoticeTone.warning,
                    text: '${texts.leaveUnchecked} ${texts.problem(problem)}',
                    actions: [
                      AppButton(
                        label: texts.tryAgain,
                        onPressed: () => unawaited(_settings.loadMembers()),
                      ),
                    ],
                  )
                else
                  Semantics(
                    liveRegion: true,
                    child: AppRow(
                      icon: AppIcons.clock,
                      title: texts.leaveChecking,
                    ),
                  ),
              ],
            ],
          ),
          [
            AppButton(
              label: texts.cancel,
              autofocus: true,
              onPressed: _isBusy ? null : _back,
            ),
            AppButton(
              label: texts.leave,
              kind: AppButtonKind.danger,
              busy: _isBusy,
              onPressed: () => unawaited(_leave()),
            ),
          ],
        );
      case _Member(:final userId):
        final now = member(userId);
        final said = widget.person;
        final person =
            now?.person ??
            (said?.id == userId ? said : null) ??
            ref.read(contactsProvider)[userId] ??
            Person(userId, '');
        final abilities = _abilitiesOf(chat);
        final isThere = chat.bridge?.people.contains(userId) ?? false;
        final standing = chat.contactId == userId
            ? abilities.standing
            : StandingThere.unsaid;
        final service = foreignName(chat.bridge?.name ?? '');
        final isIgnored = ref.watch(ignoredProvider).contains(userId);
        return built(
          ('member', userId),
          texts.personHeading(person),
          ContactView(
            person: person,
            chatId: widget.chatId,
            canWrite: chat.contactId != userId,
            onOpened: () => Navigator.pop(context),
            onIgnore: standing.canBlock && !standing.isBlocked
                ? () => _go(_Block(userId))
                : null,
            children: [
              if (standing.isBlocked)
                AppRow(
                  icon: AppIcons.eyeOff,
                  title: standing.canUnblock
                      ? texts.unblockThere(service)
                      : texts.blockedThere(service),
                  text: standing.canUnblock
                      ? texts.unblockThereText
                      : texts.blockedThereText(service),
                  leads: false,
                  onPressed: standing.canUnblock && !_isBusy
                      ? () => unawaited(
                          _askThere(
                            chat.bridge!.name,
                            () => ref
                                .read(timelineProvider(widget.chatId).notifier)
                                .blockThere(isBlocked: false),
                            pagesBack: 0,
                          ),
                        )
                      : null,
                )
              else if (standing.canBlock && isIgnored)
                AppRow(
                  icon: AppIcons.eyeOff,
                  title: texts.blockThere(service),
                  text: texts.blockThereNotSaid(service),
                  onPressed: () => _go(_Block(userId)),
                ),
              // With nobody else there it can only be the other one.
              if (chat.bridge case final bridge?
                  when bridge.people.length > 1 &&
                      bridge.people.contains(userId))
                AppRow(
                  icon: AppIcons.person,
                  title: texts.serviceIsMe,
                  text: texts.serviceIsMeText(bridge.name),
                  leads: false,
                  onPressed: () =>
                      unawaited(_setOwn(userId, isOwn: true, bridge: bridge)),
                ),
              if (now == null)
                if (state.hasAllMembers)
                  AppRow(icon: AppIcons.info, title: texts.memberGone)
                else if (view.isLoadingMembers)
                  const Center(child: AppLateSpinner()),
              if (now != null)
                MemberView(
                  member: now,
                  isBusy: _isBusy,
                  takesRemoval:
                      !isThere || abilities.allows(GroupChange.remove),
                  takesBan: !isThere || abilities.allows(GroupChange.ban),
                  onRole: (role) => unawaited(
                    _change((s) => s.setRole(userId, role), pagesBack: 0),
                  ),
                  onRemove: () => _go(_Out(userId, isBan: false)),
                  onBan: () => _go(_Out(userId, isBan: true)),
                  onUnban: () => unawaited(_change((s) => s.unban(userId))),
                ),
            ],
          ),
        );
      case _Block(:final userId):
        final name = chat.bridge?.name ?? '';
        final service = foreignName(name);
        final standing = _abilitiesOf(chat).standing;
        return built(
          ('block', userId),
          texts.blockTitle,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!ref.watch(ignoredProvider).contains(userId))
                AppRow(
                  icon: AppIcons.eyeOff,
                  title: texts.onlyHere,
                  text: texts.ignoreNotThere(service),
                  leads: false,
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_block(userId, name)),
                ),
              AppRow(
                icon: AppIcons.close,
                title: texts.blockThere(service),
                text: standing.canUnblock
                    ? texts.blockThereText(service)
                    : texts.blockThereFinal(service),
                value: _isBusy ? texts.thereAsking(service) : null,
                leads: false,
                onPressed: _isBusy || !standing.canBlock || standing.isBlocked
                    ? null
                    : () => unawaited(_block(userId, name, there: true)),
              ),
            ],
          ),
          [AppButton(label: texts.cancel, onPressed: _isBusy ? null : _back)],
        );
      case _Out(:final userId, :final isBan):
        final person = member(userId)?.person ?? Person(userId, '');
        return AppDialogPage(
          key: ValueKey(('out', userId)),
          title: isBan ? texts.memberBan : texts.memberRemove,
          child: _with(
            texts,
            OutView(
              text: isBan
                  ? texts.memberBanText(texts.person(person))
                  : texts.memberRemoveText(texts.person(person)),
              reason: _edits.reasons[userId] ?? '',
              onChanged: (reason) => _edits.reasons[userId] = reason,
            ),
            isTop: isTop,
          ),
          actions: [
            AppButton(label: texts.cancel, onPressed: _isBusy ? null : _back),
            AppButton(
              label: isBan ? texts.memberBan : texts.memberRemove,
              kind: AppButtonKind.danger,
              busy: _isBusy,
              onPressed: () {
                final words = (_edits.reasons[userId] ?? '').trim();
                final reason = words.isEmpty ? null : words;
                unawaited(
                  _change(
                    (s) async {
                      await (isBan
                          ? s.ban(userId, reason: reason)
                          : s.remove(userId, reason: reason));
                      _edits.reasons.remove(userId);
                    },
                    // Back to the list.
                    pagesBack: 2,
                  ),
                );
              },
            ),
          ],
        );
    }
  }

  AppDialogPage _edit(
    AppLocalizations texts,
    Chat chat,
    ChatSettingsView view,
    ChatSettingsState state,
    AppDialogPage Function(Object, String, Widget, [List<Widget>]) built,
    AppButton Function(VoidCallback?, {String? label}) save,
  ) {
    final abilities = _abilitiesOf(chat);
    final canSetName =
        state.rights.canSetName && abilities.allows(GroupChange.name);
    final canSetTopic =
        state.rights.canSetTopic && abilities.allows(GroupChange.topic);
    final canSetPicture =
        state.rights.canSetPicture && abilities.allows(GroupChange.picture);
    final (nowName, nowTopic) = (state.name ?? '', state.topic ?? '');
    final edits = _edits;
    final name = _name ??= TextEditingController(
      text: edits.name.text ?? nowName,
    );
    final topic = _topic ??= TextEditingController(
      text: edits.topic.text ?? nowTopic,
    );
    // Only what the user has changed: somebody else can have changed the rest.
    Future<void> apply() => _change((s) async {
      if (edits.name.text?.trim() case final text? when canSetName) {
        if (text != nowName) await s.setName(text);
        edits.name.text = null;
      }
      if (edits.topic.text?.trim() case final text? when canSetTopic) {
        if (text != nowTopic) await s.setTopic(text);
        edits.topic.text = null;
      }
    });
    String? overtaken(EditedText edit, String now) => !edit.isOvertaken(now)
        ? null
        : now.trim().isEmpty
        ? texts.editRemoved
        : texts.editChanged(texts.said(now));
    return built(
      _Plain.edit,
      texts.editChat,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canSetPicture)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                children: [
                  PictureAvatar(
                    id: chat.id,
                    name: '',
                    // Its own, also in a chat with one person.
                    pictureId: state.pictureId,
                    chatId: chat.id,
                    icon: AppIcons.group,
                    size: 72,
                  ),
                  const SizedBox(width: 14),
                  Flexible(
                    child: AppButton(
                      label: texts.pictureChange,
                      onPressed: _isBusy
                          ? null
                          : () => unawaited(
                              showAppDialog<void>(
                                context,
                                closeLabel: texts.close,
                                builder: (_) =>
                                    PictureDialog(chatId: widget.chatId),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          if (canSetName) ...[
            AppTextField(
              label: texts.groupName,
              controller: name,
              hint: overtaken(edits.name, nowName),
              enabled: !_isBusy,
              onChanged: (text) =>
                  setState(() => edits.name.type(text, now: nowName)),
              capitalization: TextCapitalization.sentences,
              action: TextInputAction.done,
              onSubmitted: (_) => unawaited(apply()),
            ),
            const SizedBox(height: 14),
          ],
          if (canSetTopic) ...[
            AppTextField(
              label: texts.groupTopic,
              controller: topic,
              hint: overtaken(edits.topic, nowTopic),
              enabled: !_isBusy,
              onChanged: (text) =>
                  setState(() => edits.topic.type(text, now: nowTopic)),
              maxLines: 4,
              capitalization: TextCapitalization.sentences,
            ),
            const SizedBox(height: 10),
          ],
          _Quiet(texts.editChatNote),
        ],
      ),
      [if (canSetName || canSetTopic) save(() => unawaited(apply()))],
    );
  }
}

class _Words extends StatelessWidget {
  const _Words(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(text, style: AppTheme.of(context).text(AppTextSizes.body)),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.text, {this.padding = 8});

  final String text;
  final double padding;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: padding),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}

/// Scrolls its page to [child] once: nobody may miss it.
class _InSight extends StatefulWidget {
  const _InSight({required this.child});

  final Widget child;

  @override
  State<_InSight> createState() => _InSightState();
}

class _InSightState extends State<_InSight> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(Scrollable.ensureVisible(context));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
