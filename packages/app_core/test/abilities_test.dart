// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

final _time = DateTime.utc(2026, 12, 28, 12);

Message _own({
  MessageContent content = const TextContent('x'),
  Delivery? delivery = Delivery.sent,
  int? edits,
}) => Message(
  id: 'a',
  senderId: '@me:example.org',
  senderName: 'Me',
  time: _time,
  content: content,
  protection: Protection.confirmed,
  delivery: delivery,
  edit: edits == null ? null : MessageEdit(_time, count: edits),
);

AttachmentContent _file(AttachmentKind kind, {String? type}) =>
    AttachmentContent(kind: kind, name: 'x', type: type);

const _picture = FileRule(
  types: {'image/jpeg': Support.fully, 'image/gif': Support.partly},
  caption: Support.fully,
  longestCaption: 10,
  largest: 1000,
);

void main() {
  test('what works, and what is only not refused', () {
    expect(
      [
        for (final support in Support.values)
          if (support.works) support,
      ],
      [Support.unknown, Support.partly, Support.fully],
    );
  });

  test('a chat without a bridge keeps nothing from anybody', () {
    const all = ChatAbilities.all;
    final later = _time.add(const Duration(days: 9999));
    expect(all.isBridged, isFalse);
    expect(all.takesReplies, isTrue);
    expect(all.takesReaction('🎉'), isTrue);
    expect(all.editBarrier(_own(edits: 999), later), isNull);
    expect(all.editsUntil(_own()), isNull);
    expect(all.keepsDeleted(_own(), later), isFalse);
    expect(all.excessOf('x' * 100000), 0);
    expect(all.poll.most, NewPoll.mostOptions);
    expect(all.poll.longest, NewPoll.longestOption);
    for (final change in GroupChange.values) {
      expect(all.allows(change), isTrue);
    }
    for (final use in FileUse.values) {
      final plan = all.planFor(use, type: 'x/y', size: 1 << 50, caption: 'x');
      expect((plan.use, plan.barrier, plan.isCaptionApart), (use, null, false));
    }
  });

  group('changing a message', () {
    const abilities = ChatAbilities(
      source: AbilitySource.bridge,
      edit: Support.fully,
      editsFor: Duration(minutes: 15),
      mostEdits: 2,
    );
    DateTime after(int seconds) => _time.add(Duration(seconds: seconds));

    test('ends a moment before the service ends it', () {
      expect(abilities.editBarrier(_own(), _time), isNull);
      expect(abilities.editBarrier(_own(), after(15 * 60 - 6)), isNull);
      expect(
        abilities.editBarrier(_own(), after(15 * 60 - 5)),
        EditBarrier.tooOld,
      );
      expect(abilities.editsUntil(_own()), after(15 * 60 - 5));
    });

    test('ends after so many times', () {
      expect(abilities.editBarrier(_own(edits: 1), _time), isNull);
      expect(
        abilities.editBarrier(_own(edits: 2), _time),
        EditBarrier.tooOften,
      );
    });

    test('goes on while nobody has the message', () {
      for (final delivery in [Delivery.sending, Delivery.failed]) {
        final waiting = _own(delivery: delivery, edits: 9);
        expect(abilities.editBarrier(waiting, after(99999)), isNull);
        expect(abilities.editsUntil(waiting), isNull);
      }
    });

    test('is not there for words that never arrived', () {
      const silent = ChatAbilities(
        source: AbilitySource.bridge,
        files: {FileUse.picture: FileRule(caption: Support.lost)},
      );
      final picture = _own(content: _file(AttachmentKind.picture));
      expect(silent.editBarrier(picture, _time), EditBarrier.never);
      expect(silent.editBarrier(_own(), _time), isNull);
      expect(
        const ChatAbilities(edit: Support.replaced).editBarrier(_own(), _time),
        EditBarrier.never,
      );
    });
  });

  test('what is deleted here can stay there', () {
    const abilities = ChatAbilities(
      delete: Support.fully,
      deletesFor: Duration(days: 2),
    );
    final late = _time.add(const Duration(days: 2));
    expect(abilities.keepsDeleted(_own(), _time), isFalse);
    expect(abilities.keepsDeleted(_own(), late), isTrue);
    expect(
      abilities.keepsDeleted(_own(delivery: Delivery.failed), late),
      isFalse,
    );
    expect(
      const ChatAbilities(delete: Support.refused).keepsDeleted(_own(), _time),
      isTrue,
    );
  });

  test('reactions', () {
    final some = ChatAbilities(symbols: ChatAbilities.plainSymbols(['❤️']));
    expect(some.takesReaction('❤'), isTrue);
    expect(some.takesReaction('❤️'), isTrue);
    expect(some.takesReaction('👍'), isFalse);
    expect(
      const ChatAbilities(reaction: Support.refused).takesReaction('👍'),
      isFalse,
    );
  });

  test('an answer arrives also where there are only threads', () {
    bool takes(Support reply, Support thread) =>
        ChatAbilities(reply: reply, thread: thread).takesReplies;
    expect(takes(Support.replaced, Support.fully), isTrue);
    expect(takes(Support.replaced, Support.unknown), isFalse);
    expect(takes(Support.refused, Support.refused), isFalse);
  });

  group('a file', () {
    const abilities = ChatAbilities(
      source: AbilitySource.bridge,
      longestText: 100,
      files: {
        FileUse.picture: _picture,
        FileUse.voice: FileRule(
          types: {'audio/ogg': Support.replaced},
          longest: Duration(minutes: 1),
        ),
        FileUse.file: FileRule(
          types: {'*/*': Support.fully, 'image/tiff': Support.refused},
          caption: Support.replaced,
          largest: 5000,
        ),
      },
    );

    test('goes as it is where it can', () {
      final plan = abilities.planFor(
        FileUse.picture,
        type: 'IMAGE/JPEG; x=1',
        size: 1000,
        caption: 'short',
      );
      expect(
        (plan.use, plan.barrier, plan.isCaptionApart),
        (FileUse.picture, null, false),
      );
    });

    test('goes as a plain file where it cannot', () {
      for (final (use, type, size, duration) in [
        (FileUse.picture, 'image/heic', 10, null),
        (FileUse.picture, 'image/jpeg', 1001, null),
        (FileUse.voice, 'audio/ogg', 10, const Duration(minutes: 2)),
        (FileUse.sound, 'audio/mpeg', 10, null),
        (FileUse.video, 'video/mp4', 10, null),
      ]) {
        final plan = abilities.planFor(
          use,
          type: type,
          size: size,
          duration: duration,
        );
        expect((plan.use, plan.barrier), (FileUse.file, null));
      }
    });

    test('says the widest limit if it cannot go at all', () {
      final large = abilities.planFor(
        FileUse.picture,
        type: 'image/jpeg',
        size: 5001,
      );
      expect((large.barrier, large.largest), (FileBarrier.tooLarge, 5000));
      expect(
        abilities.planFor(FileUse.file, type: 'image/tiff', size: 1).barrier,
        FileBarrier.notTaken,
      );
      const short = ChatAbilities(
        files: {FileUse.voice: FileRule(longest: Duration(minutes: 1))},
      );
      final long = short.planFor(
        FileUse.voice,
        duration: const Duration(minutes: 2),
      );
      expect(
        (long.barrier, long.longest),
        (FileBarrier.tooLong, const Duration(minutes: 1)),
      );
      expect(
        const ChatAbilities(files: {}).planFor(FileUse.file).barrier,
        FileBarrier.notTaken,
      );
    });

    test('nothing that is not known speaks against it', () {
      final plan = abilities.planFor(FileUse.picture);
      expect((plan.use, plan.barrier), (FileUse.picture, null));
    });

    test('its words go apart where they would be lost', () {
      bool apart(String caption, {FileUse use = FileUse.picture}) => abilities
          .planFor(use, type: 'image/jpeg', caption: caption)
          .isCaptionApart;
      expect(apart('0123456789'), isFalse);
      expect(apart('0123456789a'), isTrue);
      expect(apart(''), isFalse);
      expect(apart('x', use: FileUse.file), isTrue);
      expect(apart('', use: FileUse.file), isFalse);
    });

    test('a sticker becomes a picture', () {
      expect(
        abilities.planFor(FileUse.sticker, type: 'image/jpeg').use,
        FileUse.picture,
      );
    });

    test('how long its words may be', () {
      final picture = _file(AttachmentKind.picture, type: 'image/jpeg');
      expect(abilities.excessOf('x' * 12, changed: picture), 2);
      expect(abilities.excessOf('x' * 12), 0);
      expect(abilities.excessOf('x' * 103), 3);
      final sound = _file(AttachmentKind.sound, type: 'audio/mpeg');
      expect(abilities.excessOf('x' * 103, changed: sound), 3);
    });
  });

  test('a poll gets the choices that the other side has', () {
    final poll = NewPoll(
      question: 'q',
      options: const ['a', 'b'],
      results: PollResults.hidden,
    );
    const rule = PollRule(
      start: Support.partly,
      hidden: Support.replaced,
      mostOptions: 12,
      longestOption: 9999,
      isAlwaysSeveral: true,
    );
    expect(rule.most, 12);
    expect(rule.longest, NewPoll.longestOption);
    final fit = rule.fit(poll);
    expect((fit.maxChoices, fit.results), (2, PollResults.visible));
    expect(rule.fit(fit), fit);
    expect(const PollRule().fit(poll), poll);
  });

  test('abilities are equal if all of them are', () {
    // Not the same object.
    ChatAbilities make(String symbol) => ChatAbilities(symbols: {symbol});
    expect(make('x'), make('x'));
    final others = <ChatAbilities>[
      ChatAbilities.all,
      const ChatAbilities(source: AbilitySource.bridge),
      const ChatAbilities(service: 'X'),
      const ChatAbilities(note: 'X'),
      const ChatAbilities(reaction: Support.fully),
      const ChatAbilities(mostReactions: 1),
      const ChatAbilities(symbols: {'x'}),
      const ChatAbilities(symbols: {'y'}),
      const ChatAbilities(reply: Support.fully),
      const ChatAbilities(thread: Support.fully),
      const ChatAbilities(edit: Support.fully),
      const ChatAbilities(mostEdits: 1),
      const ChatAbilities(editsFor: Duration(days: 1)),
      const ChatAbilities(delete: Support.fully),
      const ChatAbilities(deletesFor: Duration(days: 1)),
      const ChatAbilities(files: {}),
      const ChatAbilities(files: {FileUse.file: FileRule()}),
      const ChatAbilities(files: {FileUse.file: FileRule(largest: 1)}),
      const ChatAbilities(files: {FileUse.file: FileRule(longestCaption: 1)}),
      const ChatAbilities(
        files: {FileUse.file: FileRule(longest: Duration(days: 1))},
      ),
      const ChatAbilities(
        files: {FileUse.file: FileRule(caption: Support.lost)},
      ),
      const ChatAbilities(
        files: {
          FileUse.file: FileRule(types: {'a/b': Support.fully}),
        },
      ),
      const ChatAbilities(poll: PollRule(start: Support.fully)),
      const ChatAbilities(poll: PollRule(end: Support.fully)),
      const ChatAbilities(poll: PollRule(hidden: Support.fully)),
      const ChatAbilities(poll: PollRule(mostOptions: 2)),
      const ChatAbilities(poll: PollRule(longestOption: 2)),
      const ChatAbilities(poll: PollRule(isAlwaysSeveral: true)),
      const ChatAbilities(place: Support.fully),
      const ChatAbilities(formatting: {'bold': Support.fully}),
      const ChatAbilities(longestText: 1),
      const ChatAbilities(mention: Support.fully),
      const ChatAbilities(showsTyping: true),
      const ChatAbilities(showsReading: true),
      const ChatAbilities(timers: []),
      const ChatAbilities(timers: [Duration(days: 1)]),
      const ChatAbilities(changes: {}),
      const ChatAbilities(changes: {GroupChange.name}),
    ];
    for (final (i, a) in others.indexed) {
      for (final (j, b) in others.indexed) {
        expect(a == b, i == j, reason: '$i $j');
      }
      expect({a, a}, hasLength(1));
    }
  });
}
