// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_account.dart';

/// Messages that go out later, without a server: nothing goes out by itself.
/// A test sets what the user sees, and what is done with it shows as with a real
/// one.
final class FakeScheduled with FakeCalls implements ScheduledMessages {
  final _updates = StreamController<List<ScheduledMessage>>.broadcast();
  List<ScheduledMessage> _all = const [];
  var _count = 0;

  /// Null as with a server that cannot do it.
  ScheduleLimits? _limits;

  @override
  ScheduleLimits? get limits => _limits;
  set limits(ScheduleLimits? value) {
    _limits = value;
    _updates.add(_all);
  }

  /// What a usual server allows.
  static const usual = ScheduleLimits(
    longest: Duration(days: 90),
    most: 100,
    isListed: true,
  );

  @override
  List<ScheduledMessage> get all => _all;
  set all(List<ScheduledMessage> value) {
    _all = [...value]..sort((a, b) => a.time.compareTo(b.time));
    if (!_updates.isClosed) _updates.add(_all);
  }

  @override
  Stream<List<ScheduledMessage>> get updates => _updates.stream;

  @override
  Duration? clockError = Duration.zero;

  /// As a real one, it takes nothing for a time that is over.
  DateTime Function() now = DateTime.now;

  /// What a call that fails leaves behind, such as another state.
  void Function()? onFailure;

  @override
  Future<void> call(String name) async {
    try {
      await super.call(name);
    } on AccountException {
      onFailure?.call();
      onFailure = null;
      rethrow;
    }
  }

  void _requireAhead(DateTime? time) {
    if (time != null && !time.isAfter(now())) {
      throw const AccountException.refused(RefusalReason.timePassed);
    }
  }

  /// Before this nothing is free.
  DateTime? freeFrom;

  /// The same for so many that belong together.
  DateTime? Function(int count)? fits;

  /// How far those that belong together are from one another.
  var apart = const Duration(seconds: 2);

  @override
  List<DateTime> freeTimes(DateTime wish, {int count = 1}) {
    final from = switch (fits?.call(count) ?? freeFrom) {
      final free? when free.isAfter(wish) => free,
      _ => wish,
    };
    return [for (var i = 0; i < count; i++) from.add(apart * i)];
  }

  ScheduledMessage _of(String id) => _all.firstWhere(
    (message) => message.id == id,
    orElse: () => throw const AccountException(AccountFailure.wrongState),
  );

  void _set(String id, ScheduledMessage? next) => all = [
    for (final message in _all)
      if (message.id != id) message,
    ?next,
  ];

  @override
  Future<String> add(
    String chatId,
    DateTime time,
    String text, {
    SendTarget target = SendTarget.main,
  }) async {
    await call('add $chatId $text');
    _requireAhead(time);
    final id = 'scheduled ${_count++}';
    all = [..._all, scheduled(chatId, text, time, id: id, target: target)];
    return id;
  }

  @override
  Future<List<String>> addFiles(
    String chatId,
    DateTime time,
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  }) async {
    await call('addFiles $chatId ${files.map((f) => f.name).join(' ')}');
    _requireAhead(time);
    final times = freeTimes(time, count: files.length);
    final ids = [for (final _ in files) 'scheduled ${_count++}'];
    all = [
      ..._all,
      for (final (i, file) in files.indexed)
        scheduled(
          chatId,
          '',
          times[i],
          id: ids[i],
          target: i == 0 ? target : target.withoutAnswer,
          state: fileState,
          content: AttachmentContent(
            kind: file.kind,
            name: file.name,
            caption: file.caption,
            size: file.size,
          ),
        ),
    ];
    return ids;
  }

  /// How far the files of the next ones have come.
  var fileState = ScheduleState.scheduled;

  @override
  Future<void> change(String id, {String? text, DateTime? time}) async {
    await call('change $id $text');
    final old = _of(id);
    _requireAhead(time);
    _set(
      id,
      ScheduledMessage(
        id: id,
        chatId: old.chatId,
        time: time ?? old.time,
        state: ScheduleState.scheduled,
        isFromHere: true,
        content: switch (old.content) {
          final content when text == null => content,
          final AttachmentContent content => content.withCaption(text),
          _ => TextContent(text),
        },
        target: old.target,
        canChange: true,
        chosenOffset: old.chosenOffset,
      ),
    );
  }

  @override
  Future<void> sendNow(String id) async {
    await call('sendNow $id');
    _of(id);
    _set(id, null);
  }

  @override
  Future<MessageContent?> cancel(String id) async {
    await call('cancel $id');
    final content = _of(id).content;
    _set(id, null);
    return content;
  }

  @override
  Future<void> refresh() => call('refresh');

  @override
  Future<void> markTold(Iterable<String> ids) async {
    await call('markTold ${ids.join(' ')}');
    final told = ids.toSet();
    all = [
      for (final m in _all)
        if (!told.contains(m.id))
          m
        else
          ScheduledMessage(
            id: m.id,
            chatId: m.chatId,
            time: m.time,
            state: m.state,
            isFromHere: m.isFromHere,
            content: m.content,
            target: m.target,
            canChange: m.canChange,
            chosenOffset: m.chosenOffset,
            problem: m.problem,
            isChangeLost: m.isChangeLost,
            isStillPlain: m.isStillPlain,
            isTold: true,
            staleRecipients: m.staleRecipients,
          ),
    ];
  }

  Future<void> close() => _updates.close();
}

/// One of this device that waits, unless something else is said.
ScheduledMessage scheduled(
  String chatId,
  String text,
  DateTime time, {
  String? id,
  ScheduleState state = ScheduleState.scheduled,
  SendTarget target = SendTarget.main,
  bool isTold = false,
  bool isStillPlain = false,
  bool isFromHere = true,
  bool canChange = true,
  bool isReadable = true,
  bool isChangeLost = false,
  MessageContent? content,
  Duration? chosenOffset,
  AccountException? problem,
  List<StaleRecipient> staleRecipients = const [],
}) => ScheduledMessage(
  id: id ?? 'scheduled $text',
  chatId: chatId,
  time: time,
  state: state,
  isFromHere: isFromHere,
  content: isReadable ? content ?? TextContent(text) : null,
  target: target,
  canChange: canChange,
  chosenOffset: chosenOffset,
  problem: problem,
  isChangeLost: isChangeLost,
  staleRecipients: staleRecipients,
  isTold: isTold,
  isStillPlain: isStillPlain,
);
