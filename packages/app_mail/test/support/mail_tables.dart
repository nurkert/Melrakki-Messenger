// SPDX-License-Identifier: AGPL-3.0-or-later

/// Every table and column that holds something of a mail account: why it is
/// there, also on a workplace device, and when it goes. The list for chats is
/// `kept_tables.dart` in `app_matrix`.
///
/// `accounts_test.dart` compares it with the databases as they are really
/// opened, and looks in each of these tables for the data of another account.
/// So whoever adds a table or a column has to say here what it is for.
library;

typedef MailTable = ({
  String why,
  String goes,

  /// On a workplace device.
  String goesAtWork,
  Map<String, String> columns,
});

const _withAccount = 'with the account';
const _withMail = 'with the mail';
const _afterDays = 'after the days, with the mail';

/// See `KnownServers.most`.
const mostDomains = 100;

/// See `MailLimits.trustedServers`.
const mostAnswers = 20;

/// By the kind of database.
const Map<String, Map<String, MailTable>> mailTables = {
  'mail': {
    'accounts': (
      why: 'the accounts of the user and where their servers are',
      goes: 'last of all when the account is removed',
      goesAtWork: _withAccount,
      columns: {
        'number': 'names the files of the account, never given again',
        'id': 'random; the secrets are stored under it elsewhere',
        'address': 'of the user',
        'name': 'chosen by the user',
        'user_name': 'for signing in',
        'out_user_name': 'for sending, if it is another one',
        'in_host': 'the server for reading',
        'in_port': '',
        'in_security': 'never none',
        'out_host': 'the server for sending',
        'out_port': '',
        'out_security': 'never none',
        'sign_in': 'password or in the browser; not the password',
        'sent_copy': 'who stores sent mails',
        'trusted_servers': 'whose word on senders counts, and where it stands',
        'answered_servers':
            'those the user does not trust, and until when nobody asks; goes '
            'with a yes, at another provider, or for $mostAnswers newer ones',
        'has_old_verdicts': 'what was found out with others has to go first',
        'checks_senders': 'whether by itself when a mail arrives',
        'is_leaving': 'is being removed, and nobody sees it',
      },
    ),
    'known_servers': (
      why:
          'where signing in has worked for a domain, so that the next account '
          'there is easy; no address, no name and no password',
      goes:
          'with the vault, or when $mostDomains newer ones are there; not with '
          'an account',
      goesAtWork: 'never there: such a device has no mail yet',
      columns: {
        'number': 'which is the newest',
        'domain': 'of the addresses',
        'in_host': 'the server for reading',
        'in_port': '',
        'in_security': 'never none',
        'in_user': 'whether the whole address signs in or its first part',
        'out_host': 'the server for sending',
        'out_port': '',
        'out_security': 'never none',
        'out_user': 'as in_user',
      },
    ),
    'own_addresses': (
      why: 'the addresses the user writes from, for the other accounts',
      goes: 'when the user deletes one, or with the account',
      goesAtWork: 'as elsewhere',
      columns: {'account_id': '', 'address': ''},
    ),
    'filed_with': (
      why: 'with which of them the mails of an account were filed',
      goes: 'when they were filed anew, or with the account of either',
      goesAtWork: 'as elsewhere',
      columns: {
        'account_id': 'whose mails',
        'address': 'of any account; empty for one that is gone',
        'is_certain': 'no while the mails are filed anew',
      },
    ),
  },
  'mail_N': {
    'owner': (
      why: 'so that no other account opens this file',
      goes: _withAccount,
      goesAtWork: _withAccount,
      columns: {
        'account_id': 'random',
        'mailbox':
            'the server and the name of the user there, which the account has '
            'as well: numbers of another one do not count',
      },
    ),
    'identities': (
      why: 'the addresses the user writes from',
      goes: 'when the user deletes one, or with the account',
      goesAtWork: 'as elsewhere',
      columns: {
        'id': 'random',
        'address': '',
        'name': '',
        'reply_to': '',
        'signature': '',
        'is_default': '',
        'is_retired': 'whether only mails that were sent still need it',
      },
    ),
    'folders': (
      why: 'the folders of the server and how far each is known',
      goes: 'with the folder on the server',
      goesAtWork: 'with the folder on the server; names only',
      columns: {
        'id': 'of this row',
        'path': 'the name on the server',
        'delimiter': 'between the parts of the name',
        'role': 'as the server says',
        'chosen_role': 'as the user says',
        'server_id': 'as the server names it for good',
        'can_open': '',
        'uid_validity': 'under which its UIDs count',
        'uid_next': 'how far it is known',
        'mod_seq': 'how far its changes are known',
        'hides': 'whether conversations leave out its mails',
        'is_sent': 'whether it holds what the user has sent',
      },
    ),
    'mails': (
      why: 'what a list shows of a mail',
      goes: 'once it has left all folders of the server',
      goesAtWork: 'after the days, or before with its last folder',
      columns: {
        'id': 'of this row, never given again',
        'received_at': 'when the server got it',
        'written_at': 'what the sender claims',
        'size': '',
        'message_id': 'what the sender claims',
        'provider_id': 'as the provider names it in all folders',
        'from_address': '',
        'from_name': '',
        'to_people': '',
        'cc_people': '',
        'people_count': '',
        'subject': '',
        'preview': 'the first words',
        'attachments': 'how many',
        'verdict': 'who really sent it',
        'verdict_basis': 'by what',
        'verdict_domain': 'the domain that has signed',
        'verdict_reasons': 'our own words, none of the mail',
        'verdict_covered': 'names of headers, from a list of our own',
        'verdict_at': 'when it was checked',
        'verdict_asked_for': 'whether by a press of the user',
        'lost_at': 'since when it is in no folder',
        'check_due': 'when its sender can be looked at',
        'was_sent': 'whether it is known to be from the user',
        'blind_people': 'who got a blind copy of an own mail',
        'is_hidden': 'whether conversations leave it out',
        'is_unread': 'as it was in its last folder',
      },
    ),
    'heads': (
      why: 'the header block, by which copies are recognised',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {'mail_id': '', 'size': '', 'bytes': 'as they came'},
    ),
    'words': (
      why:
          'what the sender wrote, without what is quoted, so that it can be '
          'found; folded it lies in the index beside this file as well',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {'mail_id': '', 'text': ''},
    ),
    'search_due': (
      why: 'what the index of the search has not seen yet',
      goes: 'once it has',
      goesAtWork: 'the same, and after the days; numbers only',
      columns: {'number': 'which change is the last', 'mail_id': ''},
    ),
    'search_index': (
      why: 'for which index the notes are',
      goes: 'with the index',
      goesAtWork: 'with the index',
      columns: {
        'id': 'random',
        'rewritten_at': 'when the files were written anew after a deletion',
      },
    ),
    'links': (
      why: 'to which mails, people and list it belongs, as the sender claims',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {
        'mail_id': '',
        'refs': 'the Message-IDs of earlier mails',
        'list_id': '',
        'list_name': '',
        'answers_to': 'addresses, for writing only',
        'read_with':
            'by which rules the header block was read, or how often that is '
            'still tried',
        'is_machine_made': 'whether it says that a program has sent it',
      },
    ),
    'written_to': (
      why: 'to whom the user has written, to notice who only looks like them',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {
        'mail_id': 'the mail of the user',
        'person': 'the address, as it is compared',
        'name_look': 'the name, in letters that stand for all that look alike',
        'name_look2': 'the same without the difference of capitals',
        'domain': 'of its owner',
        'domain_look': 'the same as it looks',
      },
    ),
    'unsubscribed': (
      why: 'from which lists the user has unsubscribed, to say so in the menu',
      goes: 'when the mail for it is taken back, or with the account',
      goesAtWork: 'after the days, by when it was done',
      columns: {
        'sender': 'the address, as it is compared',
        'list': 'its ID, or empty',
        'ended_at': 'when it was done',
        'mail_id': 'the mail that asked for it, if one did',
      },
    ),
    'conversations': (
      why: 'with whom there are mails',
      goes:
          'with the last mail, unless the user has named it or keeps it at a '
          'place',
      goesAtWork: 'with the last mail, with its name',
      columns: {
        'id': 'of this row, never given again',
        'kind': '',
        'key': 'the address of the person or the ID of the list',
        'domain': 'of its owner, to find what is alike',
        'name': 'chosen by the user',
        'side': 'the user has joined it with all that have the same number',
        'bond': 'the domain and name by which others belong to it',
        'caller': 'the name that its sender uses, to find it by',
        'together': 'the bond or side that counts',
        'talk_id': 'the oldest one of these, which stands for all',
      },
    ),
    'hands': (
      why: 'what the user has joined or parted, also for who comes later',
      goes: 'when the user takes it back, or with the account',
      goesAtWork: 'with the last mail of all that have the bond',
      columns: {'bond': 'as in the conversation', 'side': 'null if parted'},
    ),
    'apart': (
      why: 'by which names nothing is to be proposed as one again',
      goes: 'when the user takes it back, or with the account',
      goesAtWork: 'with the last mail of all that are called so',
      columns: {'likeness': 'a name or a part of a domain, in small letters'},
    ),
    'sides': (
      why: 'gives the numbers of what the user joins',
      goes: 'at the end of the same step; SQLite remembers the last number',
      goesAtWork: 'as elsewhere',
      columns: {'id': ''},
    ),
    'unsettled': (
      why: 'whose mails have changed in a step',
      goes: 'at the end of the same step',
      goesAtWork: 'as elsewhere',
      columns: {'conversation_id': ''},
    ),
    'talk_counts': (
      why: 'the numbers of all that are one conversation in the list',
      goes: 'with its last mail that is shown',
      goesAtWork: _afterDays,
      columns: {
        'talk_id': '',
        'mails': '',
        'unread': '',
        'newest_at': '',
        'newest_id': '',
      },
    ),
    'logos': (
      why: 'the logo of who writes, from the website of the domain',
      goes: 'with the last conversation that could show it',
      goesAtWork: _afterDays,
      columns: {
        'domain': 'the part that belongs to somebody',
        'picture': 'drawn anew; empty if there was none',
        'loaded_at': 'when that came',
        'asked_at': 'when the website was asked',
        'due_at': 'when it may be asked again',
      },
    ),
    'logo_talks': (
      why: 'which conversations a logo is for, to let it go with them',
      goes: 'with the conversation',
      goesAtWork: _afterDays,
      columns: {'conversation_id': '', 'domain': 'as in the logo'},
    ),
    'kept': (
      why: 'the conversations at the top and at the end of the list',
      goes: 'when the user takes it from there, or with the account',
      goesAtWork: 'with the last mail; the app has no mail there',
      columns: {
        'conversation_id': 'which one',
        'place': 'the top or the end',
        'number': 'its order among the chats and conversations there',
      },
    ),
    'order_facts': (
      why: 'what a mail says about orders, to put them together as a card',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {
        'mail_id': '',
        'facts':
            'number, status, price, things, the address of a picture, and '
            'whether a script or marks in the text say it; '
            'empty if it says nothing',
      },
    ),
    'order_rules': (
      why: 'for which domains the user wants such cards, and how',
      goes: 'when the user removes it, or with the account',
      goesAtWork: 'with the last mail from there',
      columns: {
        'domain': 'as it stands in the sender',
        'reads_data': 'whether data for programs counts',
        'words': 'which stand before the number in the subject',
        'pattern': 'for the subject, typed in by the user',
        'is_on': '',
      },
    ),
    'order_hands': (
      why: 'what the user has put to a card, taken out or taken apart',
      goes: 'with the mail, or when the user takes it back',
      goesAtWork: _afterDays,
      columns: {
        'mail_id': '',
        'domain': 'of the card',
        'number': 'of the order',
        'hand': 'which of the three',
      },
    ),
    'order_declined': (
      why: 'for which domains no rule is to be proposed again',
      goes: 'when the user takes it back, or with the account',
      goesAtWork: 'with the last mail from there',
      columns: {'domain': 'as it stands in the sender'},
    ),
    'topics': (
      why: 'the numbers of the lanes, also of those that have joined another',
      goes: 'with the last mail of the lane',
      goesAtWork: _afterDays,
      columns: {
        'id': 'never given again',
        'conversation_id': 'to which it belongs, wherever the mail is',
        'mail_id': 'a mail of the lane, by which it is found',
        'name': 'chosen by the user',
      },
    ),
    'loans': (
      why: 'who had the number of a lane before, to give it back',
      goes: 'when that mail comes back, or with it',
      goesAtWork: _afterDays,
      columns: {'id': 'for the order', 'topic_id': '', 'mail_id': ''},
    ),
    'joined': (
      why: 'lanes that the user has joined',
      goes: 'with the last mail of either, or when the user separates them',
      goesAtWork: _afterDays,
      columns: {'topic_id': '', 'other_id': ''},
    ),
    'filed': (
      why: 'the conversation and the lane of a mail',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {
        'mail_id': '',
        'conversation_id': '',
        'lane_id': '',
        'state': 'shown, a copy of one that is, or hidden',
        'received_at': 'as in the mail, for the order',
        'is_unread': '',
        'is_own': 'whether it says that the user wrote it',
        'caller': 'the name of the sender, as it is compared',
        'is_plain': 'whether a person may have sent it',
        'rules': 'by which rules it was filed',
      },
    ),
    'knots': (
      why: 'which mails have or name a Message-ID',
      goes: 'when the mail goes or is hidden',
      goesAtWork: _afterDays,
      columns: {
        'ref': 'the Message-ID',
        'kind': '',
        'conversation_id': '',
        'mail_id': '',
      },
    ),
    'conversation_counts': (
      why: 'the numbers of a conversation in the list',
      goes: 'with its last mail that is shown',
      goesAtWork: _afterDays,
      columns: {
        'conversation_id': '',
        'mails': '',
        'unread': '',
        'newest_at': '',
        'newest_id': '',
      },
    ),
    'lane_counts': (
      why: 'the same for a lane',
      goes: 'with its last mail that is shown',
      goesAtWork: _afterDays,
      columns: {
        'lane_id': '',
        'conversation_id': '',
        'mails': '',
        'unread': '',
        'newest_at': '',
        'newest_id': '',
      },
    ),
    'parts': (
      why: 'the files in a mail',
      goes: _withMail,
      goesAtWork: _afterDays,
      columns: {
        'mail_id': '',
        'position': '',
        'path': 'where in the mail',
        'type': 'what the sender claims',
        'name': 'of the file',
        'size': '',
        'content_id': 'by which the text shows a picture',
        'is_inline': '',
      },
    ),
    'places': (
      why: 'where a mail is on the server',
      goes: 'when it leaves that folder',
      goesAtWork: _afterDays,
      columns: {
        'folder_id': '',
        'uid_validity': 'as in the folder',
        'uid': '',
        'mail_id': '',
        'received_at': 'as in the mail, for the order',
        'flags': 'as the server says',
        'shown_flags': 'with what waits in the queue',
        'is_leaving': 'a move away from here waits',
        'is_looked':
            'known only because somebody has looked into the folder, so it '
            'stands in no conversation',
      },
    ),
    'entries': (
      why: 'what the server is to be told, also mails to be sent',
      goes: 'when it is done or taken back',
      goesAtWork:
          'as elsewhere: a mail that was not sent is never dropped. A mark or '
          'a move that was refused goes with its mail',
      columns: {
        'id': 'of this row',
        'mail_id': '',
        'kind': '',
        'state': '',
        'due_at': '',
        'tries': '',
        'problem': 'one of our words, none of the server',
        'from_folder': '',
        'to_folder': '',
        'add_flags': '',
        'remove_flags': '',
        'sender': '',
        'recipients': 'also those of Bcc',
        'places': 'where the mail was when it began',
        'about_mail': 'another mail that is marked once this one is out',
        'about_flags': 'its marks',
        'most': 'how many copies a move takes',
        'by_content': 'it was begun at another mailbox',
      },
    ),
  },
  'mail_N_raw': {
    'owner': (
      why: 'so that no other account opens this file',
      goes: _withAccount,
      goesAtWork: _withAccount,
      columns: {'account_id': 'random'},
    ),
    'files': (
      why: 'which bytes of mails are here',
      goes: 'with the mail, or to make room',
      goesAtWork: 'the same, and after the days',
      columns: {
        'id': '',
        'mail_id': '',
        'part': 'the whole mail or one part',
        'size': '',
        'used_at': 'when it was last looked at',
      },
    ),
    'pieces': (
      why: 'the bytes, as they came',
      goes: 'with their file',
      goesAtWork: 'with their file',
      columns: {'file_id': '', 'position': '', 'data': ''},
    ),
    'unfinished': (
      why: 'what is still to be deleted, or not whole yet',
      goes: 'at once, or with the next start',
      goesAtWork: 'the same',
      columns: {'id': 'of a file; says nothing else'},
    ),
  },
};

const howToListMails =
    'packages/app_mail/test/support/mail_tables.dart does not name what is '
    'stored, or it names something that is not there. Say there why it is '
    'stored and when it goes, let accounts_test.dart fill it for two accounts, '
    'and make sure that MailBox.dropOld and forgetLost reach it.';
