// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';

import 'attachment_event.dart';
import 'chat_abilities.dart';
import 'file_store.dart';
import 'file_transfers.dart';
import 'link_preview_event.dart';
import 'matrix_client.dart';
import 'media_previews.dart';
import 'media_types.dart';
import 'message_index.dart';
import 'quiet.dart';
import 'sticker_event.dart';

final class _OpenedFile implements AttachmentFile {
  _OpenedFile(this._store, this._file, this.kind, this.type);

  final FileStore _store;
  final StoredFile _file;

  @override
  final AttachmentKind kind;
  @override
  final String? type;

  @override
  int get size => _file.size;

  @override
  Future<Uint8List> read(int start, int length) => quietly(
    () async =>
        await _store.read(_file, start, length) ??
        (throw const AccountException.refused(RefusalReason.notFound)),
  );

  @override
  Future<Uint8List> readAll() => read(0, size);
}

/// Whether the server takes one, if the user may write in [room]. In an
/// encrypted chat it does not see what is sent.
bool canSendStickers(Room room) =>
    room.encrypted || room.canSendEvent(EventTypes.Sticker);

/// A message that is ready to go out, under the ID that it has here.
typedef NewMessage = ({String id, Map<String, Object?> content});

final class TimelineAttachments implements ChatAttachments {
  TimelineAttachments(
    this._client,
    this._room,
    this._index,
    this._prepare,
    this._abilities,
  );

  final MatrixClient _client;
  final Room _room;
  final MessageIndex _index;

  /// What a new message says besides its content. Fails if none can be sent.
  final Future<Map<String, Object?>> Function(SendTarget target) _prepare;

  final ChatAbilities Function() _abilities;

  final _watchers =
      <MultiStreamController<AttachmentStatus>, void Function()>{};
  var _isClosed = false;

  FileTransfers get _files => _client.files;

  @override
  bool isWithStrangers = true;

  @override
  bool get loadsByItself => !isWithStrangers && allowsPreviews(_room);

  /// As it was told last.
  bool? _loadedByItself;

  /// Looks once into everything that is stored, and notes the answer: the
  /// message can be out of sight the next time.
  Future<void> lookWhoIsHere() async {
    final me = _client.userID!;
    final created = _room.getState(EventTypes.RoomCreate)?.senderId == me;
    if (created || await _files.store.isWrittenChat(_room.id)) {
      isWithStrangers = false;
    } else if (await _client.store.hasOwnMessage(_room, me)) {
      await _setKnown();
    }
  }

  Future<void> _setKnown() {
    isWithStrangers = false;
    return _files.store.addWrittenChat(_room.id).onError((_, _) {});
  }

  /// The messages have changed, or what the account allows.
  void refresh() {
    if (isWithStrangers &&
        _index.messages.any((m) => m.delivery == Delivery.sent)) {
      unawaited(_setKnown());
    }
    final now = loadsByItself;
    if (now == _loadedByItself) return;
    final isFirst = _loadedByItself == null;
    _loadedByItself = now;
    if (!isFirst) {
      for (final look in [..._watchers.values]) {
        look();
      }
    }
  }

  FileKey _key(String messageId, AttachmentPart part) => (
    chatId: _room.id,
    messageId: _client.nowCalled(
      _index.messageEvent(messageId)?.eventId ?? messageId,
    ),
    part: part,
  );

  AttachmentContent? _content(String messageId, AttachmentPart part) =>
      part == AttachmentPart.linkPicture
      ? _index.previewFrom(messageId)?.preview.picture
      : switch (_index.message(messageId)?.content) {
          final AttachmentContent content => content,
          StickerContent(:final picture) => picture,
          _ => null,
        };

  Future<AttachmentFile?> _find(String messageId, AttachmentPart part) async {
    final content = _content(messageId, part);
    if (content == null) return null;
    final file = await _files.store.find(_key(messageId, part));
    return file == null ? null : _open(file, content, part);
  }

  Future<AttachmentFile?> _open(
    StoredFile file,
    AttachmentContent content,
    AttachmentPart part,
  ) async {
    final start = await _files.store.read(file, 0, headerSize);
    if (start == null) return null;
    // Reading has to work on a full disk as well.
    unawaited(_files.store.markUsed(file).onError((_, _) {}));
    final (:kind, :type) = typeOf(
      start,
      part == AttachmentPart.preview ? AttachmentKind.picture : content.kind,
    );
    return _OpenedFile(_files.store, file, kind, type);
  }

  @override
  Stream<AttachmentStatus> watch(String messageId, AttachmentPart part) =>
      Stream.multi((controller) {
        if (_isClosed) return unawaited(controller.close());
        var isLooking = false;
        var isOld = false;
        Future<void> look() async {
          isOld = true;
          if (isLooking) return;
          isLooking = true;
          while (isOld && !controller.isClosed) {
            isOld = false;
            final key = _key(messageId, part);
            AttachmentFile? file;
            try {
              file = await _find(messageId, part);
            } catch (_) {
              // Closed meanwhile, or the next change brings it.
            }
            if (isOld || controller.isClosed) continue;
            controller.add(
              AttachmentStatus(
                file: file,
                progress: _files.progressOf(key),
                problem: _files.problemOf(key),
              ),
            );
          }
          isLooking = false;
        }

        final changes = _files.changes
            .where((key) => key == _key(messageId, part))
            .listen((_) => look());
        _watchers[controller] = () => unawaited(look());
        controller.onCancel = () {
          _watchers.remove(controller);
          return changes.cancel();
        };
        unawaited(look());
      });

  @override
  Future<void> loadUnasked(String messageId, AttachmentPart part) =>
      quietly(() async {
        final content = _content(messageId, part);
        if (!loadsByItself || content == null || !loadsUnasked(content, part)) {
          return;
        }
        await _load(messageId, part, isAsked: false);
      });

  @override
  Future<AttachmentFile?> load(String messageId, AttachmentPart part) =>
      quietly(() => _load(messageId, part, isAsked: true));

  Future<AttachmentFile?> _load(
    String messageId,
    AttachmentPart part, {
    required bool isAsked,
  }) async {
    if (_isClosed) throw const AccountException(AccountFailure.wrongState);
    final content = _content(messageId, part);
    if (content == null) return null;
    if (await _find(messageId, part) case final file?) return file;
    final file = await _files.load(
      _key(messageId, part),
      _remote(messageId, part),
      isAsked: isAsked,
      mostUnasked: mostUnasked(content, part),
      // One that nobody asked for can have to wait for others first.
      isAllowed: () => loadsByItself,
    );
    return file == null ? null : _open(file, content, part);
  }

  RemotePart? _remote(String messageId, AttachmentPart part) {
    if (part == AttachmentPart.linkPicture) {
      final picture = _index.previewFrom(messageId)?.picture;
      return picture == null ? null : linkPictureOf(picture);
    }
    // Of the message itself, whatever an edit says.
    final event = _index.messageEvent(messageId);
    return event == null ? null : remotePart(event.content, part);
  }

  @override
  void cancelLoading(String messageId, AttachmentPart part) {
    // Sending is taken back with the message.
    if (_index.message(messageId)?.delivery == Delivery.sending) return;
    _files.cancel(_key(messageId, part));
  }

  @override
  Future<void> keepPreview(String messageId, Uint8List bytes) =>
      quietly(() async {
        const part = AttachmentPart.full;
        final content = _content(messageId, part);
        if (_isClosed ||
            content == null ||
            content.kind != AttachmentKind.video ||
            content.hasPreview) {
          return;
        }
        await _files.keepPreview(_key(messageId, part), bytes);
      });

  @override
  Future<int?> uploadLimit() => quietly(_files.uploadLimit);

  @override
  Future<void> send(
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  }) => quietly(() async {
    final waiting = await prepare(files, target);
    try {
      for (final (:id, :content) in [...waiting]) {
        await _client.post(_room, content, id: id);
        waiting.removeAt(0);
      }
    } finally {
      for (final (:id, content: _) in waiting) {
        await _files.forget(_room.id, id).onError((_, _) {});
      }
    }
  });

  /// Stores [files], and returns the messages that are to carry them, with what
  /// could not stay below a file at the end. Fails if one cannot go out, and
  /// then nothing stays stored.
  Future<List<NewMessage>> prepare(
    List<NewAttachment> files,
    SendTarget target,
  ) async {
    if (files.isEmpty) return [];
    final first = await _prepare(target);
    final further = target.replyTo == null
        ? first
        : await _prepare(target.withoutAnswer);
    final ready = <NewMessage>[];
    final apart = <String>[];
    String? now;
    try {
      for (final file in files) {
        final id = now = _client.generateUniqueTransactionId();
        final (:content, :captionApart) = await _store(file, id);
        if (captionApart != null) apart.add(captionApart);
        ready.add((
          id: id,
          content: {...content, ...ready.isEmpty ? first : further},
        ));
      }
    } catch (_) {
      for (final id in {for (final message in ready) message.id, ?now}) {
        await _files.forget(_room.id, id).onError((_, _) {});
      }
      rethrow;
    }
    return [
      ...ready,
      for (final text in apart)
        (
          id: _client.generateUniqueTransactionId(),
          content: {'msgtype': MessageTypes.Text, 'body': text, ...further},
        ),
    ];
  }

  /// It goes out as the files of [send] do.
  Future<void> sendSticker(NewSticker sticker, SendTarget target) =>
      quietly(() async {
        // Of a received one, everything but the picture would go with it.
        if (!sticker.picture.isCleaned) throw _refused;
        final said = await _prepare(target);
        final id = _client.generateUniqueTransactionId();
        var isPosted = false;
        try {
          final stored = await _files.store.add(
            (chatId: _room.id, messageId: id, part: AttachmentPart.full),
            sticker.picture.bytes,
            isUnsent: true,
          );
          final start = await _files.store.read(stored, 0, headerSize);
          final (:kind, :type) = typeOf(
            start ?? Uint8List(0),
            AttachmentKind.picture,
          );
          if (kind != AttachmentKind.picture) throw _refused;
          final plan = _plan(FileUse.sticker, type: type, size: stored.size);
          final isSticker = plan.use == FileUse.sticker;
          if (isSticker && !canSendStickers(_room)) {
            throw const AccountException.refused(RefusalReason.notAllowed);
          }
          await _client.post(
            _room,
            {
              ...isSticker
                  ? stickerContentFor(
                      sticker,
                      id: id,
                      size: stored.size,
                      type: type!,
                    )
                  : contentFor(
                      _asPicture(sticker, type!),
                      id: id,
                      size: stored.size,
                      kind: kindOf(plan.use),
                      type: type,
                    ),
              ...said,
            },
            type: isSticker ? EventTypes.Sticker : EventTypes.Message,
            id: id,
          );
          isPosted = true;
        } finally {
          if (!isPosted) {
            await _files.forget(_room.id, id).onError((_, _) {});
          }
        }
      });

  static const _refused = AccountException.refused(RefusalReason.invalidInput);

  /// For a service that has no stickers. Its name is no caption.
  static NewAttachment _asPicture(NewSticker sticker, String type) =>
      NewAttachment(
        kind: AttachmentKind.picture,
        name: 'sticker.${type.split('/').last}',
        bytes: const Stream.empty(),
        width: sticker.picture.width,
        height: sticker.picture.height,
        isCleaned: true,
      );

  /// How a file leaves, now that its size and type are known. Refused if the
  /// service behind the chat does not take it at all.
  FilePlan _plan(
    FileUse use, {
    required String? type,
    required int size,
    Duration? duration,
    String caption = '',
  }) {
    final plan = _abilities().planFor(
      use,
      type: type,
      size: size,
      duration: duration,
      caption: caption,
    );
    if (plan.barrier case final barrier?) {
      throw AccountException.refused(
        barrier == FileBarrier.notTaken
            ? RefusalReason.notSupported
            : RefusalReason.tooLong,
      );
    }
    return plan;
  }

  /// Returns the content of the message, and the caption if it has to go
  /// without the file.
  Future<({Map<String, Object?> content, String? captionApart})> _store(
    NewAttachment file,
    String id,
  ) async {
    FileKey key(AttachmentPart part) =>
        (chatId: _room.id, messageId: id, part: part);
    final store = _files.store;
    final stored = await store.add(
      key(AttachmentPart.full),
      file.bytes,
      isUnsent: true,
    );
    if (file.preview case final preview?) {
      await store.add(
        key(AttachmentPart.preview),
        Stream.value(preview.bytes),
        isUnsent: true,
      );
    }
    final start = await store.read(stored, 0, headerSize) ?? Uint8List(0);
    final (:kind, :type) = typeOf(start, file.kind);
    final named = type ?? typeByName(cleanFileName(file.name));
    final caption = file.caption.trim();
    final plan = _plan(
      FileUse.of(kind),
      type: named,
      size: stored.size,
      duration: file.duration,
      caption: caption,
    );
    if (plan.isCaptionApart && _abilities().excessOf(caption) > 0) {
      throw const AccountException.refused(RefusalReason.tooLong);
    }
    final content = contentFor(
      file,
      id: id,
      size: stored.size,
      kind: kindOf(plan.use),
      type: named,
    );
    return plan.isCaptionApart
        ? (content: withCaption(content, ''), captionApart: caption)
        : (content: content, captionApart: null);
  }

  void close() {
    _isClosed = true;
    for (final watcher in _watchers.keys.toList()) {
      unawaited(watcher.close());
    }
    _watchers.clear();
  }
}
