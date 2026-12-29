// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide SignInMethod;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import '../shared/failure_text.dart';
import 'service_dialog.dart';
import 'service_providers.dart';
import 'services_dialog.dart' show serviceAddress;
import 'services_providers.dart';
import 'services_texts.dart';

/// A service at which the user can begin something.
final class StartPlace {
  const StartPlace(this.service, this.connection, this.starts);

  final ShownService service;
  final BridgeConnection connection;
  final BridgeStarts starts;

  String get name => cleanName(service.name);
}

/// Those that the user has confirmed and that hold. Asks nobody.
final startPlacesProvider = Provider<List<StartPlace>>((ref) {
  final connections = ref.watch(connectionsProvider);
  return [
    for (final service in ref.watch(servicesProvider).shown)
      if (service.stop == null)
        if (connections?[BridgeId(service.id)] case final connection?)
          if (connection.starts case final starts?)
            StartPlace(service, connection, starts),
  ];
});

/// The service that has made [user] for one of its people. Null for everybody
/// else, and where two could have.
StartPlace? placeOf(List<StartPlace> places, String user) {
  final all = places.where((place) => place.starts.isPerson(user)).toList();
  return all.length == 1 ? all.single : null;
}

/// Something to begin at [place].
sealed class ServiceTask {
  const ServiceTask(this.place);

  final StartPlace place;
}

final class WishTask extends ServiceTask {
  const WishTask(super.place, this.wish);

  final StartWish wish;
}

final class GroupTask extends ServiceTask {
  const GroupTask(super.place, this.people);

  final Map<String, Person> people;
}

/// What the connected services could be asked for with [typed]. Nobody hears of
/// it before one of these is pressed.
class ServiceWishes extends ConsumerWidget {
  const ServiceWishes({
    super.key,
    required this.typed,
    required this.onTask,
    this.isAsked,
    this.onlyPeople = false,
  });

  final String typed;
  final ValueChanged<WishTask> onTask;
  final bool Function(StartPlace place)? isAsked;

  /// Where a link has no use.
  final bool onlyPeople;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final theme = AppTheme.of(context);
    final places = [
      for (final place in ref.watch(startPlacesProvider))
        if (isAsked?.call(place) ?? true) place,
    ];
    final tasks = [
      for (final place in places)
        for (final wish in place.starts.wishesFor(typed))
          if (!onlyPeople ||
              wish.kind == StartKind.person ||
              wish.kind == StartKind.search)
            WishTask(place, wish),
    ];
    Widget quiet(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
      child: Text(
        text,
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
    if (tasks.isEmpty) {
      // Only where somebody could be asked for a right one.
      final isNumber =
          isLikeNumber(typed) &&
          numberToSend(typed) == null &&
          places.any((place) => place.starts.wishesFor(_number).isNotEmpty);
      return !isNumber
          ? const SizedBox()
          : quiet(
              hasZeroTooMany(typed)
                  ? texts.servicePhoneZero
                  : texts.servicePhoneBad,
            );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSectionLabel(texts.startServices),
        for (final task in tasks)
          AppRow(
            key: ValueKey((task.place.service.id, task.wish.kind)),
            icon: switch (task.wish.kind) {
              StartKind.person || StartKind.search => AppIcons.search,
              StartKind.link || StartKind.elsewhere => AppIcons.link,
            },
            title: _title(texts, task),
            text: switch (task.wish.kind) {
              StartKind.person || StartKind.search => [
                texts.startTells(foreignName(task.place.name)),
                ?_address(places, task.place),
              ].join('\n'),
              StartKind.link => _address(places, task.place),
              StartKind.elsewhere => texts.startElsewhereText,
            },
            onPressed: () => task.wish.kind == StartKind.elsewhere
                ? unawaited(
                    ref.read(openLinkProvider)(webLink(task.wish.text)!),
                  )
                : onTask(task),
          ),
      ],
    );
  }

  /// Tells [place] from another connection to the same service.
  static String? _address(List<StartPlace> places, StartPlace place) =>
      places.any(
        (one) =>
            one.service.id != place.service.id &&
            one.service.service == place.service.service,
      )
      ? serviceAddress(place.service)
      : null;

  /// Of a range that belongs to nobody. It is only compared, never sent.
  static const _number = '+15550100100';

  static String _title(AppLocalizations texts, WishTask task) {
    final service = foreignName(task.place.name);
    final text = task.wish.text;
    return switch (task.wish.kind) {
      StartKind.person when text.startsWith('+') => texts.startSearch(
        foreignName(readableNumber(text.substring(1)) ?? text),
        service,
      ),
      StartKind.person ||
      StartKind.search => texts.startSearch(foreignName(text), service),
      StartKind.link => texts.startLink(service),
      StartKind.elsewhere => texts.startElsewhere(service),
    };
  }
}

/// A page over whatever has led to [task]. Closes with true once the chat is
/// open.
class ServiceStartDialog extends StatelessWidget {
  const ServiceStartDialog({super.key, required this.task});

  final ServiceTask task;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog(
      title: texts.startTitle(foreignName(task.place.name)),
      closeLabel: texts.close,
      child: ServiceStartView(
        task: task,
        onOpened: () => Navigator.pop(context, true),
      ),
    );
  }
}

enum _Stage {
  /// The connection is asked for its accounts.
  opening,
  account,

  /// It has to be said what is wanted: the name of a group, or yes to a link.
  form,
  asking,
  found,
  beginning,
  later,
  unsure,

  /// The group is there without some of the people.
  missing,
  failed,
}

/// Asks the service for what [task] wants, lets the user choose account and
/// person, and begins it.
class ServiceStartView extends ConsumerStatefulWidget {
  const ServiceStartView({
    super.key,
    required this.task,
    required this.onOpened,
    this.onPerson,
    this.onBusy,
  });

  final ServiceTask task;

  /// The chat is open now.
  final VoidCallback onOpened;

  /// For choosing somebody in place of starting a chat.
  final ValueChanged<Person>? onPerson;

  /// Whether something is being begun, which going back would not end.
  final ValueChanged<bool>? onBusy;

  @override
  ConsumerState<ServiceStartView> createState() => _ServiceStartViewState();
}

class _ServiceStartViewState extends ConsumerState<ServiceStartView> {
  var _stage = _Stage.opening;

  /// Those that can be used, and whether there are others.
  List<BridgeLogin> _logins = const [];
  var _hasSeveral = false;
  BridgeLogin? _login;
  List<FoundThere> _found = const [];
  BridgeText? _linkName;
  BridgeFailure? _failure;
  ContactProblem? _problem;
  Set<String> _missing = const {};
  String? _chat;

  /// Another try of the last step.
  Future<void> Function({bool again})? _last;
  final _name = TextEditingController();
  var _isChecked = false;
  var _hasNoBrowser = false;
  var _isBusy = false;

  StartPlace get _place => widget.task.place;
  BridgeStarts get _starts => _place.starts;
  String get _service => foreignName(_place.name);

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
    unawaited(_open());
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _go(_Stage stage) {
    if (!mounted) return;
    setState(() => _stage = stage);
    final isBusy = stage == _Stage.beginning;
    if (isBusy != _isBusy) widget.onBusy?.call(_isBusy = isBusy);
  }

  Future<void> _open() async {
    final connection = _place.connection;
    _go(_Stage.opening);
    _problem = null;
    _failure = null;
    if (connection.now.phase != ConnectionPhase.open ||
        connection.now.logins == null) {
      await connection.open();
      if (!mounted) return;
    }
    final now = connection.now;
    if (now.phase != ConnectionPhase.open) {
      _problem = now.problem ?? ContactProblem.unreachable;
      _last = ({again = false}) => _open();
      return _go(_Stage.failed);
    }
    _hasSeveral = (now.logins?.length ?? 0) > 1;
    _logins = [
      for (final one in now.logins ?? const <BridgeLogin>[])
        if (one.state == LoginState.connected) one,
    ];
    if (_logins.isEmpty) {
      return _fail(const BridgeFailure(FailReason.notSignedIn));
    }
    if (_logins.length == 1) return _choose(_logins.single);
    _go(_Stage.account);
  }

  Future<void> _choose(BridgeLogin login) async {
    _login = login;
    switch (widget.task) {
      case GroupTask():
        _go(_Stage.form);
      case WishTask(:final wish) when wish.kind == StartKind.link:
        if (_isUnclear) return _go(_Stage.form);
        await _preview(wish.text);
      case WishTask(:final wish):
        await _find(wish);
    }
  }

  /// Whether the bot would join with whichever account it likes.
  bool get _isUnclear => _hasSeveral && !_starts.namesAccount(StartKind.link);

  void _fail(BridgeFailure failure) {
    _failure = failure;
    _go(_Stage.failed);
  }

  Future<void> _find(StartWish wish) async {
    _last = ({again = false}) => _find(wish);
    _go(_Stage.asking);
    try {
      _found = await _starts.find(_login!.id, wish);
      _go(_Stage.found);
    } on BridgeFailure catch (failure) {
      _fail(failure);
    }
  }

  Future<void> _preview(String link) async {
    if (!_starts.canPreview(link)) return _go(_Stage.form);
    _last = ({again = false}) => _preview(link);
    _go(_Stage.asking);
    try {
      _linkName = await _starts.preview(_login!.id, link);
      _go(_Stage.form);
    } on BridgeFailure catch (failure) {
      _fail(failure);
    }
  }

  Future<void> _begin(
    Future<StartResult> Function({required bool again}) begin, {
    bool again = false,
  }) async {
    _last = ({again = false}) => _begin(begin, again: again);
    _go(_Stage.beginning);
    try {
      final result = await begin(again: again);
      if (!mounted) return;
      switch (result) {
        case StartedChat(:final chat, notAdded: Set(isEmpty: true)):
          _show(chat);
        case StartedChat(:final chat, :final notAdded):
          _chat = chat;
          _missing = notAdded;
          _go(_Stage.missing);
        case StartedLater(:final notAdded):
          _missing = notAdded;
          _go(notAdded.isEmpty ? _Stage.later : _Stage.missing);
        case StartUnsure():
          _go(_Stage.unsure);
      }
    } on BridgeFailure catch (failure) {
      _fail(failure);
    }
  }

  void _show(String chat) {
    ref.read(openChatProvider.notifier).open(chat);
    widget.onOpened();
  }

  void _take(FoundThere found) {
    if (widget.onPerson case final onPerson?) return onPerson(found.shown!);
    unawaited(
      _begin(
        ({required again}) =>
            _starts.startChat(_login!.id, found.person, again: again),
      ),
    );
  }

  GroupNeeds get _needs => _starts.groups ?? const GroupNeeds();

  void _make(GroupTask task) {
    final name = _name.text.trim();
    if (!fitsGroupName(_needs, name) || task.people.length < _needs.minPeople) {
      return setState(() => _isChecked = true);
    }
    unawaited(
      _begin(
        ({required again}) => _starts.createGroup(
          _login!.id,
          {...task.people.keys},
          name: name,
          again: again,
        ),
      ),
    );
  }

  Future<void> _openApp(Uri link) async {
    final isOpen = await ref.read(openLinkProvider)(link);
    if (mounted) setState(() => _hasNoBrowser = !isOpen);
  }

  // What is shown

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_hasSeveral && _login != null && _stage != _Stage.account)
          _words(texts.startWith(_nameOf(_login!)), isQuiet: true),
        ...switch (_stage) {
          _Stage.opening => [_waits(texts.serviceAsking)],
          _Stage.asking => [_waits(texts.startAsking(_service))],
          _Stage.beginning => [_waits(texts.startBegins(_service))],
          _Stage.account => _accounts(texts),
          _Stage.form => switch (widget.task) {
            final GroupTask task => _group(texts, task),
            WishTask(:final wish) => _link(texts, wish.text),
          },
          _Stage.found => _people(texts),
          _Stage.later => [
            _live(texts.startLater(_service)),
            _buttons([_close(texts)]),
          ],
          _Stage.unsure => _unsure(texts),
          _Stage.missing => _missed(texts),
          _Stage.failed => _failed(texts),
        },
        if (_hasNoBrowser) _warning(texts.browserNone),
      ],
    );
  }

  String _nameOf(BridgeLogin login) =>
      foreignName(login.name.isEmpty ? login.id.value : login.name.value);

  Widget _words(String text, {bool isQuiet = false}) {
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
      child: Text(
        text,
        style: isQuiet
            ? theme.text(AppTextSizes.small, color: theme.colors.textMuted)
            : theme.text(AppTextSizes.body),
      ),
    );
  }

  Widget _live(String text) => Semantics(liveRegion: true, child: _words(text));

  Widget _waits(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 18, 8, 18),
    child: Column(
      children: [
        const AppSpinner(),
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppTheme.of(context).text(
              AppTextSizes.small,
              color: AppTheme.of(context).colors.textMuted,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _warning(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: AppNotice(
      icon: AppIcon(AppIcons.warning),
      tone: AppNoticeTone.warning,
      text: text,
    ),
  );

  Widget _buttons(List<Widget> all) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: all,
    ),
  );

  Widget _close(AppLocalizations texts) => AppButton(
    label: texts.close,
    onPressed: () => Navigator.maybePop(context),
  );

  List<Widget> _accounts(AppLocalizations texts) => [
    _words(texts.startAccount),
    for (final one in _logins)
      AppRow(
        key: ValueKey(one.id.value),
        icon: AppIcons.person,
        title: _nameOf(one),
        onPressed: () => unawaited(_choose(one)),
      ),
  ];

  List<Widget> _people(AppLocalizations texts) {
    if (_found.isEmpty) return [_live(texts.startNobody(_service))];
    if (widget.onPerson != null && _found.every((one) => one.shown == null)) {
      // Without a user of the bridge nobody can be put into a group.
      return [_live(texts.startNotPossible)];
    }
    final wish = (widget.task as WishTask).wish;
    return [
      for (final found in _found)
        if (found.shown case final person?)
          AppPersonRow(
            key: ValueKey(person.id),
            avatar: PersonAvatar(person, chatId: null, size: 36),
            title: texts.personName(person),
            text: texts.personAddress(person),
            isWhole: true,
            note: _starts.chatWith(person.id, login: _login!.id) == null
                ? null
                : texts.finderHasChat,
            onPressed: () => _take(found),
          )
        else if (widget.onPerson == null)
          // The bridge names no user for them, so there is only what was asked.
          AppRow(
            icon: AppIcons.person,
            title: foreignName(
              readableNumber(wish.text.replaceFirst('+', '')) ?? wish.text,
            ),
            text: texts.startChat,
            onPressed: () => _take(found),
          ),
    ];
  }

  List<Widget> _link(AppLocalizations texts, String link) => _isUnclear
      ? [
          _words(texts.startOneAccount(_service)),
          _buttons([?_inApp(texts, link)]),
        ]
      : [
          _words('\u2066$link\u2069', isQuiet: true),
          _words(
            _linkName == null || _linkName!.isEmpty
                ? texts.startLinkUnknown(_service)
                : texts.startLinkTo(foreignName(_linkName!.value)),
          ),
          _words(texts.servicesReads, isQuiet: true),
          _buttons([
            AppButton(
              label: texts.roomJoin,
              kind: AppButtonKind.primary,
              onPressed: () => unawaited(
                _begin(
                  ({required again}) => _starts.join(
                    _login!.id,
                    link,
                    name: _linkName,
                    again: again,
                  ),
                ),
              ),
            ),
          ]),
        ];

  Widget? _inApp(AppLocalizations texts, String link) =>
      switch (webLink(link)) {
        null => null,
        final address => AppButton(
          label: texts.startOpenApp(_service),
          onPressed: () => unawaited(_openApp(address)),
        ),
      };

  List<Widget> _group(AppLocalizations texts, GroupTask task) {
    final needs = _needs;
    final name = _name.text.trim();
    final isShort = task.people.length < needs.minPeople;
    return [
      if (needs.name != GroupName.none) ...[
        AppTextField(
          label: texts.groupName,
          controller: _name,
          autofocus: true,
          capitalization: TextCapitalization.sentences,
          action: TextInputAction.done,
          error: name.isNotEmpty && !fitsGroupName(needs, name)
              ? texts.startGroupLong(_service)
              : _isChecked && !fitsGroupName(needs, name)
              ? texts.groupNameMissing
              : null,
          onSubmitted: (_) => _make(task),
        ),
        const SizedBox(height: 12),
      ],
      _words(texts.personNames(task.people.values), isQuiet: true),
      _words(texts.servicesReads, isQuiet: true),
      if (isShort) _live(texts.startGroupMin(needs.minPeople)),
      _buttons([
        AppButton(
          label: texts.groupCreate,
          kind: AppButtonKind.primary,
          onPressed: isShort ? null : () => _make(task),
        ),
      ]),
    ];
  }

  List<Widget> _unsure(AppLocalizations texts) => [
    _live(
      widget.task is GroupTask
          ? texts.startUnsureGroup(_service)
          : texts.startUnsure,
    ),
    _buttons([
      AppButton(
        label: texts.startAnyway,
        kind: AppButtonKind.quiet,
        onPressed: () => unawaited(_last!(again: true)),
      ),
      AppButton(
        label: texts.startLook,
        kind: AppButtonKind.primary,
        onPressed: () => unawaited(_last!()),
      ),
    ]),
  ];

  List<Widget> _missed(AppLocalizations texts) {
    final people = switch (widget.task) {
      GroupTask(:final people) => people,
      _ => const <String, Person>{},
    };
    return [
      _live(texts.startGroupMissing(_service)),
      for (final id in _missing)
        if (people[id] case final person?)
          AppPersonRow(
            avatar: PersonAvatar(person, chatId: null, size: 32),
            title: texts.personName(person),
            text: texts.personAddress(person),
            isWhole: true,
          ),
      if (_chat case final chat?)
        _buttons([
          AppButton(
            label: texts.groupReadyOpen,
            kind: AppButtonKind.primary,
            onPressed: () => _show(chat),
          ),
        ])
      else ...[
        _words(texts.startLater(_service)),
        _buttons([_close(texts)]),
      ],
    ];
  }

  List<Widget> _failed(AppLocalizations texts) {
    final failure = _failure;
    final link = switch (widget.task) {
      WishTask(:final wish) when wish.kind == StartKind.link => wish.text,
      _ => null,
    };
    final reason = failure?.reason;
    final isOut = reason == FailReason.notSignedIn;
    final canRetry =
        _last != null &&
        (_problem != null
            ? _problem != ContactProblem.notConfirmed
            : reason != null &&
                  (reason == FailReason.noAnswer ||
                      reason == FailReason.busy ||
                      reason == FailReason.unreachable ||
                      reason == FailReason.lost));
    return [
      _warning(
        _problem != null
            ? texts.contactProblem(_problem!)
            : texts.startProblem(failure!.reason, _service),
      ),
      if (failure?.text case final words?
          when !words.isEmpty && saysMore(failure!.reason))
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: AppFact(
            label: texts.serviceServerSays,
            value: '\u2068${BridgeText(words.value, max: 300).value}\u2069',
          ),
        ),
      _buttons([
        if (_problem != null || isOut)
          AppButton(
            label: texts.startToService,
            onPressed: () => unawaited(openService(context, _place.service)),
          ),
        if (link != null &&
            (reason == FailReason.notSupported ||
                reason == FailReason.finishInApp))
          ?_inApp(texts, link),
        if (canRetry || isOut)
          AppButton(
            label: texts.tryAgain,
            kind: AppButtonKind.primary,
            onPressed: () => unawaited(isOut ? _open() : _last!()),
          ),
      ]),
    ];
  }
}
