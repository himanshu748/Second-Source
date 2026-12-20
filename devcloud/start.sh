#!/bin/sh
# Live demo entry point (InterSystems Developer Cloud): start SCO, install Second-Source into it
# with the same install.py as the local edition, then serve the console on $PORT.
# The console takes the public web port (52773); IRIS's own web server moves to 52774.
set -e
cd /secondsource
iris start IRIS quietly
export PATH=/secondsource/devcloud/bin:$PATH
export DEVCLOUD_APP=/secondsource
export DEVCLOUD_DESK="python3 -B /secondsource/web/server.py"
export SCO_BASE_URL=http://127.0.0.1:52774
export SECOND_SOURCE_PORT="${PORT:-52773}"
echo "Installing Second-Source into SCO..."
python3 install.py
# Public rehearsal: keep only the fixed synthetic offers available across voting.
# No real supplier quotes are renewed. The regular TTL purge still runs.
iris session IRIS -U SC <<'IRIS'
set ^SecondSource("demo","refreshSpotQuotes")=1
halt
IRIS
# install.py started the console in the background to check it; run it in the foreground now.
kill "$(cat /tmp/desk.pid)" 2>/dev/null || true
sleep 1
set -a; . /secondsource/.env; set +a
exec python3 -B /secondsource/web/server.py
