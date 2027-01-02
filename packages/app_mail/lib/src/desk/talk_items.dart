// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../content/mail_head.dart';
import '../content/mail_reader.dart';
import '../store/mail_box.dart';
import '../store/mail_entries.dart';
import '../store/mail_values.dart';
import '../store/unsubscribed.dart';
import '../talks/conversation_values.dart';
import '../talks/filing_rules.dart' show Identities;
import '../talks/hidden_senders.dart';
import '../talks/sender_names.dart';
import '../unsubscribe/ways.dart';

/// What an answer to a mail needs of its header block, and the ways to get no
/// more of its kind.
typedef AnswerHead = ({
  MailContact? answersTo,
  List<MailContact> others,

  /// Of the user, whose address in them decides from where an answer goes.
  List<String> own,
  List<String> references,
  List<UnsubscribeWay> ways,
  String? listId,
  String? answeredId,
});

/// Puts the mails of one account into the words of the interface.
final class TalkItems {
  TalkItems(this._accountId, this._box, {this.mostHeads = 4000});

  final String _accountId;
  final MailBox _box;

  /// From which the user writes here, that of the account first.
  List<String> get addresses => _addresses;
  List<String> _addresses = const [];
  set addresses(List<String> addresses) {
    _addresses = addresses;
    // Who counts as the user in them is another question now.
    _heads.clear();
  }

  /// Another account has other addresses now, and they are the user's here too.
  void forgetHeads() => _heads.clear();

  /// The one of [addresses] to which [head] was written, or from which the user
  /// has written it.
  String answersFrom(AnswerHead? head) {
    final identities = Identities();
    for (final one in head?.own ?? const <String>[]) {
      for (final address in addresses) {
        if (identities.of(address) == one) return address;
      }
    }
    return addresses.firstOrNull ?? '';
  }

  /// Header blocks never change, so each is read once.
  final _heads = <int, AnswerHead>{};

  /// So many are kept beside those that are asked for.
  final int mostHeads;

  static String talkId(String accountId, int conversationId) =>
      '${MailTalk.idPrefix}$accountId:$conversationId';

  /// The account and the number behind the ID of a conversation.
  static (String accountId, int id)? partsOf(String talkId) {
    final at = talkId.lastIndexOf(':');
    if (!MailTalk.isIdOf(talkId) || at < MailTalk.idPrefix.length) return null;
    final id = int.tryParse(talkId.substring(at + 1));
    return id == null
        ? null
        : (talkId.substring(MailTalk.idPrefix.length, at), id);
  }

  /// Null if it shows nothing at the moment.
  Future<MailTalk?> talk(
    MailConversation conversation, {
    Map<int, MailEntry>? sends,
  }) async {
    final newest = conversation.newest;
    if (newest == null) return null;
    final filed = await _box.conversations.mail(newest.id);
    if (filed == null) return null;
    final [item] = await items([filed], sends: sends);
    // An answer of the user does not hide what the sender has said.
    final received = filed.isOwn && conversation.count > 1
        ? await _box.conversations.received(conversation.id)
        : null;
    final address = conversation.kind == ConversationKind.person
        ? conversation.address
        : conversation.key;
    final name = _nameOf(conversation, newest.from);
    return MailTalk(
      id: talkId(_accountId, conversation.id),
      accountId: _accountId,
      kind: conversation.kind,
      address: address,
      addresses: conversation.addresses,
      name: name == address || name == _readable(address) ? null : name,
      ownName: conversation.name,
      claimedName: conversation.claimedNames.firstOrNull,
      receivedMark: received?.mail.senderMark,
      hasReceived: !filed.isOwn || received != null,
      count: conversation.count,
      unread: conversation.unread,
      newest: item,
      subscription: received == null
          ? item.subscription
          : (await items([received], sends: const {})).single.subscription,
      logo: switch (await _box.logos.of(conversation.id, conversation.kind)) {
        null => null,
        (:final domain, :final loaded) => SenderLogo(domain, loaded),
      },
    );
  }

  static String? _readable(String address) => switch (hiddenSender(address)) {
    null => null,
    (:final local, :final domain) => '$local@$domain',
  };

  static String? _nameOf(MailConversation talk, MailAddress? newest) {
    final MailConversation(:name, :claimedNames, :address, :key) = talk;
    return switch (talk.kind) {
      ConversationKind.person => talkName(
        chosen: name,
        names: claimedNames,
        address: address,
      ),
      // One whose name and ID say nothing is called after who wrote last.
      ConversationKind.list =>
        name ??
            claimedNames.firstOrNull ??
            (realListName(key.split('.').first) != null || newest == null
                ? null
                : talkName(names: [newest.name], address: newest.address)),
      _ => name,
    };
  }

  /// What is to be sent, by the mail.
  Future<Map<int, MailEntry>> sends() async => {
    for (final entry in await _box.sends()) entry.mailId: entry,
  };

  /// With [isSpam] they lie in the folder for spam: nobody is asked for their
  /// senders then, and nobody unsubscribes by them.
  Future<List<MailItem>> items(
    List<FiledMail> filed, {
    Map<int, MailEntry>? sends,
    bool isSpam = false,
  }) async {
    final waiting = sends ?? await this.sends();
    // Never of those that are asked for now: without its head a mail could not
    // be answered, and all of them would be read again with the next one.
    if (_heads.length > mostHeads) {
      final asked = {for (final one in filed) one.mail.id};
      _heads.removeWhere((id, _) => !asked.contains(id));
    }
    await _readHeads([
      for (final one in filed)
        if (!_heads.containsKey(one.mail.id)) one.mail,
    ]);
    final ended =
        filed.any((one) => _heads[one.mail.id]?.ways.isNotEmpty ?? false)
        ? await _box.unsubscribed.all()
        : const <(String, String), DateTime>{};
    return [
      for (final one in filed)
        _item(one, waiting[one.mail.id], ended, isSpam: isSpam),
    ];
  }

  MailItem _item(
    FiledMail filed,
    MailEntry? send,
    Map<(String, String), DateTime> ended, {
    required bool isSpam,
  }) {
    final mail = filed.mail;
    final head = _heads[mail.id];
    final verdict = mail.verdict;
    return MailItem(
      id: '${mail.id}',
      laneId: '${filed.laneId}',
      subject: mail.subject,
      preview: mail.preview,
      time: mail.received,
      size: mail.size,
      from: mail.from == null ? null : _contact(mail.from!),
      to: mail.to.map(_contact).toList(),
      cc: mail.cc.map(_contact).toList(),
      bcc: mail.blind.map(_contact).toList(),
      peopleCount: mail.peopleCount,
      isOwn: filed.isOwn,
      isUnread: !filed.isOwn && !filed.flags.has(MailFlag.seen),
      mark: mail.senderMark,
      reasons: mail.wasSent ? const [] : verdict?.reasons ?? const [],
      domain: verdict?.domain,
      // Our own look at a foreign signature asks nobody for its key.
      passedBy:
          !mail.wasSent &&
              verdict?.basis == VerdictBasis.providerHeader &&
              verdict!.reasons.contains(VerdictReason.otherDomain)
          ? verdict.domain
          : null,
      mayCheck:
          !mail.wasSent &&
          !isSpam &&
          (verdict == null || verdict.reasons.contains(VerdictReason.noAnswer)),
      answersTo: head?.answersTo,
      answersFrom: answersFrom(head),
      others: head?.others ?? const [],
      fileCount: mail.attachments,
      sending: switch (send?.state) {
        null => MailSendState.sent,
        EntryState.waiting => MailSendState.waiting,
        EntryState.onItsWay => MailSendState.onItsWay,
        EntryState.unknown => MailSendState.unknown,
        EntryState.failed => MailSendState.notSent,
      },
      sendingProblem: problemOf(send?.problem),
      sendsAt: send?.state == EntryState.waiting && send?.tries == 0
          ? send?.due
          : null,
      isSpam: isSpam,
      isForwarded: filed.flags.has(MailFlag.forwarded),
      messageId: mail.messageId,
      answeredId: head?.answeredId,
      subscription: filed.isOwn || isSpam || head == null || head.ways.isEmpty
          ? null
          : MailSubscription(
              '${mail.id}',
              ended: ended[Unsubscribed.keyOf(mail.from?.address, head.listId)],
            ),
    );
  }

  static MailFailure? problemOf(EntryProblem? problem) => switch (problem) {
    null => null,
    EntryProblem.noConnection => MailFailure.noConnection,
    EntryProblem.signIn => MailFailure.wrongPassword,
    EntryProblem.refused => MailFailure.refused,
    EntryProblem.recipientRefused => MailFailure.recipientRefused,
    EntryProblem.senderRefused => MailFailure.senderRefused,
    EntryProblem.tooLarge => MailFailure.tooLarge,
    EntryProblem.folderGone => MailFailure.noFolder,
    EntryProblem.interrupted => MailFailure.noConnection,
  };

  static MailContact _contact(MailAddress one) =>
      MailContact(one.address, one.name);

  Future<AnswerHead?> headOf(StoredMail mail) async {
    await _readHeads([if (!_heads.containsKey(mail.id)) mail]);
    return _heads[mail.id];
  }

  Future<void> _readHeads(List<StoredMail> mails) async {
    if (mails.isEmpty) return;
    // In one go: while much is written, each question waits for its turn.
    final heads = await _box.heads([for (final mail in mails) mail.id]);
    final found = <(StoredMail, Uint8List)>[
      for (final mail in mails)
        if (heads[mail.id] case final head?) (mail, head),
    ];
    final read = await readHeads([for (final (_, head) in found) head]);
    for (final (i, (mail, _)) in found.indexed) {
      if (read[i] case final head?) _heads[mail.id] = _answer(mail, head);
    }
  }

  /// A mail of the user is answered to whom it went. Otherwise `Reply-To`
  /// decides, then the list, then the sender.
  AnswerHead _answer(StoredMail mail, MailHead head) {
    bool isOther(MailPerson person) =>
        person.isValid && !_box.checks.isOfUser(person.address);
    MailContact of(MailPerson person) =>
        MailContact(person.address, person.name);
    final sender = head.author;
    final isOwn = sender != null && _box.checks.isOfUser(sender.address);
    final received = [...head.to, ...head.cc];
    final first = isOwn
        ? received.where(isOther).firstOrNull ??
              // The user has written to nobody else.
              received.where((person) => person.isValid).firstOrNull
        : head.replyTo.where((person) => person.isValid).firstOrNull ??
              head.list?.post ??
              sender;
    final seen = {?first?.identity};
    final others = [
      for (final person in [
        if (!isOwn) ...head.replyTo,
        // Whoever wants answers elsewhere gets none at the other address.
        if (!isOwn && head.replyTo.every((one) => !one.isValid)) ?sender,
        ...received,
      ])
        if (isOther(person) &&
            (isOwn || !isHiddenAddress(person.address, person.name)) &&
            seen.add(person.identity!))
          of(person),
    ];
    final identities = Identities();
    final before = {...head.references, ...head.inReplyTo}.toList();
    return (
      answersTo: first == null ? null : of(first),
      others: others,
      own: [
        for (final person in isOwn ? [sender] : received)
          if (_box.checks.isOfUser(person.address))
            ?identities.of(person.address),
      ],
      // The first one and the last ones are enough to find the thread.
      references: [
        if (before.length > 20) before.first,
        ...before.skip(before.length > 20 ? before.length - 19 : 0),
        ?head.messageId,
      ],
      ways: waysIn(head.unsubscribe),
      listId: head.list?.id,
      answeredId: head.inReplyTo.lastOrNull,
    );
  }
}
