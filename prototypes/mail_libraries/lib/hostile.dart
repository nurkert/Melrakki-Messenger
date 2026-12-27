// SPDX-License-Identifier: AGPL-3.0-or-later
// What a hostile server can do, as plans for server/mail/faults.py.

/// The beginning of an ordinary IMAP server.
const imapStart = [
  [r'^\S+ (LOGIN|AUTHENTICATE)', '{tag} OK signed in\r\n'],
  [r'^\S+ CAPABILITY', '* CAPABILITY IMAP4rev1 IDLE UIDPLUS\r\n{tag} OK done\r\n'],
];
const smtpStart = [
  ['^EHLO', '250-example.org\r\n250 AUTH PLAIN LOGIN\r\n'],
  ['^AUTH', '235 fine\r\n'],
];

Map<String, Object?> imapPlan(Object? answer, {Object? greeting}) => {
      'greeting': greeting ?? '* OK hello\r\n',
      'script': [
        ...imapStart,
        [r'^\S+ (UID FETCH|FETCH|SELECT|LIST)', answer],
      ],
    };

Map<String, Object?> smtpPlan(String at, Object? answer) => {
      'greeting': at == 'greeting' ? answer : '220 hello\r\n',
      'script': [
        if (at == 'EHLO' || at == 'AUTH') ['^$at', answer],
        ...smtpStart,
        [at == 'greeting' ? '^x' : '^$at', answer],
        ['^MAIL', '250 fine\r\n'],
        ['^RCPT', '250 fine\r\n'],
        ['^DATA', '354 go on\r\n'],
        [r'^\.$', '250 taken\r\n'],
      ],
    };

/// Answers to a FETCH that never end or are made to cost much.
final Map<String, Object?> expensive = {
  'endless line': ['* 1 FETCH (FLAGS (', {'repeat': 'aaaaaaaa'}],
  'endless line of words': ['* 1 FETCH (FLAGS (', {'repeat': 'a '}],
  'endless quoted text': ['* 1 FETCH (ENVELOPE ("', {'repeat': 'aaaaaaaa'}],
  'endless brackets': ['* 1 FETCH ', {'repeat': '('}],
  'brackets 1,000,000 deep': ['* 1 FETCH ', {'repeat': '(', 'times': 1000000}, {'repeat': ')', 'times': 1000000}, '\r\n{tag} OK done\r\n'],
  'literal of 4 GB': ['* 1 FETCH (UID 1 BODY[] {4294967296}\r\n', {'repeat': 'aaaaaaaa'}],
  'literal of 100 MB': ['* 1 FETCH (UID 1 BODY[] {100000000}\r\n', {'repeat': 'a', 'times': 100000000}, ')\r\n{tag} OK done\r\n'],
  'literals of 4 MB without end': [
    for (var i = 1; i < 200; i++) ...['* $i FETCH (UID $i BODY[] {4000000}\r\n', {'repeat': 'a', 'times': 4000000}, ')\r\n'],
  ],
  'literals of 1 MB without end': [
    for (var i = 1; i < 800; i++) ...['* $i FETCH (UID $i BODY[] {1000000}\r\n', {'repeat': 'a', 'times': 1000000}, ')\r\n'],
  ],
  'lists of 190,000 flags without end': [
    for (var i = 1; i < 200; i++) ...['* $i FETCH (UID $i FLAGS (a', {'repeat': ' a', 'times': 190000}, '))\r\n'],
  ],
  'quotes of two letters without end': [
    for (var i = 1; i < 800; i++) ...['* $i FETCH (UID $i ENVELOPE ("a"', {'repeat': ' "a"', 'times': 90000}, '))\r\n'],
  ],
  'empty literals without end': ['* 1 FETCH (FLAGS (', {'repeat': 'a {0}\r\n'}],
  'short answers without end': [{'numbers': '* {n} FETCH (UID {n} FLAGS (\\Seen))\r\n'}],
  'EXISTS without end': [{'numbers': '* {n} EXISTS\r\n'}],
  'envelopes without end': [
    {'numbers': '* {n} FETCH (UID {n} ENVELOPE (NIL "a" ((NIL NIL "a" "b.c")) NIL NIL NIL NIL NIL NIL NIL))\r\n'}
  ],
  'VANISHED of all numbers': ['* VANISHED (EARLIER) 1:4294967295\r\n', '* VANISHED (EARLIER) 1:16000000\r\n', '{tag} OK done\r\n'],
  'nothing but line ends': [{'repeat': '\r\n'}],
  // These end properly, just below the limits, so enough_mail reads all of it.
  'as many bytes as allowed': [
    for (var i = 1; i < 8; i++) ...['* $i FETCH (UID $i BODY[] {1000000}\r\n', {'repeat': 'a', 'times': 1000000}, ')\r\n'],
    '{tag} OK done\r\n',
  ],
  'as many words as allowed': ['* 1 FETCH (UID 1 FLAGS (a', {'repeat': ' a', 'times': 299000}, '))\r\n{tag} OK done\r\n'],
  'as many envelopes as allowed': [
    {'numbers': '* {n} FETCH (UID {n} ENVELOPE (NIL "a" ((NIL NIL "a" "b.c")) NIL NIL NIL NIL NIL NIL NIL))\r\n', 'times': 10000}, '{tag} OK done\r\n'
  ],
};
