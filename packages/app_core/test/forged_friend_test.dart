// SPDX-License-Identifier: AGPL-3.0-or-later
//
// An answer of the user proves nothing about who wrote: whoever forges a friend
// does not look like them afterwards either.
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  MailTalk talk({required bool isAnswered, String? name}) => MailTalk(
    id: 'mail:one:1',
    accountId: 'one',
    kind: ConversationKind.person,
    address: 'lena@example.net',
    addresses: const ['lena@example.net'],
    name: name,
    count: 2,
    unread: 0,
    newest: MailItem(
      id: '2',
      laneId: '1',
      subject: 'Money',
      time: DateTime.utc(2026),
      size: 1,
      isOwn: isAnswered,
      mark: isAnswered ? SenderMark.none : SenderMark.notConfirmed,
    ),
  );
  final book = AddressBook([
    BookEntry(
      id: 'x',
      name: 'Lena Brandt',
      addresses: const ['lena@example.net'],
    ),
  ]);

  test('whoever forges a friend does not look like them', () {
    expect(talk(isAnswered: false).inBook(book).entry, isNull);
    // The only mail of hers in it is still not confirmed.
    expect(talk(isAnswered: true).inBook(book).entry, isNull);
  });

  test('the address stands there instead of a name, until it is sure', () {
    for (final isAnswered in [false, true]) {
      for (final (mark, name) in [
        (SenderMark.notConfirmed, null),
        (SenderMark.isFalse, null),
        (SenderMark.notChecked, 'Your Bank'),
        (SenderMark.none, 'Lena Brandt'),
      ]) {
        final shown = MailTalk(
          id: 'mail:one:1',
          accountId: 'one',
          kind: ConversationKind.person,
          address: 'lena@example.net',
          name: 'Your Bank',
          count: 2,
          unread: 0,
          receivedMark: mark,
          newest: MailItem(
            id: '2',
            laneId: '1',
            subject: 'Money',
            time: DateTime.utc(2026),
            size: 1,
            isOwn: isAnswered,
            mark: isAnswered ? SenderMark.none : mark,
          ),
        ).inBook(book);
        expect(shown.shownName, name, reason: '$mark $isAnswered');
        expect(shown.entry != null, mark == SenderMark.none);
      }
    }
  });

  test('whom only the user has written to is who he is in the book', () {
    final shown = MailTalk(
      id: 'mail:one:1',
      accountId: 'one',
      kind: ConversationKind.person,
      address: 'lena@example.net',
      count: 1,
      unread: 0,
      hasReceived: false,
      newest: MailItem(
        id: '1',
        laneId: '1',
        subject: 'Hello',
        time: DateTime.utc(2026),
        size: 1,
        isOwn: true,
      ),
    ).inBook(book);
    expect(shown.shownName, 'Lena Brandt');
  });

  test('a name that nobody has confirmed does not name the chats', () {
    final people = JoinedPeople({
      'p': JoinedPeople.valueOf(['@s:x', mailContact('lena@example.net')]),
    });
    final chat = Chat(
      id: 'c',
      name: '+4915550100',
      contactId: '@s:x',
      isDirect: true,
      people: const ['+4915550100'],
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
    );
    String? called(bool isAnswered) => people
        .join(
          [chat],
          mails: [talk(isAnswered: isAnswered, name: 'Your Bank')],
        )
        .single
        .name;
    expect(called(false), '+4915550100');
    expect(called(true), '+4915550100');
  });
}
