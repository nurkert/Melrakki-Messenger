// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import '../store/mail_entries.dart';
import '../store/mail_values.dart';
import 'failures.dart';
import 'vault_mail_desk.dart';

/// A mail that moves, and what takes that back once the server has done it.
typedef Move = ({int mail, MoveWork work, MoveWork back});

/// Which folder of an account stands for each [MailShelf], and what has to move
/// so that a mail gets there.
final class Shelves {
  const Shelves(this._folders);

  final List<MailFolder> _folders;

  static final _isJunk = MailFlags(const [MailFlag.junk]);
  static final _isNotJunk = MailFlags(const [MailFlag.notJunk]);

  MailFolder? _inRole(FolderRole role) =>
      _folders.where((folder) => folder.role == role).firstOrNull;

  MailFolder? _of(int id) =>
      _folders.where((folder) => folder.id == id).firstOrNull;

  /// Fails if the account has none for [shelf]. Where an own mail belongs, [own]
  /// says.
  MailFolder target(MailShelf shelf, {FolderRole? own}) =>
      switch (shelf) {
        // Some providers have only a folder with all mails, and to archive means
        // to take a mail out of the inbox.
        MailShelf.archive =>
          _inRole(FolderRole.archive) ?? _inRole(FolderRole.all),
        MailShelf.trash => _inRole(FolderRole.trash),
        MailShelf.spam => _inRole(FolderRole.junk),
        MailShelf.back =>
          (own == null ? null : _inRole(own)) ?? _inRole(FolderRole.inbox),
      } ??
      (throw const MailException(MailFailure.noFolder));

  static const _hidden = {
    FolderRole.trash, FolderRole.junk, FolderRole.drafts, //
  };

  /// These show mails that lie elsewhere, at the providers that have them.
  static const _views = {FolderRole.all, FolderRole.flagged};

  /// Takes a mail of a conversation, which is in [places], to [target].
  List<Move> fromTalk(
    int mail,
    MailShelf shelf,
    MailFolder target,
    List<MailPlace> places,
  ) {
    final all = [
      for (final place in places)
        if (!place.isLeaving &&
            place.folderId != target.id &&
            !_hidden.contains(_of(place.folderId)?.role) &&
            // What was sent stays where it is.
            (shelf != MailShelf.archive ||
                _of(place.folderId)?.role == FolderRole.inbox))
          place,
    ];
    final real = all
        .where((place) => !_views.contains(_of(place.folderId)?.role))
        .toList();
    return _moves(mail, shelf, target, real.isEmpty ? all : real);
  }

  /// Takes a mail out of the folder [from] to [target]. As spam or trash it goes
  /// from everywhere else too, or a conversation would still show it.
  List<Move> fromFolder(
    int mail,
    MailShelf shelf,
    MailFolder from,
    MailFolder target,
    List<MailPlace> places,
  ) {
    final here = [
      for (final place in places)
        if (!place.isLeaving && place.folderId == from.id) place,
    ];
    if (here.isEmpty) return const [];
    if (shelf != MailShelf.spam && shelf != MailShelf.trash ||
        _hidden.contains(from.role)) {
      return _moves(mail, shelf, target, here);
    }
    return fromTalk(mail, shelf, target, places);
  }

  List<Move> _moves(
    int mail,
    MailShelf shelf,
    MailFolder target,
    List<MailPlace> places,
  ) {
    final flags = <int, MailFlags>{}, counts = <int, int>{};
    for (final place in places) {
      counts.update(place.folderId, (n) => n + 1, ifAbsent: () => 1);
      flags[place.folderId] =
          (flags[place.folderId] ?? MailFlags.none) + place.flags;
    }
    return [
      for (final MapEntry(key: from, value: before) in flags.entries)
        _move(
          mail,
          shelf,
          _of(from)?.role,
          from,
          target.id,
          before,
          counts[from]!,
        ),
    ];
  }

  static Move _move(
    int mail,
    MailShelf shelf,
    FolderRole? role,
    int from,
    int to,
    MailFlags before,
    int count,
  ) {
    final add = switch (shelf) {
      MailShelf.spam => _isJunk,
      MailShelf.back when role == FolderRole.junk => _isNotJunk,
      _ => MailFlags.none,
    };
    final remove = switch (shelf) {
      MailShelf.spam => _isNotJunk,
      MailShelf.back => _isJunk,
      _ => MailFlags.none,
    };
    return (
      mail: mail,
      work: MoveWork(from: from, to: to, add: add, remove: remove),
      back: MoveWork(
        from: to,
        to: from,
        add: MailFlags.fromBits(remove.bits & before.bits),
        remove: add - before,
        // Others can have come there from elsewhere.
        most: count,
      ),
    );
  }
}

/// Moves that wait a moment, so that they can be taken back.
final class PutAway implements MailStep {
  PutAway._(
    this._held,
    this._moves,
    this._ids,
    this._mailbox, {
    required this.count,
    required this.until,
  });

  static Future<PutAway> begin(
    VaultMailDesk desk,
    HeldAccount held,
    List<Move> moves, {
    required int count,
  }) async {
    final until = desk.now().add(desk.undo);
    final ids = moves.isEmpty
        ? const <int>[]
        : await held.box.enqueue([
            for (final (:mail, :work, back: _) in moves) (mail, work),
          ], due: until);
    held.line.hurry();
    return PutAway._(
      held,
      moves,
      ids,
      held.mailbox,
      count: count,
      until: until,
    );
  }

  final HeldAccount _held;
  final List<Move> _moves;
  final List<int> _ids;

  /// Where they were begun.
  final String _mailbox;
  var _isTakenBack = false;

  @override
  final int count;

  @override
  final DateTime until;

  /// Works also after the conversation was closed, which is often what follows
  /// when it was put away, and can be tried again if it fails.
  @override
  Future<void> takeBack() => asMailFailure(() async {
    if (_isTakenBack) return;
    _isTakenBack = true;
    try {
      await _held.box.undo([
        for (final (i, id) in _ids.indexed)
          (id: id, mail: _moves[i].mail, back: _moves[i].back),
      ], isByContent: _held.mailbox != _mailbox);
    } on Object {
      _isTakenBack = false;
      rethrow;
    }
    _held.line.hurry();
  });
}
