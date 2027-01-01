// SPDX-License-Identifier: AGPL-3.0-or-later
part of 'message.dart';

enum CallStep { incoming, started, missed, ended }

/// What a bridge says about a call at its service, where nobody can take it
/// here. It brings that as a message of the person, in its own language.
final class CallContent extends MessageContent {
  const CallContent({
    this.step,
    this.isVideo = false,
    this.length,
    required this.service,
    required this.said,
  });

  /// Null if the bridge only says that there was one.
  final CallStep? step;
  final bool isVideo;

  /// As the bridge has written it, such as 3:20.
  final String? length;

  /// What people call the service.
  final String service;

  /// The words of the bridge, for the details.
  final String said;

  static const _rings = Duration(minutes: 1);

  /// Whether somebody can still take it [now], if the message came at [time]:
  /// no bridge says when it stops.
  bool isRinging(DateTime time, DateTime now) =>
      const {CallStep.incoming, CallStep.started}.contains(step) &&
      now.difference(time).abs() < _rings;

  @override
  bool operator ==(Object other) =>
      other is CallContent &&
      other.step == step &&
      other.isVideo == isVideo &&
      other.length == length &&
      other.service == service &&
      other.said == said;

  @override
  int get hashCode => Object.hash(step, isVideo, length, service, said);
}
