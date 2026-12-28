// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

const _id = '@whatsapp_lid-91827364551234:example.org';
const _mark = PersonMark('1234', service: 'WhatsApp');

/// Where a name is shown, what stands for a missing one has to come along, and
/// a change of it has to be seen as one.
void main() {
  test('what stands for a missing name is a part of whoever has none', () {
    expect(const Person(_id, '').mark, const PersonMark('1234'));
    expect(const Person(_id, '', mark: _mark).mark, _mark);
    expect(const Person('@mira:example.org', '').mark, isNull);
    expect(
      _mark.hashCode,
      const PersonMark('1234', service: 'WhatsApp').hashCode,
    );
    for (final other in const [
      Person(_id, ''),
      Person(_id, '', mark: PersonMark('551234', service: 'WhatsApp')),
      Person(_id, 'Lena', mark: _mark),
    ]) {
      expect(other, isNot(const Person(_id, '', mark: _mark)));
    }
  });

  test('also for whoever cannot read along', () {
    RecipientIssue issue({String? name, PersonMark? mark}) => RecipientIssue(
      _id,
      RecipientProblem.unconfirmedDevices,
      name: name,
      mark: mark,
      pictureId: 'mxc://example.org/a',
    );
    expect(
      issue(mark: _mark).person,
      const Person(_id, '', mark: _mark, pictureId: 'mxc://example.org/a'),
    );
    expect(issue(name: 'Lena').person.name, 'Lena');
    expect(issue(mark: _mark), issue(mark: _mark));
    expect(issue(mark: _mark).hashCode, issue(mark: _mark).hashCode);
    expect(issue(mark: _mark), isNot(issue()));
  });

  test('and for whoever has written what was found', () {
    SearchHit hit({PersonMark? mark}) => SearchHit(
      chatId: 'a',
      messageId: 'b',
      senderId: _id,
      senderName: '',
      senderMark: mark,
      time: DateTime(2026),
      text: 'Hello',
    );
    expect(hit(mark: _mark).sender, const Person(_id, '', mark: _mark));
    expect(hit(mark: _mark), hit(mark: _mark));
    expect(hit(mark: _mark), isNot(hit()));
  });

  test('other words change nothing else of a poll and a place', () {
    final poll = PollContent(
      question: 'Does Lena (WA) come?',
      options: const [PollOption('a', 'Lena (WA)'), PollOption('b', 'No')],
      maxChoices: 2,
      results: PollResults.visible,
      wasChangedLate: true,
    );
    final said = poll.withWords((text) => text.replaceAll(' (WA)', ''));
    expect(said.question, 'Does Lena come?');
    expect(
      [for (final option in said.options) (option.id, option.text)],
      [('a', 'Lena'), ('b', 'No')],
    );
    expect(
      (said.maxChoices, said.results, said.wasChangedLate),
      (2, PollResults.visible, true),
    );
    expect(poll.withWords((text) => text), poll);

    const point = GeoPoint(52.5, 13.4);
    final place = PlaceContent(
      point: point,
      description: 'At Lena (WA)',
      time: DateTime.utc(2026),
      isOwnPlace: true,
    );
    final named = place.withDescription('At Lena');
    expect(named.description, 'At Lena');
    expect(named.withDescription('At Lena (WA)'), place);
    expect(named, isNot(place));
  });
}
