#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Runs a command with throwaway mail servers beside it and removes them afterwards:
#   sh tool/with_mail_server.sh sh prototypes/mail_libraries/check.sh
# Dovecot twice, Postfix, and servers that misbehave on request, all on this machine only.
# The command finds them in its environment; server/mail/README.md lists the names.
# MAIL_PORT is the first of 19 ports to use; without it, free ones are taken.
# Needs Docker, Python 3 and openssl.
set -eu
exec python3 "$(dirname "$0")/../server/mail/serve.py" "$@"
