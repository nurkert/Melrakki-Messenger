// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'invented_bot.dart';
import 'support.dart';

const _greeting =
    "Hello, I'm a Example bridge bot.\n\nUse `help` for help or `login` to log "
    'in.\n\nThis room has been marked as your management room.';

/// Opens what the test says.
final class _Chats implements BotChats {
  _Chats(this.opening);

  final FutureOr<BotChatOpening> Function() opening;
  bool Function(BotMessage message)? isComplaint;
  bool Function()? holds;

  @override
  Future<BotChatOpening> open(
    String bot, {
    required bool mayBeReadable,
    required bool Function(BotMessage message) isComplaint,
    required bool Function() holds,
  }) async {
    this.isComplaint = isComplaint;
    this.holds = holds;
    return opening();
  }

  @override
  Future<List<BotDevice>> botDevices(String bot) async => const [];

  @override
  Future<bool> checkByHand(String bot, BotDevice device) async => false;
}

void main() {
  final book = testBook();

  FirstContact? contact(
    _Chats chats, {
    void Function(BridgeRegistry registry)? before,
    Duration within = const Duration(seconds: 30),
  }) => fakeAsync((async) {
    FirstContact? result;
    unawaited(() async {
      final (registry, bridge) = await confirmedForTest(
        bot: InventedBot.bot,
        book: book,
      );
      before?.call(registry);
      result = await FirstContact.make(
        bridge: bridge,
        registry: registry,
        profile: book['example']!,
        book: book,
        chats: chats,
        looksLikeOwnKey: (_) => false,
      );
    }());
    async.elapse(within);
    if (result case Contact(:final talk)) {
      unawaited(talk.close());
      async.flushMicrotasks();
    }
    return result;
  });

  ContactProblem problem(FirstContact? contact) =>
      (contact! as NoContact).problem;

  _Chats withBot(
    InventedBot bot, {
    String? greeting = _greeting,
    bool hasSpoken = true,
  }) => _Chats(
    () => BotChatOpened(
      bot,
      isNew: true,
      greeting: greeting == null ? null : BotMessage(body: greeting),
      hasSpoken: hasSpoken,
    ),
  );

  test('asks for what is there and starts no sign-in', () {
    final bot = InventedBot(accounts: {'15550100': 'CONNECTED'});
    final made = contact(withBot(bot))! as Contact;
    expect(made.greeting!.serviceName.value, 'Example');
    expect(made.accounts.logins.single.id.value, '15550100');
    expect(made.methods, isNotEmpty);
    expect(made.room, bot);
    expect(bot.sent, ['help', 'version', 'list-logins', 'login ?']);
    expect(bot.guards, isEmpty);
  });

  test('hands on why the chat was not opened', () {
    const device = BotDevice(
      id: 'BOT',
      fingerprint: 'key',
      isSigned: false,
      mayRead: false,
    );
    final none =
        contact(
              _Chats(
                () => const BotChatNotOpened(
                  ContactProblem.botNotChecked,
                  devices: [device],
                ),
              ),
            )!
            as NoContact;
    expect(none.problem, ContactProblem.botNotChecked);
    expect(none.devices, [device]);
    expect(
      problem(contact(_Chats(() => throw StateError('odd')))),
      ContactProblem.unreachable,
    );
  });

  test('a bot whose answers cannot be believed is told apart', () {
    BotChatOpened open() => BotChatOpened(
      InventedBot()..isSilent = true,
      isNew: true,
      answersReadable: () => true,
    );
    expect(problem(contact(_Chats(open))), ContactProblem.answersReadable);
  });

  test('a bot that neither greets nor answers is silent', () {
    final bot = InventedBot()..isSilent = true;
    expect(
      problem(contact(withBot(bot, greeting: null, hasSpoken: false))),
      ContactProblem.silent,
    );
    expect(
      problem(contact(withBot(InventedBot()..isSilent = true))),
      ContactProblem.silent,
    );
  });

  for (final (sentence, wanted) in [
    (
      '⚠️ Your message was not bridged: your device is not trusted (x)',
      ContactProblem.deviceNotTrusted,
    ),
    (
      '⚠️ Your message was not bridged: the message is not encrypted',
      ContactProblem.cannotRead,
    ),
    ("You don't have permission to use this bridge", ContactProblem.declined),
    ('Something quite different', ContactProblem.notUnderstood),
  ]) {
    test('"$sentence" is ${wanted.name}', () {
      final bot = InventedBot()..isSilent = true;
      Timer? timer;
      final chats = _Chats(() {
        timer = Timer(const Duration(seconds: 2), () => bot.forge(sentence));
        return BotChatOpened(bot, isNew: false);
      });
      final none = contact(chats)! as NoContact;
      timer?.cancel();
      expect(none.problem, wanted);
      expect(none.text?.value, sentence);
    });
  }

  for (final (reason, wanted) in [
    (FailReason.chatNotSafe, ContactProblem.notAlone),
    (FailReason.unreachable, ContactProblem.unreachable),
  ]) {
    test('a chat that refuses with ${reason.name}', () {
      final bot = InventedBot()..refusal = BridgeFailure(reason);
      expect(problem(contact(withBot(bot))), wanted);
    });
  }

  test('a bot that greets as another service stops the bridge', () {
    final bot = InventedBot();
    final chats = withBot(
      bot,
      greeting: _greeting.replaceFirst('Example', 'WhatsApp'),
    );
    expect(problem(contact(chats)), ContactProblem.notConfirmed);
    expect(chats.holds!(), isFalse);
    expect(bot.sent, isEmpty);
  });

  test('only a complaint counts as one', () {
    final chats = withBot(InventedBot());
    contact(chats);
    bool isComplaint(String body, {bool isImage = false}) =>
        chats.isComplaint!(BotMessage(body: body, isImage: isImage));
    const right = '⚠️ Your message was not bridged: your device is not trusted';
    expect(isComplaint(right), isTrue);
    expect(isComplaint(right, isImage: true), isFalse);
    expect(isComplaint('Successfully logged in as Eve'), isFalse);
    expect(isComplaint('Please enter your Password'), isFalse);
    expect(isComplaint('`ABCD-EFGH`'), isFalse);
    expect(isComplaint('Login cancelled.'), isFalse);
  });
}
