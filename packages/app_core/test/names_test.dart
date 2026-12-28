// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('a name loses what would hide something', () {
    expect(cleanName(' Anna  Berg\n'), 'Anna Berg');
    expect(cleanName('Bank\u0085Support\u009F'), 'Bank Support');
    expect(cleanName('\u202Eevil\u2069 \u200Bname'), 'evil name');
    expect(cleanName('B\uD800en'), 'Ben', reason: 'half a character');
    expect(cleanName('👩‍🚀 Mira'), '👩‍🚀 Mira', reason: 'joined on purpose');
  });

  test('a name without anything to see is none', () {
    for (final name in [
      '',
      ' ',
      '\u200B',
      '\u2800\u2800',
      '\u3164',
      '\u200D',
    ]) {
      expect(cleanName(name), isEmpty, reason: name.runes.toString());
    }
  });

  test('a name has an end', () {
    expect(cleanName('n' * 60000), '${'n' * 100}…');
    expect(cleanName('🦊' * 101), '${'🦊' * 100}…');
    expect(cleanName('n' * 200, longest: 255), 'n' * 200);
  });

  test('names that look the same are the same', () {
    expect(comparableName('Anna Berg'), comparableName('anna\u200B  berg'));
    expect(comparableName('Anna'), isNot(comparableName('Anne')));
  });

  test('a name that poses as the ID of somebody else is none', () {
    const mallory = '@mallory:evil.example';
    for (final name in [
      '@mira:example.org',
      ' @mira:example.org ',
      'Mira (@mira:example.org)',
      '@mi\u200Bra:example.org',
      '\uFF20mira:example.org',
      '@mira\uFF1Aexample.org',
      '$mallory.example.org',
      '${'n' * 200}@mira:example.org',
      '@mira:192.0.2.7',
      '@mira:[2001:db8::7]',
    ]) {
      expect(posesAsId(name, userId: mallory), isTrue, reason: name);
      expect(const Person(mallory, '').shownName, isEmpty);
      expect(Person(mallory, name).shownName, isEmpty, reason: name);
    }
    for (final name in [
      mallory,
      'Mallory',
      'M ($mallory)',
      'a@b',
      '10:30',
      'Lunch @12:30',
    ]) {
      expect(posesAsId(name, userId: mallory), isFalse, reason: name);
      expect(Person(mallory, name).shownName, name);
    }
    expect(posesAsId(mallory), isTrue, reason: 'nobody says whose it is');
  });

  test('an ID is a name only if a person can read it', () {
    for (final id in [
      '@mira:example.org',
      '@mira1984:example.org',
      '@mira19840312:example.org',
      '@whatsappbot:example.org',
      '@anna.berg_3:example.org',
      '@christina.maximiliane.mueller:example.org',
    ]) {
      expect(isReadableId(id), isTrue, reason: id);
      expect(PersonMark.of(id), isNull);
      expect(nameFrom(null, id), id.substring(1).split(':').first);
    }
    for (final id in [
      '@whatsapp_lid-91827364551234:example.org',
      '@whatsapp_491713920012:example.org',
      '@15550100:example.org',
      '@signal_0a1b2c3d-4e5f-6071-8293-a4b5c6d7e8f9:example.org',
      '@linkedin__a_co_a_a_bcdefg_hij123_klmn-op456_qrst:example.org',
      '@odd=40name:example.org',
    ]) {
      expect(isReadableId(id), isFalse, reason: id);
      expect(nameFrom(null, id), isEmpty, reason: id);
      expect(nameFrom(7, id), isEmpty);
      expect(PersonMark.of(id)!.service, isNull);
      final first = id.substring(1).split(':').first;
      // What a server calls somebody new.
      expect(nameFrom(first, id), isEmpty, reason: id);
      expect(nameFrom(id, id), isEmpty, reason: id);
      expect(nameFrom(' Lena\n', id), 'Lena');
    }
  });

  test('the end of an ID tells people apart', () {
    const a = '@x_lid-91827364551234:example.org';
    const b = '@x_lid-55500061234:example.org';
    const c = '@x_lid-55500069999:example.org';
    final tails = PersonTails([a, b, c, a]);
    expect([a, b, c].map(tails.of), ['551234', '061234', '9999']);
    expect(PersonTails.shortOf(a), '1234');
    expect(tails.of('@x:example.org'), 'x');
    // The same first part on two servers cannot be told apart by it.
    expect(tails.of('@x_lid-91827364551234:elsewhere.org'), '551234');
  });

  test('what could be read as a telephone number', () {
    for (final name in [
      '+49 171 3920012',
      '(0171) 39-200',
      '+49∙∙∙∙∙∙12',
      '\uFF0B\uFF14\uFF19\uFF11\uFF17\uFF11\uFF13',
      '٠١٢٣٤٥٦',
      // With a letter that shows nothing, or one that looks like a dash.
      '+49 171 3920012\u3164',
      '\u115F+49171\uFFA03920012',
      '+49ー171ー3920012',
      '+49 171ㆍ3920012',
      '①⑦①③⑨②⓪⓪①②',
      '4️⃣9️⃣1️⃣7️⃣1️⃣3️⃣9️⃣',
    ]) {
      expect(isNumberLike(name), isTrue, reason: name);
      final stated = nameFrom(name, '@m:evil.example');
      expect(stated, allOf(startsWith('“'), endsWith('”')));
      expect(isStatedNumber(stated), isTrue);
    }
    expect(
      nameFrom('“+49 171 3920012', '@m:evil.example'),
      '“+49 171 3920012”',
    );
    expect(isStatedNumber('+49 171 3920012'), isFalse);
    expect(isStatedNumber('“Lena”'), isFalse);
    for (final name in [
      '',
      '007',
      '12:30',
      'Lena 491713920012',
      '🦊🦊🦊🦊🦊🦊',
    ]) {
      expect(isNumberLike(name), isFalse, reason: name);
    }
  });

  test('nobody ends their name in our own sign', () {
    for (final sign in ['·', '•', '・', '∙', '· ']) {
      expect(
        Person('@m:evil.example', 'Lena ${sign}1234').shownName,
        'Lena -1234',
      );
    }
    for (final end in [
      '1234\u200D',
      '1234\u3164',
      '12\uFE0F34',
      '1\u200D2\u200D34',
      '123\u0301\u0301',
    ]) {
      expect(
        Person('@m:evil.example', 'Lena ·$end').shownName,
        startsWith('Lena -'),
        reason: end.runes.join(' '),
      );
    }
    for (final sign in ['\u0387', '\uA78F', '\u318D', '\u2E31', '\u1427']) {
      expect(
        Person('@m:evil.example', 'Lena ${sign}1234').shownName,
        'Lena -1234',
      );
    }
    expect(const Person('@m:evil.example', 'Ada · Ben').shownName, 'Ada · Ben');
    expect(
      const Person('@m:evil.example', 'Ada · Ben Berg').shownName,
      'Ada · Ben Berg',
    );
  });
}
