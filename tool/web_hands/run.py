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

QUIET, ALL = 300, 2700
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
    return {"ended": [command.rsplit("/", 1)[-1] for _, command in ended]} if ended else {}


listeners = []


def listen():
    """To what the system writes down about its programs. Into a new file each time, so that nothing is
    searched twice: it is a megabyte a second."""
    (folder / "searched").mkdir(exist_ok=True)
    file = folder / f"searched/system-log-{len(listeners)}"
    with open(file, "wb") as out:
        listeners.append((subprocess.Popen(["xcrun", "simctl", "spawn", simulator, "log", "stream", "--level",
                                            "default", "--style", "compact"], stdout=out, stderr=subprocess.DEVNULL),
                          file))


def search():
    began = time.time()
    last, log = listeners[-1]
    has_ended = last.poll() is not None
    listen()
    time.sleep(1)  # Until the new one hears everything too.
    last.terminate()
    last.wait(30)
    length = log.stat().st_size
    if has_ended or not length:
        raise OSError(f"nobody writes down what the system says: {length} bytes, ended with {last.returncode}"
                      if has_ended else "the system has said nothing")
    result = subprocess.run([str(folder / "build/find_left"), str(folder / "marks"), str(device / "data"), str(logs), str(folder / "searched")],
                            capture_output=True, text=True, check=True, timeout=230)
    say(f"  {result.stderr.strip()}, {length} bytes of log, "
        f"{time.time() - began:.0f} seconds")
    found = json.loads(result.stdout)
    if not found:
        log.unlink()
    return found


def colours(picture, sign=0):
    """How many the upper half of a picture has, which no keyboard covers, up to 1000: outside of the
    square in the middle that is [sign] pixels wide, and in it."""
    flat = folder / "flat.bmp"
    subprocess.run(["sips", "-s", "format", "bmp", str(picture), "--out", str(flat)], capture_output=True, check=True)
    data = flat.read_bytes()
    start, width = int.from_bytes(data[10:14], "little"), int.from_bytes(data[18:22], "little")
    size = int.from_bytes(data[28:30], "little") // 8
    line = (width * size + 3) // 4 * 4
    outside, inside = set(), set()
    left, right = (width - sign) // 2 * size, (width + sign) // 2 * size
    rows = list(range(start, len(data) - line + 1, line))
    # The first line of the file is the lowest one, unless the height is negative.
    upper = rows[len(rows) // 2:] if int.from_bytes(data[22:26], "little", signed=True) > 0 else rows[:len(rows) // 2][::-1]
    # From the middle upwards.
    for number, row in enumerate(upper):
        for at in range(row, row + width * size, size):
            is_in = number <= sign // 2 and left <= at - row < right
            (inside if is_in else outside).add(data[at:at + 3])
        if len(outside) >= 1000:
            break
    return [str(len(outside)), str(len(inside))]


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
                # The sign of the cover, 96 points, and what its edge touches.
                scale = int(re.search(r"@(\d)x", file.name)[1])
                result[file.name] = colours(picture, sign=98 * scale)
            return result
        time.sleep(0.2)
    say("\n".join(str(file.relative_to(home)) for file in (home / "Library").rglob("*")))
    return {}


def screenshot():
    subprocess.run(["xcrun", "simctl", "io", simulator, "screenshot", str(folder / "screen.png")], capture_output=True,
                   check=True)
    return {"screen": colours(folder / "screen.png")[:1]}


def look(how):
    subprocess.run(["xcrun", "simctl", "ui", simulator, "appearance", how], capture_output=True, check=True)
    return {}


HELP = {
    "light": lambda: look("light"),
    "dark": lambda: look("dark"),
    "end the page": lambda: end(lambda command: "com.apple.WebKit.WebContent" in command),
    "end the cookies": lambda: end(lambda command: "com.apple.WebKit.Networking" in command),
    "end the app": lambda: end(lambda command: "/Bundle/Application/" in command and "Hands-Runner" not in command),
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
    environment = {**os.environ, "TEST_RUNNER_WEB_STAGE": str(folder), "TEST_RUNNER_WEB_APP": app_id,
                   "TEST_RUNNER_WEB_AWAY": os.environ.get("WEB_AWAY", "0")}
    began = heard = time.time()
    helped, size = 0, 0
    listen()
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
            listeners[-1][0].terminate()
            if hands.poll() is None:
                hands.terminate()
                hands.wait(30)
    text = log.read_text(errors="replace")
    wanted = set(os.environ.get("WEB_HANDS", "").split() or re.findall(r"func (test\w+)", (here / "Hands.swift").read_text()))
    # Also "passed" for one that was skipped or started again after a crash.
    passed = set(re.findall(r"^Test Case '-\[\S+ (\w+)\]' passed", text, re.M)) - set(
        re.findall(r"^Test Case '-\[\S+ (\w+)\]' (?:failed|skipped)", text, re.M))
    kept = [line for line in text.splitlines()
            if re.search(r"^NOTE |error:|Test Case .*(passed|failed)|Executed |\*\* TEST", line)]
    say("\n".join(kept if kept else text.splitlines()[-60:]))
    if hands.returncode != 0 or passed != wanted:
        said = folder / "said"
        say(f"the hands ended with {hands.returncode}, not passed: {sorted(wanted - passed)}. The app said:\n{said.read_text() if said.exists() else 'nothing'}")
        sys.exit(1)


if __name__ == "__main__":
    main()
