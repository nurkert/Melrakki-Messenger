#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs "dart test" with coverage, and sees to one fault of that program itself.

For coverage it connects to the service of the VM once for each test file. Now and then such a connection
is closed while it is made. Then the file counts as one that cannot be loaded, without a test of it having
run, and the program does not end any more after its last line: on GitHub it waited for 35 minutes, twice.

Only for exactly that message all is run once more, and this is said. A test that fails is never repeated.

Usage: dart_test.py <command> [arguments], such as: dart_test.py dart test --coverage-path=coverage/lcov.info
"""
import os
import signal
import subprocess
import sys
import threading

LOST = "Connection closed before full header was received, uri = http://127.0.0.1:"
ENDS = ("All tests passed!", "Some tests failed.", "All other tests passed!", "No tests ran.")
# For writing the coverage after the last line.
PATIENCE = float(os.environ.get("DART_TEST_PATIENCE", "120"))


def run(command):
    """The exit code, and whether a connection was lost while a file was loaded."""
    process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                               errors="replace", start_new_session=True)
    lost = False
    was_ended = threading.Event()

    def end():
        was_ended.set()
        os.killpg(process.pid, signal.SIGKILL)

    limit = None
    try:
        for line in process.stdout:
            sys.stdout.write(line)
            sys.stdout.flush()
            lost |= LOST in line and "Failed to load" in line
            if limit is None and line.rstrip().endswith(ENDS):
                limit = threading.Timer(PATIENCE, end)
                limit.start()
        code = process.wait()
    except BaseException:
        os.killpg(process.pid, signal.SIGKILL)
        raise
    finally:
        if limit:
            limit.cancel()
    if was_ended.is_set():
        print(f"dart test did not end within {PATIENCE:g} s after its last line, and was ended", flush=True)
        code = 1
    return code, lost


def main(command):
    if not command:
        sys.exit(__doc__)
    code, lost = run(command)
    if code and lost:
        print("dart test lost the connection to its own VM while it loaded a file; all is run once more", flush=True)
        code, _ = run(command)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
