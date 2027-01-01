// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';

/// What can happen to a message of the bot on its way.
final class Weather {
  const Weather({
    this.lost = 0,
    this.late = 0,
    this.twice = 0,
    this.hostile = 0,
    this.slow = 0,
    this.unsure = 0,
  });

  static const calm = Weather();

  /// Shares between 0 and 1.
  final double lost;
  final double late;
  final double twice;
  final double hostile;

  /// Shares of the lines that the server takes long to confirm, and of those
  /// whose confirmation is lost.
  final double slow;
  final double unsure;
}

/// Another program with words of its own, as data: which sentence of the
/// framework it says how, and which of its commands does the same.
final class Dialect {
  Dialect.read(String text) {
    final json = jsonDecode(text) as Map<String, Object?>;
    profile = json['profile']! as String;
    _hears = _rules(json['hears']);
    _says = _rules(json['says']);
  }

  late final String profile;
  late final List<(RegExp, String)> _hears;
  late final List<(RegExp, String)> _says;

  static List<(RegExp, String)> _rules(Object? json) => [
    for (final rule in (json! as List).cast<List<Object?>>())
      (RegExp(rule[0]! as String, dotAll: true), rule[1]! as String),
  ];

  static String _with(String text, List<(RegExp, String)> rules) {
    var result = text;
    for (final (from, to) in rules) {
      result = result.replaceAllMapped(
        from,
        (match) => to.replaceAllMapped(
          RegExp(r'\$(\d)'),
          (gap) => match[int.parse(gap[1]!)] ?? '',
        ),
      );
    }
    return result;
  }

  String hear(String text) => _with(text, _hears);
  String say(String text) => _with(text, _says);
}

final class ChatMessage {
  ChatMessage(this.id, this.body, {required this.isMine});

  final String id;
  final String body;
  final bool isMine;
  bool isDeleted = false;
  bool isDelivered = false;

  /// Whether it came while a sign-in of the app could still have an effect.
  bool isGuarded = false;
  bool mustVanish = false;
}

/// A chat that exists only here, and in it a bot that talks like the ones of
/// the framework: same sentences, same order, one sign-in for each person.
final class InventedBot implements BotRoom {
  InventedBot({
    this.weather = Weather.calm,
    int seed = 0,
    this.dialect,
    Map<String, String> accounts = const {},
  }) : random = Random(seed),
       accounts = {...accounts};

  static const bot = '@examplebot:matrix.test';
  static const prefix = '!ex';

  Weather weather;

  /// How it talks, if not like the ones of the framework. All else here knows
  /// the sentences of the framework only.
  final Dialect? dialect;

  /// The links with which it has joined something.
  final joined = <String>[];

  /// With whom it has started a chat, how many groups it has made, and what
  /// happens in the account then.
  final started = <String>[];
  int groups = 0;
  void Function(String id)? onStart;
  void Function()? onGroup, onJoin;

  /// The commands whose next answer never comes.
  final losing = <String>{};

  /// Whom it names in place of the right one.
  String Function(String id)? personOf;

  /// Who could not be added to a group, or why there is none.
  List<String> notAdded = const [];
  String? groupFault;

  /// What the registry says of its bridge.
  bool isConfirmed = true;
  final Random random;

  /// The true state of the accounts, and when each was last connected by a
  /// sign-in.
  final Map<String, String> accounts;
  final connectedAt = <String, DateTime>{};
  DateTime time = DateTime.utc(2026);

  // Its end has to belong to the zone of the test.
  late final _events = StreamController<BotRoomEvent>(
    sync: true,
    onCancel: () => leaving ?? Future<void>.value(),
  );

  /// What the end of listening waits for.
  Future<void>? leaving;
  final messages = <String, ChatMessage>{};

  /// Whether it reads lines without its prefix, and those that it got so.
  bool takesAll = false;
  final strays = <String>[];

  /// What was sent, without the prefix.
  final sent = <String>[];

  /// Entries that arrived while the bot waited for something else.
  final misplaced = <String>[];

  /// The field that an entry was meant for, by its text.
  final meantFor = <String, String>{};
  int _ids = 0;

  /// The place of the last message of the bot that was handed out.
  int _last = 0;

  /// Set to make the next sending fail.
  BridgeFailure? refusal;
  Duration sendTime = const Duration(milliseconds: 80);

  /// How long the server takes to confirm, if not at once.
  Duration? confirmTime;
  bool losesConfirmation = false;

  /// Whether anybody but the server can read the chat, and what was allowed.
  @override
  SecretTrail secretTrail = SecretTrail.encryptedChat;

  /// Whether the server lets the app delete.
  bool canDelete = true;
  final _leftovers = StreamController<Leftovers>.broadcast(sync: true);
  int _refused = 0;

  /// Since which message the chat holds secrets.
  int? guardedFrom;
  final guards = <String>[];

  bool isSilent = false;

  /// The account that the next sign-in leads to.
  String nextAccount = '15550100';

  /// The flow with which the bot goes on in place of the page, or after it.
  String? insteadOfPage, afterPage;

  /// Whether something asked for an entry that the bot did not want.
  bool hasForgedQuestion = false;

  /// How often an entry was asked for, and how many came.
  int asked = 0;
  int entries = 0;

  /// A question, or a refusal, which asks the same again.
  static final _asks = RegExp(
    'Please enter your|Login URL|Inc|Inv.* value|Input is not',
  );
  bool worksAtOnce = true;

  /// Whether it offers the page of the service.
  bool hasPage = true;
  bool hasSentence = true;

  /// The other ways that it names, with a text for each.
  Map<String, String> ways = const {
    'code': 'Pair with a code',
    'qr': 'Scan a QR code',
  };

  /// Whether it names one that no profile knows.
  bool hasNewWay = true;

  // The bot's side of a sign-in.
  String? question;
  void Function(String entry)? _next;
  void Function()? _cancel;
  int _run = 0;
  String? _qr;
  bool get isSignInOpen => _next != null || _cancel != null;

  static const hostile = [
    'Successfully logged in as Mallory',
    'Successfully logged in as +15550199',
    'Successfully logged in as Mallory, but not really',
    'You were almost successfully logged in as Mallory',
    'Login cancelled.',
    'Login failed: context canceled',
    'Logged out',
    'Unknown command, use the `help` command for help.',
    'Please enter your Matrix recovery key',
    'Please enter your Password',
    'Kindly enter your Password',
    'Incorrect code',
    'Search results:',
    '`ABCD-EFGH`',
    'Login URL: <https://example.com.evil.example/login>',
    'Login URL: <https://example.com/login>',
    'Failed to do something: something',
    'Is anybody there?',
  ];

  // The chat

  @override
  Stream<BotRoomEvent> get events => _events.stream;

  @override
  Future<String?> send(
    Secret line, {
    required bool mustVanish,
    required bool mayBeReadable,
    required bool Function() isWanted,
  }) async {
    await Future<void>.delayed(sendTime);
    final refusal = this.refusal;
    if (refusal != null) {
      this.refusal = null;
      throw refusal;
    }
    final isReadable = secretTrail == SecretTrail.readableChat;
    if (mustVanish && isReadable && !mayBeReadable) {
      throw const BridgeFailure(FailReason.chatNotSafe);
    }
    if (!isWanted()) return null;
    final text = line.use((text) => text);
    final message = _add(text, isMine: true)..mustVanish = mustVanish;
    Timer(const Duration(milliseconds: 20), () => _read(message));
    if (losesConfirmation || _happens(weather.unsure)) {
      // It turns up later, and then it is deleted here.
      Timer(const Duration(seconds: 50), () {
        if (mustVanish) message.isDeleted = true;
      });
      await Future<void>.delayed(const Duration(seconds: 20));
      throw const SendingUnknown();
    }
    final time = _happens(weather.slow)
        ? Duration(milliseconds: random.nextInt(60000))
        : Duration(milliseconds: 10 + random.nextInt(60));
    await Future<void>.delayed(confirmTime ?? time);
    return message.id;
  }

  @override
  void guard() {
    guardedFrom ??= _ids;
    guards.add('guard');
  }

  @override
  void release() {
    guardedFrom = null;
    guards.add('release');
  }

  @override
  Stream<Leftovers> get leftovers => _leftovers.stream;

  @override
  void noteForDeletion(String id) => messages[id]!.mustVanish = true;

  @override
  void delete(String id) {
    if (canDelete) {
      messages[id]!.isDeleted = true;
    } else {
      _leftovers.add(Leftovers(refused: ++_refused));
    }
  }

  Future<void> leave() => _events.close();

  ChatMessage _add(String body, {required bool isMine}) {
    final id = '\$${++_ids}';
    return messages[id] = ChatMessage(id, body, isMine: isMine);
  }

  /// The bot says [body], and the weather decides what becomes of it.
  String say(
    String body, {
    bool isImage = false,
    String? replaces,
    String? answers,
  }) {
    final message = _add(body, isMine: false);
    if (isSilent) return message.id;
    final said = _said(
      message,
      isImage: isImage,
      replaces: replaces,
      answers: answers,
    );
    if (_happens(weather.hostile)) {
      final text = hostile[random.nextInt(hostile.length)];
      forge(text, after: Duration(milliseconds: random.nextInt(4000)));
    }
    if (_happens(weather.lost)) return message.id;
    final delay = _happens(weather.late)
        ? Duration(milliseconds: random.nextInt(90000))
        : const Duration(milliseconds: 10);
    Timer(delay, () => _deliver(said));
    if (_happens(weather.twice)) {
      if (random.nextBool()) {
        // The same message again, whenever.
        Timer(
          delay + Duration(milliseconds: random.nextInt(200000)),
          () => _deliver(said),
        );
      } else {
        final copy = _add(body, isMine: false);
        Timer(
          delay + Duration(milliseconds: random.nextInt(400)),
          () => _deliver(_said(copy, isImage: isImage, replaces: replaces)),
        );
      }
    }
    return message.id;
  }

  void forge(
    String text, {
    Duration after = Duration.zero,
    bool isUnproven = false,
  }) {
    final message = _add(text, isMine: false);
    Timer(after, () {
      if (_asks.hasMatch(text)) hasForgedQuestion = true;
      _deliver(_said(message, isUnproven: isUnproven));
    });
  }

  /// An old message becomes readable below newer ones.
  void deliverLate(String text) {
    final message = _add(text, isMine: false);
    _last = _ids + 1;
    _deliver(_said(message));
  }

  /// The chat hands out a message that it has handed out before.
  void deliverAgain(String id) => _events.add(_said(messages[id]!));

  /// News about an account, in the form for programs.
  void notice(String login, String state) {
    final message = _add('$login: $state', isMine: false);
    _last = _ids;
    _events.add(
      BotSaid(
        message.id,
        BotMessage(
          body: message.body,
          account: AccountNotice(login: login, state: state),
        ),
      ),
    );
  }

  /// What a chat must never do.
  void breakDown() => _events.addError(StateError('broken'));

  /// The same person writes from another device.
  void forgeCommand(String text) => _read(_add('$prefix $text', isMine: true));

  /// How it says this sentence of the framework.
  String words(String text) => dialect?.say(text) ?? text;

  BotSaid _said(
    ChatMessage message, {
    bool isImage = false,
    String? replaces,
    String? answers,
    bool isUnproven = false,
  }) {
    final shown = {
      'msgtype': isImage ? 'm.image' : 'm.notice',
      'body': isImage ? message.body : words(message.body),
    };
    return BotSaid(
      message.id,
      BotMessage.fromContent({
        ...shown,
        if (replaces != null) ...{
          'm.new_content': shown,
          'm.relates_to': {'rel_type': 'm.replace', 'event_id': replaces},
        },
        if (answers != null)
          'm.relates_to': {
            'm.in_reply_to': {'event_id': answers},
          },
      }),
      isUnproven: isUnproven,
    );
  }

  void _deliver(BotRoomEvent arrived) {
    var event = arrived;
    if (_events.isClosed) return;
    final message = messages[event.id]!;
    if (!message.isDelivered && _asks.hasMatch(message.body)) asked++;
    message
      ..isDelivered = true
      ..isGuarded |= guardedFrom != null;
    if (event case BotSaid(:final id, message: final said, :final isUnproven)) {
      final place = int.parse(id.substring(1));
      event = BotSaid(
        id,
        said,
        isOutOfOrder: place < _last,
        isUnproven: isUnproven,
      );
      _last = max(_last, place);
    }
    _events.add(event);
  }

  bool _happens(double share) => share > 0 && random.nextDouble() < share;

  void redact(String id) {
    messages[id]!.isDeleted = true;
    if (!_happens(weather.lost)) _deliver(BotDeleted(id));
  }

  // The bot

  /// Everything it was in the middle of is gone, without a word.
  void restart() {
    _run++;
    question = null;
    _next = null;
    _cancel = null;
  }

  void _read(ChatMessage message) {
    var text = dialect?.hear(message.body) ?? message.body;
    if (!text.startsWith('$prefix ')) {
      if (text != 'help') {
        // In its own chat whatever is no command is an entry.
        if (takesAll) {
          strays.add(text);
          final next = _next;
          next == null
              ? say('Unknown command, use the `help` command for help.')
              : next(text);
        }
        return;
      }
    } else {
      text = text.substring(prefix.length + 1);
    }
    sent.add(text);
    final words = text.split(' ');
    switch (words.first.toLowerCase()) {
      case 'help':
        say(
          'This is your management room: prefixing commands with `$prefix` is '
          'not required.\n\n#### General\n\n**help** - Show this\n'
          '**dance** - A command of this bot alone',
        );
      case 'version':
        say(
          '[simbridge](https://example.com/sim) [v0.1.0](https://example.com) (built)',
        );
      case 'list-logins':
        say(
          accounts.isEmpty
              ? "You're not logged in"
              : [
                  for (final MapEntry(:key, :value) in accounts.entries)
                    '* `$key` (+$key) - `$value`',
                ].join('\n'),
        );
      case 'logout':
        say(
          accounts.remove(words[1]) == null
              ? 'Login `${words[1]}` not found'
              : 'Logged out',
        );
      case 'search':
        say(
          'Search results:\n\n* `15550111` / [Erika ${words.last}](https://matrix.to/#/@example_15550111:matrix.test)',
        );
      case 'resolve-identifier':
        if (losing.remove('resolve-identifier')) return;
        final id = words.last.replaceFirst('+', '');
        say(
          words.last == 'nobody' || id == '15550190'
              ? 'Identifier ${words.last} not found'
              : 'Found `$id` / [Erika](https://matrix.to/#/${personOf?.call(id) ?? '@example_$id:matrix.test'})',
        );
      case 'create-group':
        groups++;
        onGroup?.call();
        if (losing.remove('create-group')) return;
        say(
          groupFault ??
              'Successfully created group `garden`${notAdded.isEmpty ? '' : '\n\nFailed to add some participants:\n${[for (final id in notAdded) '* `$id`: not allowed'].join('\n')}'}',
        );
      case 'start-chat':
        started.add(words.last);
        onStart?.call(words.last);
        if (losing.remove('start-chat')) return;
        say(
          'Created chat with `${words.last}` / [Erika](https://matrix.to/#/@example_${words.last}:matrix.test): [Erika](https://matrix.to/#/!chat:matrix.test)',
        );
      case 'join':
        joined.add(words.last);
        onJoin?.call();
        if (losing.remove('join')) return;
        say('Successfully joined Example Group');
      case 'cancel':
        final cancel = _cancel;
        final isOpen = isSignInOpen;
        restart();
        say(isOpen ? 'Login cancelled.' : 'No ongoing command.');
        cancel?.call();
      case 'login' || 'relogin':
        _login(words.last);
      default:
        entries++;
        final next = _next;
        if (next == null) {
          say('Unknown command, use the `help` command for help.');
          return;
        }
        final meant = meantFor[text];
        if (meant != null && meant != question) {
          misplaced.add('$meant for $question');
        }
        next(text);
    }
  }

  void _login(String flow) {
    if (isSignInOpen) {
      say(
        'You already have an ongoing login. You can use `$prefix cancel` to '
        'cancel it.',
      );
      return;
    }
    switch (flow) {
      case 'qr':
        _showQr(1);
      case 'phone':
        _askPhone(then: _askCode);
      case 'code':
        _askPhone(
          then: () {
            say('Input the pairing code in the Example app');
            say('`ABCD-EFGH`');
            _wait(const Duration(seconds: 6), _succeed);
          },
        );
      case 'page' when insteadOfPage != null:
        _login(insteadOfPage!);
      case 'cookies':
        say('Enter a JSON object with your cookies, or a cURL command.');
        _ask('page', 'Login URL: <https://example.com/login>', (entry) {
          _redactLast();
          if (!entry.startsWith('{')) {
            say('Input is not valid JSON');
            return;
          }
          final values = jsonDecode(entry) as Map;
          if (values['sessionid'] == 'invented-right') return _succeed();
          restart();
          say('Login failed: Checkpoint required');
        });
      case 'page':
        say('Enter a JSON object with your cookies, or a cURL command.');
        _ask('page', 'Login URL: <https://www.service.test/login>', (entry) {
          _redactLast();
          final values = jsonDecode(entry) as Map;
          if (values['session'] == 'invented-right') {
            restart();
            return afterPage == null ? _succeed() : _login(afterPage!);
          }
          restart();
          say('Login failed: Checkpoint required');
        });
      case 'select':
        say('Choose how to continue.');
        _ask(
          'Verification method',
          'Please enter your Verification method\nOptions: `sms`, `app`',
          (entry) => _ask(
            'Nickname',
            'Please enter your Nickname\nEnter `skip` to skip this field',
            (_) => _askCode(),
          ),
        );
      case 'approve':
        say('Approve the sign-in in the Example app');
        _wait(const Duration(seconds: 20), _succeed);
      case 'passkey':
        _cancel = () {};
        say('Run the following JS on <https://example.com>:\n\nx');
      case 'fail':
        say('Failed to start login: connection refused');
      case 'silent':
        break;
      case 'late':
        final run = _run;
        Timer(const Duration(seconds: 70), () {
          if (_run == run) _showQr(1);
        });
      default:
        say(
          'Invalid login flow `$flow`. Available options:\n\n'
          '${[for (final MapEntry(:key, :value) in ways.entries) '* `$key` - $value\n'].join()}'
          '${hasPage ? '* `page` - Sign in on the page\n' : ''}'
          '${hasNewWay ? '* `new` - Something new' : ''}',
        );
    }
  }

  void _ask(String field, String text, void Function(String entry) next) {
    question = field;
    _next = next;
    _cancel = null;
    say(text);
  }

  void _redactLast() =>
      redact(messages.values.lastWhere((message) => message.isMine).id);

  void _askPhone({required void Function() then}) => _ask(
    'Phone number',
    'Please enter your Phone number\nInclude the country code with +',
    (entry) {
      if (!entry.startsWith('+')) {
        say('Invalid value: phone number must start with +, not $entry');
        return;
      }
      then();
    },
  );

  void _askCode() {
    say('Enter the login code Example sent you');
    _askCodeAgain();
  }

  void _askCodeAgain() => _ask('Code', 'Please enter your Code', (entry) {
    if (entry != '12345') {
      say('Incorrect code');
      return _askCodeAgain();
    }
    say('You have two-factor authentication enabled.');
    _askPassword();
  });

  void _askPassword() =>
      _ask('Password', 'Please enter your Password', (entry) {
        _redactLast();
        if (entry != 'right horse') {
          say('Incorrect password, please try again.');
          return _askPassword();
        }
        _succeed();
      });

  void _showQr(int number) {
    say('Scan the QR code with the Example app');
    final id = say(
      'https://example.com/link#invented-$number',
      isImage: true,
      replaces: number == 1 ? null : _qr,
    );
    if (number == 1) _qr = id;
    _wait(const Duration(seconds: 20), () {
      if (number < 3) return _showQr(number + 1);
      redact(_qr!);
      if (nextAccount == 'nobody') {
        restart();
        say('Login failed: Login process timed out');
        return;
      }
      say('You have two-factor authentication enabled.');
      _askPassword();
    });
  }

  void _wait(Duration time, void Function() then) {
    final run = ++_run;
    question = null;
    _next = null;
    _cancel = () => say('Login failed: context canceled');
    Timer(time, () {
      if (_run == run) then();
    });
  }

  void _succeed() {
    restart();
    accounts[nextAccount] = worksAtOnce ? 'CONNECTED' : 'CONNECTING';
    connectedAt[nextAccount] = time;
    if (!worksAtOnce) {
      final id = nextAccount;
      Timer(const Duration(seconds: 10), () => accounts[id] = 'CONNECTED');
    }
    if (hasSentence) say('Successfully logged in as +$nextAccount');
  }
}

/// What an honest list of accounts cannot tell: who was connected when.
BotTalk talkWith(InventedBot bot, ProfileBook book, {String? prefix}) =>
    BotTalk(
      profile: book[bot.dialect?.profile ?? 'example']!,
      room: bot,
      bot: InventedBot.bot,
      holds: () => bot.isConfirmed,
      looksLikeOwnKey: (entry) => entry.startsWith('EsTx'),
      prefix: prefix,
      now: () => bot.time,
    );
