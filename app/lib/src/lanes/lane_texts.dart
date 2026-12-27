// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/chat_texts.dart';
import '../shared/clock.dart';
import 'lanes_controller.dart';

/// Lanes in words. A thread has no name of its own, so it is called after a
/// message, see [LanesView.nameOf]. That is what somebody else wrote: it is cut,
/// cleaned like a name, and never stands alone where it could pass for a word
/// of the app.
extension LaneTexts on AppLocalizations {
  static const _short = 24;
  static const _long = 80;

  /// The words of the message without marks around them. Null if there are none.
  String? _words(Message? named, int longest) {
    if (named == null) return null;
    final words = cleanName(content(named.content), longest: longest);
    return words.isEmpty ? null : words;
  }

  /// For a tab: a few words.
  String laneName(LanesView lanes, String? threadId) => threadId == null
      ? laneMain
      : _words(lanes.nameOf(threadId), _short) ?? laneThread;

  /// The first letter of the name, if it begins with one.
  String? laneLetter(LanesView lanes, String threadId) {
    final name = _words(lanes.nameOf(threadId), _short);
    if (name == null) return null;
    final first = String.fromCharCode(name.runes.first);
    return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(first)
        ? first.toUpperCase()
        : null;
  }

  /// The thread inside a sentence, or alone where it has to say that it is one.
  /// If another one begins with the same words, who began it and when is said
  /// as well.
  String laneTitle(BuildContext context, LanesView lanes, String? threadId) {
    if (threadId == null) return laneMain;
    final named = lanes.nameOf(threadId);
    final words = _words(named, _long);
    if (named != null && lanes.hasTwin(threadId)) {
      return laneTwin(
        words == null ? laneThread : laneNamed('\u2068$words\u2069'),
        sender(named),
        moment(context, named.time, clockTime()),
      );
    }
    return words == null ? laneThread : laneNamed('\u2068$words\u2069');
  }

  /// All that a tab says.
  String laneSpoken(BuildContext context, LanesView lanes, LaneTab tab) => [
    laneTitle(context, lanes, tab.threadId),
    if (!tab.isShown) laneHidden,
    ...laneNews([tab]),
  ].join(', ');

  /// What waits in these.
  List<String> laneNews(List<LaneTab> tabs) => [
    if (tabs.fold(0, (sum, tab) => sum + tab.unread) case final count
        when count > 0)
      unread(count),
    ...laneSigns(tabs),
  ];

  List<String> laneSigns(List<LaneTab> tabs) => [
    if (tabs.any((tab) => tab.mention != null)) laneMentionsYou,
    if (tabs.any((tab) => tab.refused != null)) laneHasRefused,
  ];

  /// What can be seen while something is hidden.
  String shownTitle(BuildContext context, LanesView lanes) =>
      switch (lanes.single) {
        null => _hidden(lanes),
        LaneTab(threadId: null) => laneOnlyMain,
        LaneTab(:final threadId?) => switch (_words(
          lanes.nameOf(threadId),
          _long,
        )) {
          null => laneOnlyThis,
          final words => laneOnlyNamed('\u2068$words\u2069'),
        },
      };

  /// The rest of it: what is new there first, because the end can be cut.
  String? hiddenDetail(LanesView lanes) {
    final parts = [
      ?hiddenNews(lanes),
      if (lanes.single != null) _hidden(lanes),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// What waits in the hidden lanes, or null.
  String? hiddenNews(LanesView lanes) {
    final parts = [
      if (lanes.unreadHidden case final count when count > 0) laneUnread(count),
      ...laneSigns([...lanes.hidden]),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  String _hidden(LanesView lanes) {
    final threads = lanes.hidden.where((tab) => tab.threadId != null).length;
    final hasMain = lanes.hidden.any((tab) => tab.threadId == null);
    return !hasMain
        ? laneHiddenThreads(threads)
        : threads == 0
        ? laneHiddenMain
        : laneHiddenBoth(threads);
  }

  /// What stands in the empty field. Without tabs there is only one place.
  String fieldLabel(LanesView lanes) => switch (lanes.selected) {
    null => messageField,
    LaneTab(threadId: null) => laneMainField,
    LaneTab(:final threadId?) => switch (_words(
      lanes.nameOf(threadId),
      _short,
    )) {
      null => threadField,
      final words => threadFieldNamed('\u2068$words\u2069'),
    },
  };

  String sendLabel(LanesView lanes) => switch (lanes.selected) {
    null => send,
    LaneTab(threadId: null) => laneMainSend,
    LaneTab() => threadSend,
  };

  /// Above a message of a thread.
  String threadLine(LanesView lanes, String threadId) =>
      switch (_words(lanes.nameOf(threadId), _short)) {
        null => threadCaption,
        final words => laneNamed('\u2068$words\u2069'),
      };

  /// Where something goes that is shown once more before it is sent.
  String goesTo(
    BuildContext context,
    String chatName,
    LanesView lanes,
    String? threadId,
  ) => threadId == null && lanes.tabs.isEmpty
      ? sendTo(chatName)
      : sendToThread(chatName, laneTitle(context, lanes, threadId));
}
