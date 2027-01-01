// SPDX-License-Identifier: AGPL-3.0-or-later
import 'room_words.dart';
import 'safe_pattern.dart';

/// What a call at the service does.
enum CallKind { incoming, started, missed, ended }

/// A sentence with which a program says something about a call. Data from a
/// profile.
final class CallRule {
  const CallRule(this.when, this.kind, {this.isPlain = false});

  /// Describes the whole text. Its part `video` is there for a call with
  /// pictures, and its part `length` is how long it took.
  final SafePattern when;
  final CallKind kind;

  /// Whether the program has sent it as an ordinary message, like those that
  /// people write. Then anybody at the service can write the same, so this is
  /// only for a sentence that nobody would.
  final bool isPlain;
}

/// What a message of a bridge says about a call.
final class CallWord {
  const CallWord(this.kind, {this.isVideo = false, this.length});

  /// Null if only the mark says that it is about one.
  final CallKind? kind;
  final bool isVideo;
  final String? length;

  /// Stands in the content of a message that stands for something done.
  static const markKey = 'com.beeper.action_message';
  static final _length = RegExp(r'^[0-9]{1,3}(?::[0-5][0-9]){1,2}$');

  /// Null if [content] is about no call. Without the mark of the bridge only a
  /// notice counts, which nobody can write at a service.
  static CallWord? read(RoomContent content, List<CallRule> rules) {
    final mark = content.part(markKey);
    final isMarked = mark?.line('type') == 'call';
    final isNotice = const {
      'm.notice',
      'm.emote',
    }.contains(content.line('msgtype'));
    final body = content.text('body', most: 300);
    for (final rule in rules) {
      if (body == null || !isMarked && !isNotice && !rule.isPlain) continue;
      if (rule.when.read(body) case final parts?) {
        final length = parts['length'];
        return CallWord(
          rule.kind,
          isVideo:
              parts.containsKey('video') || mark?.line('call_type') == 'video',
          length: length != null && _length.hasMatch(length) ? length : null,
        );
      }
    }
    return isMarked
        ? CallWord(null, isVideo: mark?.line('call_type') == 'video')
        : null;
  }
}
