// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'scheduled_providers.dart';

/// Builds again when a minute is over, for words about a time: "tomorrow" is
/// "today" after midnight. It looks once a second, because a clock can be set
/// and a device can sleep or come to another zone. The clock is that of the
/// server.
class EveryMinute extends ConsumerStatefulWidget {
  const EveryMinute({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  ConsumerState<EveryMinute> createState() => _EveryMinuteState();
}

class _EveryMinuteState extends ConsumerState<EveryMinute> {
  late final Timer _timer;
  late Object _drawn;

  /// Held, because the timer goes on for a moment after the app was locked: the
  /// providers are gone then, and without a window no frame takes this away.
  late DateTime Function() _now;

  Object get _minute {
    final now = _now();
    return (
      now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute,
      now.toLocal().timeZoneOffset,
    );
  }

  @override
  void initState() {
    super.initState();
    _now = ref.read(serverClockProvider);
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
  Widget build(BuildContext context) {
    _now = ref.watch(serverClockProvider);
    return widget.builder(context, _now());
  }
}
