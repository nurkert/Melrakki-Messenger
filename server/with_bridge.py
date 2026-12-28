#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs a command beside a throwaway homeserver with the simulated bridge:

  python3 server/with_bridge.py sh -c 'cd packages/app_matrix && flutter test test/integration/bridge_api_test.dart'

The command finds in HOMESERVER and BRIDGE_API where both can be reached, and in
BRIDGE_CONTAINER the container of the bridge, for restarting it. The ports are
those in HOMESERVER_PORT and BRIDGE_PORT. With BRIDGE_SELF_SIGN=false the bridge does
not sign its device, like many that somebody runs. With BRIDGE_REPORTS=true it says of
every message what became of it, which is off in most of them. Needs Docker.
"""
import os
import signal
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "dialogues"))
from record import Server  # noqa: E402

# As in tool/with_homeserver.sh: tests make their own accounts. The address counts
# more than the one before it in the file; apps are sent there after a sign-in.
OPEN = """
enable_registration: true
enable_registration_without_verification: true
rc_registration: {{per_second: 1000, burst_count: 1000}}
public_baseurl: "http://127.0.0.1:{port}/"
"""


REPORTS = """matrix:
  message_status_events: true
  delivery_receipts: true
"""


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: with_bridge.py <command> [arguments]")
    # Otherwise the containers would stay, and start again with the computer.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    ports = {name: os.environ.get(name, port)
             for name, port in (("HOMESERVER_PORT", "28128"), ("BRIDGE_PORT", "28129"))}
    signs = os.environ.get("BRIDGE_SELF_SIGN", "true")
    reports = REPORTS if os.environ.get("BRIDGE_REPORTS") == "true" else ""
    with Server(["simulated"], overlay=HERE / "simulated/reachable.yaml",
                bridges={"  self_sign: true\n": f"  self_sign: {signs}\n",
                         "provisioning:\n": f"{reports}provisioning:\n"},
                settings=OPEN.format(port=ports["HOMESERVER_PORT"]), **ports) as server:
        done = subprocess.run(sys.argv[1:], check=False, env={
            **os.environ,
            "HOMESERVER": f"http://127.0.0.1:{ports['HOMESERVER_PORT']}",
            "BRIDGE_API": f"http://127.0.0.1:{ports['BRIDGE_PORT']}",
            "BRIDGE_CONTAINER": f"{server.project}-simulated-1",
        })
    sys.exit(done.returncode)


if __name__ == "__main__":
    main()
