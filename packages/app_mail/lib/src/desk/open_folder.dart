// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../sender/sender_check.dart';
import '../server/imap.dart' show ImapSession;
import '../store/mail_entries.dart';
import '../store/mail_news.dart';
import '../store/mail_values.dart';
import '../sync/account_line.dart';
import '../talks/conversation_values.dart';
import 'failures.dart';
import 'in_turn.dart';
import 'moves.dart';
import 'vault_mail_desk.dart';

/// The folders of an account in the words of the interface.
abstract final class FolderItems {
  static String folderId(String accountId, int id) => '$accountId:$id';

  static (String accountId, int id)? partsOf(String folderId) {
    final at = folderId.lastIndexOf(':');
    final id = at < 0 ? null : int.tryParse(folderId.substring(at + 1));
    return id == null ? null : (folderId.substring(0, at), id);
  }

  static MailFolderKind? kindOf(FolderRole? role) => switch (role) {
    FolderRole.inbox => null,
    FolderRole.junk => MailFolderKind.spam,
    FolderRole.trash => MailFolderKind.trash,
    FolderRole.archive => MailFolderKind.archive,
    FolderRole.sent => MailFolderKind.sent,
    FolderRole.drafts => MailFolderKind.drafts,
    FolderRole.all => MailFolderKind.all,
    FolderRole.flagged => MailFolderKind.flagged,
    null => MailFolderKind.own,
  };

  /// Null for the inbox, and for what only holds other folders.
  static MailFolderInfo? infoOf(HeldAccount held, MailFolder folder) {
    final kind = kindOf(folder.role);
    if (kind == null || !folder.canOpen) return null;
    final names = _namesIn(folder);
    return MailFolderInfo(
      id: folderId(held.account.id, folder.id),
      accountId: held.account.id,
      kind: kind,
      isChosen: folder.isRoleChosen,
      name: names.last,
      above: names.sublist(0, names.length - 1),
      unread: AccountLine.isCounted(folder.role)
          ? held.line.unreadIn(folder)
          : 0,
    );
  }

  /// The parts of its path that say something. Some servers put every folder
  /// into the inbox.
  static List<String> _namesIn(MailFolder folder) {
    final path = ImapSession.readablePath(folder.path);
    final delimiter = folder.delimiter;
    final parts = delimiter == null || delimiter.isEmpty
        ? [path]
        : path.split(delimiter);
    if (parts.length > 1 && parts.first.toUpperCase() == 'INBOX') {
      parts.removeAt(0);
    }
    final names = [
      for (final part in parts)
        if (cleanName(part, longest: 80) case final name when name.isNotEmpty)
          name,
    ];
    // Only of blanks and signs that nobody sees.
    return names.isEmpty ? [cleanName(folder.path, longest: 80)] : names;
  }

  static List<MailFolderInfo> allOf(
    HeldAccount held,
    List<MailFolder> folders,
  ) {
    String inOrder(MailFolderInfo one) =>
        [...one.above, one.name].join('\u0000').toLowerCase();
    return [for (final folder in folders) ?infoOf(held, folder)]..sort((a, b) {
      final kinds = a.kind.index.compareTo(b.kind.index);
      return kinds != 0 ? kinds : inOrder(a).compareTo(inOrder(b));
    });
  }
}

/// A folder on the screen. It reads itself again with every change.
final class OpenFolder implements OpenMailFolder {
  OpenFolder(this._desk, this._held, this._id, this._onClose);

  final VaultMailDesk _desk;
  final HeldAccount _held;
  final int _id;
  final void Function(OpenFolder folder) _onClose;
  final _updates = StreamController<void>.broadcast();

  static const _page = 50;
  var _shown = _page;
  var _hasMoreHere = false;
  var _isClosed = false;
  Timer? _soon;
  Map<int, StoredMail> _mails = const {};
  Map<int, List<MailShelf>> _shelves = const {};

  String get accountId => _held.account.id;

  @override
  MailFolderInfo? folder;

  @override
  List<MailItem> mails = const [];

  @override
  bool hasOlder = false;

  @override
  bool isReading = false;

  @override
  MailFailure? problem;

  @override
  Stream<void> get updates => _updates.stream;

  void hear(MailChange change) {
    if (change.accountId != accountId || _isClosed) return;
    if (!change.folders.contains(_id) &&
        !change.hasNewFolders &&
        !change.mails.any(_mails.containsKey)) {
      return;
    }
    _soon ??= Timer(const Duration(milliseconds: 50), () {
      _soon = null;
      unawaited(_loadAndTell());
    });
  }

  /// Reads all of it again, such as with other addresses of the user.
  Future<void> reload() => _isClosed ? Future.value() : _loadAndTell();

  Future<void> _loadAndTell() async {
    try {
      await load();
    } on AccountException {
      // The vault closes, or the account goes.
      return;
    }
    _tell();
  }

  void _tell() {
    if (!_updates.isClosed) _updates.add(null);
  }

  late final load = InTurn(_loadOnce);

  Future<void> _loadOnce() async {
    final box = _held.box;
    final folders = await box.folders();
    final now = folders.where((folder) => folder.id == _id).firstOrNull;
    final info = now == null ? null : FolderItems.infoOf(_held, now);
    final found = <({StoredMail mail, MailFlags flags})>[];
    final lines = <int, MailFound>{};
    MailCursor? after;
    var hasMore = info != null;
    final query = _query;
    if (query != null) {
      final hits = await _desk.search.findInFolder(
        _held,
        _id,
        query,
        limit: _shown,
      );
      for (final MapEntry(key: mail, value: (flags, line))
          in hits.mails.entries) {
        found.add((mail: mail, flags: flags));
        lines[mail.id] = line;
      }
      hasMore = hits.hasMore;
    }
    while (query == null && hasMore && found.length < _shown) {
      final page = await box.page(
        _id,
        after: after,
        limit: (_shown - found.length).clamp(1, 200),
      );
      found.addAll(page.mails);
      after = page.next;
      hasMore = after != null;
    }
    final kind = info?.kind;
    final isSpam = kind == MailFolderKind.spam;
    final items = await _held.items.items(
      [
        for (final (:mail, :flags) in found)
          FiledMail(
            mail: mail,
            flags: flags,
            conversationId: 0,
            laneId: 0,
            isOwn: _isOwn(mail, kind),
            copies: const [],
          ),
      ],
      sends: const {},
      isSpam: isSpam,
    );
    final inbox = folders
        .where((folder) => folder.role == FolderRole.inbox)
        .firstOrNull;
    final shelves = <int, List<MailShelf>>{};
    for (final (:mail, flags: _) in found) {
      // Only there a mail can be in the inbox as well.
      final isInInbox =
          kind != MailFolderKind.spam &&
          kind != MailFolderKind.trash &&
          (await box.placesOf(mail.id))
              .any((place) => place.folderId == inbox?.id && !place.isLeaving);
      shelves[mail.id] = _shelvesOf(
        kind,
        isOwn: mail.wasSent,
        isInInbox: isInInbox,
      );
    }
    folder = info;
    mails = List.unmodifiable(items);
    _mails = {for (final (:mail, flags: _) in found) mail.id: mail};
    _shelves = shelves;
    _found = lines;
    _hasMoreHere = hasMore;
    // Nobody asked the server by looking for something here.
    hasOlder =
        info != null && (hasMore || query == null && _held.line.hasOlder(_id));
  }

  SearchQuery? _query;
  Map<int, MailFound> _found = const {};

  @override
  Future<void> find(SearchQuery? query) => _guard(() async {
    _query = query == null || query.isTooShort ? null : query;
    _shown = _page;
    await load();
    _tell();
  });

  @override
  MailFound? foundIn(String mailId) => _found[int.tryParse(mailId)];

  /// In spam anybody can say that it is from the user.
  bool _isOwn(StoredMail mail, MailFolderKind? kind) =>
      mail.wasSent ||
      (kind == MailFolderKind.sent || kind == MailFolderKind.drafts) &&
          mail.from != null &&
          _held.box.checks.isOfUser(mail.from!.address);

  static List<MailShelf> _shelvesOf(
    MailFolderKind? kind, {
    required bool isOwn,
    required bool isInInbox,
  }) => switch (kind) {
    null => const [],
    MailFolderKind.spam => const [MailShelf.back, MailShelf.trash],
    MailFolderKind.trash => const [MailShelf.back],
    MailFolderKind.sent || MailFolderKind.drafts => const [MailShelf.trash],
    _ => [
      if (!isOwn && !isInInbox) MailShelf.back,
      if (!isOwn) MailShelf.spam,
      MailShelf.trash,
    ],
  };

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() {
    if (_isClosed) throw const MailException(MailFailure.closed);
    return work();
  }, isClosed: () => _isClosed);

  @override
  Future<void> read() async {
    if (isReading || _isClosed) return;
    isReading = true;
    problem = null;
    _tell();
    try {
      await _guard(() => _held.line.readFolder(_id, fewest: _shown));
    } on MailException catch (error) {
      problem = error.failure;
    }
    // First what has come, or the folder would seem empty for a moment.
    if (!_isClosed) await _loadAndTell();
    isReading = false;
    _tell();
  }

  @override
  Future<void> loadOlder() => _guard(() async {
    if (!hasOlder) return;
    final before = mails.length;
    _shown += _page;
    if (_hasMoreHere) {
      await load();
      return _tell();
    }
    // Not for ever: the next call goes on.
    for (var i = 0; i < 5; i++) {
      final isMore = await _held.line.loadOlderIn(_id);
      await load();
      if (!isMore || mails.length > before) break;
    }
    _tell();
  });

  StoredMail _mail(String mailId) =>
      _mails[int.tryParse(mailId)] ??
      (throw const MailException(MailFailure.gone));

  @override
  Future<Uint8List> source(String mailId) => _guard(() async {
    final id = _mail(mailId).id;
    final bytes = await _held.line.source(id);
    // Of a mail in spam nobody is asked, see `SenderCheck`.
    unawaited(_held.look(id, CheckOccasion.opening));
    return bytes;
  });

  @override
  Future<void> checkSender(String mailId) =>
      _guard(() => _held.look(_mail(mailId).id, CheckOccasion.request));

  @override
  Future<void> mark(String mailId, {required bool isRead}) => _guard(() async {
    final id = _mail(mailId).id;
    if ((await _held.box.placesOf(id)).isEmpty) return;
    await _held.box.enqueue([
      (
        id,
        isRead
            ? const FlagWork(add: MailFlags.seen)
            : const FlagWork(remove: MailFlags.seen),
      ),
    ]);
    _held.line.hurry();
    await load();
    _tell();
  });

  @override
  List<MailShelf> shelvesFor(String mailId) =>
      _shelves[int.tryParse(mailId)] ?? const [];

  @override
  Future<MailStep> move(String mailId, MailShelf shelf) => _guard(() async {
    final mail = _mail(mailId);
    if (!shelvesFor(mailId).contains(shelf)) {
      throw const MailException(MailFailure.refused);
    }
    final folders = await _held.box.folders();
    final from =
        folders.where((folder) => folder.id == _id).firstOrNull ??
        (throw const MailException(MailFailure.noFolder));
    final places = await _held.box.placesOf(mail.id);
    final shelves = Shelves(folders);
    final moves = shelves.fromFolder(
      mail.id,
      shelf,
      from,
      shelves.target(
        shelf,
        own: from.role == FolderRole.junk
            ? null
            : places.any((place) => place.flags.has(MailFlag.draft))
            ? FolderRole.drafts
            : mail.wasSent
            ? FolderRole.sent
            : null,
      ),
      places,
    );
    final step = await PutAway.begin(
      _desk,
      _held,
      moves,
      count: moves.isEmpty ? 0 : 1,
    );
    await load();
    _tell();
    return step;
  });

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _soon?.cancel();
    _onClose(this);
    await _updates.close();
  }
}
