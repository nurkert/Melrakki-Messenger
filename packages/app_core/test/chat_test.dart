// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('what an account shows does not change later', () {
    final message = Message(
      id: '1',
      senderId: '@alice:example.org',
      senderName: 'Alice',
      time: DateTime.utc(2026),
      content: const TextContent('hello'),
      protection: Protection.confirmed,
    );
    final people = ['Alice'];
    final messages = [message];
    final issues = [
      const RecipientIssue('@bob:example.org', RecipientProblem.noKeys),
    ];
    final methods = {SignInMethod.password};
    final chat = Chat(
      id: 'a',
      name: null,
      people: people,
      isDirect: true,
      isEncrypted: true,
      unread: 0,
      lastMessage: message,
    );
    final timeline = TimelineState(
      messages: messages,
      hasOlder: false,
      issues: issues,
    );
    final server = ServerInfo(Uri.https('example.org'), methods);

    people.clear();
    messages.clear();
    issues.clear();
    methods.clear();
    expect(chat.people, ['Alice']);
    expect(timeline.messages, [message]);
    expect(timeline.issues, hasLength(1));
    expect(server.methods, {SignInMethod.password});
    expect(chat.people.clear, throwsUnsupportedError);
    expect(timeline.messages.clear, throwsUnsupportedError);
  });

  test('a failure tells its kind and nothing else', () {
    for (final failure in AccountFailure.values) {
      expect(
        '${AccountException(failure)}',
        'AccountException(${failure.name})',
      );
    }
  });

  test('a chat that only looks like one with somebody names all others', () {
    const lena = '@service_1:example.org', bot = '@servicebot:example.org';
    const stranger = '@mallory:example.org';
    Message by(String id) => Message(
      id: id,
      senderId: id,
      senderName: 'Name',
      time: DateTime.utc(2026),
      content: const TextContent('hello'),
      protection: Protection.bridged,
    );
    Chat of({String? contactId, String? likelyId}) => Chat(
      id: 'a',
      name: null,
      people: const ['Lena'],
      isDirect: contactId != null,
      contactId: contactId,
      likelyId: likelyId,
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
      bridge: ChatBridge(
        service: 'service',
        name: 'Service',
        bot: const Person(bot, 'Bot'),
      ),
    );
    final likely = of(likelyId: lena);
    for (final chat in [likely, of(contactId: lena)]) {
      expect(chat.looksDirect, isTrue);
      expect(chat.personId, lena);
      expect(chat.namesSenderOf(by(lena)), isFalse);
      expect(chat.namesSenderOf(by(stranger)), isTrue);
      expect(chat.namesSenderOf(by(bot)), isTrue);
    }
    expect(of().namesSenderOf(by(lena)), isTrue);
    // For whatever is more than looks it is a chat with anybody.
    expect(likely.isDirect, isFalse);
    expect(likely.contactId, isNull);
    expect([lena, bot, stranger].where(likely.isUnexpected), [stranger]);

    final joined = Chat.joined([of(contactId: lena), likely], lead: likely);
    expect(joined.looksDirect, isTrue);
    expect(joined.isDirect, isFalse);
  });
}
