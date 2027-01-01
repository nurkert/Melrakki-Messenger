// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart'
    show realName, SenderKind, senderKind, senderLane, tellingAddress;
import 'package:app_streams/app_streams.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';

/// The addresses from which a company writes, as lanes beside its mails. Worked
/// out once for each change of them, never while they scroll.
final class MailLanes {
  MailLanes({required int places}) : _lanes = SenderLanes(places: places);

  final SenderLanes _lanes;
  SenderLanesState _now = SenderLanesState.empty;
  SenderLanesState get now => _now;

  List<MailItem> _mails = const [];
  bool _hasOlder = false;

  /// Those that are shown, the newest first.
  List<MailItem> get shown => _shown;
  List<MailItem> _shown = const [];

  /// The columns beside the mails. They push them aside, so they come and go only
  /// while somebody looks at the newest one, see `LaneRoom`.
  List<int> get columns => _columns ?? const [];
  List<int>? _columns;

  /// Whether other columns are wanted than there are.
  bool get wantsRoom => !listEquals(_columns, _now.columns);
  void takeRoom() => _columns = _now.columns;

  /// The address as a lane has it, for each that was asked for.
  final _of = <String, String?>{};
  String? _laneOf(String address) => _of[address] ??= senderLane(address);

  /// The addresses that are one here. Whoever else writes, such as the people of
  /// a list, has no lane.
  Set<String> _members = const {};

  /// How the senders of each address call themselves.
  Map<String, String> _claimed = const {};

  void follow(MailTalk? talk, List<MailItem> mails, {required bool hasOlder}) {
    // While it is open nobody goes: an address can be missing for a moment, as
    // while mails are filed anew. One without any mail has no lane anyway.
    if (talk != null && talk.kind == ConversationKind.person) {
      _members = {
        ..._members,
        for (final address in talk.addresses) ?_laneOf(address),
      };
    }
    _mails = mails;
    _hasOlder = hasOlder;
    _claimed = _members.length < 2 ? const {} : _namesIn(mails);
    _update(_now.filter);
    _columns ??= _now.columns;
  }

  void show(LaneFilter filter) {
    _update(filter);
    takeRoom();
  }

  void _update(LaneFilter filter) {
    final senders = _members.length < 2 ? const <String, String>{} : _senders();
    _now = _lanes.next(
      [
        for (final mail in _mails)
          (id: mail.id, sender: senders[mail.id], isUnread: mail.isUnread),
      ],
      filter,
      hasOlder: _hasOlder,
    );
    if (_now.filter.isAll) {
      _shown = _mails;
    } else {
      final ids = _now.ids.toSet();
      _shown = [
        for (final mail in _mails)
          if (ids.contains(mail.id)) mail,
      ];
    }
  }

  String? _from(MailContact? from) => switch (from) {
    null => null,
    MailContact(:final address) => switch (_laneOf(address)) {
      final lane? when _members.contains(lane) => lane,
      _ => null,
    },
  };

  /// A mail of the user belongs to the address that it answers, which can be
  /// another one than it went to.
  Map<String, String> _senders() {
    final senders = <String, String>{};
    final inTopic = <String, String>{};
    for (final mail in _mails.reversed) {
      final sender = mail.isOwn
          ? inTopic[mail.laneId] ?? mail.to.map(_from).nonNulls.firstOrNull
          : _from(mail.from);
      if (sender == null) continue;
      senders[mail.id] = sender;
      if (!mail.isOwn) inTopic[mail.laneId] = sender;
    }
    return senders;
  }

  /// The newest name counts, and one that nobody can confirm only without any
  /// other.
  Map<String, String> _namesIn(List<MailItem> mails) {
    final names = <String, String>{}, doubtful = <String, String>{};
    for (final mail in mails) {
      final from = mail.from;
      if (mail.isOwn || from == null) continue;
      final lane = _from(from);
      if (lane == null || names.containsKey(lane)) continue;
      final name = realName(from.name);
      if (name == null || cleanName(name).isEmpty) continue;
      switch (mail.mark) {
        case SenderMark.none || SenderMark.notChecked:
          names[lane] = name;
        case SenderMark.notConfirmed:
          doubtful[lane] ??= name;
        case SenderMark.isFalse:
      }
    }
    return {...doubtful, ...names};
  }

  SenderTab? tabOf(LaneId? lane) =>
      _now.tabs.where((tab) => tab.lane == lane).firstOrNull;

  /// Whether mails of several addresses stand here, so that each block of them
  /// has to say from where it came.
  bool get hasSeveral => _members.length > 1;

  /// The column beside which a mail stands, for the colour of its address. Null
  /// where its address has none of its own.
  int? columnOf(MailItem mail) {
    final sender = _from(mail.from);
    final tab = tabOf(_now.laneOf(mail.id));
    return tab != null &&
            tab.sender == sender &&
            !tab.isShared &&
            columns.contains(tab.column)
        ? tab.column
        : null;
  }

  /// Whether a mail from [from] stands in a lane that is shown.
  bool showsFrom(MailContact? from) {
    final lane = LaneId(LaneKind.sender, _from(from) ?? '');
    return _now.filter.shows(tabOf(lane) == null ? const LaneId.main() : lane);
  }

  bool isFrom(SenderTab tab, MailContact? from) {
    final lane = LaneId(LaneKind.sender, _from(from) ?? '');
    return tab.lane == (tabOf(lane) == null ? const LaneId.main() : lane);
  }

  /// The one address of a lane, as the store has it, or null if it stands for
  /// several: with and without a relay, or made for each mail.
  String? addressOf(MailTalk talk, SenderTab tab) {
    final all = [
      for (final address in talk.addresses)
        if (_laneOf(address) == tab.sender) address,
    ];
    return all.length == 1 ? all.single : null;
  }

  /// The newest mail in the lane that names a way to get no more of them.
  MailSubscription? subscriptionOf(SenderTab tab) => _mails
      .where((mail) => !mail.isOwn && isFrom(tab, mail.from))
      .firstOrNull
      ?.subscription;

  /// What each lane is called: the name of its sender if no other lane has the
  /// same one, else what the address is for, else what tells the addresses apart.
  Map<String, String> namesIn(AppLocalizations texts) {
    final senders = [for (final tab in _now.tabs) tab.sender];
    String? kind(String sender) => switch (senderKind(sender)) {
      null => null,
      final kind => texts.senderKind(kind),
    };
    Map<String, int> count(Iterable<String?> words) {
      final found = <String, int>{};
      for (final word in words.nonNulls) {
        found.update(SearchText.fold(word), (n) => n + 1, ifAbsent: () => 1);
      }
      return found;
    }

    final names = count(senders.map((sender) => _claimed[sender]));
    final kinds = count(senders.map(kind));
    bool isOnly(Map<String, int> all, String word) =>
        all[SearchText.fold(word)] == 1;
    final hosts = {for (final sender in senders) _hostOf(sender)};
    return {
      for (final sender in senders)
        sender: switch ((_claimed[sender], kind(sender))) {
          (final name?, _) when isOnly(names, name) => cleanName(
            name,
            longest: 32,
          ),
          (_, final kind?) when isOnly(kinds, kind) => kind,
          _ => foreignAddress(_short(sender, senders, hosts)),
        },
    };
  }

  static String _hostOf(String address) =>
      address.substring(address.lastIndexOf('@') + 1).toLowerCase();

  /// A tab has little room. Of several addresses at one domain only the part
  /// before the @ says anything; the whole one stands above the mails and is read
  /// aloud.
  static String _short(String sender, List<String> senders, Set<String> hosts) {
    final telling = tellingAddress(sender, senders);
    final at = telling.lastIndexOf('@');
    return at > 0 && hosts.length == 1 ? telling.substring(0, at) : telling;
  }

  static String foreignAddress(String sender) =>
      cleanName(sender, longest: 320);
}

extension MailLaneTexts on AppLocalizations {
  String senderKind(SenderKind kind) => switch (kind) {
    SenderKind.newsletter => mailKindNewsletter,
    SenderKind.offers => mailKindOffers,
    SenderKind.security => mailKindSecurity,
    SenderKind.account => mailKindAccount,
    SenderKind.billing => mailKindBilling,
    SenderKind.orders => mailKindOrders,
    SenderKind.bookings => mailKindBookings,
    SenderKind.delivery => mailKindDelivery,
    SenderKind.support => mailKindSupport,
    SenderKind.notices => mailKindNotices,
  };

  /// All that a tab says. The address belongs to it, because a name is only what
  /// the sender has chosen.
  String mailLaneSpoken(SenderTab tab, String name) => [
    '\u2068$name\u2069',
    if (name != tab.sender) '\u2068${tab.sender}\u2069',
    if (!tab.isShown) laneHidden,
    if (tab.unread > 0) unread(tab.unread),
  ].join(', ');

  /// What waits in the lanes that are hidden, or null.
  String? mailHiddenNews(SenderLanesState lanes) =>
      switch (lanes.tabs.fold(0, (n, t) => t.isShown ? n : n + t.unread)) {
        0 => null,
        final count => laneUnread(count),
      };
}

final _letter = RegExp(r'[\p{L}\p{N}]', unicode: true);

AppLaneSymbol mailLaneSymbol(String? name) {
  final first = name == null || name.isEmpty
      ? ''
      : String.fromCharCode(name.runes.first);
  return AppLaneSymbol(
    AppIcons.mail,
    letter: _letter.hasMatch(first) ? first.toUpperCase() : null,
  );
}

/// The lines beside the mails. Null without any.
AppLaneLines? mailLaneLines(
  BuildContext context,
  MailLanes lanes,
  Map<String, String> names, {
  required List<MailItem> mails,
  required SenderTab? chosen,
  required AppLaneTabsLink? link,
  required double edge,
  required double top,
  required AppLaneLook look,
  required AppLaneMotion motion,
  required ValueChanged<SenderTab> onFirst,
  required void Function(SenderTab tab, Rect place) onMenu,
  required void Function(SenderTab tab, Offset? place) onChosen,
}) {
  final MailLanes(:now, :columns) = lanes;
  if (columns.isEmpty || now.tabs.isEmpty) return null;
  final texts = AppLocalizations.of(context);
  final start =
      edge +
      (link == null
          ? AppLaneLines.freeStart
          : AppLaneTabs.firstSymbol(context));
  final gap = AppLaneLines.gapOf(context);
  final byLane = {for (final tab in now.tabs) tab.lane: tab};
  final shared = now.tabs.where((tab) => tab.isShared);
  return AppLaneLines(
    columns: columns,
    rowAt: (i) => AppLaneRow(now.graphOf(mails[i].id)),
    start: start,
    gap: gap,
    inset:
        start +
        gap * (columns.length - 1) +
        AppLaneLines.roomOf(context) -
        edge,
    symbolOf: (lane) => lane == null
        ? AppLaneSymbol(AppIcons.mail, letter: '+')
        : mailLaneSymbol(names[byLane[lane]?.sender]),
    isSelected: (lane) =>
        chosen != null &&
        (lane.lane == null ? chosen.isShared : lane.lane == chosen.lane),
    tabOf: {
      for (final tab in now.tabs)
        if (!tab.isShared) tab.lane: tab.sender,
      if (shared.isNotEmpty)
        null: chosen != null && chosen.isShared
            ? chosen.sender
            : AppLaneTabs.restId,
    },
    tabs: link,
    top: top,
    onPin: (lane) {
      if (byLane[lane] case final tab?) onFirst(tab);
    },
    onLine: link != null
        ? null
        : (lane, place) {
            if (byLane[lane] case final tab?) onChosen(tab, place);
          },
    spoken: [
      if (link == null)
        for (final tab in now.tabs)
          if (!tab.isShared && columns.contains(tab.column))
            (
              lane: tab.lane,
              label: texts.mailLaneSpoken(tab, names[tab.sender]!),
              isSelected: tab.lane == chosen?.lane,
              onPressed: () => onChosen(tab, null),
            ),
    ],
    look: look,
    motion: motion,
    onMenu: (lane, place) {
      if (byLane[lane] case final tab?) onMenu(tab, place);
    },
  );
}

/// The lanes that bend on their way to a tab.
int mailBends(MailLanes lanes) => {
  for (final tab in lanes.now.tabs)
    if (tab.column != 0 && tab.isShown) tab.column,
}.length.clamp(0, lanes.columns.where((column) => column != 0).length);

/// One tab for each address. Those that share a place stand behind one button,
/// except for the chosen one.
AppLaneTabs mailLaneTabs(
  BuildContext context,
  MailLanes lanes,
  Map<String, String> names, {
  required Key key,
  required SenderTab? chosen,
  required AppLaneTabsLink link,
  required bool isStill,
  required ValueChanged<SenderTab> onPressed,
  required void Function(SenderTab tab, Rect place) onMenu,
  required void Function(SenderTab? tab, {required bool isHeld}) onLook,
  required void Function(List<SenderTab> tabs, Rect place) onRest,
}) {
  final texts = AppLocalizations.of(context);
  final theme = AppTheme.of(context);
  final tabs = lanes.now.tabs;
  bool isBehind(SenderTab tab) => tab.isShared && tab.lane != chosen?.lane;
  final behind = tabs.where(isBehind).toList();
  final bySender = {for (final tab in tabs) tab.sender: tab};
  final unread = behind.fold(0, (sum, tab) => sum + tab.unread);
  final isHidden = behind.every((tab) => !tab.isShown);
  return AppLaneTabs(
    key: key,
    link: link,
    label: texts.mailLanes,
    isStill: isStill,
    tabs: [
      for (final tab in tabs)
        if (!isBehind(tab))
          AppLaneTab(
            id: tab.sender,
            name: names[tab.sender]!,
            label: texts.mailLaneSpoken(tab, names[tab.sender]!),
            color: theme.laneColor(tab.isShared ? null : tab.column),
            icon: AppIcons.mail,
            letter: mailLaneSymbol(names[tab.sender]).letter,
            count: tab.unread,
            isHidden: !tab.isShown,
          ),
    ],
    selected: chosen?.sender,
    // A finger can still be on a tab that is on its way out.
    onSelected: (id) {
      if (bySender[id] case final tab?) onPressed(tab);
    },
    onMenu: (id, place) {
      if (bySender[id] case final tab?) onMenu(tab, place);
    },
    menuLabel: texts.mailLaneMenu,
    onLook: (id) => onLook(bySender[id], isHeld: false),
    onHold: (id) => onLook(bySender[id], isHeld: true),
    rest: behind.isEmpty
        ? null
        : AppLaneRest(
            text: '+${behind.length}',
            count: unread,
            isHidden: isHidden,
            label: [
              texts.mailLanesMore(behind.length),
              if (isHidden) texts.laneHidden,
              if (unread > 0) texts.unread(unread),
            ].join(', '),
            onPressed: (place) => onRest(behind, place),
          ),
  );
}
