// SPDX-License-Identifier: AGPL-3.0-or-later

/// Whether nobody would notice work that stops everything else for a moment:
/// the app is in front, and for a minute nobody has used it and nothing has come
/// or gone.
///
/// Never in the background. There a phone suspends the app at any moment, and
/// one that holds a file then is ended.
final class QuietTime {
  QuietTime(this._uptime) : _last = _uptime();

  static const _least = Duration(minutes: 1);

  /// Nobody can set it, and it counts sleep too.
  final Duration Function() _uptime;
  Duration _last;
  bool _isInFront = true;

  /// Somebody does something, or a message or a mail was sent or came.
  void interrupt() => _last = _uptime();

  void showed({required bool isInFront}) {
    _isInFront = isInFront;
    interrupt();
  }

  bool get isNow => _isInFront && _uptime() - _last >= _least;
}
