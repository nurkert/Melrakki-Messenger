#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""The test files of one of several jobs that share a package: python3 tool/share_of_tests.py app_matrix 1/2

Every file belongs to exactly one job, whatever is added. The largest files are dealt out first, each to the job
with the least until then, since a large file mostly takes long."""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def shares(package, count):
    folder = ROOT / "packages" / package
    files = [(path.stat().st_size, path.relative_to(folder).as_posix()) for path in (folder / "test").rglob("*_test.dart")]
    jobs = [[0, []] for _ in range(count)]
    for size, name in sorted(files, key=lambda file: (-file[0], file[1])):
        job = min(jobs, key=lambda job: job[0])
        job[0] += size
        job[1].append(name)
    return [sorted(names) for _, names in jobs]


if __name__ == "__main__":
    number = re.fullmatch(r"([1-9])/([1-9])", sys.argv[2])
    if not number or int(number[1]) > int(number[2]):
        sys.exit(__doc__)
    print("\n".join(shares(sys.argv[1], int(number[2]))[int(number[1]) - 1]))
