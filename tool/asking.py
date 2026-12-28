# SPDX-License-Identifier: AGPL-3.0-or-later
"""Asks a registry for something, for the scripts beside it."""
import http.client
import sys
import time
import urllib.error
import urllib.request

PAUSES = (2, 6, 18, 54)


def ask(request, timeout=60):
    """The bytes behind an address. A server that refuses is asked again: some do so now and then, also with
    403. What does not exist stays an error at once."""
    for pause in (*PAUSES, None):
        try:
            with urllib.request.urlopen(request, timeout=timeout) as answer:
                return answer.read()
        except (OSError, http.client.HTTPException) as error:
            if pause is None or isinstance(error, urllib.error.HTTPError) and error.code in (400, 404, 410):
                raise
            print(f"{error}; again in {pause} s", file=sys.stderr)
            time.sleep(pause)
