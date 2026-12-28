#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""At least 90 % line coverage where a mistake costs data or security. See section 7 of the plan.

  python3 tool/check_coverage.py [package …]
  python3 tool/check_coverage.py app_matrix=one.info,two.info    a package whose tests were shared among jobs

A line counts once, and as covered if any of the reports has seen it run."""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIMITS = {"app_core": 90, "app_vault": 90, "app_matrix": 90, "app_bridges": 90, "app_mail": 90, "app_mail_native": 90, "app_player": 90, "app_streams": 90, "app_web": 90}
asked = dict(argument.partition("=")[::2] for argument in sys.argv[1:])
# A name that nobody knows would be a check of nothing.
if unknown := [name for name, reports in asked.items() if reports and name not in LIMITS]:
    sys.exit(f"no limit is known for {', '.join(unknown)}")
failed = False
# With names, only these packages.
for name, limit in LIMITS.items():
    if sys.argv[1:] and name not in asked:
        continue
    package = ROOT / "packages" / name
    code = [p for p in (package / "lib/src").rglob("*.dart") if not p.name.endswith(".g.dart")]
    if not code:
        continue
    reports = [Path(report) for report in asked.get(name, "").split(",") if report]
    if not reports and (report := package / "coverage/lcov.info").exists():
        reports = [report]
    # Whether each line has run.
    lines = {}
    covered_files = set()
    for report in reports:
        file = None
        for line in report.read_text(encoding="utf-8").splitlines():
            key, _, value = line.partition(":")
            if key == "SF":
                inside = f"/{name}/" in value or value.startswith("lib/")
                file = "lib/" + value.rpartition("lib/")[2] if inside and "/lib/" in f"/{value}" else None
                covered_files.add(Path(value).name)
            elif key == "DA" and file and not file.endswith(".g.dart"):
                number, times = value.split(",")[:2]
                lines[file, number] = lines.get((file, number), False) or int(times) > 0
    found, hit = len(lines), sum(lines.values())
    # A file no test ever loads is missing from the report and would look fine.
    unseen = [p.name for p in code if p.name not in covered_files and " => " in p.read_text(encoding="utf-8")]
    percent = 100 * hit / found if found else 0
    print(f"{name}: {percent:.1f} % of {found} lines" + (f", never loaded: {', '.join(unseen)}" if unseen else ""))
    failed |= percent < limit or bool(unseen)
sys.exit("coverage is too low" if failed else 0)
