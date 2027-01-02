#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Tests tool/dart_test.py with programs that behave like "dart test": python3 tool/test_dart_test.py"""
import os
import pathlib
import subprocess
import sys
import tempfile
import time
import unittest

TOOL = pathlib.Path(__file__).resolve().parent / "dart_test.py"
LOST = ('+0 -1: loading test/a_test.dart [E]\\n  Failed to load "test/a_test.dart": Connection closed before full '
        'header was received, uri = http://127.0.0.1:4711/x=/ws')


class DartTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.runs = pathlib.Path(folder.name) / "runs"

    def run_it(self, first, then="print('+1: All tests passed!')", patience="2"):
        """What is printed and the exit code, where the program does [first] and, called again, [then]."""
        code = (f"import pathlib, sys, time\nruns = pathlib.Path({str(self.runs)!r})\n"
                "n = len(runs.read_text()) if runs.exists() else 0\nruns.write_text('x' * (n + 1))\n"
                f"if n == 0:\n    {first}\nelse:\n    {then}\n")
        done = subprocess.run([sys.executable, TOOL, sys.executable, "-u", "-c", code], capture_output=True,
                              text=True, timeout=60, env={**os.environ, "DART_TEST_PATIENCE": patience})
        return done.stdout, done.returncode, len(self.runs.read_text())

    def test_what_passes_runs_once(self):
        out, code, runs = self.run_it("print('+5: All tests passed!')")
        self.assertEqual((code, runs), (0, 1))
        self.assertIn("All tests passed!", out)

    def test_a_failing_test_is_never_repeated(self):
        _, code, runs = self.run_it("print('+4 -1: a test [E]\\n+4 -1: Some tests failed.'); sys.exit(1)")
        self.assertEqual((code, runs), (1, 1))

    def test_another_fault_while_loading_is_not_repeated(self):
        _, code, runs = self.run_it("print('Failed to load \"test/a_test.dart\": no such file'); sys.exit(1)")
        self.assertEqual((code, runs), (1, 1))

    def test_a_lost_connection_is_said_and_all_runs_once_more(self):
        out, code, runs = self.run_it(f"print('{LOST}\\n+4 -1: Some tests failed.'); time.sleep(50)")
        self.assertEqual((code, runs), (0, 2))
        self.assertIn("was ended", out)
        self.assertIn("once more", out)

    def test_it_is_not_repeated_a_second_time(self):
        lost = f"print('{LOST}\\n+4 -1: Some tests failed.'); sys.exit(1)"
        _, code, runs = self.run_it(lost, lost)
        self.assertEqual((code, runs), (1, 2))

    def test_a_test_that_fails_in_the_second_run_fails(self):
        _, code, runs = self.run_it(f"print('{LOST}\\n+4 -1: Some tests failed.'); sys.exit(1)",
                                    "print('+4 -1: Some tests failed.'); sys.exit(1)")
        self.assertEqual((code, runs), (1, 2))

    def test_one_that_passes_and_never_ends_is_a_fault(self):
        start = time.monotonic()
        _, code, runs = self.run_it("print('+5: All tests passed!'); time.sleep(50)")
        self.assertEqual((code, runs), (1, 1))
        self.assertLess(time.monotonic() - start, 30)


if __name__ == "__main__":
    unittest.main()
