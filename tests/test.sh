#!/bin/sh
# sh tests/test.sh - needs BusyBox's date (on the router, or Linux with busybox).
# Runs two sections with a fake nvram; only writes in its own /tmp folder.
D=$(cd "$(dirname "$0")/../sections" && pwd)
T=/tmp/dmtest.$$; mkdir -m 700 "$T" || exit 1     # no mktemp on the router
trap 'rm -rf "$T"' EXIT
mkdir "$T/bin"
printf '#!/bin/sh\n[ -z "$HANG" ] || exec sleep 20\n' > "$T/bin/nvram"
printf '#!/bin/sh\necho "Name: x"\n' > "$T/bin/nslookup"
chmod +x "$T"/bin/*
export PATH="$T/bin:$PATH" DM_PREVIEW=1 DM_STATE="$T" DM_CONF="$T/conf" SYSLOG_CUR="$T/log" SYSLOG_OLD="$T/none"
# Today at noon, whatever the time of the run.
NOW=$(($(date +%s) - $(date +%H:%M:%S | awk -F: '{print $1 * 3600 + $2 * 60 + $3}') + 43200)); export NOW
rc=0
check() { if grep -q "$2" "$T/out"; then echo "PASS $1"; else echo "FAIL $1"; rc=1; fi; }

echo 'WAN_PLANNED="daily 08:09-09:08"' > "$T/conf"
echo "$(date '+%b %e') 08:30:00 rt WAN_Connection: WAN(0) link down." > "$T/log"
sh "$D/70-system.sh" > "$T/out" 2>&1
check "planned window with 08 and 09" 'WAN link drops (24h): 0 | planned (daily 08:09-09:08): 1'
check "log shorter than 24 h" "WATCH: system log starts $(date '+%d %b' | sed 's/^0//') 08:30 - 24h"

{ echo "$(date -d "@$((NOW - 172800))" '+%b %e') 08:00:00 rt x: y"; cat "$T/log"; } > "$T/log2"
SYSLOG_CUR="$T/log2" sh "$D/70-system.sh" 2>&1 | grep -c 'system log starts' > "$T/out"
check "log longer than 24 h: nothing said" '^0$'

: > "$T/alerts"
HANG=1 DM_ALERTS="$T/alerts" sh "$D/30-vpn.sh" > /dev/null 2>&1
grep -c 'nvram did not answer' "$T/alerts" > "$T/out"
check "nvram hanging: one alert" '^1$'
: > "$T/alerts"
DM_ALERTS="$T/alerts" sh "$D/30-vpn.sh" > /dev/null 2>&1
grep -c . "$T/alerts" > "$T/out"
check "nvram answering: no alert" '^0$'
exit $rc
