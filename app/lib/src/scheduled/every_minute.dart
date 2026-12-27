// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../chats/session_providers.dart';

/// Builds again when a minute is over, for words about a time: "tomorrow" is
/// "today" after midnight. It looks once a second, because a clock can be set
/// and a device can sleep or come to another zone.
class EveryMinute extends ConsumerStatefulWidget {
  const EveryMinute({super.key, required this.builder});

  /// Gets the time of the clock of this device.
  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  ConsumerState<EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends ConsumerState<EveryMinute> {
  late final Timer _timer;
  late Object _drawn;

  DateTime get _now => ref.read(clockProvider)();

  Object get _minute {
    final now = _now;
    return (
      now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute,
      now.toLocal().timeZoneOffset,
    );
  }

  @override
  void initState() {
    super.initState();
    _drawn = _minute;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_minute == _drawn) return;
      setState(() => _drawn = _minute);
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _now);
}
