// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The list of the app over a real desk: whatever the user joins, separates,
// keeps at a place or throws away, every conversation by mail is one row of it.

import 'package:app/src/address_book/address_book.dart';
import 'package:app/src/chats/partings.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../packages/app_mail/test/support/desk_world.dart';
import 'support/fake_account.dart';

void main() {
  test('every conversation by mail is one row', () async {
    for (var seed = 100; seed < 103; seed++) {
      final world = DeskWorld(seed);
      await world.begin();
      try {
        await world.look();
        for (var i = 0; i < 25; i++) {
          await world.step();
          await world.look();
          final container = ProviderContainer(
            overrides: [
              mailDeskProvider.overrideWithValue(world.desk),
              bookedPeopleProvider.overrideWithValue(
                BookedPeople(AddressBook.none, joined: JoinedPeople.none),
              ),
              openChatProvider.overrideWithBuild((_, _) => null),
              quietOpenProvider.overrideWithBuild((_, _) => false),
              awayChatsProvider.overrideWithValue(const <String>{}),
              joinedPeopleProvider.overrideWithBuild(
                (_, _) => JoinedPeople.none,
              ),
              chatsProvider.overrideWithBuild(
                (_, _) => [
                  chat('new', name: 'New', last: message('new')),
                  chat('none', name: 'None'),
                ],
              ),
            ],
          );
          final rows = container.read(listedIdsProvider);
          expect(rows.toSet(), hasLength(rows.length), reason: 'a row twice');
          expect(
            {
              for (final id in rows)
                if (MailTalk.isIdOf(id)) id,
            },
            {for (final talk in world.desk.talks) talk.id},
            reason: 'seed $seed: ${world.log.last}',
          );
          container.dispose();
        }
      } finally {
        await world.end();
      }
    }
    // Each desk has files of its own.
  }, timeout: const Timeout(Duration(minutes: 5)));
}
