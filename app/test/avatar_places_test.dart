// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app/src/media/avatar_store.dart';
import 'package:app/src/shared/avatars.dart';
import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart' show isOpeningPicture;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers when the test wants it to, in any order.
final class _SlowPictures implements ProfilePictures {
  _SlowPictures(this.files);

  final Map<String, Uint8List> files;
  final here = <String>{};
  final open = <void Function()>[];

  Future<T> _later<T>(T Function() answer) {
    final done = Completer<T>();
    open.add(() => done.complete(answer()));
    return done.future;
  }

  @override
  bool has(String pictureId, ProfileSize size) => here.contains(pictureId);

  @override
  Future<Uint8List?> read(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) => _later(() => here.contains(pictureId) ? files[pictureId] : null);

  @override
  ProfileWish load(
    String pictureId,
    ProfileSize size, {
    required String? chatId,
  }) {
    final wish = _Wish();
    open.add(() {
      if (wish.isOver) return;
      here.add(pictureId);
      wish.done.complete(files[pictureId]);
    });
    return wish;
  }

  @override
  Future<void> refuse(String pictureId) =>
      throw StateError('$pictureId is a picture');

  @override
  Never noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

final class _Wish implements ProfileWish {
  final done = Completer<Uint8List>();
  bool isOver = false;

  @override
  Future<Uint8List> get picture => done.future;

  @override
  void cancel() => isOver = true;
}

/// The wrong face at a name is the worst that can happen here. Places are used
/// again for somebody else, pictures change and go, answers come in any order.
void main() {
  // Every person has pictures of a green of their own, each with another red.
  const people = 8;
  const versions = 3;
  const places = 6;
  String idOf(int person, int version) => 'p$person-$version';
  final files = <String, Uint8List>{};

  Future<Uint8List> paint(int person, int version) async {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      Uint8List.fromList([
        for (var i = 0; i < 64 * 64; i++) ...[
          version * 80,
          person * 30,
          200,
          255,
        ],
      ]),
      64,
      64,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    final image = await done.future;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  for (var seed = 0; seed < 12; seed++) {
    testWidgets('never the face of somebody else, history $seed', (
      tester,
    ) async {
      await tester.runAsync(() async {
        for (var person = 0; person < people; person++) {
          for (var version = 0; version < versions; version++) {
            files[idOf(person, version)] ??= await paint(person, version);
          }
        }
      });
      final random = Random(seed);
      var pictures = _SlowPictures(files);
      // Little room, so that opened ones go and come again.
      AvatarStore newStore() => AvatarStore(pictures, room: 60000);
      final stores = [newStore()];
      final container = ProviderContainer(
        overrides: [avatarStoreProvider.overrideWith((_) => stores.last)],
      );
      addTearDown(container.dispose);
      // Which person stands in which place, and which picture everybody has.
      final standing = [for (var i = 0; i < places; i++) i];
      final now = <int?>[for (var i = 0; i < people; i++) 0];
      var size = 40.0;

      Widget screen() => UncontrolledProviderScope(
        container: container,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AppTheme(
            child: Column(
              children: [
                // Without keys, as in the worst list.
                for (final person in standing)
                  PictureAvatar(
                    id: '@$person',
                    name: 'P$person',
                    pictureId: switch (now[person]) {
                      null => null,
                      final version => idOf(person, version),
                    },
                    chatId: null,
                    size: size,
                  ),
              ],
            ),
          ),
        ),
      );

      Future<void> look({required bool isLast}) async {
        // Copies: an answer that comes while one is read lets go of others.
        final shown = [
          for (final avatar in tester.widgetList<AppAvatar>(
            find.byType(AppAvatar),
          ))
            avatar.picture?.clone(),
        ];
        for (final (place, picture) in shown.indexed) {
          final person = standing[place];
          if (now[person] == null) {
            expect(picture, isNull, reason: 'removed by $person');
          }
          if (picture == null) {
            if (isLast) expect(now[person], isNull, reason: 'place $place');
            continue;
          }
          final data = await tester.runAsync(picture.toByteData);
          picture.dispose();
          expect(
            (data!.getUint8(1) / 30).round(),
            person,
            reason: 'the face of somebody else in place $place',
          );
          if (isLast) {
            expect((data.getUint8(0) / 80).round(), now[person]);
          }
        }
      }

      Future<void> answer() async {
        final open = pictures.open;
        if (open.isEmpty) return;
        open.removeAt(random.nextInt(open.length))();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 2)),
        );
      }

      await tester.pumpWidget(screen());
      for (var step = 0; step < 120; step++) {
        switch (random.nextInt(12)) {
          case 0 || 1:
            standing[random.nextInt(places)] = random.nextInt(people);
          case 2 || 3:
            now[random.nextInt(people)] = random.nextInt(versions);
          case 4:
            now[random.nextInt(people)] = null;
          case 5:
            size = size == 40 ? 20 : 40;
          case 6 when step % 3 == 0:
            // Locked and unlocked, or another account.
            stores.last.close();
            pictures = _SlowPictures(files)..here.addAll(pictures.here);
            stores.add(newStore());
            container.invalidate(avatarStoreProvider);
          default:
            await answer();
        }
        await tester.pumpWidget(screen());
        await tester.pump();
        await look(isLast: false);
      }
      for (var i = 0; i < 400 && pictures.open.isNotEmpty; i++) {
        await answer();
        await tester.pump();
        await tester.pump();
      }
      // The last answers are still decoded.
      bool isShown() => tester
          .widgetList<AppAvatar>(find.byType(AppAvatar))
          .indexed
          .every(
            (a) => (a.$2.picture == null) == (now[standing[a.$1]] == null),
          );
      for (var i = 0; i < 20 || isOpeningPicture || !isShown(); i++) {
        if (i > 2000) break;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      await look(isLast: true);
      await tester.pumpWidget(const SizedBox());
      stores.last.close();
      expect(stores.last.bytes, 0);
    });
  }
}
