#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Says where a program crashed, from the report that macOS writes about it.

show_crash.py <file>: the newest report of "app" that is younger than the file.
Only names of threads, libraries and functions, never what was read.
"""
import json
import pathlib
import sys
import time

REPORTS = pathlib.Path.home() / "Library/Logs/DiagnosticReports"


def newest(since):
    # The system writes it some seconds after the end.
    for _ in range(40):
        found = [p for p in REPORTS.glob("app-*.ips") if p.stat().st_mtime > since]
        if found:
            return max(found, key=lambda p: p.stat().st_mtime)
        time.sleep(1)
    return None


def main():
    path = newest(pathlib.Path(sys.argv[1]).stat().st_mtime)
    if not path:
        return print("macOS has written no report about it.")
    report = json.loads(path.read_text().split("\n", 1)[1])
    images = report.get("usedImages", [])
    print("Report of macOS:", report.get("exception", {}).get("type"), report.get("exception", {}).get("subtype"))
    for line in report.get("asi", {}).values():
        print(" ", *line)
    for number, thread in enumerate(report.get("threads", [])):
        name = thread.get("name") or thread.get("queue") or ""
        if thread.get("triggered"):
            print(f"Thread {number}, crashed: {name}")
        elif any("Player" in f.get("symbol", "") for f in thread["frames"]):
            print(f"Thread {number}: {name}")
        else:
            continue
        for frame in thread["frames"][:40]:
            image = images[frame["imageIndex"]] if frame.get("imageIndex", -1) < len(images) else {}
            print(f"  {image.get('name', '?')}  {frame.get('symbol', hex(frame.get('imageOffset', 0)))}")


if __name__ == "__main__":
    main()
