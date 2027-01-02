// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// Mail addresses as one more way to a person, in the line of the list.
void main() {
  final start = DateTime(2026, 1, 8, 12);
  Chat chat(
    String id,
    int? minute, {
    String? name,
    int? pinOrder,
    ChatNotices notices = ChatNotices.all,
  }) => Chat(
    id: id,
    name: name ?? id,
    people: const [],
    isDirect: true,
    isEncrypted: true,
    unread: 1,
    contactId: '@$id:example.test',
    pinOrder: pinOrder,
    notices: notices,
    lastMessage: minute == null
        ? null
        : Message(
            id: '$id$minute',
            senderId: '@$id:example.test',
            senderName: id,
            protection: Protection.confirmed,
            time: start.add(Duration(minutes: minute)),
            content: const TextContent('hi'),
          ),
  );
  MailTalk mail(
    String address,
    int minute, {
    String account = 'one',
    List<String>? addresses,
    ConversationKind kind = ConversationKind.person,
    String? name,
    String? ownName,
    SenderMark mark = SenderMark.none,
    int? pinOrder,
  }) => MailTalk(
    id: 'mail:$account:$address',
    accountId: account,
    kind: kind,
    address: address,
    addresses: addresses ?? [address],
    name: ownName ?? name,
    ownName: ownName,
    claimedName: name,
    count: 1,
    unread: 2,
    pinOrder: pinOrder,
    newest: MailItem(
      id: '$minute',
      laneId: '1',
      subject: 'Hut',
      time: start.add(Duration(minutes: minute)),
      size: 1,
      isOwn: false,
      mark: mark,
    ),
  );
  JoinedPeople joined(List<List<String>> all) => JoinedPeople({
    for (final (i, contacts) in all.indexed)
      '$i': JoinedPeople.valueOf(contacts),
  });
  final lena = joined([
    ['@lena:example.test', mailContact('Lena@Example.net')],
  ]);
  List<String> ids(List<Chat> chats) => [for (final one in chats) one.id];

  test('only the letters from A to Z are the same in both sizes', () {
    expect(mailContact(' Lena@EXAMPLE.net'), 'mailto:lena@example.net');
    expect(mailContact('ÄNNE@example.net'), 'mailto:Änne@example.net');
    expect(addressOfContact(mailContact('a@b.c')), 'a@b.c');
    expect(addressOfContact('@a:b.c'), isNull);
  });

  test('a list and somebody unclear are nobody', () {
    for (final kind in ConversationKind.values) {
      expect(
        contactsOfMail(mail('a@b.c', 1, kind: kind)).isNotEmpty,
        kind == ConversationKind.person,
      );
    }
  });

  test('somebody with more addresses than are shared is found by each', () {
    final addresses = [for (var i = 0; i < 20; i++) 'l$i@example.net'];
    MailTalk now(int newest) =>
        mail('l$newest@example.net', 1, addresses: addresses);
    final joining = contactsToJoin(now(12));
    expect(joining, hasLength(9));
    final people = joined([
      ['@lena:example.test', ...joining],
    ]);
    // Then others of their addresses write, and it is still them.
    final person = people.ofMail(now(17));
    expect(person, isNotNull);
    expect(contactsOfMail(now(17)).toSet(), containsAll(joining));
    final only = joined([
      ['@lena:example.test', mailContact('l15@example.net')],
    ]);
    expect(only.ofMail(now(3)), isNotNull);
    expect(only.mailsWith(only.all.single, [now(3)]), hasLength(1));
  });

  test('the line has the mails, and what is new in them', () {
    final [line, other] = lena.join(
      [chat('ben', 5), chat('lena', 1)],
      mails: [mail('lena@example.net', 9), mail('eve@example.net', 9)],
    );
    expect(line.id, 'lena');
    expect(line.joined.single.id, 'lena');
    expect(line.mails.single.address, 'lena@example.net');
    expect(line.holds('mail:one:lena@example.net'), isTrue);
    expect(line.isNewestMail, isTrue);
    expect((line.unread, line.unreadMails), (1, 2));
    expect(other.id, 'ben');
    expect(other.mails, isEmpty);
  });

  test('somebody who is muted has nothing new by mail either', () {
    final line = lena
        .join(
          [chat('lena', 1, notices: ChatNotices.none)],
          mails: [mail('lena@example.net', 9)],
        )
        .single;
    expect(line.unreadMails, 0);
  });

  test('the same address counts in every account, and by each address', () {
    final line = lena
        .join(
          [chat('lena', 1)],
          mails: [
            mail('lena@example.net', 3, account: 'two'),
            mail('lena@example.net', 2),
            mail(
              'l@example.org',
              4,
              addresses: ['l@example.org', 'LENA@example.net'],
            ),
          ],
        )
        .single;
    expect(line.mails.map((talk) => talk.accountId), ['one', 'one', 'two']);
  });

  test('a version without mail shows what it knew', () {
    final chats = [chat('ben', 5), chat('lena', 1)];
    expect(lena.join(chats), chats);
    expect(lena.chatsWith(chats.last, chats), [chats.last]);
  });

  test('it is called as people are, and never by who is not confirmed', () {
    String? nameWith(MailTalk talk) => lena
        .join([chat('lena', 1, name: 'lena_92')], mails: [talk])
        .single
        .name;
    expect(
      nameWith(mail('lena@example.net', 1, name: 'Lena Brandt')),
      'Lena Brandt',
    );
    expect(
      nameWith(
        mail(
          'lena@example.net',
          1,
          name: 'Lena Brandt',
          mark: SenderMark.notConfirmed,
        ),
      ),
      'lena_92',
    );
    final line = lena
        .join(
          [chat('lena', 1, name: 'Lena Brandt')],
          mails: [mail('lena@example.net', 1, ownName: 'Leni')],
        )
        .single;
    expect(line.givenName, 'Leni');
  });

  test('a mail that is kept at the top keeps the person there', () {
    final line = lena
        .join(
          [chat('lena', 1)],
          mails: [mail('lena@example.net', 1, pinOrder: 4)],
        )
        .single;
    expect(line.kept, KeptPlace.top);
  });

  test('whatever comes first, the order of the list is the same', () {
    final random = Random(7);
    for (var round = 0; round < 300; round++) {
      final people = [for (var i = 0; i < 6; i++) 'p$i'];
      final minutes = [for (var i = 0; i < 40; i++) i]..shuffle(random);
      final chats = [for (final p in people) chat(p, minutes.removeLast())]
        ..sort((a, b) => b.lastMessage!.time.compareTo(a.lastMessage!.time));
      final mails = [
        for (final p in people)
          if (random.nextBool()) mail('$p@example.net', minutes.removeLast()),
      ];
      final who = joined([
        for (final p in people)
          ['@$p:example.test', mailContact('$p@example.net')],
      ]);
      final lines = who.join(chats, mails: mails);
      expect(lines, hasLength(people.length));
      for (var i = 1; i < lines.length; i++) {
        expect(lines[i].lastTime!.isAfter(lines[i - 1].lastTime!), isFalse);
      }
      expect(
        ids(who.join(chats, mails: [...mails]..shuffle(random))),
        ids(lines),
      );
    }
  });

  group('who is probably the same', () {
    LikelyPeople among(List<Chat> chats, [JoinedPeople? people]) =>
        LikelyPeople(chats, people ?? JoinedPeople.none, now: start);

    test('a name or the address says so, and a contact more', () {
      final me = chat('lena', 1, name: 'Lena Brandt');
      final entry = BookEntry(
        id: 'e',
        name: 'Lena',
        addresses: const ['x@example.net'],
      );
      final found = among([me]).mailsForPersonOf(me.inBook(entry), [
        mail('ben@example.net', 9, name: 'Ben Holm'),
        mail('a7@example.net', 8, name: 'Lena Brandt'),
        mail('lena.brandt@example.net', 7),
        mail('x@example.net', 1).inBook(AddressBook([entry])),
      ]);
      expect(found.map((one) => one.talk.address.split('@').first), [
        'x',
        'a7',
        'lena.brandt',
        'ben',
      ]);
      expect(found.map((one) => one.likeness?.reason), [
        LikeReason.contact,
        LikeReason.name,
        LikeReason.handle,
        null,
      ]);
    });

    test('the name of a mail that is not confirmed says nothing', () {
      final me = chat('lena', 1, name: 'Lena Brandt');
      final found = among([me]).mailsForPersonOf(me, [
        mail('a@e.net', 1, name: 'Lena Brandt', mark: SenderMark.notConfirmed),
      ]);
      expect(found.single.likeness, isNull);
    });

    test('whoever was taken apart is only found by who looks', () {
      final me = chat('lena', 1);
      final talk = mail('lena@example.net', 1);
      final apart = JoinedPeople({
        '1': JoinedPeople.apartOf(mailContact(talk.address), [me.contactId!]),
      });
      final people = among([me], apart);
      expect(people.mailsForPersonOf(me, [talk]), isEmpty);
      expect(people.forMail(talk), isEmpty);
      expect(
        people.mailsForPersonOf(me, [talk], withApart: true),
        hasLength(1),
      );
      expect(people.forMail(talk, withApart: true), hasLength(1));
    });

    test('who is joined already is not offered', () {
      final me = chat('lena', 1);
      final talk = mail('lena@example.net', 1);
      expect(among([me], lena).mailsForPersonOf(me, [talk]), isEmpty);
      expect(among([me], lena).forMail(talk), isEmpty);
    });
  });
}
