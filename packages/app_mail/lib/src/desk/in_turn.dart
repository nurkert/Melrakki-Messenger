// SPDX-License-Identifier: AGPL-3.0-or-later

/// Runs [_work] one at a time. Whoever asks while it runs waits for one run that
/// begins after that, together with all others who ask meanwhile: what it finds
/// is never older than the question, and nobody waits until everything is calm.
final class InTurn {
  InTurn(this._work);

  final Future<void> Function() _work;
  Future<void>? _running, _next;

  Future<void> call() {
    // It may be over already, with the next one about to begin.
    if (_next case final next?) return next;
    final running = _running;
    if (running == null) return _run();
    return _next = running.then((_) => _after(), onError: (_) => _after());
  }

  Future<void> _after() {
    _next = null;
    return _run();
  }

  Future<void> _run() {
    final run = _running = _work();
    void end() {
      if (identical(_running, run)) _running = null;
    }

    return run.then(
      (_) => end(),
      onError: (Object error, StackTrace trace) {
        end();
        Error.throwWithStackTrace(error, trace);
      },
    );
  }
}
