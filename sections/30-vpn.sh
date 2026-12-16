#!/bin/sh
# TITLE: VPN
. "$(dirname "$0")/lib.sh"

WG_HANDSHAKE_MAX="${WG_HANDSHAKE_MAX:-600}"   # seconds
RESTART_WATCH=10                              # restarts of one tunnel in the window before "To watch"
VR3="/jffs/scripts/vpnmon-r3.sh"
VR3LOG="/jffs/addons/vpnmon-r3.d/vpnmon-r3.log"

shown=0

# --- WireGuard clients enabled in the router (wgc1..wgc5)
for n in 1 2 3 4 5; do
    [ "$(nv "wgc${n}_enable")" = "1" ] || continue
    shown=1
    ifc="wgc$n"
    desc=$(nv "wgc${n}_desc")
    if ! ip link show "$ifc" >/dev/null 2>&1; then
        echo "WGC$n${desc:+ ($desc)}: DOWN (interface missing)"
        add_alert "VPN: WireGuard client WGC$n is enabled but its interface is down"
        continue
    fi
    ep=$(wg show "$ifc" endpoints 2>/dev/null | awk 'NR == 1 {print $2}')
    hs=$(wg show "$ifc" latest-handshakes 2>/dev/null | awk 'NR == 1 {print $2}')
    if is_number "$hs" && [ "$hs" -gt 0 ]; then
        age=$((NOW - hs))
        echo "WGC$n${desc:+ ($desc)}: UP | ${ep:-endpoint ?} | handshake $(fmt_age "$age") ago"
        if [ "$age" -gt "$WG_HANDSHAKE_MAX" ]; then
            add_alert "VPN: WGC$n has had no handshake for $(fmt_age "$age") - tunnel probably not passing traffic"
        fi
    else
        echo "WGC$n${desc:+ ($desc)}: UP | ${ep:-endpoint ?} | no handshake yet"
        add_alert "VPN: WGC$n is up but has never completed a handshake"
    fi
done

# --- WireGuard server of the router (wgs1), only when enabled: who connected
# in the window. Peers are matched to the router's client list by tunnel
# address, so no key is ever read.
if [ "$(nv wgs1_enable)" = "1" ]; then
    shown=1
    if ! ip link show wgs1 >/dev/null 2>&1; then
        echo "WireGuard server: on | DOWN (interface missing)"
        add_alert "VPN: the WireGuard server is enabled but its interface wgs1 is down"
    else
        # "tunnel-address handshake-time" for each peer
        peers=$( { wg show wgs1 allowed-ips; echo "--"; wg show wgs1 latest-handshakes; } 2>/dev/null \
            | awk '$1 == "--" { h = 1; next } !h { a[$1] = $2; next } { print a[$1], $2 }')
        n_cli=0; seen=""
        for c in 1 2 3 4 5 6 7 8 9 10; do
            [ "$(nv "wgs1_c${c}_enable")" = "1" ] || continue
            n_cli=$((n_cli + 1))
            aip=$(nv "wgs1_c${c}_aips"); name=$(nv "wgs1_c${c}_name")
            hs=$(printf '%s\n' "$peers" | awk -v a="$aip" '$1 == a { print $2; exit }')
            is_number "$hs" && [ "$hs" -ge "$SINCE" ] && [ "$hs" -le "$NOW" ] || continue
            seen="${seen:+$seen, }${name:-client $c} (last seen $(date -d "@$hs" '+%H:%M' 2>/dev/null))"
        done
        if [ -n "$seen" ]; then
            echo "WireGuard server: on | $n_cli client(s) | connected (${WINDOW_H}h): $seen"
        else
            echo "WireGuard server: on | $n_cli client(s) | no connection (${WINDOW_H}h)"
        fi
    fi
fi

# --- OpenVPN clients (1..5). State: 0 stopped, 1 connecting, 2 connected, -1 error.
# A client is reported when it is running, or set to start with the WAN.
eas=",$(nv vpn_clientx_eas),"
for n in 1 2 3 4 5; do
    st=$(nv "vpn_client${n}_state")
    case "$st" in -1|1|2) ;; *) st=0 ;; esac
    auto=0
    case "$eas" in *",$n,"*) auto=1 ;; esac
    [ "$st" = "0" ] && [ "$auto" = "0" ] && continue
    shown=1
    desc=$(nv "vpn_client${n}_desc")
    srv="$(nv "vpn_client${n}_addr"):$(nv "vpn_client${n}_port")"
    case "$st" in
        2)  if ip link show "tun1$n" >/dev/null 2>&1; then
                echo "OpenVPN $n${desc:+ ($desc)}: CONNECTED | $srv"
            else
                echo "OpenVPN $n${desc:+ ($desc)}: DOWN (tun1$n missing) | $srv"
                add_alert "VPN: OpenVPN client $n reports connected but its interface tun1$n is missing"
            fi ;;
        1)  echo "OpenVPN $n${desc:+ ($desc)}: CONNECTING | $srv"
            add_alert "VPN: OpenVPN client $n is still connecting" ;;
        -1) echo "OpenVPN $n${desc:+ ($desc)}: ERROR (code $(nv "vpn_client${n}_errno")) | $srv"
            add_alert "VPN: OpenVPN client $n is in error (code $(nv "vpn_client${n}_errno"))" ;;
        0)  echo "OpenVPN $n${desc:+ ($desc)}: STOPPED (set to start with WAN) | $srv"
            add_alert "VPN: OpenVPN client $n should start with the WAN but is stopped" ;;
    esac
done

# --- VPNMON-R3 (optional): is it running, and what did it change?
if [ -f "$VR3" ]; then
    shown=1
    # Merlin's BusyBox ps lists every process with "w" and rejects "a"; Entware's
    # procps ps needs "ax" to list processes without a terminal. Both are asked.
    if { ps w; ps axww; } 2>/dev/null | grep -q "[v]pnmon-r3.sh"; then
        echo "VPNMON-R3: running"
    else
        echo "VPNMON-R3: NOT running"
        add_alert "VPN: VPNMON-R3 is installed but not running - tunnels are not monitored"
    fi
    # Log lines: "Oct 07 2026 07:34:26 host VPNMON-R3[pid] - INFO: WGC1 Connection Restarted [SEQ] - New Server: ..."
    if [ -f "$VR3LOG" ]; then
        # Restarts of the last 7 days ("R" lines); those of the window are listed.
        # VPNMON-R3's log carries the year, and it is kept across reboots.
        # Only the lines of the last 8 calendar days are dated (no line cap: a
        # night of restarts every 3 min is 180 lines, 16 Dec 2026), and those
        # written after a boot before the clock was set (year before 2025): they
        # happened right after the dated line before them (17 lines, same night).
        days=$(i=0; while [ "$i" -le 7 ]; do date -d "@$((NOW - i * 86400))" '+%b %d %Y'; i=$((i + 1)); done | tr '\n' '|')
        events=$(grep "Connection Restarted" "$VR3LOG" 2>/dev/null \
            | awk -v d="$days" 'BEGIN { n = split(d, a, "|"); for (i = 1; i <= n; i++) if (a[i] != "") k[a[i]] = 1 } ($1 " " $2 " " $3) in k || $3 + 0 < 2025' \
            | { prev=""; while IFS= read -r l; do
            set -f; set -- $l; set +f
            t=$(pdate "%b %d %Y %H:%M:%S" "$1 $2 $3 $4") || continue
            hm=$(printf '%s' "$4" | cut -c1-5); note=""
            if [ "$3" -lt 2025 ] 2>/dev/null; then
                [ -n "$prev" ] || continue
                t=$prev; hm="--:--"; note=" (clock not set yet)"
            else
                prev=$t
            fi
            [ "$t" -gt $((NOW - 7 * 86400)) ] && [ "$t" -le "$NOW" ] || continue
            echo "R"
            [ "$t" -ge "$SINCE" ] || continue
            slot=$(printf '%s\n' "$l" | sed -n 's/.*INFO: \([^ ]*\) Connection Restarted.*/\1/p')
            srv=$(printf '%s\n' "$l" | sed -n 's/.* Server: //p')
            printf '  %s %s -> %s%s\n' "$hm" "$slot" "$srv" "$note"
        done; })
        restarts=$(printf '%s\n' "$events" | grep -v '^R$' | grep .)
        trend_note vpn "$(printf '%s' "$restarts" | grep -c .)"
        n7=$(printf '%s\n' "$events" | grep -c '^R$')
        # The 7-day count is only shown when restarts keep coming back.
        week=""; [ "$n7" -ge 3 ] && week=" | 7 days: $n7"
        if [ -n "$restarts" ]; then
            echo "Tunnel restarts by VPNMON-R3 (${WINDOW_H}h): $(printf '%s\n' "$restarts" | wc -l)$week"
            printf '%s\n' "$restarts" | tail -5
        else
            echo "Tunnel restarts by VPNMON-R3 (${WINDOW_H}h): 0$week"
        fi
        # A tunnel restarted over and over (e.g. a server list on one failing
        # network) is something to watch, not an alert.
        printf '%s\n' "$restarts" | awk -v min="$RESTART_WATCH" '{ c[$2]++ } END { for (s in c) if (c[s] >= min) print s, c[s] }' \
            | sort | while read -r slot cnt; do
            echo "  To watch: $slot restarted $cnt times in ${WINDOW_H}h"
            add_watch "VPN $slot restarted $cnt times in ${WINDOW_H}h by VPNMON-R3"
        done
    fi
fi

[ "$shown" = "1" ] || exit 3
exit 0
