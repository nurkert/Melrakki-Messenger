// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  void shows(
    String words,
    String wanted, {
    String subject = '',
    String sender = '',
  }) => expect(
    mailPreviewOf(words, subject: subject, sender: sender),
    wanted,
    reason: words,
  );

  test('the words of a person stay as they are', () {
    for (final words in [
      'I bring the cheese. Who has the cards?',
      'Kommst du am Freitag mit auf die Hütte?',
      'If it rains, we stay in the hut.',
      'Wenn du magst, komm vorbei.',
      'Open the window before you go, it is warm.',
      'Lena asks whether you come',
      'View of the lake from the hut: wonderful',
      'Wenn du online bist, ruf mich an.',
      'Open the online shop before Friday',
      'Read the book that Ben brought',
      'Falls der Newsletter fehlt, sag Bescheid.',
      'Please click the lamp on.',
      '山小屋で会いましょう、明日の朝八時です',
      'نلتقي غدا في الكوخ عند الثامنة',
    ]) {
      shows(words, words, subject: 'Hut', sender: 'Lena');
    }
  });

  test('a greeting goes, what it greets for stays', () {
    shows('Hi Anna, the parcel is here.', 'the parcel is here.');
    shows(
      'Sehr geehrte Frau Anders, Ihre Rechnung liegt bei.',
      'Ihre Rechnung liegt bei.',
    );
    // Nothing but a greeting is better than nothing.
    shows('Hi Anna,', 'Hi Anna,');
    shows('Hallo!', 'Hallo!');
    shows('Hello from the hut', 'Hello from the hut');
  });

  test('what a newsletter says to programs goes', () {
    for (final notice in [
      'View in browser',
      'View this email in your browser',
      'View online |',
      'Having trouble viewing this email? Click here.',
      'Im Browser ansehen',
      'E-Mail im Browser anzeigen',
      'Online ansehen',
      'Webversion',
      'Wird diese E-Mail nicht richtig dargestellt, klicken Sie hier.',
      'Falls der Newsletter nicht angezeigt wird, klicken Sie bitte hier.',
      'Skip to content',
      'Read our newsletter in your browser.',
      'https://news.example.net/a/8f3b?x=1',
      '[image: Lantern]',
      '------------------------',
      '\u034F \u00AD\u200C \u034F \u00AD\u200C',
    ]) {
      shows(
        '$notice The new kinds of tea are here.',
        'The new kinds of tea are here.',
      );
    }
  });

  test('the subject and the sender are not said twice', () {
    shows(
      'Your parcel is on its way! It comes on Saturday.',
      'It comes on Saturday.',
      subject: 'Your parcel is on its way',
    );
    shows(
      'Lantern Tea | Your parcel is on its way Hi Anna, it comes on Saturday.',
      'it comes on Saturday.',
      subject: 'Your parcel is on its way',
      sender: 'Lantern Tea',
    );
    // A part of a word or of a sentence is none.
    shows('Teams are open', 'Teams are open', subject: 'Team');
    shows(
      'Lantern is closed today',
      'Lantern is closed today',
      sender: 'Lantern',
    );
  });

  test('the head of a letter goes up to its greeting', () {
    shows(
      'Lantern Subscription Confirmed Family Lantern One Dear Anna, You have '
          'accepted the offer.',
      'You have accepted the offer.',
      sender: 'Lantern',
    );
    // After a sentence a greeting is a part of what is said.
    const words = 'We meet at eight. Dear Ben, bring the cards with you.';
    shows(words, words);
  });

  test('addresses of websites go from the middle too', () {
    shows(
      'Look at https://example.net/x?y=1 before Friday please',
      'Look at before Friday please',
    );
  });

  test('always answers, quickly, and never with more than was there', () {
    final random = Random(3);
    const bits = [
      'View', ' in ', 'browser', 'Hi', ',', '|', '—', ' ', 'http://', '[image:',
      ']', '\u200C', '\u034F', '…', 'Dear', 'a', '.', '-', '=', '🏔', 'ß', //
    ];
    final watch = Stopwatch()..start();
    for (var i = 0; i < 3000; i++) {
      final words = [
        for (var n = random.nextInt(80); n > 0; n--)
          bits[random.nextInt(bits.length)],
      ].join();
      final shown = mailPreviewOf(words, subject: 'View', sender: 'Dear');
      expect(shown.length, lessThanOrEqualTo(words.length + 1));
      expect(shown, shown.trim());
    }
    for (final long in [
      'if ' * 100000, 'view ' * 100000, '- ' * 100000, 'dear ' * 100000,
      '[image:' * 50000, '\u200C' * 200000, //
    ]) {
      mailPreviewOf(long, subject: long, sender: long);
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}
