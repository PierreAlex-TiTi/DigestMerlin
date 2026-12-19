# Changelog

## v0.8.6 - 2026-12-19
- Fix (System): a planned WAN window with 08 or 09 in it (e.g. `Sun 08:00-08:30`) made the whole
  System section unavailable.
- Fix (nvram): a read stopped after 5 s was taken for an empty setting, so an enabled VPN tunnel
  could disappear from the digest without an alert. It is now an alert.
- System: **To watch** when the system log starts less than 24 h ago (cleared, or rotated early),
  as the 24 h counters then miss what came before.
- Menu: the mail language help still said that dates stay in English.

## v0.8.5 - 2026-12-16
- New alert (Speed tests): spdMerlin's automatic tests are no longer scheduled. spdMerlin re-creates
  its cron entries at boot only once the clock is set; after a boot without Internet none came
  back and no test ran, with no alert before the 25 h "no new result" limit.
- Fix (VPN): VPNMON-R3 restarts were read from its last 100 lines only, so a night of restarts
  every 3 minutes (181 in 10 h) was shown as at most 100. Restarts logged after a reboot before
  the clock was set (dated Jan 1 of an old year) were left out too: 17 more that night, so 83 were
  shown for 198. All the restarts of the last 7 days are now counted; those logged before the
  clock was set are listed with "--:--".
- Fix (System): a WAN drop with no "link up" logged before a reboot was shown as "not back up in
  the log" next to the longest closed drop (e.g. "longest 55s" for a 10 h outage). It is now
  shown as down until the reboot, and counted as the longest drop.

## v0.8.4 - 2026-12-15
- Fix (DNS check, digest and quick check): a DNS server that did not answer once within 5 s was
  reported, so a router busy at the digest time (other tasks at the same minute) got a false DNS
  alert. A server is now asked a second time 5 s later and reported only if both fail; a real
  outage is still reported. Thanks to scootertramp for the report.

## v0.8.3 - 2026-12-13
- Fix (new device e-mail): one attempt per device. Some mail servers deliver the e-mail and then
  report an error; the e-mail was then sent again every 2 minutes. A device whose e-mail is
  reported as not sent is no longer retried: the next daily digest reports it as a new device, as
  before. Thanks to ducky for the report.

## v0.8.2 - 2026-12-08
- Fix (e-mail through the amtm library, without SendEmail): v0.8.1 counted every automatic e-mail
  as failed, because the library prints its "sent successfully" line only on a terminal, never
  from cron. Sent e-mails were retried: the daily digest came up to 3 times, and the new device
  e-mail every 2 minutes. Back to v0.8.0's rule, the library's exit code (curl's), which does
  report a failure. Thanks to ducky for the report.

## v0.8.1 - 2026-12-07
- Fix (trends): after a reboot without NTP (clock set to Jan 1), the 7-day history was seen as
  "in the future" and replaced. Trends are now skipped on a day the clock is behind; the history
  is kept, and the System section still reports the clock.
- Fix (e-mail through the amtm library, without SendEmail): the library returns 0 even when
  sending failed ("Curl Status Code: 56" seen on a router). A digest is now sent only when the
  library says so; otherwise it is retried, then kept for the next e-mail as before.
- Update: all files now come from the release's tag. GitHub caches each file of the main branch
  separately for a few minutes: right after a release, an update could mix the new main script
  with old sections. Until the release is published, an update fails and changes nothing.
- README: the example digest showed a version that was never published.

## v0.8.0 - 2026-12-02
- System: **DNS and clock**. An alert when the router cannot resolve names or its clock is not
  synchronised (NTP); a line to watch when only some DNS servers do not answer, with their
  addresses. Nothing is shown while all is well. (Seen on a router on 24 Nov. 2026: the DNS
  provider stopped answering, the clock was lost at the next reboot, and nothing worked.)
- **Trends**: WAN link drops, VPN restarts (3 or more a day), failed speed tests, DNS problems
  and an unsynchronised clock are kept per day for 7 days. **To watch** when one of them happened
  today and on at least 2 other days of the last 7. Nothing on a good day.
- **Quick check** (menu `d`, or `digestmerlin.sh diag`): Internet without DNS, DNS and each DNS
  server, DNS-over-TLS relay, clock, WireGuard clients and server, scheduled tasks; names the
  first failed check with a hint. Read-only.
- VPN: the router's own **WireGuard server**, when it is enabled: number of clients, and which
  ones connected in the last 24 h ("iPhone (last seen 21:31)"), so a connection you did not make
  shows up. An alert if the server is enabled but its interface is down. No key is read: clients
  are matched by their tunnel address.

## v0.7.1 - 2026-11-19
- Mail language: **dates are translated** too - day and month names ("dim. 15 nov. 11:25"), and
  the "d" of durations in French and Italian ("3j16h"). They come from the `@Mon => ...` lines at
  the end of each language file; your own in `lang/custom.txt`.
- VPN: **To watch** when VPNMON-R3 restarted the same tunnel 10 times or more in 24 h (seen on a
  router: 67 restarts in one night, every server of the list being on the same failing network).
  The digest stays OK.
- Speed tests: comparisons start after **3 results** of the same time of day instead of 7, i.e.
  3 days after a change of VPN server instead of a week (with a 12-server list, VPNMON-R3 changes
  server often). With 3 results the reference is the lowest of them, so a line means "30% below
  every earlier result at this time on this server".
- Fix (speed tests): after a change of VPN server, the results of that day were all filed under
  the new server, even those made before the change. They now count for no server.
- Fix (mail language): "excluded from automatic tests" and "automatic tests off" stayed in
  English in the speed test lines.

## v0.7.0 - 2026-11-02
- **E-mail in your language** (setting 12 `MAIL_LANG`): English (default), Français, Deutsch,
  Español, Italiano. The digest and the new device e-mail are translated; the menu, the logs and
  the dates stay in English. The subject tags ([OK], [ATTENTION], [NEW DEVICE]) are not translated,
  so mail filters keep working. An update never changes the language; the menu shows it.
- Language files in `/jffs/addons/digestmerlin.d/lang/` (plain text, one `English => translation`
  line per text). Your own wording in `lang/custom.txt`: read first, never touched by an update.
  The digest is still built in English: a text missing from a file stays in English, and if
  anything goes wrong the e-mail is sent in English. German, Spanish and Italian are first
  versions: corrections from native speakers are welcome.
- Update: the new version now finishes its own install, and the update can install data files
  (such as the language files). After an update from v0.6.0 or older, whose updater cannot fetch
  them, v0.7.0 downloads them itself at the next digest or when the menu is opened.
- Fix: the new device e-mail job could take over the device-list lock while the digest was
  creating it (at worst a device reported twice).
- Fix: without `timeout` and `usleep`, a stuck nvram read could hold a section about 50 s
  instead of 5 s.

## v0.6.0 - 2026-11-01
- **New device e-mail** (optional, setting 11 `NEW_DEVICE_ALERT`): an e-mail within 2 minutes when
  an unknown device joins the network, besides the daily digest, which lists it again with
  "(alerted at ...)" and without a second alert. One e-mail for several devices; private MACs follow
  setting 7; an e-mail that cannot be sent is tried again 2 minutes later. A first install asks
  whether to turn it on; an update never does. Its cron job and its services-start line are
  added and removed with the setting, and on uninstall.
- SYSTEM: **HTTPS certificate** of the web interface - its expiry date, with an alert 30 days
  before it expires (useful with Let's Encrypt or an imported certificate). Not shown when the web
  interface uses HTTP only.
- SYSTEM: an **nvram command stuck** for more than 2 minutes at digest time is reported, with the
  program that called it (on some firmware builds an nvram read sometimes never returns, and the
  add-on waiting for it hangs too). It is only reported, never stopped.

## v0.5.0 - 2026-10-30
- **To watch** (speed tests): a download or upload 30% or more below the usual best of the same
  interface at the same time of day gets a line under its result and is listed under the verdict
  in SUMMARY. It is not an alert: the digest stays OK. The usual best is the 3rd best result of
  the last 30 days within 90 minutes of the same time of day (evening results are compared with
  evenings). DigestMerlin keeps a 30-day history of spdMerlin's results, which itself keeps only
  10; comparisons start after 7 results of the same time of day. A VPN tunnel is only compared
  with its results on the same VPN server.
- WAN link drops and VPNMON-R3 restarts show their 7-day count when they keep coming back
  (2 drops, 3 restarts or more in 7 days). WAN drops are remembered between digests, so the
  count survives the rotation of the router's logs.
- Shortcut: type `digestmerlin` to open the menu (from the next SSH login). One line, marked
  `# DigestMerlin`, is added to `/jffs/configs/profile.add` on install, on update, or the first time
  the menu is opened after updating from v0.4; uninstalling removes it.
- Skynet: when its malware lists refresh at a random hour (Skynet's default, "auto"), the alert now
  waits 48h instead of 26h. Skynet draws a new hour each time it starts or updates, so two daily
  refreshes can be up to 46h apart without anything wrong. With a fixed hour, 26h as before.
- New setting `WAN_PLANNED` (menu 5.10), e.g. `Sun 03:00-03:10`: WAN drops that start in this
  window - a scheduled modem reboot - are shown apart and raise no alert. Drops outside it, or a link
  that does not come back up, still do. Planned drops are left out of the 7-day count.
- SYSTEM: in `/jffs/scripts`, only what can run is counted as a script (a folder, an executable, a
  `.sh` file or a file starting with `#!`). A log or a list kept there by another script is now
  reported with the data files, without an alert.

## v0.4.0 - 2026-10-22
- New section: **Diversion** (ad blocking). Shows its version and status, the size of the blocking
  list and whether dnsmasq loads it, the last list update and the ads blocked this week (Diversion's
  daily count). Alerts when Diversion or ad blocking is off, when the list is missing, empty, not loaded or
  halved since the last digest, when the list misses its weekly update, and when Diversion's files on
  the USB drive cannot be found.
- SYSTEM: **WAN link drops** in the last 24h (when the link to the modem went down and came back,
  as logged by the firmware), with the time of the last one and the longest; alert when there was one.
  Log lines written at boot before the clock is set are not counted (the reboot is already shown).
- **Update check**: when a newer DigestMerlin is on GitHub, the last lines of the digest say so
  (with the command to update). It is not an alert, nothing is sent (it reads the public version
  file, like menu option 6), and `UPDATE_CHECK=0` (menu 5.9) turns it off.
- Sections renumbered to make room for it: 10 Skynet, 20 Diversion, 30 VPN, 40 speed tests,
  50 BACKUPMON, 60 new devices, 70 system. Settings (disabled sections...) are kept: they use the
  names, not the numbers. The old files are removed on update, also when updating from v0.2.0;
  a section you wrote yourself is never removed.
- Robustness (three independent reviews):
  - spdMerlin: an interface excluded from automatic tests keeps its last result - it is shown, no longer
    alerted as stale every day;
  - VPNMON-R3 is found also when Entware's procps "ps" is installed;
  - number settings edited by hand: "08" is read as 8, an invalid value ("90%") is ignored and reported;
  - a settings file saved with Windows line endings is read correctly;
  - nvram reads (router name...) are stopped after 5 s, also without Entware's `timeout` (nvram can
    hang on some firmware builds);
  - two runs at the same time (cron and a manual run) can no longer send the same alerts twice;
  - an update interrupted half-way (old and new section files side by side) is reported in the
    digest, without duplicate sections;
  - never "All green" when sections could not run; a damaged e-mail library no longer loses the digest;
  - a section that hangs is stopped together with every program it started;
  - the first run waits for at least one DHCP lease before recording the known devices;
  - the WireGuard handshake limit starts at 180 s (a healthy tunnel renews it every 2 minutes);
  - settings edited by hand must stay within the menu's limits: a value outside them (e.g. a
    WireGuard limit of 60 saved by v0.3.0) is ignored, its default is used and the digest says so;
  - spdMerlin with automatic tests turned off: results shown, no daily "no new result" alert;
  - without Entware's `find`, the digest says the permission check was not done (it was silent);
  - menu option 6 also offers to reinstall when files of this version are missing or old ones remain;
  - the menu reads a settings file with Windows line endings or '...' quotes correctly;
  - a stuck nvram read is killed even if it ignores the stop signal; a lock left by another
    program's pid (after a reboot) no longer blocks the daily e-mail;
  - a full /jffs or /tmp is reported instead of silently losing the digest or the device list;
  - the e-mail library runs apart from DigestMerlin, so it can never stop it.
- E-mail look: section titles in bold (no more "==="), OK in green, ATTENTION and the alerts in red,
  the last lines in grey. The text itself is unchanged, and a mail client that ignores colours shows
  it as before. The menu preview stays plain text.
- An age measured a few seconds after the digest started (e.g. a WireGuard handshake renewed during
  the run) shows "<1m" instead of "?".
- SYSTEM: amtm's own files that anyone can modify are now only reported on their own line, not
  alerted: amtm re-creates them on each update, and its author considers this harmless on a
  single-user router.

## v0.3.0 - 2026-10-18
- amtm-ready: `version=` line, `setup` installs everything from the main script alone,
  `amtmupdate` / `amtmupdate check` for amtm's automatic updates.
- New commands: `update` (latest version, settings kept), `unschedule` (stop the daily e-mail).
- `uninstall` now removes DigestMerlin completely (asks first; `uninstall -y` without question).
  To only stop the daily e-mail, use `unschedule`.
- Menu: clearer settings screens (explanation, example, current and default value).
  Values are checked against sensible ranges (e.g. CPU 40-125C) to catch typos.
- Updates replace files safely (written next to the old one, then renamed) and never touch
  your settings or history. A failed download changes nothing.
- Robustness (found by an independent review):
  - a settings file with an error no longer stops the e-mail, update or uninstall: defaults
    are used and the digest says so;
  - saving a setting on a full /jffs can no longer empty the settings file;
  - the schedule line is never glued to another add-on's line in services-start;
  - no more "[OK] All green" when no section ran (missing files, all disabled, interrupted run);
  - an nvram read that times out no longer raises a false "firmware changed" alert;
  - new devices: IPv6 lease lines and duplicate MACs are ignored;
  - syslog lines of Dec 31 are counted correctly on Jan 1;
  - sections dropped by a future version are removed on update (your own sections are kept).
  - syslog dates are read correctly even when Entware's GNU date (coreutils-date) is installed;
  - a test e-mail from the menu no longer changes the history (known devices...), so the
    next scheduled digest still reports everything;
  - alerts of a digest that could not be sent are repeated in the next one;
  - a section that hangs is stopped together with the programs it started;
  - an update interrupted half-way is reported as such (run it again).
- E-mail is sent through Martinski's SendEmail add-on (install it from amtm: `se`), as he
  suggested. If SendEmail is missing but the Custom Email Library is already on the router, it is
  used directly and the menu recommends SendEmail. (Earlier versions wrongly called the library
  "amtm's shared e-mail library": it is not part of amtm.)
  With SendEmail, the sender name is "DigestMerlin", and the subject prefix is made safe for it
  (apostrophes, a leading "-" or a "Word=" start are adjusted; the menu refuses them).
  E-mail counts as set up only when amtm's e-mail settings exist.
- A digest that cannot be sent, for any reason (e-mail not set up, server error...), is kept and
  its alerts are repeated in the next e-mail, each with the date it was first raised.
- The new-device alert names the devices (MAC and name).
- Menu: a test e-mail is shown on its own line ("Last test") and never hides the last real digest.
- SYSTEM: a file in amtm's folder that anyone can modify raises an alert. amtm runs these files as
  root (its modules, settings, email.conf); amtm re-creates them on its updates, so the alert gives
  the command to run again.
- "install" reads times like 008:09 correctly.
- E-mail: "<", ">" and "&" are escaped, so the digest displays fully in every mail client
  (Outlook could hide everything after "handshake <1m ago").

## v0.2.0 - 2026-10-16
- Menu: run `sh /jffs/scripts/digestmerlin.sh` with no argument. Preview, send a test e-mail,
  change the send time, enable/disable sections, alert thresholds and settings, check for
  updates, full uninstall, `e` to exit. The commands (preview, run, install...) still work.
- System: optional CPU temperature alert (`CPU_TEMP_ALERT`, off by default).
- `SUBJECT_PREFIX`: a space is always added between the prefix and the subject.

## v0.1.4 - 2026-10-13
- System: only scripts and executable files writable by anyone raise an alert (they run as root).
  Data files left writable by some add-ons (e.g. spdMerlin results) are reported on an
  information line, grouped by add-on, without an alert.

## v0.1.3 - 2026-10-12
- Installer: "curl not found" on some routers although curl is installed (the shell's
  "command -v" is unreliable there). Commands are now tested by running them.
- nvram reads: same fix for detecting "timeout", so a hanging nvram read is always cut after 5 s.

## v0.1.2 - 2026-10-12
- VPN: OpenVPN clients (connected, connecting, error, stopped while set to start with WAN).
- Ages under one minute shown as "<1m".

## v0.1.1 - 2026-10-12
- Files and folders are never created world-writable (Merlin shells may run with umask 000).
- MerlinAU: an already installed version is no longer reported as pending.
- spdMerlin: interfaces never tested are not listed.
- Skynet: outbound blocks coming from the router itself are labelled "this router".

## v0.1.0 - 2026-10-12
- First version: Skynet, VPN (WireGuard, VPNMON-R3), spdMerlin, BACKUPMON, new devices, system.
