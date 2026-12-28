// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

PictureCandidate at(String service, int uses, {String? picture, int? day}) =>
    PictureCandidate(
      PictureSource.service,
      picture,
      service: service,
      uses: uses,
      since: day == null ? null : DateTime.utc(2030, 1, day),
    );

PictureCandidate of(PictureSource source, String picture, {int? day}) =>
    PictureCandidate(
      source,
      picture,
      since: day == null ? null : DateTime.utc(2030, 1, day),
    );

void main() {
  test('each source counts only where all before it have nothing', () {
    final all = [
      of(PictureSource.other, 'room', day: 30),
      at('b', 1, picture: 'less', day: 20),
      at('a', 9, picture: 'most', day: 1),
      of(PictureSource.addressBook, 'book'),
      of(PictureSource.chosen, 'mine'),
    ];
    String? best(int without) =>
        choosePicture(all.sublist(0, all.length - without)).pictureId;
    expect(best(0), 'mine');
    expect(best(1), 'book');
    expect(best(2), 'most');
    // Any other: the newest, wherever it is from.
    expect(best(3), 'less');
    expect(best(4), 'room');
    expect(best(5), isNull);
  });

  test(
    'where the most used service has no picture the newest other counts',
    () {
      final choice = choosePicture([
        at('a', 50),
        at('b', 2, picture: 'old', day: 3),
        at('c', 1, picture: 'new', day: 4),
        of(PictureSource.other, 'unknown'),
      ]);
      expect(choice, (pictureId: 'new', leader: 'a'));
    },
  );

  test('a service leads until another one has a third more', () {
    String? next(int a, int b, String? leader) => choosePicture([
      at('a', a, picture: 'A'),
      at('b', b, picture: 'B'),
    ], leader: leader).leader;
    expect(next(30, 31, null), 'b');
    expect(next(30, 31, 'a'), 'a');
    expect(next(30, 39, 'a'), 'a');
    expect(next(30, 40, 'a'), 'b');
    // And on the way back.
    expect(next(39, 30, 'b'), 'b');
    expect(next(40, 30, 'b'), 'a');
    expect(next(0, 1, 'a'), 'b');
    expect(next(0, 0, 'a'), isNull);
    expect(next(5, 1, 'gone'), 'a');
  });

  test('several chats at one service count together', () {
    expect(
      choosePicture([
        at('a', 6, picture: 'A'),
        at('a', 5),
        at('b', 10, picture: 'B'),
      ]).pictureId,
      'A',
    );
  });

  test('the order of the list changes nothing', () {
    final all = [
      at('a', 4, picture: 'A'),
      at('b', 4, picture: 'B'),
      of(PictureSource.other, 'x'),
      of(PictureSource.other, 'y'),
    ];
    for (var i = 0; i < all.length; i++) {
      final turned = [...all.skip(i), ...all.take(i)];
      expect(choosePicture(turned), (pictureId: 'A', leader: 'a'));
      expect(choosePicture(turned.reversed.toList()).pictureId, 'A');
    }
  });
}
