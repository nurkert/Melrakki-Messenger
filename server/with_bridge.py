#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs a command beside a throwaway homeserver with the simulated bridge:

  python3 server/with_bridge.py sh -c 'cd packages/app_matrix && flutter test test/integration/bridge_api_test.dart'

The command finds in HOMESERVER and BRIDGE_API where both can be reached, and in
BRIDGE_FOLDER and BRIDGE_PROJECT the folder and the project for docker compose.
The ports are those in HOMESERVER_PORT and BRIDGE_PORT. Needs Docker.
"""
import os
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "dialogues"))
from record import Server  # noqa: E402

# As in tool/with_homeserver.sh: tests make their own accounts.
OPEN = """
enable_registration: true
enable_registration_without_verification: true
"""


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: with_bridge.py <command> [arguments]")
    ports = {name: os.environ.get(name, port)
             for name, port in (("HOMESERVER_PORT", "28128"), ("BRIDGE_PORT", "28129"))}
    with Server(["simulated"], overlay=HERE / "simulated/reachable.yaml", settings=OPEN, **ports) as server:
        done = subprocess.run(sys.argv[1:], check=False, env={
            **os.environ,
            "HOMESERVER": f"http://127.0.0.1:{ports['HOMESERVER_PORT']}",
            "BRIDGE_API": f"http://127.0.0.1:{ports['BRIDGE_PORT']}",
            "BRIDGE_FOLDER": str(server.folder),
            "BRIDGE_PROJECT": server.project,
        })
    sys.exit(done.returncode)


if __name__ == "__main__":
    main()
