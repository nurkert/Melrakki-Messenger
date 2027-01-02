// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show isOfService;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../address_book/address_book.dart';
import '../chats/session_providers.dart';
import '../mail/mail_providers.dart';

/// Whether [talk] can be one with the chats of a person: not a list, nobody
/// unclear, and not a service, which writes from an office or can be
/// unsubscribed from.
bool canJoinWithChat(MailTalk talk) =>
    contactsOfMail(talk).isNotEmpty &&
    talk.subscription == null &&
    !isOfService(talk.address);

/// Mails that say they come from the person of a chat and do not, by the ID of
/// the chat. They stand nowhere in the conversation; this is the way to them.
final falseMailsProvider = FutureProvider.autoDispose
    .family<List<FalseMails>, String>((ref, chatId) async {
      final addresses = {
        for (final talk in ref.watch(mailsBesideProvider(chatId)))
          ...talk.addresses.followedBy([talk.address]),
      };
      final accounts = ref.watch(mailNowProvider).accounts;
      final desk = ref.watch(mailDeskProvider);
      if (addresses.isEmpty || desk == null) return const [];
      final found = <FalseMails>[];
      for (final account in accounts) {
        try {
          if (await desk.falseMailsFrom(account.id, addresses)
              case final one?) {
            found.add(one);
          }
        } on MailException {
          // The account was removed meanwhile.
        }
      }
      return found;
    });

/// The conversations by mail with people whom the user has joined, also those
/// that are so old that the list has not loaded them yet.
final personMailsProvider = NotifierProvider<PersonMails, List<MailTalk>>(
  PersonMails.new,
);

final class PersonMails extends Notifier<List<MailTalk>> {
  List<MailTalk> _older = const [];
  bool _isLooking = false, _looksAgain = false;

  @override
  List<MailTalk> build() {
    final people = ref.watch(joinedPeopleProvider);
    final now = ref.watch(mailNowProvider);
    if (!people.all.any((one) => one.contacts.any(isMailContact))) {
      return const [];
    }
    final talks = ref.watch(mailTalksProvider);
    final here = {for (final talk in talks) talk.id};
    final accounts = {for (final account in now.accounts) account.id};
    if (now.hasMore) scheduleMicrotask(_look);
    final book = ref.watch(
      bookedPeopleProvider.select((people) => people.book),
    );
    return [
      for (final talk in talks)
        if (people.ofMail(talk) != null) talk,
      if (now.hasMore)
        for (final talk in _older)
          if (!here.contains(talk.id) &&
              accounts.contains(talk.accountId) &&
              people.ofMail(talk) != null)
            talk.inBook(book),
    ];
  }

  /// Asks the vault for those that the list does not have. Few people are joined
  /// with an address, so this is asked after every change.
  Future<void> _look() async {
    if (_isLooking) {
      _looksAgain = true;
      return;
    }
    if (!ref.mounted) return;
    _isLooking = true;
    try {
      final desk = ref.read(mailDeskProvider);
      final found = <String, MailTalk>{};
      for (final account in desk?.accounts ?? const <OwnMailAccount>[]) {
        final here = {
          for (final talk in desk!.talks)
            if (talk.accountId == account.id) ...contactsOfMail(talk),
        };
        for (final person in ref.read(joinedPeopleProvider).all) {
          for (final contact in person.contacts) {
            final address = addressOfContact(contact);
            if (address == null || here.contains(contact)) continue;
            final talk = await desk.talkWith(account.id, address);
            if (!ref.mounted) return;
            if (talk != null) found[talk.id] = talk;
          }
        }
      }
      final isSame =
          found.length == _older.length &&
          _older.every(
            (talk) =>
                found[talk.id]?.newest.id == talk.newest.id &&
                found[talk.id]?.unread == talk.unread,
          );
      if (isSame) return;
      _older = [...found.values];
      ref.invalidateSelf();
    } on MailException {
      // Those that are known stay. The next change asks again.
    } finally {
      _isLooking = false;
      if (_looksAgain) {
        _looksAgain = false;
        unawaited(_look());
      }
    }
  }
}
