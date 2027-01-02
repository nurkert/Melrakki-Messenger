// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart'
    show tellingAddress, ViewedMail, viewMail, WebPictures;
import 'package:app_ui/app_ui.dart' show AppDurations;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/address_book.dart';
import '../chats/chat_actions.dart' show chatToastProvider;
import '../chats/session_providers.dart';
import 'begun_text.dart';
import 'mail_texts.dart' show readableAddress;

/// The mail of the user. Null where there is none, such as on a device at work.
/// Exists only in the container of an open vault, as the account for chats.
final mailDeskProvider = Provider<MailDesk?>((_) => null);

/// Loads pictures that a mail names, after a press.
final loadMailPictureProvider = Provider<Future<Uint8List> Function(Uri)>((_) {
  final pictures = WebPictures();
  return pictures.load;
});

/// What the desk shows now. Each change makes another one.
@immutable
final class MailNow {
  const MailNow({
    this.accounts = const [],
    this.talks = const [],
    this.hasMore = false,
  });

  final List<OwnMailAccount> accounts;
  final List<MailTalk> talks;
  final bool hasMore;
}

final mailNowProvider = NotifierProvider<MailNowNotifier, MailNow>(
  MailNowNotifier.new,
);

final class MailNowNotifier extends Notifier<MailNow> {
  @override
  MailNow build() {
    final desk = ref.watch(mailDeskProvider);
    if (desk == null) return const MailNow();
    MailNow read() => MailNow(
      accounts: desk.accounts,
      talks: desk.talks,
      hasMore: desk.hasMoreTalks,
    );
    final updates = desk.updates.listen((_) => state = read());
    ref.onDispose(updates.cancel);
    return read();
  }
}

/// A text for a mail goes with the account that would send it: nothing leads to
/// it any more, and it may not lie in the vault for ever. Watched by the home
/// screen.
final mailDraftsGoProvider = Provider<void>((ref) {
  // Without a desk nobody knows which accounts there are.
  if (ref.watch(mailDeskProvider) == null) return;
  ref.watch(
    mailNowProvider.select(
      (now) => now.accounts.map((one) => one.id).join(' '),
    ),
  );
  final accounts = ref.read(mailNowProvider).accounts;
  final store = ref.read(localStoreProvider);
  for (final name in [
    ...store.namesWith(mailDraftName(MailTalk.idPrefix)),
    // With the words of somebody else, out of a mail of that account.
    ...store.namesWith(forwardDrafts),
  ]) {
    if (!accounts.any((one) => mailDraftsOf(one.id).any(name.startsWith))) {
      store[name] = null;
    }
  }
});

/// The conversations by mail for the list, the newest first. Mail belongs to the
/// vault and not to the account for chats, and is shown once that is there.
final mailTalksProvider = Provider<List<MailTalk>>((ref) {
  final talks = ref.watch(mailNowProvider.select((now) => now.talks));
  final book = ref.watch(bookedPeopleProvider.select((people) => people.book));
  return book.isEmpty ? talks : [for (final talk in talks) talk.inBook(book)];
});

/// The conversations by mail whose name, address or newest subject fits to the
/// search above the list. Only those that the list has loaded.
final shownMailProvider = Provider<List<MailTalk>>((ref) {
  final text = ref.watch(chatSearchProvider);
  final query = SearchQuery(text);
  final words = SearchText.fold(text)
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (words.isEmpty) return const [];
  return [
    for (final talk in ref.watch(mailTalksProvider))
      if (!ref.watch(linesOfMailProvider).containsKey(talk.id))
        if ('${talk.entry?.name ?? ''} ${talk.name ?? ''} ${readableAddress(talk.address)} '
                '${talk.addresses.take(20).join(' ')} ${talk.address} '
                '${talk.newest.subject}'
            case final said
            when words.every(SearchText.fold(said).contains) ||
                query.matches(said))
          talk,
  ];
});

/// What tells the conversations by mail apart that have the name of another one,
/// by their IDs, see [tellingAddress]. It stands below the name.
final mailNamesakesProvider = Provider<Map<String, String>>((ref) {
  final byName = <String, List<MailTalk>>{};
  for (final talk in ref.watch(mailTalksProvider)) {
    if (talk.shownName case final name? when talk.address.isNotEmpty) {
      (byName[SearchText.fold(name)] ??= []).add(talk);
    }
  }
  return {
    for (final talks in byName.values)
      if (talks.length > 1)
        for (final talk in talks)
          talk.id: tellingAddress(talk.address, [
            for (final other in talks)
              if (other != talk) other.address,
          ]),
  };
});

/// [rows] of the list with [talks] between them, by when something happened
/// last. One of which no time is known stays behind the one before it.
List<Object> mixMail(
  List<Object> rows,
  List<MailTalk> talks,
  DateTime? Function(Object row) timeOf,
) {
  final all = <Object>[];
  var next = 0;
  for (final row in rows) {
    if (timeOf(row) case final time?) {
      while (next < talks.length && talks[next].newest.time.isAfter(time)) {
        all.add(talks[next++]);
      }
    }
    all.add(row);
  }
  return all..addAll(talks.skip(next));
}

/// What was just done with mails, and the way back.
@immutable
final class MailToast {
  MailToast.moved(this.shelf, MailStep step)
    : failure = null,
      joined = null,
      unsubscribed = null,
      step = null,
      order = null,
      count = step.count,
      undo = step.takeBack,
      isOwnName = null;
  const MailToast.failed(MailFailure this.failure)
    : shelf = null,
      joined = null,
      unsubscribed = null,
      step = null,
      order = null,
      count = 0,
      undo = null,
      isOwnName = null;

  /// [joined] is the conversation that is one now.
  const MailToast.joined(MailTalk this.joined, this.undo)
    : shelf = null,
      failure = null,
      unsubscribed = null,
      step = null,
      order = null,
      count = 1,
      isOwnName = null;

  /// [joined] has another name now, one of the user or that of the mails again.
  const MailToast.renamed(
    MailTalk this.joined,
    this.undo, {
    required this.isOwnName,
  }) : shelf = null,
       failure = null,
       unsubscribed = null,
       step = null,
       order = null,
       count = 0;

  /// [joined] is the one that was.
  const MailToast.separated(MailTalk this.joined, this.undo)
    : shelf = null,
      failure = null,
      unsubscribed = null,
      step = null,
      order = null,
      count = 0,
      isOwnName = null;

  /// With [step] a mail for it waits to go out.
  MailToast.unsubscribed(MailTalk this.unsubscribed, this.step)
    : shelf = null,
      failure = null,
      joined = null,
      order = null,
      count = 0,
      undo = step?.takeBack,
      isOwnName = null;

  /// Something was done with the cards for orders, in the words of [order].
  const MailToast.order(
    String Function(AppLocalizations texts) this.order,
    this.undo,
  ) : shelf = null,
      failure = null,
      joined = null,
      unsubscribed = null,
      step = null,
      count = 0,
      isOwnName = null;

  final MailShelf? shelf;
  final String Function(AppLocalizations texts)? order;

  /// So many mails were moved. Of [joined] whether they are one now.
  final int count;
  final MailTalk? joined;
  final Future<void> Function()? undo;
  final MailFailure? failure;
  final MailTalk? unsubscribed;
  final MailStep? step;

  /// Null if the name has not changed.
  final bool? isOwnName;
}

/// In which order things were begun of which a toast tells.
///
/// A server can answer the older one later. What was begun last is what somebody
/// may want to take back now, so its toast stays.
final class ToastTurns {
  var _last = 0;
  var _said = 0;

  int begin() => ++_last;

  /// A toast is shown about what began with [turn], or about now.
  void said(int? turn) => _said = turn ?? begin();

  /// Whether nothing that began after [turn] has been said yet.
  bool isNewest(int turn) => turn >= _said;
}

final toastTurnsProvider = Provider((_) => ToastTurns());

final mailToastProvider = NotifierProvider<MailToasts, MailToast?>(
  MailToasts.new,
);

final class MailToasts extends Notifier<MailToast?> {
  Timer? _timer;

  @override
  MailToast? build() {
    ref.onDispose(() => _timer?.cancel());
    return null;
  }

  void _show(MailToast toast, {int? turn}) {
    ref.read(toastTurnsProvider).said(turn);
    _timer?.cancel();
    state = toast;
    _timer = Timer(AppDurations.undo, close);
  }

  void close() {
    if (ref.mounted) state = null;
  }

  void failed(MailFailure failure) => _show(MailToast.failed(failure));

  void moved(MailShelf shelf, MailStep step) =>
      _show(MailToast.moved(shelf, step));

  /// After [joinAll], with the way back.
  void joined(MailTalk talk, Future<void> Function() back) =>
      _show(MailToast.joined(talk, back));

  void unsubscribed(MailTalk talk, MailStep? step) =>
      _show(MailToast.unsubscribed(talk, step));

  /// Does something with the cards for orders, and says it with [said].
  Future<void> order(
    Future<OrderUndo> Function(OrderDesk orders) work,
    String Function(AppLocalizations texts) said,
  ) async {
    final desk = ref.read(mailDeskProvider);
    if (desk == null) return;
    try {
      final back = await work(desk.orders);
      if (ref.mounted) orderDone(said, back);
    } on MailException catch (e) {
      if (ref.mounted) failed(e.failure);
    }
  }

  void orderDone(
    String Function(AppLocalizations texts) said,
    OrderUndo back,
  ) => _show(MailToast.order(said, back));

  /// Puts away one mail or the whole conversation. What was open closes with
  /// its last mail.
  Future<void> putAway(MailTalk talk, MailShelf shelf, {String? mailId}) async {
    final desk = ref.read(mailDeskProvider);
    if (desk == null) return;
    final turn = ref.read(toastTurnsProvider).begin();
    OpenMailTalk? open;
    try {
      open = await desk.openTalk(talk.id);
      final step = await open.putAway(shelf, mailId: mailId);
      if (!ref.mounted) return;
      if (mailId == null && ref.read(openChatProvider) == talk.id) {
        ref.read(openChatProvider.notifier).open(null);
      }
      _movedLate(shelf, step, turn);
    } on MailException catch (e) {
      if (ref.mounted) failed(e.failure);
    } finally {
      await open?.close();
    }
  }

  /// The same with several at once, and one way back for all. If one of them
  /// fails, the others stay where they went.
  Future<void> putAllAway(List<MailTalk> talks, MailShelf shelf) async {
    final turn = ref.read(toastTurnsProvider).begin();
    final steps = <MailStep>[];
    MailFailure? failure;
    for (final talk in talks) {
      OpenMailTalk? open;
      try {
        open = await ref.read(mailDeskProvider)?.openTalk(talk.id);
        if (open == null) return;
        steps.add(await open.putAway(shelf));
        if (!ref.mounted) return;
        if (ref.read(openChatProvider) == talk.id) {
          ref.read(openChatProvider.notifier).open(null);
        }
      } on MailException catch (e) {
        failure = e.failure;
      } finally {
        await open?.close();
      }
    }
    if (!ref.mounted) return;
    if (steps.isEmpty) {
      if (failure != null) failed(failure);
      return;
    }
    _movedLate(shelf, _Steps(steps), turn);
  }

  /// Unless something is said already that began after it.
  void _movedLate(MailShelf shelf, MailStep step, int turn) {
    final isSaid = state != null || ref.read(chatToastProvider) != null;
    if (isSaid && !ref.read(toastTurnsProvider).isNewest(turn)) return;
    _show(MailToast.moved(shelf, step), turn: turn);
  }

  Future<void> markAll(List<MailTalk> talks, {required bool isRead}) async {
    for (final talk in talks) {
      await (isRead ? markRead(talk) : markUnread(talk));
    }
  }

  Future<void> markRead(MailTalk talk) =>
      _mark(talk, (open) => open.markRead());

  /// The newest mail, so that the conversation is found again.
  Future<void> markUnread(MailTalk talk) {
    // First of all: an open one would be read again at once.
    if (ref.read(openChatProvider) == talk.id) {
      ref.read(openChatProvider.notifier).open(null);
    }
    return _mark(talk, (open) => open.markUnread());
  }

  Future<void> _mark(
    MailTalk talk,
    Future<void> Function(OpenMailTalk open) mark,
  ) async {
    OpenMailTalk? open;
    try {
      open = await ref.read(mailDeskProvider)?.openTalk(talk.id);
      if (open != null) await mark(open);
    } on MailException catch (e) {
      if (ref.mounted) failed(e.failure);
    } finally {
      await open?.close();
    }
  }

  /// Makes [others] one with [talk], under the name that stands there now. Says
  /// whether it went well. The list shows then where it is.
  Future<bool> join(MailTalk talk, List<MailTalk> others) {
    final ids = [talk.id, for (final other in others) other.id];
    // Otherwise the newest mail of any of them would name it.
    final name =
        talk.ownName ??
        (others.every((other) => other.name == talk.name) ? null : talk.name);
    return _decide((desk) => desk.joinTalks(ids, name: name), (back, desk) {
      final now =
          desk.talks.where((one) => ids.contains(one.id)).firstOrNull ?? talk;
      _follow(ids, now.id);
      ref.read(foundMailProvider.notifier).show(now.id);
      return MailToast.joined(now, back);
    });
  }

  /// The same for a page that shows the way back itself: without a toast, and
  /// failures are thrown.
  Future<Future<void> Function()> joinAll(
    MailTalk main,
    List<MailTalk> all, {
    String? name,
  }) async {
    final desk = ref.read(mailDeskProvider)!;
    final ids = [for (final one in all) one.id];
    final back = await desk.joinTalks(
      ids,
      name:
          name ??
          main.ownName ??
          (all.every((one) => one.name == main.name) ? null : main.name),
    );
    final withTexts = await _withTexts(back);
    if (ref.mounted) {
      final now = desk.talks.where((one) => ids.contains(one.id)).firstOrNull;
      if (now != null) _follow(ids, now.id);
    }
    return withTexts;
  }

  /// Calls a conversation so, or with null as its mails do. Says whether it went
  /// well.
  Future<bool> rename(MailTalk talk, String? name) =>
      _decide((desk) => desk.renameTalk(talk.id, name), (back, desk) {
        final now =
            desk.talks.where((one) => one.id == talk.id).firstOrNull ?? talk;
        return MailToast.renamed(now, back, isOwnName: name != null);
      });

  /// The number of one of them is that of both now. Who reads it goes along.
  void _follow(List<String> ids, String now) {
    for (final id in ids) {
      if (id != now && ref.read(openChatProvider) == id) {
        ref.read(openChatProvider.notifier).open(now);
      }
    }
  }

  /// Takes back what was joined, or takes one [address] out of it. Says whether
  /// it went well.
  Future<bool> separate(MailTalk talk, {String? address}) => _decide(
    (desk) => desk.separateTalk(talk.id, address: address),
    (back, _) => MailToast.separated(talk, back),
  );

  /// What was written and not sent yet goes to where its mail stands now, and
  /// comes back with [back].
  Future<Future<void> Function()> _withTexts(
    Future<void> Function() back,
  ) async {
    final texts = ref.read(begunTextsProvider);
    await texts.settle(byHand: true);
    return () async {
      await back();
      await texts.settle(byHand: true);
    };
  }

  Future<bool> _decide(
    Future<Future<void> Function()> Function(MailDesk desk) work,
    MailToast Function(Future<void> Function() back, MailDesk desk) toast,
  ) async {
    final desk = ref.read(mailDeskProvider);
    if (desk == null) return false;
    try {
      final back = await _withTexts(await work(desk));
      if (!ref.mounted) return false;
      _show(toast(back, desk));
      return true;
    } on MailException catch (e) {
      if (ref.mounted) failed(e.failure);
      return false;
    }
  }

  Future<void> undo() async {
    final back = state?.undo;
    _timer?.cancel();
    state = null;
    if (back == null) return;
    try {
      await back();
    } on MailException catch (e) {
      if (ref.mounted) failed(e.failure);
    }
  }
}

/// The conversation that the list has to bring into sight and light up once,
/// and how often that was asked for.
final foundMailProvider =
    NotifierProvider<FoundMail, ({String id, int times})?>(FoundMail.new);

final class FoundMail extends Notifier<({String id, int times})?> {
  @override
  ({String id, int times})? build() => null;

  void show(String id) => state = (id: id, times: (state?.times ?? 0) + 1);
}

/// Several steps that are taken back together.
final class _Steps implements MailStep {
  const _Steps(this._all);

  final List<MailStep> _all;

  @override
  int get count => _all.fold(0, (all, step) => all + step.count);

  @override
  DateTime get until =>
      _all.map((step) => step.until).reduce((a, b) => a.isBefore(b) ? a : b);

  @override
  Future<void> takeBack() async {
    for (final step in _all) {
      await step.takeBack();
    }
  }
}

/// Under which name the vault keeps the text that is not sent yet.
String mailDraftName(String talkId) => 'mail_draft:$talkId';

/// With what the names of all such texts of one account begin.
List<String> mailDraftsOf(String accountId) => [
  mailDraftName('${MailTalk.idPrefix}$accountId:'),
  '$forwardDrafts$accountId:',
];

/// With what the names of all mails begin that are passed on, see
/// `forwardSlot`.
final forwardDrafts = mailDraftName('forward:');

/// A mail that was read for the screen, with its bytes.
typedef ReadMailNow = ({Uint8List raw, ViewedMail viewed});

/// Reads mails for the screen.
typedef ReadsMail = Future<ViewedMail> Function(
  Uint8List raw,
  Iterable<String> knownDomains,
);

/// Reads mails in tests, without an isolate.
@visibleForTesting
ReadsMail? otherMailReader;

final readsMailProvider = Provider<ReadsMail>(
  (_) => otherMailReader ?? (raw, known) => viewMail(raw, knownDomains: known),
);

/// The mails of one open conversation or folder that were read already. Two at a time: a
/// fast scroll would start an isolate for each of them.
final class MailsRead {
  MailsRead(this._talk, this._read, this._known);

  final OpenMails _talk;
  final ReadsMail _read;
  final Iterable<String> Function() _known;
  final _all = <String, Future<ReadMailNow>>{};
  final _done = <String, ReadMailNow>{};

  /// Why one could not be read before it was shown. Whoever shows it says that,
  /// without another question to the server.
  final _failed = <String, Object>{};
  final _waiting = <Completer<void>>[];
  var _running = 0;

  /// So many stay in memory. Each can have many megabytes.
  static const _most = 40;

  /// A larger one is read after a press: a phone may be on the road.
  static const byItself = 3 * 1000 * 1000;

  /// As many as can stand on a screen when a conversation is opened.
  static const _first = 8;

  /// What was read already, for whoever draws it now.
  ReadMailNow? ready(String mailId) => _done[mailId];

  /// Those of [mails], the newest first, that are to be seen at once and were
  /// not read yet, although this device has them.
  List<String> awaited(List<MailItem> mails) => [
    for (final mail in mails.take(_first))
      if (mail.preview != null &&
          mail.size <= byItself &&
          !_done.containsKey(mail.id))
        mail.id,
  ];

  /// Reads them, so that they stand there as they are from the first frame on.
  /// Nobody waits long for that.
  Future<void> prepare(List<String> mailIds) async {
    if (mailIds.isEmpty) return;
    final over = Completer<void>();
    final timer = Timer(AppDurations.late, over.complete);
    void done() {
      if (!over.isCompleted) over.complete();
    }

    unawaited(
      Future.wait([
        for (final id in mailIds)
          of(id).then<void>(
            (_) {},
            onError: (Object failure) => _failed[id] = failure,
          ),
      ]).then((_) => done()),
    );
    await over.future;
    timer.cancel();
  }

  Future<ReadMailNow> of(String mailId) {
    if (_failed.remove(mailId) case final failure?) {
      return Future.error(failure);
    }
    final known = _all[mailId];
    final read = _all[mailId] = known ?? _load(mailId);
    if (known == null) {
      if (_all.length > _most) {
        final oldest = _all.keys.first;
        unawaited(_all.remove(oldest));
        _done.remove(oldest);
      }
      // Another try may ask again.
      unawaited(
        read.then(
          (now) {
            if (_all[mailId] == read) _done[mailId] = now;
          },
          onError: (_) {
            if (_all[mailId] == read) unawaited(_all.remove(mailId));
          },
        ),
      );
    }
    return read;
  }

  Future<ReadMailNow> _load(String mailId) async {
    if (_running >= 2) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    _running++;
    try {
      final raw = await _talk.source(mailId);
      return (raw: raw, viewed: await _read(raw, _known()));
    } finally {
      _running--;
      if (_waiting.isNotEmpty) _waiting.removeAt(0).complete();
    }
  }
}
