// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart' show KeptPlace, OrderFacts, OrderRule;
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/orders/order_cards.dart';
import 'package:app_mail/src/store/known_servers.dart';

import '../../../app_matrix/test/support/disk_search.dart';
import 'invented.dart';

export '../../../app_matrix/test/support/disk_search.dart';

/// An account whose every text has a word in it that stands nowhere else.
final class MarkedAccount {
  MarkedAccount(this.word);

  /// Begins with letters that no other word begins with, see [Mark].
  final String word;
  late final String id;
  late final MailBox box;
  late final NewMail mail = _mail(1);

  String text(String what) => '$word$what';
  String address(String what) => '${text(what)}@example.org';

  /// Each by the table and column in which it has to be.
  Map<String, Mark> get marks => {
    for (final what in const [
      'accounts.address',
      'accounts.name',
      'accounts.user_name',
      'accounts.out_user_name', //
      'accounts.in_host', 'accounts.out_host', 'accounts.trusted_servers',
      'accounts.answered_servers',
      'identities.address', 'identities.name', 'identities.reply_to',
      'identities.signature', 'folders.path', 'folders.server_id',
      'mails.message_id', 'mails.provider_id', 'mails.from_address',
      'mails.from_name', 'mails.to_people', 'mails.cc_people',
      'mails.blind_people', 'mails.subject',
      'mails.preview', 'mails.verdict_domain', 'heads.bytes', 'parts.name',
      'parts.content_id', 'entries.sender', 'entries.recipients',
      'pieces.data', 'links.refs', 'links.list_id', 'links.list_name',
      'links.answers_to', 'conversations.name', 'topics.name',
      'logos.domain', 'logos.picture', 'order_facts.facts',
      'order_rules.domain', 'order_rules.words', 'order_rules.pattern',
      'order_hands.domain', 'order_hands.number', 'order_declined.domain',
      'words.text', 'search_index.id',
    ])
      what: Mark('$word $what', text(_wordOf(what))),
    'owner.account_id': Mark('$word id', id),
    // Copies of what stands in a mail or an account.
    for (final (place, source) in const [
      ('own_addresses.address', 'identities.address'),
      ('filed_with.address', 'identities.address'),
      ('conversations.key', 'mails.from_address'),
      ('conversations.domain', 'mails.from_address'),
      ('knots.ref', 'links.refs'),
      ('written_to.person', 'mails.to_people'),
      ('unsubscribed.sender', 'mails.from_address'),
      ('unsubscribed.list', 'links.list_id'),
      ('logo_talks.domain', 'logos.domain'),
      ('conversations.caller', 'mails.from_name'),
      ('filed.caller', 'mails.from_name'),
      ('conversations.bond', 'mails.from_name'),
      ('conversations.together', 'mails.from_name'),
      ('hands.bond', 'mails.from_name'),
      ('apart.likeness', 'mails.from_name'),
    ])
      place: Mark('$word $place', text(_wordOf(source))),
  };

  /// Without signs, which would be written in another way in some places.
  static String _wordOf(String what) => what.replaceAll(RegExp('[._]'), '');

  String _of(String place) => text(_wordOf(place));

  NewMail _mail(int delivery, {bool isAlone = false}) {
    final head = utf8.encode(
      'Received: by mx.example.org id $delivery\r\n'
      'X-Word: ${_of('heads.bytes')}\r\n\r\n',
    );
    return NewMail(
      head: head,
      size: head.length + 5000,
      received: start.add(Duration(days: delivery)),
      messageId: '<${_of('mails.message_id')}${isAlone ? 2 : ''}@example.net>',
      providerId: '${_of('mails.provider_id')}$delivery',
      from: MailAddress.of(
        '${_of('mails.from_address')}@${_of('mails.from_address')}.example',
        _of('mails.from_name'),
      ),
      to: [MailAddress.of('${_of('mails.to_people')}@example.org')!],
      cc: [MailAddress.of('${_of('mails.cc_people')}@example.org')!],
      subject: _of('mails.subject'),
      links: MailLinks(
        references: ['${_of('links.refs')}${isAlone ? 2 : ''}@example.net'],
        listId: delivery % 3 == 2 ? '${_of('links.list_id')}.example' : null,
        listName: _of('links.list_name'),
        answersTo: ['${_of('links.answers_to')}@example.net'],
      ),
    );
  }

  Uint8List _bytes(NewMail mail) => Uint8List(mail.size)
    ..fillRange(0, mail.size, 0x2E)
    ..setAll(0, mail.head)
    ..setAll(mail.head.length + 4000, utf8.encode(_of('pieces.data')));

  Future<void> add(MailStore store) async {
    MailServer server(String place) => MailServer(
      host: '${_of(place)}.example.org',
      port: 993,
      security: TransportSecurity.tls,
    );
    MailServer common(String name) => MailServer(
      host: '$name.example.org',
      port: 993,
      security: TransportSecurity.tls,
    );
    final account = await store.addAccount(
      MailAccount(
        address: '${_of('accounts.address')}@example.org',
        name: _of('accounts.name'),
        userName: _of('accounts.user_name'),
        outgoingUserName: _of('accounts.out_user_name'),
        incoming: server('accounts.in_host'),
        outgoing: server('accounts.out_host'),
        trustedServers: [TrustedServer(_of('accounts.trusted_servers'))],
        answeredServers: {_of('accounts.answered_servers'): null},
      ),
    );
    id = account.id;
    box = await store.box(id);
    // Of the domain, so it has no word of anybody.
    await store.servers.keep('example.org', (
      incoming: common('imap'),
      outgoing: common('smtp'),
      incomingUser: UserNameForm.address,
      outgoingUser: null,
    ));
  }

  /// Fills every column of every table.
  Future<void> fill() async {
    await box.saveIdentity(
      MailIdentity(
        address: '${_of('identities.address')}@example.org',
        name: _of('identities.name'),
        answersTo: '${_of('identities.reply_to')}@example.org',
        signature: _of('identities.signature'),
      ),
    );
    await box.setFolders([
      ListedFolder(path: 'INBOX', role: FolderRole.inbox),
      ListedFolder(
        path: _of('folders.path'),
        serverId: _of('folders.server_id'),
      ),
    ]);
    for (final folder in await box.folders()) {
      await box.openFolder(folder.id, 1);
    }
    final [inbox, other] = await box.folders();
    await box.arrive(inbox.id, {
      1: mail,
      for (var i = 2; i < 40; i++) i: _mail(i),
    });
    await box.arrive(other.id, {1: mail});
    await box.saveContent(
      1,
      preview: _of('mails.preview'),
      words: _of('words.text'),
      parts: [
        MailPart(
          path: '2',
          type: 'image/png',
          name: '${_of('parts.name')}.png',
          size: 9,
          contentId: _of('parts.content_id'),
        ),
      ],
      orders: [OrderFacts(_of('order_facts.facts'))],
    );
    await box.orders.saveRule(
      OrderRule(
        accountId: id,
        domain: _of('order_rules.domain'),
        words: [_of('order_rules.words')],
        pattern: _of('order_rules.pattern'),
      ),
    );
    await box.orders.decline(_of('order_declined.domain'));
    await box.orders.setHand(
      [1],
      (domain: _of('order_hands.domain'), key: _of('order_hands.number')),
      OrderHand.into,
    );
    await box.saveVerdict(
      1,
      SenderVerdict(
        VerdictResult.verified,
        basis: VerdictBasis.ownCheck,
        domain: '${_of('mails.verdict_domain')}.example.net',
        checked: start,
      ),
    );
    await box.unsubscribed.note(
      1,
      Unsubscribed.keyOf(
        mail.from!.address,
        '${_of('links.list_id')}.example',
      )!,
    );
    for (var i = 1; i < 40; i++) {
      await box.saveRaw(i, Stream.value(_bytes(i == 1 ? mail : _mail(i))));
    }
    final talk = (await box.conversations.mail(1))!;
    await box.conversations.nameConversation(
      talk.conversationId,
      _of('conversations.name'),
    );
    await box.logos.keep(
      _of('logos.domain'),
      [talk.conversationId],
      (
        picture: utf8.encode(_of('logos.picture')),
        loaded: start,
        asked: start,
        due: start.add(const Duration(days: 30)),
      ),
    );
    await box.words.startOver(_of('search_index.id'));
    await box.kept.keep(KeptPlace.top, {talk.conversationId: 1});
    // Two lanes, for the user to join.
    final alone = await box.send(
      NewMail(
        head: utf8.encode('Received: by mx.example.org id 61\r\n\r\n'),
        size: 100,
        received: start,
        from: mail.from,
      ),
      Stream.value(
        Uint8List(100)
          ..setAll(0, utf8.encode('Received: by mx.example.org id 61\r\n\r\n')),
      ),
      SendWork(sender: 'x@example.org', recipients: ['x@example.org']),
    );
    final lane = (await box.conversations.mail(alone.mailId))!.laneId;
    // One that is certainly from the user, so its recipient is known.
    final own = utf8.encode('Received: by mx.example.org id 62\r\n\r\n');
    await box.send(
      NewMail(
        head: own,
        size: 100,
        received: start,
        from: MailAddress.of('${_of('identities.address')}@example.org'),
        to: mail.to,
      ),
      Stream.value(Uint8List(100)..setAll(0, own)),
      SendWork(sender: 'x@example.org', recipients: ['x@example.org']),
      blind: [MailAddress.of('${_of('mails.blind_people')}@example.net')!],
    );
    await box.conversations.joinLanes(talk.laneId, lane);
    await box.conversations.nameLane(lane, _of('topics.name'));
    // The first mail of a lane leaves it, and its number is only lent.
    final first = _mail(63, isAlone: true), next = _mail(66, isAlone: true);
    await box.arrive(inbox.id, {63: first, 66: next});
    await box.saveVerdict(
      (await box.allMails()).last.id - 1,
      SenderVerdict(VerdictResult.failed, checked: start),
    );
    // Offices at two houses. Those of one the user has separated.
    await box.arrive(inbox.id, {
      for (final (i, address) in [
        'info@example.net', 'news@example.net', //
        'info@example.com', 'news@example.com',
      ].indexed)
        70 + i: NewMail(
          head: utf8.encode('Received: by mx.example.org id ${70 + i}\r\n\r\n'),
          size: 100,
          received: start.add(const Duration(days: 40)),
          from: MailAddress.of(address, _of('mails.from_name')),
        ),
    });
    await box.conversations.separate(
      (await box.conversations.withPerson('info@example.net'))!.id,
    );
    await box.conversations.keepApart({_of('mails.from_name')});
    await box.enqueue([
      (1, MoveWork(from: inbox.id, to: other.id)),
      (2, const FlagWork(add: MailFlags.seen)),
    ]);
    final outgoing = _mail(60);
    final sent = await box.send(
      outgoing,
      Stream.value(_bytes(outgoing)),
      SendWork(
        sender: '${_of('entries.sender')}@example.org',
        recipients: ['${_of('entries.recipients')}@example.net'],
      ),
    );
    await box.begin([sent.entryId]);
    await box.settle(
      sent.entryId,
      const EntryUnknown(EntryProblem.noConnection),
    );
  }

  /// Does something with every method that writes, and ends with deleting.
  Future<void> useAll() async {
    final [inbox, other] = await box.folders();
    final id = await box.saveIdentity(MailIdentity(address: address('x')));
    await box.removeIdentity(id);
    await box.chooseRole(other.id, FolderRole.archive);
    await box.applyNews(
      FolderNews(
        folderId: inbox.id,
        uidValidity: 1,
        arrived: [ArrivedCopy(90, MailFlags.none, 3)],
        flags: {3: MailFlags.seen},
        gone: [(5, 9)],
        uidNext: 91,
      ),
    );
    await box.savePart(6, '1', Stream.value([1]));
    final [flag] = await box.enqueue([
      (3, const FlagWork(add: MailFlags.seen)),
    ]);
    await box.begin([flag]);
    await box.settle(flag, const EntryFailed(EntryProblem.refused));
    await box.retry(flag);
    await box.cancel([flag]);
    await box.conversations.rebuildConversations();
    for (final one in (await box.conversations.page()).conversations) {
      await box.conversations.nameConversation(one.id, null);
      for (final lane in (await box.conversations.lanes(one.id)).lanes) {
        await box.conversations.separateLanes(lane.id);
        await box.conversations.nameLane(lane.id, null);
      }
    }
    await box.openFolder(inbox.id, 2);
    await box.setFolders([ListedFolder(path: 'INBOX')]);
    await box.forgetLost(DateTime.now().add(const Duration(days: 9)));
    await box.rawStore.cleaned;
  }
}
