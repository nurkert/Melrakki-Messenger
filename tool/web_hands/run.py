#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Lets the hands of Hands.swift use the window with a service's page, in a simulator that runs and
has the app of tool/test_web.sh:

    python3 tool/web_hands/run.py SIMULATOR APP_ID FOLDER

FOLDER gets the pictures and everything that was said. Does for the hands what only the Mac can do:
ends processes, searches the disk of the simulator, and looks at the picture that iOS keeps for the
app switcher. Gives up when nothing new was said for five minutes."""
import json
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

QUIET, ALL = 300, 1500
here = Path(__file__).resolve().parent
simulator, app_id, folder = sys.argv[1], sys.argv[2], Path(sys.argv[3]).resolve()
device = Path.home() / "Library/Developer/CoreSimulator/Devices" / simulator
logs = Path.home() / "Library/Logs/CoreSimulator" / simulator


def say(text):
    print(text, flush=True)


def processes():
    """Those of this simulator: number and command."""
    rows = [line.split(None, 2) for line in
            subprocess.run(["ps", "-axo", "pid=,ppid=,command="], capture_output=True, text=True).stdout.splitlines()]
    first = {pid for pid, _, command in rows if "launchd_sim" in command and simulator in command}
    return [(int(pid), command) for pid, parent, command in rows if parent in first]


def end(what):
    ended = [(pid, command) for pid, command in processes() if what(command)]
    for pid, _ in ended:
        os.kill(pid, signal.SIGKILL)
    return {"ended": [Path(command.split(" ")[0]).name for _, command in ended]} if ended else {}


def search():
    """Also what the system itself writes down about its programs."""
    began = time.time()
    marks = folder / "marks"
    first = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(marks.stat().st_mtime - 2))
    said = folder / "system-log"
    with open(said, "w", encoding="utf-8") as file:
        subprocess.run(["xcrun", "simctl", "spawn", simulator, "log", "show", "--start", first, "--info",
                        "--style", "compact"], stdout=file, stderr=subprocess.DEVNULL, timeout=200, check=False)
    (folder / "searched").mkdir(exist_ok=True)
    said.replace(folder / "searched/system-log")
    logged = time.time()
    result = subprocess.run([str(folder / "build/find_left"), str(marks), str(device / "data"), str(logs), str(folder / "searched")],
                            capture_output=True, text=True, check=True, timeout=230)
    say(f"  {result.stderr.strip()}, {(folder / 'searched/system-log').stat().st_size} bytes of log, "
        f"{logged - began:.0f} and {time.time() - logged:.0f} seconds")
    return json.loads(result.stdout)


def colours(picture):
    """How many the upper half of a picture has, which no keyboard covers, up to 1000."""
    flat = folder / "flat.bmp"
    subprocess.run(["sips", "-s", "format", "bmp", str(picture), "--out", str(flat)], capture_output=True, check=True)
    data = flat.read_bytes()
    start, width = int.from_bytes(data[10:14], "little"), int.from_bytes(data[18:22], "little")
    size = int.from_bytes(data[28:30], "little") // 8
    line = (width * size + 3) // 4 * 4
    found = set()
    rows = list(range(start, len(data) - line + 1, line))
    # The first line of the file is the lowest one, unless the height is negative.
    upper = rows[len(rows) // 2:] if int.from_bytes(data[22:26], "little", signed=True) > 0 else rows[:len(rows) // 2]
    for row in upper:
        found.update(data[at:at + 3] for at in range(row, row + width * size, size))
        if len(found) >= 1000:
            break
    return str(len(found))


def snapshot():
    home = Path(subprocess.run(["xcrun", "simctl", "get_app_container", simulator, app_id, "data"],
                               capture_output=True, text=True, check=True).stdout.strip())
    since = time.time() - 20
    until = time.time() + 60
    while time.time() < until:
        found = [file for file in (home / "Library/SplashBoard/Snapshots").rglob("*.ktx") if file.stat().st_mtime > since]
        if found:
            time.sleep(1)  # Written to its end.
            result = {}
            for number, file in enumerate(found):
                picture = folder / f"snapshot-{number}.png"
                subprocess.run(["sips", "-s", "format", "png", str(file), "--out", str(picture)], capture_output=True,
                               check=True)
                result[file.name] = [colours(picture)]
            return result
        time.sleep(0.2)
    say("\n".join(str(file.relative_to(home)) for file in (home / "Library").rglob("*")))
    return {}


def screenshot():
    subprocess.run(["xcrun", "simctl", "io", simulator, "screenshot", str(folder / "screen.png")], capture_output=True,
                   check=True)
    return {"screen": [colours(folder / "screen.png")]}


def look(how):
    subprocess.run(["xcrun", "simctl", "ui", simulator, "appearance", how], capture_output=True, check=True)
    return {}


HELP = {
    "light": lambda: look("light"),
    "dark": lambda: look("dark"),
    "end the page": lambda: end(lambda command: "com.apple.WebKit.WebContent" in command),
    "end the app": lambda: end(lambda command: re.search(r"/Runner\.app/Runner(\s|$)", command)),
    "search": search,
    "snapshot": snapshot,
    "screenshot": screenshot,
}


def main():
    (folder / "build").mkdir(parents=True, exist_ok=True)
    subprocess.run(["dart", "compile", "exe", str(here.parents[1] / "app/integration_test/support/find_left.dart"),
                    "-o", str(folder / "build/find_left")], capture_output=True, check=True)
    only = [f"-only-testing:Hands/Hands/{name}" for name in os.environ.get("WEB_HANDS", "").split()]
    log = folder / "hands.log"
    command = ["xcodebuild", "test", "-project", str(here / "Hands.xcodeproj"), "-scheme", "Hands", "-destination",
               f"id={simulator}", "-derivedDataPath", str(folder / "build"), "-parallel-testing-enabled", "NO", *only]
    environment = {**os.environ, "TEST_RUNNER_WEB_STAGE": str(folder), "TEST_RUNNER_WEB_APP": app_id}
    began = heard = time.time()
    helped, size = 0, 0
    with open(log, "wb") as out:
        hands = subprocess.Popen(command, stdout=out, stderr=subprocess.STDOUT, env=environment)
        try:
            while hands.poll() is None:
                time.sleep(0.05)
                if log.stat().st_size != size:
                    size, heard = log.stat().st_size, time.time()
                if time.time() - heard > QUIET or time.time() - began > ALL:
                    say(f"nothing new for {time.time() - heard:.0f} seconds, {time.time() - began:.0f} in all")
                    for pid, name in processes():
                        if "Runner" in name:
                            subprocess.run(["sample", str(pid), "1", "-mayDie"], check=False)
                    break
                try:
                    wish = json.loads((folder / "help").read_text())
                except (FileNotFoundError, ValueError):
                    continue
                if wish["number"] == helped:
                    continue
                helped = wish["number"]
                try:
                    result = HELP[wish["do"]]()
                except (subprocess.SubprocessError, OSError) as error:
                    result = {"failed": [repr(error), str(getattr(error, "stderr", ""))]}
                say(f"{time.time() - began:.0f} s, {wish['do']}: {json.dumps(result)[:2000]}")
                (folder / "helped.new").write_text(json.dumps({"number": helped, "result": result}))
                (folder / "helped.new").replace(folder / "helped")
        finally:
            if hands.poll() is None:
                hands.terminate()
                hands.wait(30)
    text = log.read_text(errors="replace")
    kept = [line for line in text.splitlines()
            if re.search(r"^NOTE |error:|Test Case .*(passed|failed)|Executed |\*\* TEST", line)]
    say("\n".join(kept if kept else text.splitlines()[-60:]))
    if hands.returncode != 0:
        said = folder / "said"
        say(f"the hands ended with {hands.returncode}. The app said:\n{said.read_text() if said.exists() else 'nothing'}")
        sys.exit(1)


if __name__ == "__main__":
    main()
