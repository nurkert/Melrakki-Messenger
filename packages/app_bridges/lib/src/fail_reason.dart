// SPDX-License-Identifier: AGPL-3.0-or-later

/// Why something failed. The app has a sentence of its own for each.
enum FailReason {
  wrongInput,
  captcha,

  /// Nobody finished it in time.
  expired,

  /// Refused on the phone or by the service.
  declined,

  /// The service wants something that is only possible in its own app or on its
  /// website. After that the user can begin again.
  finishInApp,
  cancelled,

  /// Another sign-in is open.
  busy,
  tooManyAccounts,
  alreadySignedIn,
  notSignedIn,
  notAllowed,
  notFound,
  limitedByService,
  needsOtherMethod,
  notSupported,

  /// The bot does not know the command, or no longer waits for an answer.
  unknownCommand,

  /// The bot does not trust this device, so it cannot talk to it.
  deviceNotTrusted,

  /// The bot could not open the message.
  notReadable,
  bridgeError,

  /// The bot knows nothing about it any more.
  lost(isFromBot: false),
  noAnswer(isFromBot: false),
  unreachable(isFromBot: false),

  /// Somebody else is in the chat with the bot, or it is not safe otherwise.
  chatNotSafe(isFromBot: false),

  /// The address of the bridge belongs to another bot or service than the user
  /// has confirmed. Nothing is sent there any more.
  otherBridge(isFromBot: false),

  /// The bridge is not what the user has confirmed any more, so nothing goes to
  /// it until they have confirmed it again.
  notConfirmed(isFromBot: false),
  notUnderstood(isFromBot: false);

  const FailReason({this.isFromBot = true});

  /// Whether a sentence of a bot can say so. The app finds out the others.
  final bool isFromBot;
}
