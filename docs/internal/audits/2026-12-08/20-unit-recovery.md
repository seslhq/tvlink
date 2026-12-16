# 20. Recovering an unresponsive unit

Audit date: 2026-12-10, main at 2c76d24

## Scope

What an operator can do when a unit stops responding, short of pulling the SD card and reimaging it, and where each
step runs out. The site assumed is a locked-down network, such as a government office:

- the unit is on an isolated device network (Wi-Fi WPA2 Personal, or a wired port) that allows outbound traffic only;
- nothing can reach the unit inbound, so neither SSH nor the console's port 80 is reachable from the office LAN;
- the only remote path is the unit console, published through a Cloudflare Tunnel behind Cloudflare Access;
- nobody technical is on site: someone can power-cycle the unit, or plug in a cable, at most.

Audit 09 covered the self-recovery loops inside the code, and its findings are fixed. This audit takes the operator's
view across the whole chain: automatic recovery, remote actions, on-site actions, editing the card on another computer,
and reimaging. Three read-only reviewers each mapped one area: self-healing, the remote access chain, and boot,
storage and updates. Every finding below was then checked against the code at the lines cited. Nothing here was run on
a Pi; items marked "not verified" are inferred.

## Summary

| Severity | Count |
|----------|-------|
| High | 4 |
| Medium | 7 |
| Low | 4 |
| Info | 1 |

Key takeaways:

1. The remote path is the only path, and the unit does not protect it. A setting that breaks it (a wrong tunnel token
   or Wi-Fi password) is kept, a release that breaks it is kept, and the nightly reboot is skipped for up to a week
   when the unit has a route but nothing works. Each of these needs a visit.
2. Recovery tools that exist need a root shell, which this site does not have: holding a bad package, pausing updates,
   resetting the console password, setting an NTP server, reading the tunnel's or an update's log.
3. Nobody is told. The fleet console shows a unit as Unreachable only when someone looks.
4. Much of this can be reduced before deployment with settings that exist today (see "Before deploying").

## Recovery ladder

The steps, in the order to try them. Each costs more than the one before.

1. **Automatic, seconds to minutes.** A crashed or frozen page goes back to the splash, and Chromium restarts after
   repeated recoveries (tvlink-agent). A service that exits is restarted (`Restart=` in each unit). A hung kernel
   reboots in 15 s (`RuntimeWatchdogSec=15`, install.sh:200). Runs out when a process hangs without exiting, a start
   fails every time (20-04), or the fault is outside tvlink.
2. **Automatic, nightly.** The 03:30 reboot (tvlink-reboot.timer), which also lets fsck repair the root file system.
   Skipped while the board is down and a route exists, for up to 7 days (20-01).
3. **Remote, the console through the tunnel.** In order: Status (doctor output), Screenshot, Reload, Logs, fix a
   setting, Reboot, Update to a known good commit, turn off the read-only root. Runs out when the tunnel or console is
   down (20-01, 20-02, 20-05) or the fix needs a root shell (20-04, 20-07, 20-08).
4. **Remote, the fleet console.** The same, per unit, through its API token. A token still works after the console
   password is lost.
5. **Cloudflare dashboard.** Tunnel status (connected or not, since when), the Access policy, token rotation. Shows
   the fault but can't fix the unit.
6. **On site, no skills needed.** Power-cycle it (safe: the unit is built for power cuts). Plug in Ethernet. With
   `HOTSPOT=1`, join the setup hotspot from a phone to reach the console. Runs out when the fault survives a reboot,
   or the network is up but blocked (20-10).
7. **The card, on another computer.** Edit `tvlink.conf` on the boot partition (Wi-Fi, page link), or undo
   `cmdline.txt` changes. Most boot settings in the conf don't apply this way (20-11), and the tunnel token is on the
   root partition.
8. **Reimage.** A fresh card, provisioned again, with the tunnel token. Always works, but needs a visit.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 20-01 | High | Nightly reboot skipped up to 7 days with a route but nothing working | tvlink:239,1285 |
| 20-02 | High | A setting that cuts the remote path is kept: tunnel token, Wi-Fi | tvlink:828-839,1263-1265 |
| 20-03 | High | Post-install check covers the console only; no rollback command | install.sh:58-77,258-266 |
| 20-04 | High | Kiosk start failures loop forever; updates not held remotely | tvlink.service:40-41, sudoers:9-14 |
| 20-05 | Medium | No liveness check on the console or cloudflared | unit files, tvlink:1285 |
| 20-06 | Medium | Remote logs cover kiosk, power and net only | tvlink-console:68 |
| 20-07 | Medium | A lost console password has no remote reset | sudoers:9-14, tvlink:1090-1099 |
| 20-08 | Medium | NTP is set from a root shell only; a wrong clock breaks the tunnel | docs/operations.md:49-51 |
| 20-09 | Medium | No alerting: a dark unit is noticed only when someone looks | docs/fleet.md:88 |
| 20-10 | Medium | Setup hotspot off by default, never starts on a blocked network | tvlink:57, tvlink-hotspot:66-71 |
| 20-11 | Medium | Card-edit recovery undocumented; conf boot settings not applied | tvlink:932-940, install.sh:214 |
| 20-12 | Low | No A/B boot or boot-health gate for kernel and firmware updates | install.sh:129 |
| 20-13 | Low | tvlink-net is a oneshot with no retry | tvlink-net.service:10-15 |
| 20-14 | Low | install.sh doesn't finish an interrupted dpkg first | install.sh |
| 20-15 | Low | No browser restart by default; no OOM priority for console and tunnel | tvlink:57, unit files |
| 20-16 | Info | design.md says install.sh makes sure of zram; it has no zram lines | docs/design.md:347 |

## 20-01 Nightly reboot skipped up to 7 days when a route exists but nothing works (High)

**Location:** tvlink:239, tvlink:1285

**Evidence:** `net_up` is `ip -4 route show default` non-empty and no hotspot. The gate skips the reboot when
`net_up` holds and `board_up` fails, unless uptime is past 604800 s. The 09-01 fix reboots when there is no route; it
does not cover a route with nothing behind it.

**Impact:** A DHCP lease on a network that has lost its internet path, a firewall change, a wedged radio that keeps
its route, or a wrong clock (TLS fails, see 20-08) all look like a board outage. The tunnel is down for the same
reason, so the unit is unreachable, and it skips the one automatic step that could clear a fault of its own for up to
a week.

**Recommendation:** When `TUNNEL_TOKEN` is set, also reboot when `tvlink tunnel` has said "not connected" for longer
than a set time (eg 6 h), and cap the skip at 48 h instead of 7 days. The tunnel is a better test of "our side works"
than the board, because Cloudflare is up far more than any one board.

## 20-02 A setting that cuts the remote path is kept (High)

**Location:** tvlink:828-839 (`tunnel_set`), tvlink:1263-1265 (`set` applying Wi-Fi and the token)

**Evidence:** `tunnel_set` writes the new token over the old one and restarts `tvlink-tunnel`; it never checks that
the tunnel connects. A Wi-Fi change through the console's Wi-Fi page rewrites the NetworkManager profiles the same way.

**Impact:** A mistyped tunnel token, a token rotated in Cloudflare before the unit has it, or a wrong Wi-Fi password
leaves the unit dark. The nightly reboot doesn't undo a setting. On a Wi-Fi-only site with no `WIFI2` and `HOTSPOT=0`,
the only fix is a visit; for the token, a reimage or a root shell.

**Recommendation:** Try then commit. Keep the old value; after saving, wait up to 2 min for the tunnel to report
connected (`tunnel_state`, the metrics endpoint at 127.0.0.1:20241), or for the unit to be online again after a Wi-Fi
change; if not, put the old value back and say so in the console. The console's own answer can wait for this, as Update
already does.

## 20-03 Post-install check covers the console only, with no rollback command (High)

**Location:** install.sh:58-77 (`finish`), install.sh:160-169 (`$PREV`), install.sh:258-266 (the check)

**Evidence:** The install fails, and puts `$PREV` back, only when the console does not stay up. A release that breaks
the kiosk, tvlink-power or the tunnel is kept. `$PREV` survives a good install (it is replaced at the start of the
next), but no command restores it; rolling back means `tvlink update` with an earlier commit and its SHA-256, which
needs GitHub.

**Impact:** A bad release that breaks the tunnel leaves the unit dark. One that breaks only the kiosk is fixable
remotely, but only by an operator who has the earlier commit and checksum to hand, and only where GitHub is reachable.

**Recommendation:** Extend the check: `tvlink.service` active and the agent's status file fresh, and, when a token is
set, the tunnel connected again within 2 min; otherwise fail and put `$PREV` back. Add `tvlink rollback`, which
installs `$PREV` without a download, to the sudoers list and the console's Update page.

## 20-04 A kiosk that can't start loops forever; updates can't be held remotely (High)

**Location:** tvlink.service:8 (`StartLimitIntervalSec=0`), tvlink.service:40-41, tvlink:1285 (the gate ignores the
kiosk), tvlink-console.sudoers:9-14, docs/operations.md:63-66

**Evidence:** If cage or Chromium fails at every start, eg after a bad package from the nightly upgrade, the service
restarts every 5 s forever and nothing escalates. Holding a package needs `apt-mark hold` in a root shell on each unit,
and the console has no hold, unhold or "pause updates" action. UPDATE_DAY staging delays upgrades but does not pin
versions.

**Impact:** The most likely way a whole fleet goes black at once: a bad Chromium or cage build reaches every unit on
its UPDATE_DAY, and the operator has no remote way to stop it reaching the rest, or to roll it back.

**Recommendation:** Add root-only `tvlink hold|unhold PACKAGE` and `tvlink updates pause|resume` (the
apt-daily-upgrade timer) to the sudoers list and the console, and a fleet-wide action that runs them on every unit.
In `tvlink kiosk`, count starts that end within 30 s; after 5 in a row, reinstall cage and Chromium once
(`apt-get install --reinstall`), then reboot once, with a marker so it does not loop.

## 20-05 No liveness check on the console or cloudflared (Medium)

**Location:** every unit file (no `WatchdogSec=`), tvlink:1285

**Evidence:** `Restart=always` acts only when a process exits. The hardware watchdog covers a hung kernel or PID 1.
A console stuck on a lock or a cloudflared that stops serving but stays alive is never restarted.

**Impact:** The remote path is gone until 03:30, and longer if 20-01 skips that reboot.

**Recommendation:** A timer every 5 min: `curl` the console on 127.0.0.1 and cloudflared's `/ready` on its metrics
port; restart the one that fails twice in a row, and reboot after a restart fails to help.

## 20-06 Remote logs cover kiosk, power and net only (Medium)

**Location:** tvlink-console:68 (`LOGS = ("kiosk", "power", "net")`), tvlink `logs`

**Evidence:** The Logs page and API can't show the journal of `tvlink-tunnel`, `tvlink-console`, `tvlink-update`,
`unattended-upgrades` or `apt`. The journal is in RAM (32 MB) and gone at each reboot.

**Impact:** When an update fails or the tunnel flaps, the operator can see that it did (Status) but not why.

**Recommendation:** Add `tunnel`, `console` and `update` (tvlink-update plus apt's history and unattended-upgrades' log)
to `LOGS`, the `tvlink logs` command and the sudoers list. Optionally keep the last boot's warnings in a small file so
they survive a reboot.

## 20-07 A lost console password has no remote reset (Medium)

**Location:** tvlink-console.sudoers:9-14 (no `console reset`), tvlink:1090-1099

**Evidence:** `tvlink console reset` needs a root shell. API tokens survive a lost password and keep working.

**Impact:** Without a token held elsewhere, a lost password means a visit with a keyboard, or a reimage.

**Recommendation:** Give the fleet console an API token for every unit as policy (break-glass), and document it.
Keep the console password in the team's password manager. A remote reset is not recommended: it would let anyone
past Access with a token take over the console.

## 20-08 Clock: NTP is set from a root shell only (Medium)

**Location:** docs/operations.md:49-51

**Evidence:** Where public NTP is blocked, the docs say to write a timesyncd drop-in by hand. Nothing in tvlink sets
it. With a wrong clock, TLS to the board and to Cloudflare fails (not verified for cloudflared), and the gate treats it
as a board outage (20-01). The Pi 5 has an RTC, but keeps time across a power cut only with its battery fitted.

**Impact:** At a site with an internal NTP server only, a unit that loses power without an RTC battery may come back
with a clock that breaks the tunnel, and stay unreachable.

**Recommendation:** An `NTP_SERVER` setting in tvlink.conf, written to the timesyncd drop-in by `tvlink set` and
install.sh. Ask site IT for the NTP server before deploying, and fit the RTC battery.

## 20-09 No alerting (Medium)

**Location:** docs/fleet.md:88

**Evidence:** "No alerts: the overview shows the state when you look."

**Impact:** A unit can sit dark for days, which matters most where only a visit fixes it.

**Recommendation:** Cloudflare can notify on a tunnel going down (Notifications, tunnel health) with no tvlink change:
turn it on for each unit's tunnel. Later, the fleet console could send a message when a unit stays Unreachable past a
set time.

## 20-10 The setup hotspot doesn't help at this site (Medium)

**Location:** tvlink:57 (`HOTSPOT=0`), tvlink-hotspot:66-71 (`connected`)

**Evidence:** The hotspot is off by default, starts only with no network at all (a LAN without a gateway counts as
connected), and needs someone on site with a phone and the console password or claim code.

**Impact:** For a wrong Wi-Fi password (20-02) it is the only on-site fix short of the card, and it is off. For a
network that is up but blocked it never starts.

**Recommendation:** Turn on `HOTSPOT=1` for units on Wi-Fi at sites like this, with a short instruction card for the
site contact. Consider starting it also when the tunnel has been down for a long time (eg 6 h), so an operator can talk
the site contact through it by phone.

## 20-11 Recovery by editing the card is mostly undocumented (Medium)

**Location:** tvlink:932-940 (`boot`, `cmdline.txt.orig`), install.sh:214, docs/operations.md ("On site")

**Evidence:** `tvlink boot`, which writes `cmdline.txt` and `config.txt` from the settings, runs only from install.sh,
`tvlink set` and `tvlink edid`, never at boot. So editing `RESOLUTION`, `HDMI_FORCE_HOTPLUG` or the IR keys in
tvlink.conf on another computer changes nothing. tvlink keeps the first `cmdline.txt` as `cmdline.txt.orig`, but no doc
says to copy it back, or how to remove `overlayroot=tmpfs` or `drm.edid_firmware=` by hand. The tunnel token is on the
root partition, so it can't be fixed from the card on a Mac or Windows computer.

**Impact:** The step before a reimage is narrower than it looks, and the people likely to do it have no instructions.

**Recommendation:** Run `tvlink boot` once early at boot (a oneshot before tvlink.service; it rewrites only when the
result differs, so it does not wear the card), so a card-edited tvlink.conf takes effect. Add a "Fixing a unit from
its card" section to docs/operations.md: the Wi-Fi keys, restoring `cmdline.txt.orig`, removing `overlayroot=tmpfs`.

## 20-12 No A/B boot or boot-health gate (Low)

**Location:** install.sh:129 (rpi-eeprom held back); no `tryboot` or `autoboot.txt` anywhere

**Evidence:** Kernel, firmware and initramfs updates land on the boot partition in place, from the nightly upgrade,
and take effect at the 03:30 reboot. Nothing records whether the previous boot reached a working kiosk.

**Impact:** A bad kernel, or one half-written by a power cut, leaves a unit that doesn't boot. Rare, but each one is a
reimage.

**Recommendation:** Cheap first: a "boot good" marker written once the kiosk shows a page; if the previous boot never
wrote it, pause upgrades (20-04) and flag it in Status. The full fix is the Pi 5 bootloader's A/B `tryboot`, which
needs a different card layout and is a larger change.

## 20-13 tvlink-net has no retry (Low)

**Location:** tvlink-net.service:10-15

**Evidence:** A oneshot with `TimeoutStartSec=20` and no `Restart=`. If `tvlink net` fails or times out at boot, the
Wi-Fi profiles from tvlink.conf are not loaded until the next boot or `tvlink set`.

**Recommendation:** `Restart=on-failure` and `RestartSec=30`, which systemd allows on a oneshot.

## 20-14 install.sh doesn't finish an interrupted dpkg (Low)

**Location:** install.sh (no `dpkg --configure -a`)

**Evidence:** A power cut during an apt run leaves dpkg needing `dpkg --configure -a`. unattended-upgrades repairs this
by default at its next run (not verified on this image), but install.sh's own `apt-get install` would fail first.

**Recommendation:** Run `dpkg --configure -a` before install.sh's apt steps.

## 20-15 Memory (Low)

**Location:** tvlink:57 (`BROWSER_RESTART=''`), unit files (no `OOMScoreAdjust=`)

**Evidence:** On a 1 GB Pi only the nightly reboot clears a slow leak in a long-running board page. Under memory
pressure, the kernel picks a process to kill by size, so Chromium goes first, but nothing protects the console or
cloudflared by policy.

**Recommendation:** Set `BROWSER_RESTART` (eg 04:00) on deployed units. Give tvlink-console and tvlink-tunnel
`OOMScoreAdjust=-500`.

## 20-16 zram claim (Info)

**Location:** docs/design.md:347

**Evidence:** The table says install.sh makes sure of zram swap; install.sh only sets the journal to RAM. Pi OS Trixie
supplies zram swap itself (not verified on this image).

**Recommendation:** Check `swapon --show` on a unit, then reword the table to say Pi OS supplies it.

## Before deploying

What can be set today, with no code change, for a site like this:

1. **Ask site IT** for outbound 443 to `github.com`, `codeload.github.com` and `pkg.cloudflare.com`; 80 to
   `deb.debian.org` and `archive.raspberrypi.com`; UDP 123 or the name of their NTP server; and 7844 (UDP or TCP) to
   Cloudflare. Without GitHub there is no remote update or rollback; without 7844 there is no tunnel.
2. **Prefer a wired port.** It takes Wi-Fi passwords out of the failure list (20-02, 20-10).
3. **On Wi-Fi,** set `WIFI2` to a second network, and `HOTSPOT=1` with an instruction card for the site contact.
4. **Fit the RTC battery** and set the site's NTP server if public NTP is blocked (20-08).
5. **Cloudflare:** turn on tunnel-down notifications (20-09); keep a second Access admin; keep each unit's tunnel token
   in the password manager.
6. **Break-glass:** an API token for each unit, held by the fleet console or the password manager (20-07).
7. **Set `BROWSER_RESTART`** (eg 04:00) (20-15).
8. **Keep a spare card** per site, provisioned with the same hostname, Wi-Fi and page link, and a tunnel token ready
   to set, so a reimage is a card swap.
9. **Updates:** keep one or two canaries at the bench or an easy site (`UPDATE_DAY` blank) and give site units an
   `UPDATE_DAY` several days later, so a bad package shows first where it is cheap to fix.

## Priority

1. 20-01 and 20-02: the unit going dark on its own. Both are small changes in `tvlink`.
2. 20-03 and 20-04: a bad release or package taking the fleet down, with no remote way back.
3. 20-05, 20-06 and 20-09: noticing and diagnosing without a visit.
4. The rest as time allows.
