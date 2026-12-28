// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'bridge_text.dart';
import 'connector.dart';
import 'fail_reason.dart';
import 'safe_pattern.dart';
import 'web_page.dart';

/// One running sign-in, from its first step to [SignInDone] or [SignInFailed].
abstract interface class SignIn {
  /// The current step first, so that a closed screen can come back.
  Stream<SignInStep> get steps;

  /// Fails without sending anything if [step] is not the current one.
  Future<void> answer(StepId step, SignInAnswer answer);

  /// Asks for one of the [SignInStep.wishes]. Fails like [answer].
  Future<void> wish(StepId step, StepWish wish);

  /// Ends it here at once, and at the bridge as far as that is possible.
  Future<CancelResult> cancel();
}

enum CancelResult { cancelled, mayRunOutLater }

/// What somebody can want at a step instead of answering it.
enum StepWish { back, sendAgain }

/// How a [StepWish] comes true.
enum WishWay {
  /// The bridge does it. What was entered before still counts.
  bridge,

  /// The bridge cannot. The sign-in is ended there and begins again with its
  /// first step, and everything has to be entered once more. The user has to
  /// read that before.
  anew,
}

/// Unique within one [SignIn], so that a repeated answer does no harm.
extension type const StepId(int value) {}

/// Fields or values of a page, by their IDs.
final class SignInAnswer {
  const SignInAnswer(this.values, {this.mayBeReadable = false});

  final Map<String, Secret> values;

  /// Whether the user has agreed, for this very answer, that the server can
  /// read it. Without that nothing goes into a chat that is not encrypted. The
  /// app never remembers it for the next one.
  final bool mayBeReadable;
}

sealed class SignInStep {
  const SignInStep({
    required this.id,
    this.instructions,
    this.expiresAt,
    this.wishes = const {},
  });

  final StepId id;
  final BridgeText? instructions;

  /// From the bridge, or the limit of the app where a bot can fall silent.
  final DateTime? expiresAt;

  /// What else can be done here. What is missing is not offered.
  final Map<StepWish, WishWay> wishes;
}

/// A picture that belongs to a question, such as distorted letters. Untrusted:
/// only the type that the bridge names and the size were checked.
final class SignInPicture {
  const SignInPicture(this.bytes, {required this.type});

  final Uint8List bytes;

  /// `image/png` and the like.
  final String type;
}

/// Phone number, password, code, a choice and the like.
final class AskStep extends SignInStep {
  const AskStep({
    required super.id,
    required this.fields,
    this.pictures = const [],
    this.problem,
    super.instructions,
    super.expiresAt,
    super.wishes,
  });

  final List<SignInField> fields;
  final List<SignInPicture> pictures;

  /// Set if the last answer was refused and the question is still open.
  final SignInProblem? problem;
}

final class SignInProblem {
  const SignInProblem(this.reason, [this.text]);

  final FailReason reason;
  final BridgeText? text;
}

enum ShowKind { qr, code, emoji }

/// Something to scan, type or compare on another device.
final class ShowStep extends SignInStep {
  const ShowStep({
    required super.id,
    required this.kind,
    required this.data,
    required this.revision,
    super.instructions,
    super.expiresAt,
    super.wishes,
  });

  final ShowKind kind;
  final Secret data;

  /// A new code is the same step with a higher number, so nothing jumps.
  final int revision;
}

/// The page of the service, in a window of its own.
final class WebStep extends SignInStep {
  const WebStep({
    required super.id,
    required this.page,
    this.problem,
    super.instructions,
    super.expiresAt,
    super.wishes,
  });

  final WebPage page;
  final SignInProblem? problem;
}

/// A passkey of the service, asked for with the dialog of the system.
final class PasskeyStep extends SignInStep {
  const PasskeyStep({
    required super.id,
    required this.origin,
    required this.relyingParty,
    required this.options,
    required this.needsReview,
    super.instructions,
    super.expiresAt,
    super.wishes,
  });

  /// The key of the answer in [SignInAnswer.values]: what the system returned,
  /// as the JSON of a public key credential.
  static const answerId = 'passkey';

  /// The page for which the passkey was made.
  final Uri origin;

  /// The domain to which it belongs, that of [origin] or one above it.
  final String relyingParty;

  /// The JSON of the `publicKey` part of a request for a credential.
  final Secret options;

  /// See [WebPage.needsReview].
  final bool needsReview;
}

/// Waiting for the bridge, the service or another device.
final class WaitStep extends SignInStep {
  const WaitStep({
    required super.id,
    super.instructions,
    super.expiresAt,
    super.wishes,
  });
}

final class SignInDone extends SignInStep {
  const SignInDone({required super.id, required this.login});

  /// From the bridge's list of accounts, never from a sentence.
  final BridgeLogin login;
}

/// The end of [BridgeConnector.check]: the bridge says that the service has
/// taken the answer. Only messages that get through prove it.
final class CheckDone extends SignInStep {
  const CheckDone({required super.id, required this.login});

  /// As the bridge lists it now.
  final BridgeLogin login;
}

final class SignInFailed extends SignInStep {
  const SignInFailed({required super.id, required this.reason, this.text});

  final FailReason reason;
  final BridgeText? text;
}

/// Chooses keyboard, autofill and wording of a field.
enum FieldKind {
  phone,
  email,
  username,
  password,
  code,
  token,
  choice,
  text,

  /// Nothing is known about it, so it is treated like a password.
  unknown;

  /// Whether an account is called by such an entry.
  bool get isName => switch (this) {
    phone || email || username => true,
    password || code || token || choice || text || unknown => false,
  };

  bool get isHidden => switch (this) {
    password || token || unknown => true,
    phone || email || username || code || choice || text => false,
  };
}

final class FieldOption {
  const FieldOption(this.value, this.label);

  /// Goes back to the bridge unchanged.
  final String value;
  final BridgeText label;
}

final class SignInField {
  const SignInField({
    required this.id,
    required this.kind,
    required this.label,
    this.hint,
    this.isOptional = false,
    this.options = const [],
    this.initial,
    this.pattern,
  });

  final String id;
  final FieldKind kind;
  final BridgeText label;
  final BridgeText? hint;
  final bool isOptional;
  final List<FieldOption> options;

  /// What the bridge suggests, to be changed or confirmed.
  final BridgeText? initial;

  /// What an entry has to look like. The bridge checks it as well.
  final SafePattern? pattern;
}
