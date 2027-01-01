// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show StartKind;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/new_chat_controller.dart';
import '../chats/session_providers.dart';
import '../mail/mail_write_dialog.dart';
import '../people/contact_dialog.dart';
import '../people/people_chooser.dart';
import '../people/people_finder.dart';
import '../people/room_page.dart';
import '../services/service_start.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import '../shared/people_texts.dart';

enum _Step { link, people, group }

/// Finds somebody to write to, begins a group, or leads into a chat by its
/// link.
class NewChatDialog extends ConsumerStatefulWidget {
  const NewChatDialog({super.key});

  @override
  ConsumerState<NewChatDialog> createState() => _NewChatDialogState();
}

class _NewChatDialogState extends ConsumerState<NewChatDialog> {
  late final NewChatInput _input = ref.read(newChatInputProvider);
  late final _link = TextEditingController(text: _input.link);
  late final _name = TextEditingController(text: _input.name);
  late final _topic = TextEditingController(text: _input.topic);
  late final _address = TextEditingController(text: _input.address);

  /// What lies on the first page.
  final _steps = <_Step>[];
  RoomLink? _room;
  Person? _person;

  /// Something to begin at a connected service.
  ServiceTask? _task;
  var _isTaskBusy = false;
  bool _showsMore = false;

  /// Something is still missing in what was typed, and was asked for.
  bool _isChecked = false;

  @override
  void initState() {
    super.initState();
    _link.addListener(() => setState(() => _input.link = _link.text));
    _name.addListener(() => setState(() => _input.name = _name.text));
    _topic.addListener(() => _input.topic = _topic.text);
    _address.addListener(() => setState(() => _input.address = _address.text));
  }

  @override
  void dispose() {
    for (final text in [_link, _name, _topic, _address]) {
      text.dispose();
    }
    super.dispose();
  }

  /// Closed in any other way, the dialog keeps what was typed for the next
  /// time.
  void _end() {
    _input.clear();
    Navigator.pop(context);
  }

  void _go(_Step step) => setState(() {
    _steps.add(step);
    _isChecked = false;
    ref.read(newChatProvider.notifier).clearProblem();
  });

  void _back() => setState(() {
    ref.read(newChatProvider.notifier).clearProblem();
    _isChecked = false;
    if (_task != null) {
      _task = null;
    } else if (_room != null || _person != null) {
      _room = null;
      _person = null;
    } else {
      _steps.removeLast();
    }
  });

  void _ask(ServiceTask task) => setState(() => _task = task);

  Future<void> _begin(Person person) async {
    if (!ref.read(contactsProvider).containsKey(person.id)) {
      // An invitation from here would leave open what the service makes of it.
      if (placeOf(ref.read(startPlacesProvider), person.id) case final place?) {
        final wish = place.starts.wishOf(person.id);
        return wish == null ? null : _ask(WishTask(place, wish));
      }
    }
    final isOpen = await ref
        .read(newChatProvider.notifier)
        .startChat(person.id);
    if (isOpen && mounted) _end();
  }

  Future<void> _create() async {
    final group = _input.group;
    if (group == null) return setState(() => _isChecked = true);
    final isDone = await ref.read(newChatProvider.notifier).createGroup(group);
    if (isDone && mounted && ref.read(newChatProvider).notInvited.isEmpty) {
      _end();
    }
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final state = ref.watch(newChatProvider);
    final isReady = state.notInvited.isNotEmpty;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: state.isBusy || isReady || _isTaskBusy ? null : _back,
      pages: [
        if (isReady)
          _readyPage(texts, state)
        else ...[
          _startPage(texts, state),
          for (final step in _steps)
            switch (step) {
              _Step.link => _linkPage(texts),
              _Step.people => _peoplePage(texts),
              _Step.group => _groupPage(texts, state),
            },
          if (_room case final room?)
            roomPage(context, ref, room, onDone: _end),
          if (_person case final person?) _personPage(texts, person),
          if (_task case final task?) _servicePage(texts, task),
        ],
      ],
    );
  }

  AppDialogPage _servicePage(AppLocalizations texts, ServiceTask task) {
    final service = foreignName(task.place.name);
    final isChoosing = _steps.contains(_Step.people) && task is WishTask;
    return AppDialogPage(
      key: const ValueKey('service'),
      title: task is GroupTask
          ? texts.startGroupTitle(service)
          : texts.startTitle(service),
      child: ServiceStartView(
        // Never the page of another task that is still on its way out.
        key: ObjectKey(task),
        task: task,
        onOpened: _end,
        onBusy: (isBusy) => setState(() => _isTaskBusy = isBusy),
        onPerson: isChoosing
            ? (person) => setState(() {
                _input.people[person.id] = person;
                _task = null;
              })
            : null,
      ),
    );
  }

  /// The service at which the group would be. Null if it is one of Matrix.
  StartPlace? _groupPlace(List<StartPlace> places) =>
      switch (_input.people.keys.firstOrNull) {
        null => null,
        final first => placeOf(places, first),
      };

  Widget _problem(AppLocalizations texts, AccountException problem) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: texts.problem(problem),
    ),
  );

  AppDialogPage _startPage(AppLocalizations texts, NewChatState state) {
    final contacts = ref.watch(contactsProvider);
    final places = ref.watch(startPlacesProvider);
    // Not with somebody of a service whom its bridge cannot look for.
    bool canBegin(String id) =>
        contacts.containsKey(id) ||
        switch (placeOf(places, id)) {
          null => true,
          final place => place.starts.wishOf(id) != null,
        };
    final ignored = ref.watch(ignoredProvider).length;
    return AppDialogPage(
      key: const ValueKey('start'),
      title: texts.newChatTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PeopleFinder(
            label: texts.finderLabel,
            hint: places.isEmpty
                ? texts.finderHint
                : '${texts.finderHint} ${texts.startHint}',
            initial: _input.search,
            onChanged: (text) {
              _input.search = text;
              ref.read(newChatProvider.notifier).clearProblem();
            },
            onPerson: (person) => unawaited(_begin(person)),
            canPress: canBegin,
            noteOf: (id) => contacts.containsKey(id)
                ? texts.finderHasChat
                : canBegin(id)
                ? null
                : texts.startNotPossible,
            busyId: state.personId,
            onRoom: (link) => setState(() => _room = link),
            onService: _ask,
            belowField: (typed) => MailWish(typed, onDone: _end),
            whenEmpty: [
              AppRow(
                icon: AppIcons.group,
                title: texts.newGroup,
                onPressed: () => _go(_Step.people),
              ),
              AppRow(
                icon: AppIcons.link,
                title: texts.newByLink,
                onPressed: () => _go(_Step.link),
              ),
              if (ignored > 0)
                AppRow(
                  icon: AppIcons.eyeOff,
                  title: texts.actionOpenIgnored,
                  value: '$ignored',
                  onPressed: () => unawaited(
                    showAppDialog<void>(
                      context,
                      closeLabel: texts.close,
                      builder: (_) => const IgnoredDialog(),
                    ),
                  ),
                ),
            ],
          ),
          if (_steps.isEmpty)
            if (state.problem case final problem?) _problem(texts, problem),
        ],
      ),
    );
  }

  static bool _joins(StartPlace place, String text) =>
      place.starts.wishesFor(text).any((wish) => wish.kind != StartKind.search);

  AppDialogPage _linkPage(AppLocalizations texts) {
    final directory = ref.read(accountProvider).directory;
    void look() {
      final link = directory.readLink(_link.text);
      if (link is RoomLink) return setState(() => _room = link);
      if (link is PersonLink) {
        final known = ref.read(contactsProvider)[link.userId];
        ref.read(newChatProvider.notifier).clearProblem();
        return setState(() => _person = known ?? Person(link.userId, ''));
      }
      setState(() => _isChecked = true);
    }

    final isAtService = ref
        .watch(startPlacesProvider)
        .any((place) => _joins(place, _link.text));
    final isWrong =
        _isChecked && !isAtService && directory.readLink(_link.text) == null;
    return AppDialogPage(
      key: const ValueKey('link'),
      title: texts.newByLink,
      actions: [
        AppButton(
          label: texts.next,
          kind: AppButtonKind.primary,
          onPressed: look,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: texts.newLinkField,
            controller: _link,
            placeholder: '#garden:example.org',
            hint: texts.newLinkHint,
            error: isWrong ? texts.newLinkWrong : null,
            autofocus: true,
            keyboardType: TextInputType.url,
            action: TextInputAction.done,
            onSubmitted: (_) => look(),
          ),
          if (isAtService && directory.readLink(_link.text) == null)
            ServiceWishes(typed: _link.text, onTask: _ask),
        ],
      ),
    );
  }

  /// Whoever follows a link sees first whom it names.
  AppDialogPage _personPage(AppLocalizations texts, Person person) =>
      AppDialogPage(
        key: const ValueKey('person'),
        title: texts.personHeading(person),
        child: ContactView(person: person, onOpened: _end),
      );

  AppDialogPage _peoplePage(AppLocalizations texts) {
    final people = _input.people;
    final places = ref.watch(startPlacesProvider);
    final group = _groupPlace(places);
    bool canChoose(String id) {
      if (people.containsKey(id)) return true;
      final place = placeOf(places, id);
      return people.isEmpty
          ? place == null || place.starts.groups != null
          : place?.service.id == group?.service.id;
    }

    return AppDialogPage(
      key: const ValueKey('people'),
      title: texts.newGroup,
      actions: [
        AppButton(
          label: people.isEmpty ? texts.groupWithoutPeople : texts.next,
          kind: people.isEmpty
              ? AppButtonKind.secondary
              : AppButtonKind.primary,
          onPressed: () => group == null
              ? _go(_Step.group)
              : _ask(GroupTask(group, {...people})),
        ),
      ],
      foot: group == null
          ? null
          : Text(
              texts.startGroupOne,
              style: AppTheme.of(context).text(
                AppTextSizes.small,
                color: AppTheme.of(context).colors.textMuted,
              ),
            ),
      child: PeopleChooser(
        people: people,
        canChoose: canChoose,
        noteOf: (id) => canChoose(id)
            ? null
            : people.isEmpty
            ? texts.startGroupNone
            : texts.startGroupNot,
        onService: people.isEmpty || group != null ? _ask : null,
        isAsked: (place) =>
            place.starts.groups != null &&
            (group == null || group.service.id == place.service.id),
        search: _input.peopleSearch,
        onSearch: (text) => _input.peopleSearch = text,
        onChanged: (next) => setState(
          () => people
            ..clear()
            ..addAll(next),
        ),
      ),
    );
  }

  AppDialogPage _groupPage(AppLocalizations texts, NewChatState state) {
    final theme = AppTheme.of(context);
    final isPublic = _input.isPublic;
    final problem = state.problem;
    final isAddress = switch (problem?.reason) {
      RefusalReason.addressTaken || RefusalReason.invalidInput => isPublic,
      _ => false,
    };
    final own = ref.read(accountProvider).identity?.userId ?? '';
    final server = own.substring(own.indexOf(':') + 1);
    final local = _input.address.trim();
    Widget quiet(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
    return AppDialogPage(
      key: const ValueKey('group'),
      title: texts.newGroup,
      actions: [
        AppButton(
          label: texts.groupCreate,
          kind: AppButtonKind.primary,
          busy: state.isBusy,
          onPressed: () => unawaited(_create()),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppTextField(
            label: texts.groupName,
            controller: _name,
            hint: texts.groupNameHint,
            error: _isChecked && _input.name.trim().isEmpty
                ? texts.groupNameMissing
                : null,
            autofocus: true,
            enabled: !state.isBusy,
            capitalization: TextCapitalization.sentences,
            action: TextInputAction.done,
          ),
          AppSectionLabel(texts.accessTitle),
          AppChoices<ChatAccess>(
            label: texts.accessTitle,
            value: _input.access,
            choices: texts.accessChoices(const {
              ChatAccess.invited,
              ChatAccess.askOrInvited,
              ChatAccess.everybody,
            }),
            onChanged: (access) => setState(() {
              _input.access = access;
              _isChecked = false;
            }),
          ),
          if (isPublic) ...[
            AppSectionLabel(texts.groupEncryptTitle),
            AppChoices<bool>(
              label: texts.groupEncryptTitle,
              value: _input.isPublicEncrypted,
              choices: [
                (
                  value: false,
                  title: texts.groupEncryptNo,
                  text: texts.groupEncryptNoText,
                ),
                (
                  value: true,
                  title: texts.groupEncryptYes,
                  text: texts.groupEncryptYesText,
                ),
              ],
              onChanged: (value) =>
                  setState(() => _input.isPublicEncrypted = value),
            ),
            if (_isChecked && _input.isPublicEncrypted == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 0),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    texts.groupEncryptMissing,
                    style: theme.text(
                      AppTextSizes.small,
                      color: theme.colors.warning,
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            AppTextField(
              label: texts.groupAddress,
              controller: _address,
              placeholder: texts.groupAddressExample,
              hint: local.isEmpty
                  ? texts.groupAddressHint
                  : foreignId('#$local:$server'),
              error: isAddress ? texts.problem(problem!) : null,
              enabled: !state.isBusy,
              action: TextInputAction.done,
              onChanged: (_) =>
                  ref.read(newChatProvider.notifier).clearProblem(),
            ),
          ] else if (_input.isEncrypted)
            AppRow(
              icon: AppIcons.lock,
              title: texts.encrypted,
              text: texts.newChatEncrypted,
            ),
          const SizedBox(height: 10),
          if (!_showsMore)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AppButton(
                label: texts.groupMore,
                kind: AppButtonKind.quiet,
                onPressed: () => setState(() => _showsMore = true),
              ),
            )
          else ...[
            AppTextField(
              label: texts.groupTopic,
              controller: _topic,
              hint: texts.groupTopicHint,
              enabled: !state.isBusy,
              maxLines: 3,
              capitalization: TextCapitalization.sentences,
            ),
            if (!isPublic) ...[
              const SizedBox(height: 14),
              AppSwitchRow(
                label: texts.groupEncryptYes,
                hint: texts.groupEncryptOff,
                value: _input.isEncrypted,
                onChanged: (value) =>
                    setState(() => _input.isEncrypted = value),
              ),
              if (!_input.isEncrypted) quiet(texts.unencryptedText),
            ],
          ],
          if (problem != null && !isAddress) _problem(texts, problem),
        ],
      ),
    );
  }

  /// The group is there and open behind this.
  AppDialogPage _readyPage(AppLocalizations texts, NewChatState state) =>
      AppDialogPage(
        key: const ValueKey('ready'),
        title: texts.groupReady,
        actions: [
          AppButton(
            label: texts.groupReadyOpen,
            kind: AppButtonKind.primary,
            autofocus: true,
            onPressed: _end,
          ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text(
                texts.groupNotInvited,
                style: AppTheme.of(context).text(AppTextSizes.body),
              ),
            ),
            for (final MapEntry(:key, :value) in state.notInvited.entries)
              AppPersonRow(
                avatar: PersonAvatar(
                  _input.people[key] ?? Person(key, ''),
                  chatId: null,
                  size: 32,
                ),
                title: texts.person(_input.people[key] ?? Person(key, '')),
                isWhole: true,
                text: texts.problem(value),
              ),
          ],
        ),
      );
}
