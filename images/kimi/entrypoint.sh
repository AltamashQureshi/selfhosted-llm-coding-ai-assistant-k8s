#!/bin/bash
set -e
python3 /opt/kimi-ctl/ctl.py sync || true
python3 /opt/kimi-ctl/ctl.py serve >/var/log/kimi-ctl.log 2>&1 &
# -b /terminal : served under a sub-path so nginx can proxy it
exec ttyd -W -p 7681 -b /terminal \
  -t fontSize=15 -t 'theme={"background":"#0d1117"}' \
  /usr/local/bin/kimi-session
