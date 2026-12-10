#!/bin/sh
# shellcheck disable=SC2034
version=0.8.3
VERSION="0.8.3-test1"
# Both lines above carry the same release number (a test build adds "-testN"
# to the second only): amtm reads the first, menus of v0.2.0 read the second. Keep them on top, before any other mention.
#
# DigestMerlin - one daily e-mail summarising the health of an Asuswrt-Merlin
# router and its add-ons (Skynet, WireGuard/VPNMON-R3, spdMerlin, BACKUPMON...).
# Read-only: it reports, it never changes the router's configuration.
#
#   digestmerlin.sh                  open the menu
#   (shortcut: "digestmerlin" alone, from the SSH login after the install)
#   digestmerlin.sh preview          build the digest and print it (no e-mail)
#   digestmerlin.sh run              build the digest and e-mail it
#   digestmerlin.sh section NAME     run one section (e.g. "vpn") for testing
#   digestmerlin.sh diag             quick check: Internet, DNS, clock, VPN, schedules
#   digestmerlin.sh install [HH:MM]  schedule the daily e-mail (default 18:30)
#   digestmerlin.sh unschedule       stop the daily e-mail (files are kept)
#   digestmerlin.sh setup            download and install all files (first install)
#   digestmerlin.sh update           update to the latest version (settings are kept)
#   digestmerlin.sh uninstall        remove DigestMerlin completely
#   digestmerlin.sh watch            e-mail at once about new devices (run by cron
#                                    every 2 minutes when NEW_DEVICE_ALERT=1)
#
# Each section is a small script in sections/ (NN-name.sh). Sections whose
# tool is not installed are skipped. A failing or hanging section never stops
# the e-mail: it is reported as unavailable.

REPO="${DM_REPO:-https://raw.githubusercontent.com/PierreAlex-TiTi/DigestMerlin/main}"
SECTION_FILES="lib.sh 10-skynet.sh 20-diversion.sh 30-vpn.sh 40-speedtest.sh 50-backupmon.sh 60-devices.sh 70-system.sh"
# Data files in a sub-folder of the add-on folder: never run, only read.
DATA_FILES="lang/de.txt lang/es.txt lang/fr.txt lang/it.txt"
# Sections renamed in v0.4.0 ("old name|title"): removed on install or update,
# also for versions that kept no file list (v0.2.0 and older).
LEGACY_SECTIONS="20-vpn.sh|VPN 30-speedtest.sh|SPEED TESTS (spdMerlin) 40-backupmon.sh|BACKUPS (BACKUPMON) 50-devices.sh|NEW DEVICES 60-system.sh|SYSTEM"
SCRIPT_PATH="/jffs/scripts/digestmerlin.sh"
DM_DIR="${DM_DIR:-/jffs/addons/digestmerlin.d}"
SECTIONS_DIR="${SECTIONS_DIR:-$DM_DIR/sections}"
DM_CONF="${DM_CONF:-$DM_DIR/digestmerlin.conf}"
DM_STATE="${DM_STATE:-$DM_DIR/state}"
# E-mail: through Martinski's SendEmail add-on (amtm option "se"), which keeps
# the Custom Email Library up to date. If SendEmail is missing but the library
# is already there (installed by another add-on), it is used directly.
SENDEMAIL="${SENDEMAIL:-/jffs/scripts/SendEmail}"
SENDEMAIL_SCRIPT="${SENDEMAIL_SCRIPT:-/jffs/addons/SendEmail.d/SendEmail.sh}"
CEM_LIB="${CEM_LIB:-/jffs/addons/shared-libs/CustomEMailFunctions.lib.sh}"
AMTM_MAIL_DIR="${AMTM_MAIL_DIR:-/jffs/addons/amtm/mail}"
CRU_ID="DigestMerlin"
WATCH_ID="DigestMerlinWatch"    # cron job of the instant new-device e-mail
# The firmware reads this file at each SSH login: our "digestmerlin" shortcut lives there.
PROFILE_ADD="${PROFILE_ADD:-/jffs/configs/profile.add}"
LOGTAG="DigestMerlin"
SECTION_TIMEOUT="${SECTION_TIMEOUT:-120}"
RETRY_WAIT="${RETRY_WAIT:-60}"

DISABLED_SECTIONS=""
SUBJECT_PREFIX=""
# A settings file with a syntax error (e.g. a missing quote after a hand edit)
# must never stop the e-mail, the update or the uninstall: defaults are used
# and the digest says so.
CONF_BROKEN=""
# nvram reads can hang on some firmware builds: never wait more than 5 s.
# BusyBox before 1.30 wants "timeout -t 5", later versions "timeout 5"; Merlin's
# BusyBox has no timeout at all (Entware adds one): then the read runs in the
# background and is stopped after 5 s.
# KILL, not TERM: a stuck read may ignore TERM.
if timeout -t 1 -s KILL true >/dev/null 2>&1; then
    nv() { timeout -t 5 -s KILL nvram get "$1" 2>/dev/null; }
elif timeout -s KILL 1 true >/dev/null 2>&1; then
    nv() { timeout -s KILL 5 nvram get "$1" 2>/dev/null; }
else
    nv() {
        _nvo="/tmp/digestmerlin-nv.$$"
        nvram get "$1" > "$_nvo" 2>/dev/null &
        _nvp=$!; _nvi=0
        while kill -0 "$_nvp" 2>/dev/null && [ "$_nvi" -lt 50 ]; do
            # without usleep, sleep 1 counts as 10 tries: still 5 s at most
            if usleep 100000 2>/dev/null; then _nvi=$((_nvi + 1)); else sleep 1; _nvi=$((_nvi + 10)); fi
        done
        kill -9 "$_nvp" 2>/dev/null; wait "$_nvp" 2>/dev/null
        cat "$_nvo" 2>/dev/null; rm -f "$_nvo"
    }
fi

# Accepted range for each numeric setting: protects against typos (e.g. 6C).
setting_range() {
    case "$1" in
        WG_HANDSHAKE_MAX)    echo "180 86400" ;;
        SPEEDTEST_MAX_AGE_H) echo "1 720" ;;
        BACKUP_MAX_AGE_H)    echo "1 720" ;;
        DISK_ALERT_PCT)      echo "1 100" ;;
        CPU_TEMP_ALERT)      echo "40 125" ;;
        REBOOT_MAX_DAYS)     echo "1 365" ;;
        DEVICES_IGNORE_PRIVATE_MAC) echo "0 1" ;;
        UPDATE_CHECK)        echo "0 1" ;;
        NEW_DEVICE_ALERT)    echo "0 1" ;;
        *)                   echo "0 999999" ;;
    esac
}

# WAN_PLANNED: "Sun 03:00-03:10" or "daily 04:00-04:15" (day in English, 24-hour times).
valid_wan_window() {
    echo "$1" | grep -E -i -q '^(mon|tue|wed|thu|fri|sat|sun|daily) ([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$'
}

DM_NUM_SETTINGS="WG_HANDSHAKE_MAX SPEEDTEST_MAX_AGE_H BACKUP_MAX_AGE_H DISK_ALERT_PCT CPU_TEMP_ALERT REBOOT_MAX_DAYS DEVICES_IGNORE_PRIVATE_MAC UPDATE_CHECK NEW_DEVICE_ALERT"
load_conf() {
    CONF_BROKEN=""; CONF_INVALID=""
    [ -f "$DM_CONF" ] || return 0
    # Windows line endings (file edited on a PC) are removed on a copy.
    f="$DM_CONF"
    if grep -q "$(printf '\r')" "$DM_CONF" 2>/dev/null; then
        f="/tmp/digestmerlin-conf.$$"; tr -d '\r' < "$DM_CONF" > "$f" 2>/dev/null || { CONF_BROKEN=1; return 0; }
    fi
    # Syntax checked first, then loaded once in a subshell: an error that only
    # shows when the file runs (e.g. ${X:?}) cannot stop this script either.
    # shellcheck disable=SC1090
    if sh -n "$f" 2>/dev/null && ( . "$f" ) >/dev/null 2>&1; then
        # shellcheck disable=SC1090
        . "$f"
    else
        CONF_BROKEN=1
    fi
    [ "$f" = "$DM_CONF" ] || rm -f "$f"
    # Number settings: "08" is read as 8; anything else that is not a plain
    # number (e.g. "30%") is ignored and reported - the sections use the default.
    for k in $DM_NUM_SETTINGS; do
        eval "v=\${$k}"
        [ -n "$v" ] || continue
        n=$(echo "$v" | sed 's/^0*\([0-9]\)/\1/')
        # An invalid value is unset here too, so that the main script also
        # uses the default (UPDATE_CHECK is read by the main script).
        case "$n" in *[!0-9]*) CONF_INVALID="$CONF_INVALID$k=$v
"; unset "$k"; continue ;; esac
        [ ${#n} -le 6 ] || { CONF_INVALID="$CONF_INVALID$k=$v
"; unset "$k"; continue; }
        # Same limits as the menu (a hand edit could bypass them).
        r=$(setting_range "$k")
        if [ "$n" -lt "${r% *}" ] || [ "$n" -gt "${r#* }" ]; then
            CONF_INVALID="$CONF_INVALID$k=$v (allowed: ${r% *}-${r#* })
"
            unset "$k"; continue
        fi
        eval "$k=\$n"
    done
    if [ -n "$WAN_PLANNED" ] && ! valid_wan_window "$WAN_PLANNED"; then
        CONF_INVALID="${CONF_INVALID}WAN_PLANNED=$WAN_PLANNED (expected e.g. Sun 03:00-03:10)
"
        unset WAN_PLANNED
    fi
    # MAIL_LANG: "en" or a language whose file is installed (lang/xx.txt).
    if [ -n "$MAIL_LANG" ] && [ "$MAIL_LANG" != "en" ]; then
        case "$MAIL_LANG" in [a-z][a-z]) [ -f "$DM_DIR/lang/$MAIL_LANG.txt" ] ;; *) false ;; esac || {
            CONF_INVALID="${CONF_INVALID}MAIL_LANG=$MAIL_LANG (no such language - English is used)
"
            unset MAIL_LANG
        }
    fi
}
load_conf
export DM_DIR DM_CONF DM_STATE

umask 022   # Merlin shells may run with umask 000: never create world-writable files

say() { printf '%s\n' "$*"; }
log() { logger -t "$LOGTAG" "$*"; }

# Child processes of $1, read from /proc (no pgrep/pkill needed).
child_pids() {
    parent=$1
    for st in /proc/[0-9]*/stat; do
        { read -r line < "$st"; } 2>/dev/null || continue
        rest=${line##*) }                       # fields after "pid (name) "
        # shellcheck disable=SC2086
        set -- $rest                            # $1 = state, $2 = parent pid
        [ "$2" = "$parent" ] && { d=${st#/proc/}; echo "${d%/stat}"; }
    done
}

# Signal $1 and all its descendants: a hung nvram, wg or sqlite3 started by a
# section must not outlive it.
# All descendants of $1 (children first listed after their parent).
descendants() {
    for c in $(child_pids "$1"); do echo "$c"; descendants "$c"; done
}
# Stop $1 and everything it started. The list is taken once, before TERM: a
# child that ignores TERM is re-parented when its parent dies, and would no
# longer be found by a second search.
kill_tree() {
    pids="$1 $(descendants "$1")"
    # shellcheck disable=SC2086
    kill -TERM $pids 2>/dev/null; sleep 1
    # shellcheck disable=SC2086
    kill -KILL $pids 2>/dev/null
    return 0
}

section_name() {   # 30-vpn.sh -> vpn
    n=$(basename "$1" .sh)
    echo "${n#[0-9][0-9]-}"
}

# Problems that keep coming back: "To watch" when the same kind of problem (noted
# by the sections with trend_note) happened on 3 days or more of the last 7, and
# again today - a problem already solved does not stay in the e-mail all week.
# VPN restarts count from 3 a day (VPNMON-R3 changing server now and then is
# normal). State: one line per day and kind ("2026-11-24 dns 1"); a preview
# reads it but never saves.
trend_update() {
    [ -s "$DM_TREND" ] || return 0
    td=$(date -d "@$NOW" +%Y-%m-%d 2>/dev/null) || return 0
    tc=$(date -d "@$((NOW - 6 * 86400))" +%Y-%m-%d 2>/dev/null) || return 0
    th="$DM_STATE/trend.hist"
    # A clock not set yet (no NTP after a reboot: "Jan 1") would see the whole
    # history as "in the future" and replace it: trends are skipped that day.
    [ -z "$(awk -v t="$td" '$1 ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $1 > t' "$th" 2>/dev/null | head -1)" ] || return 0
    { awk -v t="$td" -v c="$tc" 'NF == 3 && $1 >= c && $1 < t && $3 ~ /^[0-9]+$/' "$th" 2>/dev/null
      awk -v t="$td" 'NF == 2 && $2 ~ /^[0-9]+$/ && !s[$1]++ { print t, $1, $2 }' "$DM_TREND"; } > "$WORK/trend"
    awk -v t="$td" '
        BEGIN { m["vpn"] = 3
                L["wan"] = "WAN link drops"; L["vpn"] = "VPN restarts (3 or more a day)"
                L["speed"] = "Failed speed tests"; L["dns"] = "DNS problems"; L["clock"] = "Clock not synchronised" }
        $3 >= (($2 in m) ? m[$2] : 1) { if (!(($1, $2) in d)) { d[$1, $2] = 1; n[$2]++ }; if ($1 == t) now[$2] = 1 }
        END { for (k in now) if ((k in L) && n[k] >= 3) print L[k] " on " n[k] " days of the last 7" }' "$WORK/trend" \
        | sort >> "$DM_WATCH"
    if [ -z "$DM_PREVIEW" ]; then
        # shellcheck disable=SC2174
        mkdir -p -m 700 "$DM_STATE" 2>/dev/null && cp "$WORK/trend" "$th.new" 2>/dev/null && mv "$th.new" "$th" 2>/dev/null
    fi
    return 0
}

build_digest() {
    NOW=$(date +%s)
    WINDOW_H=24
    SINCE=$((NOW - WINDOW_H * 3600))
    WORK="/tmp/digestmerlin.$$"
    rm -rf "$WORK"; mkdir -m 700 "$WORK" || return 1
    DM_ALERTS="$WORK/alerts"
    DM_WATCH="$WORK/watch"
    DM_TREND="$WORK/trend.today"
    : > "$DM_ALERTS"; : > "$DM_WATCH"; : > "$DM_TREND"
    export NOW WINDOW_H SINCE DM_ALERTS DM_WATCH DM_TREND
    trap 'rm -rf "$WORK" ${LOCK_HELD:+"$LOCK_HELD"}' EXIT
    trap 'rm -rf "$WORK" ${LOCK_HELD:+"$LOCK_HELD"}; exit 1' INT TERM

    out="$WORK/sections"; : > "$out"
    n_ok=0; n_bad=0; skipped=""
    # Sections renamed in v0.4.0 and left by an interrupted update: not run
    # (they would appear twice), reported below.
    legacy=$(legacy_left)
    for mod in "$SECTIONS_DIR"/[0-9][0-9]-*.sh; do
        [ -f "$mod" ] || continue
        case " $(echo $legacy) " in *" ${mod##*/} "*) continue ;; esac
        name=$(section_name "$mod")
        case " $DISABLED_SECTIONS " in *" $name "*) continue ;; esac
        title=$(sed -n '2s/^# TITLE: *//p' "$mod")
        title=${title:-$name}

        sh "$mod" > "$WORK/out" 2> "$WORK/err" &
        pid=$!
        w=0
        while kill -0 "$pid" 2>/dev/null && [ "$w" -lt "$SECTION_TIMEOUT" ]; do
            sleep 1; w=$((w + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then
            kill_tree "$pid"
            wait "$pid" 2>/dev/null
            body="Section unavailable (no answer after ${SECTION_TIMEOUT}s)"
            printf -- '- %s: section stopped after %ss\n' "$title" "$SECTION_TIMEOUT" >> "$DM_ALERTS"
            n_bad=$((n_bad + 1))
        else
            wait "$pid"; rc=$?
            if [ "$rc" -eq 3 ]; then
                skipped="$skipped $name"
                continue
            fi
            body=$(cat "$WORK/out")
            if [ "$rc" -ne 0 ] || [ -z "$body" ]; then
                err=$(tail -1 "$WORK/err")
                body="Section unavailable (error $rc)"
                printf -- '- %s: section failed (code %s)%s\n' "$title" "$rc" "${err:+ - $err}" >> "$DM_ALERTS"
                n_bad=$((n_bad + 1))
            else
                n_ok=$((n_ok + 1))
            fi
        fi
        printf '=== %s ===\n%s\n\n' "$title" "$body" >> "$out"
    done

    trend_update
    host=$(nv productid)
    if [ "$n_ok" -eq 0 ] && [ "$n_bad" -eq 0 ]; then
        if [ -n "$(ls "$SECTIONS_DIR"/[0-9][0-9]-*.sh 2>/dev/null)" ]; then
            printf -- '- No section ran: all sections are disabled or not applicable (menu option 4)\n' >> "$DM_ALERTS"
        else
            printf -- '- No section found in %s - reinstall with: sh %s update\n' "$SECTIONS_DIR" "$SCRIPT_PATH" >> "$DM_ALERTS"
        fi
    fi
    if ! date -D "%Y" -d "2000" +%Y >/dev/null 2>&1 && ! busybox date -D "%Y" -d "2000" +%Y >/dev/null 2>&1 \
        && ! /bin/date -D "%Y" -d "2000" +%Y >/dev/null 2>&1; then
        printf -- '- Cannot read syslog dates on this router (no BusyBox date) - 24h counters are not reliable\n' >> "$DM_ALERTS"
    fi
    if [ -n "$CONF_BROKEN" ]; then
        printf -- '- Settings file %s has a syntax error - default settings were used\n' "$DM_CONF" >> "$DM_ALERTS"
    fi
    printf '%s' "$CONF_INVALID" | while IFS= read -r kv; do
        [ -n "$kv" ] && printf -- '- Setting %s has an invalid value (%s) - its default was used\n' "${kv%%=*}" "${kv#*=}" >> "$DM_ALERTS"
    done
    if [ -n "$legacy" ]; then
        printf -- '- An update was interrupted: old section files are still there (%s) - run: sh %s update\n' "$(echo $legacy)" "$SCRIPT_PATH" >> "$DM_ALERTS"
    fi
    if [ -f "$DM_STATE/unsent" ]; then
        printf -- '- The previous digest could not be e-mailed - check the e-mail settings in amtm (em, se)\n' >> "$DM_ALERTS"
        # Its alerts were never seen: repeat them (the state has already moved on).
        # Each keeps the date of the digest it first appeared in; alerts already
        # reported today are not repeated, and none is listed twice.
        when=$(head -1 "$DM_STATE/unsent" | sed -n 's/.* - \([0-9-]*\)$/\1/p')
        awk -v when="${when:-?}" -v cur="$DM_ALERTS" '
            BEGIN { while ((getline l < cur) > 0) { sub(/^- /, "", l); seen[l] = 1 } }
            /^=== ALERTS ===$/ {a = 1; next}
            a && /^$/ {exit}
            a && /^- / {
                t = substr($0, 3); d = when
                if (t ~ /^\(not sent on [0-9-]+\) /) { d = substr(t, 14); sub(/\).*/, "", d); sub(/^\(not sent on [0-9-]+\) /, "", t) }
                if (t ~ /previous digest could not be e-mailed/ || (t in seen)) next
                seen[t] = 1; print "- (not sent on " d ") " t
            }' "$DM_STATE/unsent" > "$DM_ALERTS.carry"
        cat "$DM_ALERTS.carry" >> "$DM_ALERTS"; rm -f "$DM_ALERTS.carry"
    fi
    if [ -s "$DM_ALERTS" ]; then
        tag="ATTENTION"; summary="$(grep -c . "$DM_ALERTS") point(s) need attention - see ALERTS."
    elif [ "$n_bad" -gt 0 ]; then
        # Alerts could not be written (e.g. /tmp full): never "All green".
        tag="ATTENTION"; summary="$n_bad section(s) unavailable - see below."
    else
        tag="OK"; summary="All green."
    fi
    # Trends to keep an eye on (not alerts: the verdict and the subject stay as they are).
    if [ -s "$DM_WATCH" ]; then
        summary="$summary
$(sed 's/^/To watch: /' "$DM_WATCH")"
    fi
    # A newer DigestMerlin on GitHub: one line at the end (no alert). Reads the
    # public version file only; nothing is sent. No answer = no line.
    upd=""
    if [ "${UPDATE_CHECK:-1}" = "1" ]; then
        rv=$(remote_version)
        if [ -n "$rv" ] && is_newer "$rv" "$VERSION"; then
            upd="
Update available: DigestMerlin v$rv (menu option 6, or: sh $SCRIPT_PATH update)"
        fi
    fi
    SUBJECT="${SUBJECT_PREFIX:+${SUBJECT_PREFIX% } }[$tag] Daily digest ${host:-router} - $(date '+%Y-%m-%d')"
    BODY="=== SUMMARY ===
$summary

$(cat "$out")

=== ALERTS ===
$( [ -s "$DM_ALERTS" ] && cat "$DM_ALERTS" || echo "None")

Generated $(date '+%Y-%m-%d %H:%M') - covers the last ${WINDOW_H}h
Sections: $n_ok OK$( [ "$n_bad" -gt 0 ] && echo ", $n_bad unavailable")${skipped:+ | not installed:$skipped}
DigestMerlin v$VERSION$upd"
    return 0
}

# How the digest will be e-mailed: SendEmail, library, or none (also "none"
# when amtm's e-mail settings, option "em", were never saved).
mail_method() {
    if [ ! -s "$AMTM_MAIL_DIR/email.conf" ] || [ ! -s "$AMTM_MAIL_DIR/emailpw.enc" ]; then echo none
    elif [ -s "$SENDEMAIL_SCRIPT" ] && [ -x "$SENDEMAIL" ]; then echo SendEmail
    elif [ -f "$CEM_LIB" ]; then echo library
    else echo none
    fi
}

# One sending attempt of $subject / $mailbody. Returns the sender's code.
send_once() {
    case "$method" in
        SendEmail)
            bodyf="/tmp/digestmerlin-mail.$$"
            if ! { printf '%s\n' "$mailbody" > "$bodyf" && [ -s "$bodyf" ]; }; then
                rm -f "$bodyf"; log "ERROR: cannot write the e-mail to /tmp (is /tmp full?)"; return 1
            fi
            chmod 600 "$bodyf"
            # SendEmail puts each argument inside '...' and evaluates the list again:
            # an apostrophe would break it. A leading "-" or "Word=" would be taken as an option.
            # </dev/null: SendEmail never waits for a key, even from a terminal.
            sesubj=$(printf '%s' "$subject" | sed "s/'/’/g; s/^-*//; s/^\([A-Za-z]*\)=/\1 =/")
            "$SENDEMAIL" -html -quiet -From="DigestMerlin" "$sesubj" -Body="$bodyf" </dev/null >/dev/null 2>&1; r=$?
            rm -f "$bodyf"
            return "$r" ;;
        library)
            # In a subshell: nothing in the library can stop or change this script.
            # Success only if the send function itself ran and returned 0 (a
            # library that exits early is a failure, whatever its exit code).
            # Its exit code is curl's. Never its "sent successfully" text: it is
            # printed only on a terminal, so a cron run never sees it (v0.8.1 bug).
            # shellcheck disable=SC1090,SC2034
            r=$( ( . "$CEM_LIB" >/dev/null 2>&1; cemScriptFNameTag="$LOGTAG"
                   _SendEMailNotification_CEM_ "$subject" "$mailbody" >/dev/null 2>&1; echo "rc=$?" ) )
            case "$r" in rc=0) return 0 ;; rc=*) return "${r#rc=}" ;; *) return 1 ;; esac ;;
        *)  return 1 ;;
    esac
}

# Light styling of the e-mail, applied to the already escaped text (the digest
# itself, the preview and the saved copy stay plain): section titles in bold
# without "===", OK in green / ATTENTION and the alerts in red, footer in grey.
mail_style() {
    awk -v tag="$1" '
        function grey(t) { return "<span style=\"color:#59636e\">" t "</span>" }
        /^=== .* ===$/ { sec = substr($0, 5, length($0) - 8); print "<b>" sec "</b>"; next }
        /^ *To watch: / { i = index($0, "To watch: ")
            print "<span style=\"color:#9a6700\">" substr($0, 1, i - 1) "<b>To watch</b>: " substr($0, i + 10) "</span>"; next }
        sec == "SUMMARY" && NF {
            if (tag == "OK") print "<b style=\"color:#1a7f37\">OK</b> - " $0
            else print "<b style=\"color:#b42318\">ATTENTION</b> - " $0
            sec = "-"; next }
        sec == "ALERTS" && /^- / { print "<span style=\"color:#b42318\">" $0 "</span>"; next }
        sec == "ALERTS" && $0 == "None" { print grey($0); next }
        sec == "ALERTS" && /^$/ { sec = "FOOTER"; print; next }
        sec == "FOOTER" && /^Update available: / { print "<b>" $0 "</b>"; next }
        sec == "FOOTER" && NF { print grey($0); next }
        { print }'
}

# ---------------------------------------------------------------- mail language
# The digest is always built in English: the alerts, the summary, the history
# and the unsent copy read that text. Only what leaves by e-mail is translated,
# at the very end, by replacing known texts (lang/xx.txt, then your own
# lang/custom.txt). A text not in the file stays in English; any problem = the
# English e-mail is sent as is.

# Languages offered in the menu: "code|name", English first.
lang_list() {
    echo "en|English"
    for f in "$DM_DIR"/lang/*.txt; do
        [ -f "$f" ] || continue
        c=${f##*/}; c=${c%.txt}
        case "$c" in [a-z][a-z]) ;; *) continue ;; esac
        nm=$(sed -n 's/^# LANGUAGE: *//p' "$f" | head -1)
        echo "$c|${nm:-$c}"
    done
}

# "English => Translation" lines: lang/custom.txt first (it wins), then the language file.
lang_pairs() {
    [ -f "$DM_DIR/lang/custom.txt" ] && tr -d '\r' < "$DM_DIR/lang/custom.txt"
    if [ "${MAIL_LANG:-en}" != "en" ] && [ -f "$DM_DIR/lang/$MAIL_LANG.txt" ]; then
        tr -d '\r' < "$DM_DIR/lang/$MAIL_LANG.txt"
    fi
}

# Replaces each known text, longest first, in one pass (a translation is never
# translated again). "{}" in a text stands for a value (no ( ) | in it, nor < > in html);
# "^" = only at the start of a line (after spaces, "=" and <tags>). A text is
# only replaced as whole words.
# html: inside <...> nothing is replaced, and & < > are escaped in the pairs.
TRANSLATE_AWK='
function esc(t) { gsub(/&/, "\\&amp;", t); gsub(/</, "\\&lt;", t); gsub(/>/, "\\&gt;", t); return t }
function alnum(c) { return c ~ /^[A-Za-z0-9]$/ }
function parts(t, arr,    n, e) {
    n = 0
    while ((e = index(t, "{}")) > 0) { arr[++n] = substr(t, 1, e - 1); t = substr(t, e + 2) }
    arr[++n] = t; return n
}
# Text j at position i of s? Sets RES (its translation) and REND (next position).
# The values in {} are translated too (e.g. "daily" in "(schedule: daily)").
function match_at(s, i, j,    p1, pos, k, lit, rest, e, cap, res, last) {
    p1 = KP[j, 1]
    if (substr(s, i, length(p1)) != p1) return 0
    if (alnum(substr(p1, 1, 1)) && i > 1 && alnum(substr(s, i - 1, 1))) return 0
    pos = i + length(p1); res = VP[j, 1]
    for (k = 2; k <= NP[j]; k++) {
        lit = KP[j, k]; rest = substr(s, pos); e = index(rest, lit)
        if (e <= 1) return 0
        cap = substr(rest, 1, e - 1)
        if (cap ~ /[()|]/ || (mode == "html" && cap ~ /[<>]/)) return 0
        res = res walk(cap, 0) VP[j, k]; pos += e - 1 + length(lit)
    }
    last = KP[j, NP[j]]
    if (alnum(substr(last, length(last), 1)) && alnum(substr(s, pos, 1))) return 0
    RES = res; REND = pos; return 1
}
# top = 1: a whole line (texts found in it are in C[1..NC]); 0: a value in {}
# (all texts tried, those marked ^ never).
function walk(s, top,    out, i, n, st, ch, e, hit, q, j, nq) {
    out = ""; i = 1; n = length(s); st = top; nq = top ? NC : m
    while (i <= n) {
        ch = substr(s, i, 1)
        if (mode == "html" && ch == "<") {
            e = index(substr(s, i), ">")
            if (!e) { out = out substr(s, i); break }
            out = out substr(s, i, e); i += e; continue
        }
        hit = 0
        for (q = 1; q <= nq; q++) {
            j = top ? C[q] : ORD[q]
            if (A[j] && !st) continue
            if (!match_at(s, i, j)) continue
            out = out RES; i = REND; hit = 1; st = 0; break
        }
        if (hit) continue
        out = out ch; if (ch != " " && ch != "=") st = 0; i++
    }
    return out
}
# Dates: day names before a number ("Sun 15 Nov 11:25", "Sun 03:00"), month names
# between two numbers ("15 Nov 11:25", "24 Oct 2028"), and the "d" of durations
# ("3d16h"), from the "@Mon => ..." lines. Anything else is left alone.
function dates(s,    out, w, t, good) {
    if (!nd) return s
    out = ""
    while (match(s, /(Mon|Tue|Wed|Thu|Fri|Sat|Sun|Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) [0-9]/)) {
        w = substr(s, RSTART, 3)
        if (index("MonTueWedThuFriSatSun", w)) good = (RSTART == 1 || !alnum(substr(s, RSTART - 1, 1)))
        else good = (RSTART > 2 && substr(s, RSTART - 2, 2) ~ /^[0-9] $/)
        out = out substr(s, 1, RSTART - 1) ((good && (w in DT)) ? DT[w] : w); s = substr(s, RSTART + 3)
    }
    s = out s
    if (!("day-letter" in DT)) return s
    out = ""
    while (match(s, /[0-9]+d[0-9]+h/)) {
        t = substr(s, RSTART, RLENGTH)
        if ((RSTART == 1 || !alnum(substr(s, RSTART - 1, 1))) && !alnum(substr(s, RSTART + RLENGTH, 1))) sub(/d/, DT["day-letter"], t)
        out = out substr(s, 1, RSTART - 1) t; s = substr(s, RSTART + RLENGTH)
    }
    return out s
}
BEGIN {
    nl = split(ENVIRON["DM_PAIRS"], L, "\n"); m = 0
    for (x = 1; x <= nl; x++) {
        l = L[x]; sub(/\r$/, "", l)
        if (l ~ /^#/) continue
        p = index(l, " => "); if (p < 2) continue
        k = substr(l, 1, p - 1); v = substr(l, p + 4)
        if (substr(k, 1, 1) == "@") { if (v != "" && !(substr(k, 2) in DT)) { DT[substr(k, 2)] = (mode == "html") ? esc(v) : v; nd++ }; continue }
        a = 0; if (substr(k, 1, 1) == "^") { a = 1; k = substr(k, 2) }
        if (v == "" || length(k) < 2) continue
        if (mode == "html") { k = esc(k); v = esc(v) }
        nk = parts(k, kp); nv = parts(v, vp)
        if (nk != nv) continue
        bad = 0; for (y = 1; y <= nk; y++) if (kp[y] == "") bad = 1
        if (bad) continue
        id = a SUBSEP k; if (id in seen) continue; seen[id] = 1
        m++; A[m] = a; NP[m] = nk; KL[m] = length(k)
        for (y = 1; y <= nk; y++) { KP[m, y] = kp[y]; VP[m, y] = vp[y] }
        o = m; while (o > 1 && KL[ORD[o - 1]] < KL[m]) { ORD[o] = ORD[o - 1]; o-- }
        ORD[o] = m
    }
}
{
    NC = 0
    for (q = 1; q <= m; q++) { j = ORD[q]; if (index($0, KP[j, 1])) C[++NC] = j }
    if (!NC) print dates($0); else print dates(walk($0, 1))
}'

# translate html|text: stdin -> stdout, the English text unchanged on any problem.
translate() {
    _in=$(cat)
    _pairs=$(lang_pairs 2>/dev/null | grep ' => ' | grep -v '^#')
    if [ -z "$_pairs" ]; then printf '%s\n' "$_in"; return 0; fi
    _out=$(printf '%s\n' "$_in" | DM_PAIRS="$_pairs" awk -v mode="$1" "$TRANSLATE_AWK" 2>/dev/null); _rc=$?
    if [ "$_rc" -eq 0 ] && [ -n "$_out" ] && \
        [ "$(printf '%s\n' "$_out" | wc -l)" = "$(printf '%s\n' "$_in" | wc -l)" ]; then
        printf '%s\n' "$_out"
    else
        log "Mail language: translation failed - e-mail sent in English"
        printf '%s\n' "$_in"
    fi
}

send_digest() {
    method=$(mail_method)
    case "$method" in
        none)
            # Not returned straight away: the digest is kept as unsent below, so
            # its alerts reach the next e-mail once e-mail is set up again.
            log "ERROR: no way to send e-mail - set up e-mail in amtm (em) and install SendEmail (amtm, se)"
            say "ERROR: e-mail is not set up - in amtm: 'em' (e-mail settings), then 'se' (SendEmail)." >&2 ;;
        library)
            # A damaged library would stop this script: check it first.
            if ! sh -n "$CEM_LIB" 2>/dev/null; then
                log "ERROR: $CEM_LIB is damaged - install SendEmail (amtm, se)"
                say "ERROR: the e-mail library is damaged - in amtm, choose 'se' (SendEmail)." >&2
                method=none
            fi ;;
    esac
    # The digest is sent as HTML, with the text inside <pre> as is. Escape &,
    # < and >: an unescaped "<1m ago" can hide the rest of the digest in strict
    # mail clients (Outlook renders HTML with Word).
    subject="$SUBJECT"
    [ -n "$DM_TEST" ] && subject="[TEST] $SUBJECT"    # tell a test from the daily e-mail
    mailbody=$(printf '%s\n' "$BODY" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' | mail_style "$tag" | translate html)
    subject=$(printf '%s\n' "$subject" | translate text)
    try=1; rc=0; tries="${SEND_TRIES:-3}"
    [ "$method" = none ] && { tries=0; rc=1; }
    while [ "$try" -le "$tries" ]; do
        send_once; rc=$?
        if [ "$rc" -eq 0 ]; then
            if [ -n "$DM_TEST" ]; then
                log "Test digest sent ($tag)"
                save_last_run "$tag" sent
            else
                log "Daily digest sent ($tag, via $method)"
                rm -f "$DM_STATE/unsent"
                save_last_run "$tag" sent
            fi
            return 0
        fi
        log "Sending failed (attempt $try/$tries, code $rc)"
        [ "$try" -lt "$tries" ] && sleep "$RETRY_WAIT"
        try=$((try + 1))
    done
    if [ -n "$DM_TEST" ]; then
        save_last_run "$tag" "NOT sent"
        log "ERROR: test digest not sent (code $rc)"
        return 1
    fi
    # shellcheck disable=SC2174
    mkdir -p -m 700 "$DM_STATE"
    if ! { printf '%s\n\n%s\n' "$SUBJECT" "$BODY" > "$DM_STATE/unsent" && [ -s "$DM_STATE/unsent" ]; }; then
        log "ERROR: digest not sent and could not be saved (is /jffs full?)"
    fi
    chmod 600 "$DM_STATE/unsent"
    save_last_run "$tag" "NOT sent"
    if [ "$method" = none ]; then
        log "ERROR: digest not sent (no working e-mail method) - kept in $DM_STATE/unsent"
    else
        log "ERROR: digest not sent after $tries attempt(s) (code $rc) - kept in $DM_STATE/unsent"
    fi
    return 1
}

# Instant e-mail about new devices (cron, every 2 minutes, NEW_DEVICE_ALERT=1).
# The SECTION decides what is new (same rules as the digest: baseline, private
# MACs); this sends one short e-mail for all of them, then records them as known
# and as "alerted" so that the next digest lists them once, without an alert.
# One attempt per device: if the e-mail is reported as not sent, the device is
# not tried again (some mail servers deliver the e-mail, then report an error:
# a retry every 2 minutes was then a new e-mail every 2 minutes). It stays new
# for the next daily digest, which lists it and clears this list.
do_watch() {
    [ "${NEW_DEVICE_ALERT:-0}" = "1" ] || return 0
    case " $DISABLED_SECTIONS " in *" devices "*) return 0 ;; esac
    f="$SECTIONS_DIR/60-devices.sh"
    [ -f "$f" ] || return 0
    method=$(mail_method)
    [ "$method" = none ] && return 0
    lk=/tmp/digestmerlin-devices.lock
    if ! mkdir "$lk" 2>/dev/null; then
        p=$(cat "$lk/pid" 2>/dev/null)
        # Just created by the digest, which has not written its pid yet.
        [ -n "$p" ] || { sleep 2; p=$(cat "$lk/pid" 2>/dev/null); }
        [ -n "$p" ] && kill -0 "$p" 2>/dev/null && return 0     # the digest is reading the list
        rm -rf "$lk"; mkdir "$lk" 2>/dev/null || return 0
    fi
    echo $$ > "$lk/pid"
    trap 'rm -rf "$lk"' EXIT
    trap 'rm -rf "$lk"; exit 1' INT TERM
    NOW=$(date +%s); export NOW
    tried="$DM_STATE/devices_tried"
    new=$(DM_DEVICE_WATCH=1 sh "$f" 2>/dev/null | grep -E '^[0-9a-f]{2}(:[0-9a-f]{2}){5}\|' \
        | awk -F'|' -v f="$tried" 'BEGIN { while ((getline l < f) > 0) t[l] = 1 } !($1 in t)')
    [ -n "$new" ] || return 0
    n=$(printf '%s\n' "$new" | grep -c .)
    host=$(nv productid)
    first=$(printf '%s\n' "$new" | head -1 | cut -d'|' -f3)
    more=""; it="it"; [ "$n" -gt 1 ] && { more=" (+$((n - 1)) more)"; it="them"; }
    subject="${SUBJECT_PREFIX:+${SUBJECT_PREFIX% } }[NEW DEVICE] ${host:-router} - $first$more"
    body="New device(s) on the network of ${host:-the router}:

$(printf '%s\n' "$new" | awk -F'|' '{print "  " $1 "  " $2 "  " $3 $4}')

Seen $(date -d "@$NOW" '+%a %d %b %H:%M'). The next daily digest lists $it again, without a new alert.
To stop these e-mails: menu option 5, setting 11.

DigestMerlin v$VERSION"
    mailbody=$(printf '%s\n' "$body" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' | translate html)
    subject=$(printf '%s\n' "$subject" | translate text)
    if send_once; then
        # shellcheck disable=SC2174
        mkdir -p -m 700 "$DM_STATE"
        printf '%s\n' "$new" | cut -d'|' -f1 >> "$DM_STATE/known_macs"
        printf '%s\n' "$new" | sed "s/^/$NOW|/" >> "$DM_STATE/devices_alerted"
        log "New device e-mail sent: $(printf '%s\n' "$new" | awk -F'|' '{printf "%s%s (%s)", (NR > 1 ? ", " : ""), $1, $3}')"
    else
        # shellcheck disable=SC2174
        mkdir -p -m 700 "$DM_STATE"
        printf '%s\n' "$new" | cut -d'|' -f1 >> "$tried"
        log "New device e-mail reported as not sent: $(printf '%s\n' "$new" | cut -d'|' -f1 | tr '\n' ' ')- listed in the next daily digest, not tried again"
    fi
    return 0
}

# Shown in the menu header: "epoch|OK|sent"
save_last_run() {
    f=last_run; [ -n "$DM_TEST" ] && f=last_test     # a test never hides the last real digest
    # shellcheck disable=SC2174
    mkdir -p -m 700 "$DM_STATE" && printf '%s|%s|%s\n' "$(date +%s)" "$1" "$2" > "$DM_STATE/$f"
}

do_install() {
    t="${1:-18:30}"
    case "$t" in *:*) ;; *) say "Please give the time as HH:MM, e.g. 07:30"; return 1 ;; esac
    h=${t%%:*}; m=${t#*:}
    case "$h" in ''|*[!0-9]*) say "Invalid time: $t (use HH:MM)"; return 1 ;; esac
    case "$m" in ''|*[!0-9]*) say "Invalid time: $t (use HH:MM)"; return 1 ;; esac
    [ "$h" -le 23 ] && [ "$m" -le 59 ] || { say "Invalid time: $t"; return 1; }
    h=$(echo "$h" | sed 's/^0*\([0-9]\)/\1/')   # "008" -> "8", never octal
    m=$(echo "$m" | sed 's/^0*\([0-9]\)/\1/')
    job="$m $h * * * sh $SCRIPT_PATH run"
    cru d "$CRU_ID" 2>/dev/null
    cru a "$CRU_ID" "$job"
    # Re-create the schedule after each reboot.
    ss=/jffs/scripts/services-start
    [ -f "$ss" ] || printf '#!/bin/sh\n' > "$ss"
    sed -i "/# $CRU_ID\$/d" "$ss"
    [ -n "$(tail -c 1 "$ss")" ] && echo >> "$ss"    # file not ending with a newline
    printf 'cru a %s "%s" # %s\n' "$CRU_ID" "$job" "$CRU_ID" >> "$ss"
    chmod 755 "$ss"
    say "Daily digest scheduled at $(printf '%02d:%02d' "$h" "$m")."
}

do_unschedule() {
    cru d "$CRU_ID" 2>/dev/null
    ss=/jffs/scripts/services-start
    if [ -f "$ss" ] && grep -q "# $CRU_ID\$" "$ss"; then
        sed -i "/# $CRU_ID\$/d" "$ss"
        # Nothing left but the shebang (the file was created for DigestMerlin): remove it.
        [ -z "$(grep -v '^#!/bin/sh$' "$ss" | grep -v '^[[:space:]]*$')" ] && rm -f "$ss"
    fi
    say "Daily e-mail stopped. Files kept in $DM_DIR."
}

# Instant new-device e-mail: a cron job every 2 minutes while NEW_DEVICE_ALERT=1,
# re-created after each reboot by a services-start line marked # DigestMerlinWatch.
# Called when the setting changes, on install, update and uninstall.
watch_sync() {
    ss=/jffs/scripts/services-start
    if [ "${NEW_DEVICE_ALERT:-0}" = "1" ] && [ "$1" != "off" ]; then
        job="*/2 * * * * sh $SCRIPT_PATH watch"
        cru l 2>/dev/null | grep -q "#$WATCH_ID#" || cru a "$WATCH_ID" "$job"
        [ -f "$ss" ] || printf '#!/bin/sh\n' > "$ss"
        if ! grep -q "# $WATCH_ID\$" "$ss"; then
            [ -n "$(tail -c 1 "$ss")" ] && echo >> "$ss"
            printf 'cru a %s "%s" # %s\n' "$WATCH_ID" "$job" "$WATCH_ID" >> "$ss"
        fi
        chmod 755 "$ss"
    else
        cru d "$WATCH_ID" 2>/dev/null
        if [ -f "$ss" ] && grep -q "# $WATCH_ID\$" "$ss"; then
            sed -i "/# $WATCH_ID\$/d" "$ss"
            [ -z "$(grep -v '^#!/bin/sh$' "$ss" | grep -v '^[[:space:]]*$')" ] && rm -f "$ss"
        fi
    fi
    return 0
}

# Shortcut: typing "digestmerlin" opens the menu, from the next SSH login.
# One line in profile.add, marked like the other add-ons' lines there; only
# that line is ever touched. Never fails the caller. Prints "added" when the
# line was written.
SHORTCUT_RE='^alias digestmerlin=.*# DigestMerlin$'
add_shortcut() {
    l="alias digestmerlin=\"sh $SCRIPT_PATH\" # DigestMerlin"
    grep -qxF "$l" "$PROFILE_ADD" 2>/dev/null && return 0
    [ -L "$PROFILE_ADD" ] && return 0                  # a link: not ours to rewrite
    mkdir -p "${PROFILE_ADD%/*}" 2>/dev/null || return 0
    if [ -f "$PROFILE_ADD" ]; then
        sed -i "/$SHORTCUT_RE/d" "$PROFILE_ADD" 2>/dev/null
        [ -n "$(tail -c 1 "$PROFILE_ADD")" ] && echo >> "$PROFILE_ADD"   # no newline at the end
    fi
    printf '%s\n' "$l" >> "$PROFILE_ADD" 2>/dev/null && echo added
    return 0
}

remove_shortcut() {
    [ -f "$PROFILE_ADD" ] && [ ! -L "$PROFILE_ADD" ] && grep -q "$SHORTCUT_RE" "$PROFILE_ADD" || return 0
    sed -i "/$SHORTCUT_RE/d" "$PROFILE_ADD"
    # Nothing left (the file was created for DigestMerlin): remove it.
    [ -z "$(grep -v '^[[:space:]]*$' "$PROFILE_ADD")" ] && rm -f "$PROFILE_ADD"
    return 0
}

# Remove every trace: schedule, services-start line, shortcut, settings, history, files.
do_remove_all() {
    do_unschedule >/dev/null
    watch_sync off
    remove_shortcut
    rm -rf "$DM_DIR" /tmp/digestmerlin.* /tmp/digestmerlin-*
    rm -f "$SCRIPT_PATH"
    log "DigestMerlin removed"
    say "DigestMerlin has been removed. Thanks for trying it!"
}

# ---------------------------------------------------------------- install / update
# Used by "setup" (first install, e.g. from amtm), "update", amtm's
# "amtmupdate" and the menu. Everything is downloaded and checked first, so a
# failed download never leaves a half-updated copy. Settings and history are
# never touched.

# 0 if every file of this version is present (list kept at install time).
files_complete() {
    [ -f "$SCRIPT_PATH" ] && [ -f "$SECTIONS_DIR/lib.sh" ] || return 1
    [ -n "$(ls "$SECTIONS_DIR"/[0-9][0-9]-*.sh 2>/dev/null)" ] || return 1
    # The list of THIS version (an interrupted update can leave an older .files).
    for f in $SECTION_FILES; do
        [ -f "$SECTIONS_DIR/$f" ] || return 1
    done
    # A section renamed in v0.4.0 still there (update interrupted): reinstall.
    [ -z "$(legacy_left)" ]
}

# Old section files (renamed in v0.4.0) still present with our own title.
legacy_left() {
    printf '%s\n' "$LEGACY_SECTIONS" | sed 's/ \([0-9][0-9]-\)/\n\1/g' | while IFS='|' read -r f title; do
        [ -n "$f" ] && [ -f "$SECTIONS_DIR/$f" ] || continue
        [ "$(sed -n 2p "$SECTIONS_DIR/$f")" = "# TITLE: $title" ] && echo "$f"
    done
}

# Latest version number published on GitHub (empty if unreachable).
# VERSION= is read first: a test build carries its "-testN" there only.
remote_version() {
    r=$(curl -fsSL --max-time 20 "$REPO/digestmerlin.sh" 2>/dev/null) || return 0
    v=$(printf '%s\n' "$r" | sed -n 's/^VERSION="\([0-9][0-9.]*\(-[A-Za-z0-9]*\)\{0,1\}\)"$/\1/p' | head -1)
    [ -n "$v" ] || v=$(printf '%s\n' "$r" | sed -n 's/^version=\([0-9][0-9.]*\)$/\1/p' | head -1)
    echo "$v"
}

# Remove the sections renamed in v0.4.0, but only a file that still carries
# our own title on line 2: a section you wrote yourself is never touched.
# $1: the section files of the version just installed.
remove_legacy_sections() {
    for f in $(legacy_left); do
        case " $1 " in *" $f "*) ;; *) rm -f "$SECTIONS_DIR/$f" ;; esac
    done
    return 0
}

# A data file: "folder/file", one level, plain names, never state/ or sections/.
valid_data_path() {
    case "$1" in */*/*|*..*|state/*|sections/*) return 1 ;; esac
    echo "$1" | grep -E -q '^[a-z][a-z0-9-]*/[A-Za-z0-9][A-Za-z0-9._-]*$'
}

# Download all files into $1. Returns 1 on any failure. The list of sections
# is read from the NEW main script, so sections added by a later version are
# downloaded too (this running copy may be older).
fetch_release() {
    rm -rf "$1"; mkdir -p "$1/sections" || return 1
    src="$REPO"
    curl -fsSL --max-time 30 "$src/digestmerlin.sh" -o "$1/digestmerlin.sh" || return 1
    # From the main branch, GitHub caches each file on its own for a few minutes:
    # just after a release, the new main script could come with the old
    # sections. Every file is then taken from the release's tag (it never
    # changes); no tag yet = the update fails and nothing is changed.
    case "$src" in
        */DigestMerlin/main)
            v=$(sed -n 's/^VERSION="\([0-9][0-9.]*\)"$/\1/p' "$1/digestmerlin.sh" | head -1)
            [ -n "$v" ] || return 1
            src="${src%/main}/v$v"
            curl -fsSL --max-time 30 "$src/digestmerlin.sh" -o "$1/digestmerlin.sh" || return 1 ;;
    esac
    sh -n "$1/digestmerlin.sh" 2>/dev/null || return 1
    grep -q '^version=[0-9]' "$1/digestmerlin.sh" || return 1
    files=$(sed -n 's/^SECTION_FILES="\(.*\)"$/\1/p' "$1/digestmerlin.sh" | head -1)
    [ -n "$files" ] || return 1
    printf '%s\n' "$files" > "$1/.files"
    curl -fsSL --max-time 30 "$src/digestmerlin.conf.sample" -o "$1/digestmerlin.conf.sample" || return 1
    for f in $files; do
        case "$f" in */*|'') return 1 ;; esac      # plain file names only
        curl -fsSL --max-time 30 "$src/sections/$f" -o "$1/sections/$f" || return 1
        sh -n "$1/sections/$f" 2>/dev/null || return 1
    done
    # Data files announced by the NEW main script (none before v0.6.1).
    data=$(sed -n 's/^DATA_FILES="\(.*\)"$/\1/p' "$1/digestmerlin.sh" | head -1)
    printf '%s\n' "$data" > "$1/.datafiles"
    for f in $data; do
        valid_data_path "$f" || return 1
        mkdir -p "$1/${f%/*}" || return 1
        curl -fsSL --max-time 30 "$src/$f" -o "$1/$f" || return 1
        [ -s "$1/$f" ] || return 1
    done
}

# Install the files downloaded in $1, all or nothing: every file is first
# copied next to its target (.new); only when all copies succeeded are they
# renamed over the old ones. A running copy of the script is never overwritten
# in place, and a full /jffs leaves the old version intact.
install_release() {
    files=$(cat "$1/.files") || return 1
    mkdir -p "$DM_DIR/sections" "${SCRIPT_PATH%/*}" || return 1
    staged="$SCRIPT_PATH|$1/digestmerlin.sh
$DM_DIR/digestmerlin.conf.sample|$1/digestmerlin.conf.sample"
    for f in $files; do
        staged="$staged
$DM_DIR/sections/$f|$1/sections/$f"
    done
    data=$(cat "$1/.datafiles" 2>/dev/null)
    for f in $data; do
        valid_data_path "$f" || return 1
        mkdir -p "$DM_DIR/${f%/*}" || return 1
        staged="$staged
$DM_DIR/$f|$1/$f"
    done
    ok=1
    printf '%s\n' "$staged" > "$1/.staged"
    while IFS='|' read -r dst src; do
        cp "$src" "$dst.new" 2>/dev/null || { ok=0; break; }
    done < "$1/.staged"
    if [ "$ok" = "0" ]; then
        while IFS='|' read -r dst src; do rm -rf "$dst.new"; done < "$1/.staged"
        return 1
    fi
    while IFS='|' read -r dst src; do
        mv "$dst.new" "$dst" || ok=2
    done < "$1/.staged"
    if [ "$ok" = "2" ]; then
        while IFS='|' read -r dst src; do rm -f "$dst.new"; done < "$1/.staged"
        return 2
    fi
    # Sections shipped by the previous version but not by this one are removed.
    # Only names from our own list: a section you wrote yourself is never touched.
    if [ "$ok" = "1" ] && [ -f "$DM_DIR/.files" ]; then
        for f in $(cat "$DM_DIR/.files"); do
            case " $files " in *" $f "*) ;; *) case "$f" in */*|'') ;; *) rm -f "$DM_DIR/sections/$f" ;; esac ;; esac
        done
    fi
    [ "$ok" = "1" ] && remove_legacy_sections "$files"
    [ "$ok" = "1" ] && printf '%s\n' "$files" > "$DM_DIR/.files"
    # Same for data files: only those of our own previous list are removed.
    if [ "$ok" = "1" ]; then
        for f in $(cat "$DM_DIR/.datafiles" 2>/dev/null); do
            case " $data " in *" $f "*) ;; *) valid_data_path "$f" && rm -f "$DM_DIR/$f" ;; esac
        done
        printf '%s\n' "$data" > "$DM_DIR/.datafiles"
        for f in $data; do chmod 755 "$DM_DIR/${f%/*}"; chmod 644 "$DM_DIR/$f"; done
    fi
    chmod 700 "$DM_DIR"
    chmod 755 "$DM_DIR/sections" "$SCRIPT_PATH" "$DM_DIR"/sections/*.sh
    chmod 644 "$DM_DIR/digestmerlin.conf.sample"
    [ "$ok" = "1" ]
}

# Non-interactive update (also what amtm runs). 0 = updated, 1 = failed.
do_update() {
    tmp="/tmp/digestmerlin-update.$$"
    say "Downloading DigestMerlin..."
    if ! fetch_release "$tmp"; then
        rm -rf "$tmp"
        log "ERROR: update failed (download) - nothing was changed"
        say "ERROR: download failed - nothing was changed. Try again later." >&2
        return 1
    fi
    old=$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$SCRIPT_PATH" 2>/dev/null | head -1)
    install_release "$tmp"; irc=$?
    if [ "$irc" -ne 0 ]; then
        rm -rf "$tmp"
        if [ "$irc" -eq 2 ]; then
            log "ERROR: update only partly installed - run the update again"
            say "ERROR: the update was only partly installed (is /jffs full?) - free some space and run it again." >&2
        else
            log "ERROR: update failed (could not write the files) - nothing was changed"
            say "ERROR: could not write the files (is /jffs full?) - nothing was changed." >&2
        fi
        return 1
    fi
    new=$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$SCRIPT_PATH" | head -1)
    rm -rf "$tmp"
    log "Installed v$new (was v${old:-?})"
    # From v0.6.1 on, the version just installed finishes its own install, so
    # that what it brings new is set up by its own code, not by this older one.
    if grep -q '^    postupdate) ' "$SCRIPT_PATH"; then
        sh "$SCRIPT_PATH" postupdate "${old:-}" || log "WARNING: v$new could not finish its install - run the update again"
    else
        add_shortcut >/dev/null
        watch_sync
    fi
    say "DigestMerlin v$new installed."
    return 0
}

# Data files missing - after an update made by v0.6.0 or older, whose updater
# cannot fetch them: downloaded here, from the digest and the menu. All or
# nothing, quiet; when it fails, the next digest tries again.
complete_install() {
    miss=""
    for f in $DATA_FILES; do [ -s "$DM_DIR/$f" ] || miss="$miss $f"; done
    [ -n "$miss" ] || return 0
    curl --version >/dev/null 2>&1 || return 1
    [ -t 1 ] && say " Downloading the language files..."     # menu: never a silent wait
    ctmp="/tmp/digestmerlin-data.$$"; rm -rf "$ctmp"
    for f in $miss; do
        if ! valid_data_path "$f" || ! mkdir -p "$ctmp/${f%/*}" \
            || ! curl -fsSL --max-time 20 "$REPO/$f" -o "$ctmp/$f" 2>/dev/null || [ ! -s "$ctmp/$f" ]; then
            rm -rf "$ctmp"
            log "Language files not downloaded yet - tried again with the next digest"
            return 1
        fi
    done
    for f in $miss; do
        if ! { mkdir -p "$DM_DIR/${f%/*}" && cp "$ctmp/$f" "$DM_DIR/$f.new"; }; then
            for g in $miss; do rm -f "$DM_DIR/$g.new"; done
            rm -rf "$ctmp"; log "Language files not installed (is /jffs full?)"
            return 1
        fi
    done
    for f in $miss; do
        mv "$DM_DIR/$f.new" "$DM_DIR/$f"; chmod 755 "$DM_DIR/${f%/*}"; chmod 644 "$DM_DIR/$f"
    done
    rm -rf "$ctmp"
    printf '%s\n' "$DATA_FILES" > "$DM_DIR/.datafiles"
    log "Installed:$miss"
    return 0
}

# Run by the update, with the NEW version, once its files are in place ($1 =
# the version it replaces, empty on a first install).
do_postupdate() {
    add_shortcut >/dev/null
    watch_sync
}

# First install (install.sh and amtm call it): files, then the schedule question.
do_setup() {
    curl --version >/dev/null 2>&1 || { say "ERROR: curl not found" >&2; return 1; }
    do_update || return 1
    case "$(mail_method)" in
        none)    say "NOTE: e-mail is not set up yet - in amtm: 'em' (e-mail settings), then 'se' (SendEmail)." ;;
        library) say "NOTE: SendEmail is recommended to send the digest - in amtm, choose 'se'." ;;
    esac
    if cru l 2>/dev/null | grep -q "#$CRU_ID#"; then
        say "The daily e-mail is already scheduled: $(schedule_time)"
    elif [ -t 0 ]; then
        printf "Schedule the daily e-mail at 18:30? [y/N] "
        read -r ans
        case "$ans" in
            y|Y) sh "$SCRIPT_PATH" install 18:30 ;;
            *)   say "Not scheduled. You can do it from the menu (option 3)." ;;
        esac
    fi
    # Asked once, on a first install only: an update never turns it on by itself.
    if [ -t 0 ] && ! grep -q '^NEW_DEVICE_ALERT=' "$DM_CONF" 2>/dev/null; then
        printf "Also e-mail you as soon as a new device joins your network? [Y/n] "
        read -r ans
        case "$ans" in
            n|N) conf_set NEW_DEVICE_ALERT 0 >/dev/null
                 say "Not enabled. You can turn it on from the menu (option 5, setting 11)." ;;
            *)   if conf_set NEW_DEVICE_ALERT 1; then
                     NEW_DEVICE_ALERT=1; watch_sync
                     say "Enabled: new devices are e-mailed within 2 minutes (menu option 5, setting 11)."
                 fi ;;
        esac
    fi
    say ""
    say "Open the menu (preview, send time, sections, settings...):"
    say "    digestmerlin            (from your next SSH login)"
    say "    sh $SCRIPT_PATH   (now)"
}

# ---------------------------------------------------------------- menu
# The menu only calls the commands above and edits digestmerlin.conf.

# Settings offered in the menu:
# KEY|default|label|kind (num, opt = number or off, bool, text, window)|explanation|example
SETTINGS="WG_HANDSHAKE_MAX|600|VPN: seconds without a WireGuard handshake|num|Alert when a WireGuard tunnel has had no handshake for this long (seconds).|600 = 10 minutes
SPEEDTEST_MAX_AGE_H|25|spdMerlin: hours without a new result|num|Alert when spdMerlin has not produced a new result for this many hours.|25 for a daily test
BACKUP_MAX_AGE_H|26|BACKUPMON: hours since the last NVRAM backup|num|Alert when the last BACKUPMON NVRAM backup is older than this (hours).|26 for a daily backup
DISK_ALERT_PCT|90|Storage: % used|num|Alert when /jffs or the USB drive is this full or more (%).|90
CPU_TEMP_ALERT||CPU temperature in C|opt|Alert when the CPU reaches this temperature (C). Normal values depend on the model.|about 10 above your usual value, e.g. 75
REBOOT_MAX_DAYS||Days without a reboot|opt|Alert when the router has been running longer than this (days).|8 for a weekly reboot
DEVICES_IGNORE_PRIVATE_MAC|0|New devices: ignore private MACs (0 or 1)|bool|1 = do not report devices using a random private MAC address (phones, laptops).|0 to report them, 1 to ignore them
SUBJECT_PREFIX||Text in front of the e-mail subject|text|Added in front of the subject, e.g. to tell several routers apart.|[Home]
UPDATE_CHECK|1|Update check in the digest (0 or 1)|bool|1 = the digest says when a new DigestMerlin version is on GitHub (one check per digest, nothing is sent).|1 to check, 0 to never check
WAN_PLANNED||WAN: planned drops window (shown, no alert)|window|WAN drops that start in this window are still shown, but raise no alert - e.g. during a scheduled modem reboot. A day (Mon...Sun, or daily) and a time range, router time.|Sun 03:00-03:10
NEW_DEVICE_ALERT|0|New devices: instant e-mail (0 or 1)|bool|1 = an e-mail within 2 minutes when an unknown device joins the network, besides the daily digest (which lists it again). Follows setting 7 for private MACs.|1 to be told at once, 0 for the daily digest only
MAIL_LANG|en|Mail language|lang|Language of the e-mails (digest and new device e-mail). The menu and the logs stay in English; dates stay in English for now.|fr"

pause() { printf '\n Press Enter to continue... '; read -r _ || exit 0; }

# Current value of a setting in digestmerlin.conf (last definition wins), quotes removed.
conf_get() {
    [ -f "$DM_CONF" ] || return 0
    # Windows line endings and '...' quotes (file edited by hand) are accepted.
    tr -d '\r' < "$DM_CONF" | sed -n "s/^$1=//p" | tail -1 | sed "s/^\"\(.*\)\"\$/\1/; s/^'\(.*\)'\$/\1/"
}

# Write KEY="value" in digestmerlin.conf, replacing an existing line or adding one.
conf_set() {
    if [ ! -f "$DM_CONF" ]; then
        if [ -f "$DM_DIR/digestmerlin.conf.sample" ]; then
            cp "$DM_DIR/digestmerlin.conf.sample" "$DM_CONF"
        else
            printf '# DigestMerlin settings\n' > "$DM_CONF"
        fi
    fi
    DM_LINE="$1=\"$2\"" DM_KEY="$1" awk '
        BEGIN {k = ENVIRON["DM_KEY"]; line = ENVIRON["DM_LINE"]}
        index($0, k "=") == 1 {if (!done) print line; done = 1; next}
        {print}
        END {if (!done) print line}' "$DM_CONF" | tr -d '\r' > "$DM_CONF.new"
    # BusyBox awk returns 0 even when the write failed (full /jffs): check the
    # result before it replaces the settings.
    # shellcheck disable=SC1090
    if [ -s "$DM_CONF.new" ] && grep -q "^$1=" "$DM_CONF.new" && sh -n "$DM_CONF.new" 2>/dev/null \
        && ( . "$DM_CONF.new" ) >/dev/null 2>&1 && mv "$DM_CONF.new" "$DM_CONF"; then
        chmod 644 "$DM_CONF"
        return 0
    fi
    rm -f "$DM_CONF.new"
    if [ -n "$CONF_BROKEN" ]; then
        say " Could not save: $DM_CONF has an error. Fix it by hand (nano or vi), or delete it to go back to the defaults."
    else
        say " Could not save the setting (is /jffs full?) - nothing was changed."
    fi
    pause
    return 1
}

schedule_time() {
    cru l 2>/dev/null | grep "#$CRU_ID#" | head -1 | awk '{printf "%02d:%02d", $2, $1}'
}

menu_header() {
    printf '\033[2J\033[H'
    t=$(schedule_time)
    last="none yet"
    if [ -f "$DM_STATE/last_run" ]; then
        IFS='|' read -r lts ltag lstat < "$DM_STATE/last_run"
        last="$(date -d "@$lts" '+%a %d %b %H:%M' 2>/dev/null) [$ltag] $lstat"
    fi
    lasttest=""
    if [ -f "$DM_STATE/last_test" ]; then
        IFS='|' read -r tts ttag tstat < "$DM_STATE/last_test"
        lasttest="$(date -d "@$tts" '+%a %d %b %H:%M' 2>/dev/null) [$ttag] $tstat"
    fi
    case "$(mail_method)" in
        SendEmail) mail="SendEmail" ;;
        library)   mail="library only - install SendEmail (see below)" ;;
        *)         mail="NOT set up - see below" ;;
    esac
    n_all=0; n_off=0
    for mod in "$SECTIONS_DIR"/[0-9][0-9]-*.sh; do
        [ -f "$mod" ] || continue
        n_all=$((n_all + 1))
        case " $(conf_get DISABLED_SECTIONS) " in *" $(section_name "$mod") "*) n_off=$((n_off + 1)) ;; esac
    done
    say " ==============================================="
    say "   DigestMerlin v$VERSION  -  $(nv productid)"
    say " ==============================================="
    say "   Daily e-mail : ${t:-not scheduled}"
    say "   Last digest  : $last"
    [ -n "$lasttest" ] && say "   Last test    : $lasttest"
    say "   E-mail       : $mail"
    say "   Sections     : $((n_all - n_off)) of $n_all enabled"
    lname=$(lang_list | sed -n "s/^${MAIL_LANG:-en}|//p" | head -1)
    say "   Language     : ${lname:-English} (${MAIL_LANG:-en})"
    [ -n "$CONF_BROKEN" ] && say "   WARNING      : settings file has a syntax error - defaults in use"
    [ "$n_all" -eq 0 ] && say "   WARNING      : no section installed - use option 6 to reinstall"
    [ "$SHORTCUT_NEW" = "added" ] && say "   New          : type 'digestmerlin' to open this menu (next SSH login)"
    case "$(mail_method)" in
        none)
            say " -----------------------------------------------"
            say "   E-mail is not set up yet. Do it once in amtm:"
            say "   1. exit this menu (e) and type: amtm"
            say "   2. choose 'em' and enter your e-mail settings"
            say "   3. choose 'se' to install SendEmail"
            say "   4. come back here and send a test (option 2)" ;;
        library)
            say " -----------------------------------------------"
            say "   Recommended: install SendEmail, which keeps the"
            say "   e-mail library up to date: in amtm, choose 'se'." ;;
    esac
    say " -----------------------------------------------"
}

menu_time() {
    t=$(schedule_time)
    say ""
    say " Daily e-mail: ${t:-not scheduled}"
    printf ' New time HH:MM (e.g. 07:30), "off" to stop it, Enter to keep it: '
    read -r ans || exit 0
    case "$ans" in
        '') return ;;
        off|OFF) do_unschedule >/dev/null; say " Daily e-mail stopped." ;;
        *) do_install "$ans" ;;
    esac
    pause
}

menu_sections() {
    while :; do
        printf '\033[2J\033[H'
        say " Sections - choose a number to switch it on or off"
        say ""
        off=" $(conf_get DISABLED_SECTIONS) "
        i=0
        for mod in "$SECTIONS_DIR"/[0-9][0-9]-*.sh; do
            [ -f "$mod" ] || continue
            i=$((i + 1))
            name=$(section_name "$mod")
            title=$(sed -n '2s/^# TITLE: *//p' "$mod")
            case "$off" in *" $name "*) mark=" " ;; *) mark="x" ;; esac
            printf '   %d. [%s] %s\n' "$i" "$mark" "${title:-$name}"
        done
        say ""
        say "   b. Back"
        printf '\n Choose: '
        read -r ans || exit 0
        case "$ans" in
            b|B|'') return ;;
            *[!0-9]*) continue ;;
        esac
        i=0; pick=""
        for mod in "$SECTIONS_DIR"/[0-9][0-9]-*.sh; do
            [ -f "$mod" ] || continue
            i=$((i + 1))
            [ "$i" -eq "$ans" ] && pick=$(section_name "$mod")
        done
        [ -n "$pick" ] || continue
        new=""
        found=0
        for s in $(conf_get DISABLED_SECTIONS); do
            if [ "$s" = "$pick" ]; then found=1; else new="$new $s"; fi
        done
        [ "$found" = "0" ] && new="$new $pick"
        conf_set DISABLED_SECTIONS "${new# }"
    done
}

menu_settings() {
    while :; do
        printf '\033[2J\033[H'
        say " Settings - alerts are raised when a value goes past these limits"
        say ""
        i=0
        printf '%s\n' "$SETTINGS" | while IFS='|' read -r key def desc kind _help _ex; do
            i=$((i + 1))
            v=$(conf_get "$key"); [ -f "$DM_CONF" ] && grep -q "^$key=" "$DM_CONF" || v=$def
            case "$kind" in text|window) none="none" ;; *) none="off" ;; esac
            printf '  %2d. %-44s [%s]\n' "$i" "$desc" "${v:-$none}"
        done
        say ""
        say "   b. Back"
        printf '\n Choose: '
        read -r ans || exit 0
        case "$ans" in
            b|B|'') return ;;
            *[!0-9]*) continue ;;
        esac
        line=$(printf '%s\n' "$SETTINGS" | sed -n "${ans}p" 2>/dev/null)
        [ -n "$line" ] || continue
        IFS='|' read -r key def desc kind help ex <<EOF_LINE
$line
EOF_LINE
        case "$kind" in text|window) none="none" ;; *) none="off" ;; esac
        cur=$(conf_get "$key"); [ -f "$DM_CONF" ] && grep -q "^$key=" "$DM_CONF" || cur=$def
        printf '\033[2J\033[H'
        if [ "$kind" = "lang" ]; then
            say " $desc"
            say ""
            say " $help"
            say ""
            if [ "$(lang_list | wc -l)" -lt 2 ]; then
                say " The language files are not installed yet."
                printf ' Download them now? [Y/n] '
                read -r ans || exit 0
                case "$ans" in n|N) continue ;; esac
                complete_install || { say " Download failed - try again later (is the router online?)."; pause; continue; }
                say ""
            fi
            lang_list | while IFS='|' read -r c nm; do
                printf '   %-3s %s%s\n' "$c" "$nm" "$( [ "$c" = "${cur:-en}" ] && echo '   <- current')"
            done
            printf '\n Language code (e.g. fr), Enter to keep the current one: '
            read -r val || exit 0
            [ -n "$val" ] || continue
            case "$val" in [a-z][a-z]) ;; *) say " Please enter one of the codes above."; pause; continue ;; esac
            lang_list | grep -q "^$val|" || { say " Please enter one of the codes above."; pause; continue; }
            conf_set "$key" "$val" || continue
            MAIL_LANG=$val
            continue
        fi
        say " ${desc%% (*}"
        say ""
        say " $help"
        say " Example: $ex"
        say ""
        say " Current: ${cur:-$none}    Default: ${def:-$none}"
        case "$kind" in
            num)  printf ' New value (a number), Enter to keep the current value: ' ;;
            opt)  printf ' New value (a number), "off" to disable, Enter to keep the current value: ' ;;
            bool) printf ' New value (0 or 1), Enter to keep the current value: ' ;;
            text) printf ' New text, "none" to remove it, Enter to keep the current value: ' ;;
            window) printf ' New window (e.g. Sun 03:00-03:10), "none" to remove it, Enter to keep the current value: ' ;;
        esac
        read -r val || exit 0
        [ -n "$val" ] || continue
        case "$kind" in
            num)  is_num "$val" || { say " Please enter a number."; pause; continue; } ;;
            opt)  [ "$val" = "off" ] && val=""
                  [ -z "$val" ] || is_num "$val" || { say " Please enter a number or off."; pause; continue; } ;;
        esac
        case "$kind" in
            num|opt)
                if [ -n "$val" ]; then
                    val=$(echo "$val" | sed 's/^0*\([0-9]\)/\1/')   # "075" -> "75", never octal
                    [ ${#val} -le 6 ] || { say " Please enter a smaller number."; pause; continue; }
                    r=$(setting_range "$key"); lo=${r% *}; hi=${r#* }
                    if [ "$val" -lt "$lo" ] || [ "$val" -gt "$hi" ]; then
                        say " Please enter a value between $lo and $hi."; pause; continue
                    fi
                fi ;;
            bool) case "$val" in 0|1) ;; *) say " Please enter 0 or 1."; pause; continue ;; esac ;;
            window) [ "$val" = "none" ] && val=""
                  [ -z "$val" ] || valid_wan_window "$val" || { say " Please enter a day and a time range, e.g. Sun 03:00-03:10 or daily 04:00-04:15."; pause; continue; } ;;
            text) [ "$val" = "none" ] && val=""
                  case "$val" in *[\"\\\$\`\'=]*|-*) say ' Not allowed: " \ $ ` = and apostrophes, or a leading -'; pause; continue ;; esac ;;
        esac
        conf_set "$key" "$val" || continue
        # The instant e-mail needs its cron job created or removed now.
        [ "$key" = "NEW_DEVICE_ALERT" ] && { NEW_DEVICE_ALERT=$val; watch_sync; }
    done
}

is_num() { case "$1" in ''|*[!0-9]*) return 1 ;; *) return 0 ;; esac; }


# True if version $1 is newer than $2. A test build ("0.3.0-test9") is older
# than the release with the same number ("0.3.0").
is_newer() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        sa = (a ~ /-/); sb = (b ~ /-/); a0 = a; b0 = b; sub(/^[^-]*-/, "", a0); sub(/^[^-]*-/, "", b0)
        sub(/-.*/, "", a); sub(/-.*/, "", b)
        na = split(a, x, "."); nb = split(b, y, "."); n = (na > nb) ? na : nb
        for (i = 1; i <= n; i++) { if (x[i] + 0 > y[i] + 0) exit 0; if (x[i] + 0 < y[i] + 0) exit 1 }
        if (sa && sb) {        # two test builds of the same release: compare N of -testN
            ta = a0; tb = b0; gsub(/[^0-9]/, "", ta); gsub(/[^0-9]/, "", tb)
            exit !(ta + 0 > tb + 0) }
        exit !(sb && !sa) }'
}

menu_update() {
    say ""
    say " Checking GitHub..."
    remote=$(remote_version)
    if [ -z "$remote" ]; then
        say " Could not reach GitHub - try again later."
    elif is_newer "$remote" "$VERSION"; then
        printf ' Version %s is available (you have %s). Update now? [y/N] ' "$remote" "$VERSION"
        read -r ans || exit 0
        case "$ans" in
            y|Y)
                if do_update; then
                    say ""
                    say " Open the menu again to use the new version."
                    exit 0
                fi ;;
        esac
    elif ! files_complete; then
        printf ' You have the latest version, but some files are missing or out of date. Reinstall them now? [y/N] '
        read -r ans || exit 0
        case "$ans" in y|Y) do_update ;; esac
    else
        say " You have the latest version ($VERSION)."
    fi
    pause
}

menu_uninstall() {
    say ""
    say " This removes the schedule, the settings, the history and all DigestMerlin files."
    printf ' Remove DigestMerlin completely? [y/N] '
    read -r ans || exit 0
    case "$ans" in
        y|Y) do_remove_all; exit 0 ;;
    esac
}

menu() {
    # Users updating from v0.4 get the shortcut the first time they open the menu.
    SHORTCUT_NEW=$(add_shortcut)
    complete_install
    while :; do
        menu_header
        say "   1. Preview the digest (nothing is sent)"
        say "   2. Send the digest by e-mail now (test)"
        say "   3. Change the send time"
        say "   4. Enable / disable sections"
        say "   5. Alert thresholds and settings"
        say "   6. Check for updates"
        say "   7. Uninstall"
        say " -----------------------------------------------"
        say "   d. Quick check (Internet, DNS, clock, VPN)"
        say "   e. Exit"
        printf '\n Choose an option: '
        read -r ans || exit 0
        case "$ans" in
            1) say ""; say " Building the digest..."; say ""
               ( DM_PREVIEW=1; export DM_PREVIEW; build_digest && { say "Subject: $(printf '%s\n' "$SUBJECT" | translate text)"; say ""; printf '%s\n' "$BODY" | translate text; } )
               pause ;;
            2) say ""; say " Building and sending the digest..."
               # A test never moves the history on (known devices, firmware...):
               # the next scheduled digest still reports what it should.
               if ( SEND_TRIES=2; RETRY_WAIT=10; DM_PREVIEW=1; DM_TEST=1; export DM_PREVIEW DM_TEST
                    log "Building the daily digest (test from the menu)"; build_digest && send_digest ); then
                   say " Sent: check your inbox."
               else
                   say " NOT sent - check the e-mail settings in amtm ('em', and 'se' for SendEmail)."
               fi
               pause ;;
            3) menu_time ;;
            4) menu_sections ;;
            5) menu_settings ;;
            6) menu_update ;;
            7) menu_uninstall ;;
            d|D) do_diag; pause ;;
            e|E) say ""; exit 0 ;;
        esac
        # Settings may have changed: reload them.
        DISABLED_SECTIONS=""; SUBJECT_PREFIX=""
        load_conf
    done
}

# Quick check for a day of trouble, in the order a failure spreads: Internet,
# DNS, clock, VPN, scheduled tasks. Read-only; the first failed check comes with
# a hint. (24 Nov 2026: an hour of manual checks for what this prints at once.)
do_diag() {
    [ -f "$SECTIONS_DIR/lib.sh" ] || { say " Sections missing - run: sh $SCRIPT_PATH update"; return 1; }
    (
    . "$SECTIONS_DIR/lib.sh"
    first=""; hint=""
    chk() {   # status label hint
        if [ "$1" -eq 0 ]; then say " OK    $2"; else
            say " FAIL  $2"; [ -n "$first" ] || { first=$2; hint=$3; }
        fi
    }
    say ""; say " DigestMerlin quick check - $(date '+%a %d %b %Y %H:%M')"; say ""
    { ping -c 1 -W 2 1.1.1.1 || ping -c 1 -W 2 8.8.8.8; } >/dev/null 2>&1
    chk $? "Internet reachable without DNS (ping 1.1.1.1 / 8.8.8.8)" \
        "the router has no Internet: check the modem or box and the WAN cable"
    srv=$(dns_servers); bad=""
    for s in $srv; do dns_answers "$s" || bad="${bad:+$bad }$s"; done
    if [ -n "$bad" ]; then h="DNS server(s) not answering ($bad): choose another provider (WAN > Internet Connection > DNS)"
    else h="the DNS servers answer but the router does not: service restart_dnsmasq"; fi
    dns_answers 127.0.0.1
    chk $? "DNS of the router resolves $DNS_TEST_NAME" "$h"
    for s in $srv; do
        case " $bad " in *" $s "*) r=1 ;; *) r=0 ;; esac
        chk $r "DNS server $s answers" "choose another DNS provider (WAN > Internet Connection > DNS)"
    done
    if [ "$(nv dnspriv_enable)" = "1" ]; then
        pidof stubby >/dev/null 2>&1
        chk $? "DNS-over-TLS relay (stubby) running" "service restart_dnsmasq"
    fi
    [ "$(nv ntp_ready)" != "0" ] && [ "$(date +%Y)" -ge 2025 ]
    chk $? "Clock synchronised (NTP)" \
        "set it by hand (date -s \"YYYY-MM-DD HH:MM\"); it syncs by itself once the DNS works"
    for n in 1 2 3 4 5; do
        [ "$(nv "wgc${n}_enable")" = "1" ] || continue
        ping -c 1 -W 3 -I "wgc$n" 1.1.1.1 >/dev/null 2>&1
        chk $? "WireGuard client WGC$n passes traffic" "restart it (VPNMON-R3, or VPN > VPN Client)"
    done
    if [ "$(nv wgs1_enable)" = "1" ]; then
        ip link show wgs1 >/dev/null 2>&1
        chk $? "WireGuard server (wgs1) up" "VPN > VPN Server > WireGuard: apply again"
    fi
    cru l 2>/dev/null | grep -q '#DigestMerlin#'
    chk $? "Daily digest scheduled" "menu option 3"
    if [ -x /jffs/scripts/spdmerlin ]; then
        cru l 2>/dev/null | grep -q '#spdMerlin_generate#'
        chk $? "spdMerlin tests scheduled" "/jffs/scripts/spdmerlin startup /tmp/mnt/<your USB drive>"
    fi
    say ""
    if [ -z "$first" ]; then say " All checks passed."
    else say " First failed check: $first"; say " Hint: $hint"; fi
    )
}

usage() {
    sed -n 's/^#   \(digestmerlin\.sh .*\)/  \1/p' "$0"
}

case "$1" in
    ''|menu)
        if [ -t 0 ]; then menu; else usage; exit 1; fi
        ;;
    preview)
        DM_PREVIEW=1; export DM_PREVIEW
        build_digest || exit 1
        say "Subject: $(printf '%s\n' "$SUBJECT" | translate text)"; say ""
        printf '%s\n' "$BODY" | translate text
        ;;
    run)
        # One run at a time (cron and a manual run together would send the
        # same new-device alert twice). A lock left by a crashed run is taken over.
        LOCK=/tmp/digestmerlin.lock
        if ! mkdir "$LOCK" 2>/dev/null; then
            lpid=$(cat "$LOCK/pid" 2>/dev/null)
            # Just created by another run that has not written its pid yet.
            [ -n "$lpid" ] || { sleep 2; lpid=$(cat "$LOCK/pid" 2>/dev/null); }
            # A live pid that is not a DigestMerlin run (reused after a reboot) is stale.
            if [ -n "$lpid" ] && kill -0 "$lpid" 2>/dev/null && grep -q digestmerlin "/proc/$lpid/cmdline" 2>/dev/null; then
                log "Already running (pid $lpid) - this run is skipped"
                say "DigestMerlin is already running (pid $lpid)." >&2
                exit 1
            fi
            rm -rf "$LOCK"; mkdir "$LOCK" 2>/dev/null || exit 1
        fi
        echo $$ > "$LOCK/pid"
        LOCK_HELD="$LOCK"
        log "Building the daily digest"
        complete_install
        build_digest || { rm -rf "$LOCK"; exit 1; }
        send_digest; rc=$?
        rm -rf "$LOCK"
        exit "$rc"
        ;;
    section)
        f=$(ls "$SECTIONS_DIR"/[0-9][0-9]-"$2".sh 2>/dev/null | head -1)
        [ -n "$f" ] || { say "No section named '$2' in $SECTIONS_DIR"; exit 1; }
        DM_PREVIEW=1; export DM_PREVIEW
        sh "$f"; rc=$?
        [ "$rc" -eq 3 ] && { say "(section not applicable: tool not installed)"; exit 0; }
        exit "$rc"
        ;;
    install)    do_install "$2" ;;
    unschedule) do_unschedule ;;
    setup|-setup) do_setup ;;
    update)     do_update ;;
    postupdate) do_postupdate "$2" ;;
    amtmupdate)
        # amtm: "amtmupdate check" = is automatic update supported (0 = yes);
        # "amtmupdate" = update now, without any question.
        [ "$2" = "check" ] && exit 0
        do_update ;;
    uninstall|-uninstall)
        if [ "$2" = "-y" ]; then
            do_remove_all
        elif [ -t 0 ]; then
            menu_uninstall
            say " Nothing was removed."
        else
            say "To remove DigestMerlin completely: sh $SCRIPT_PATH uninstall -y"
            exit 1
        fi ;;
    version)    say "DigestMerlin v$VERSION" ;;
    watch)      do_watch ;;
    diag)       do_diag ;;
    *)
        usage
        exit 1
        ;;
esac
