# Operations

## Remote management

Use the unit's console first ([console](console.md)): `http://<name>.local` on the site network, or from elsewhere
through its tunnel (`TUNNEL_TOKEN`, [Cloudflare](cloudflare.md)). It shows the screen and the unit's health, changes
settings and Wi-Fi, runs the actions below, shows the logs and installs updates. A [fleet console](fleet.md) shows all
units on one page and opens each one's pages.

Keep a shell as break-glass, for when the console can't be reached or its password is lost
(`sudo tvlink console reset`). Where no shell can reach a unit (a site that lets nothing in, with only the tunnel),
keep an API token for each unit in the fleet console or a password manager instead: tokens outlive a lost password,
and the console can't reset its own. Raspberry Pi Connect is the recommended shell: it is preinstalled on Raspberry
Pi OS Lite, needs no open ports, and install.sh keeps it running without a login. Use a shared fleet Raspberry Pi
ID with 2FA, or Connect for Organisations past a handful of units. Any other remote shell works too; tvlink needs
nothing from it.

| Command | Does |
| --- | --- |
| `tvlink show`, `sudo tvlink set KEY=value` | Read and change settings ([configuration](configuration.md)); `set --stdin` takes `KEY=value` lines on stdin, off the command line |
| `sudo tvlink on`, `sudo tvlink off`, `tvlink status` | TV power by `POWER_METHOD`, and what is known of the TV: CEC's answer, the signal last sent, or `unknown` (IR) |
| `sudo tvlink source`, `sudo tvlink input` | CEC: which device the TV shows (`pi`, `other` and its address, `none` when nothing answers: this unit, the TV's own apps, or standby), and taking the TV's input back (`INPUT_RETURN` does both by itself) |
| `sudo tvlink override on\|off [4h\|until 07:00]`, `sudo tvlink override clear` | Force the TV on or off for a while, over the power mode; `sudo tvlink override` shows it ([overrides](configuration.md#overrides)) |
| `sudo tvlink ir learn on\|off\|KEY`, `sudo tvlink ir test on\|off\|KEY` | Record a power code, or a key of the remote, from the TV's remote; send one once ([IR](setup.md#ir-transmitter-and-receiver)) |
| `sudo tvlink key KEY` | A key of the TV's remote by infrared: `volume-up`, `volume-down`, `mute`, `input`, `home`, `menu`, `up`, `down`, `left`, `right`, `ok`, `back` (the console's Remote, on Actions) |
| `sudo tvlink edid capture\|clear` | Keep the TV's EDID for boot, or forget it; reboot to apply |
| `sudo tvlink doctor` | Health on one screen: page, services, clock, Pi heat, memory, disk, HDMI, CEC or IR, motion sensor, Wi-Fi, last install, updates and held packages, alerts |
| `sudo tvlink report > tvlink-report.txt` | One file to send with a bug report: `doctor`, the settings, every `tvlink logs` area, this boot's warnings, failed units, the last boots and the end of the one before. Wi-Fi passwords, the alert link, the tunnel token, the paths of `BOARD_URL` and `CONTENT_URL`, and any link's query or login are hidden; IP addresses, the unit's name and Wi-Fi network names are not. The console's Logs page downloads the same |
| `sudo tvlink alert test` | Sends a test alert to `ALERT_URL`: `Alert sent`, or `Alert failed:` and why ([alerts](#alerts)) |
| `sudo tvlink screenshot` | Saves what the TV shows to `/run/tvlink/screen.jpg` |
| `sudo tvlink identify` | Puts the unit's name and IP across the screen for up to 60 s |
| `sudo tvlink reload` | Reloads the page (on a splash that waits, tries the board now) |
| `sudo tvlink update URL SHA256` | Installs a commit of `main` by its archive URL or the commit alone (below) |
| `sudo tvlink update main` | Installs the commit `main` is at now, trusted as the one-line installer is (below) |
| `sudo tvlink rollback`, `tvlink rollback show` | Puts back the release installed before this one, kept on the unit; which one that is |
| `sudo tvlink updates pause\|resume`, `tvlink updates` | OS updates paused or on (below) |
| `sudo tvlink hold\|unhold PACKAGE...` | Hold a package at its version, or let it update again (below) |
| `sudo tvlink reboot` | Reboots in 3 s, as a planned reboot (`manual` mode does not wake the TV after it, unlike `sudo reboot`); refused while an install runs |
| `sudo tvlink console claim`, `sudo tvlink console reset [--tokens]` | The console's claim code (a new one once it has expired, after an hour); back to claim mode after a lost password (`--tokens`: revoke every API token too) |
| `sudo tvlink factory-reset [--console] [--network]` | Every setting back to its default; learned IR codes, the override, content, captured EDIDs, alerts and paused updates cleared. Kept: Wi-Fi, hotspot, NTP, the tunnel, the console's password and API tokens, the installed version, hour meters, the Pi's user and name. `--console`: the console's password and tokens too (claim mode, the code on the TV); `--network`: Wi-Fi, NTP and the tunnel too (someone at the unit then sets it up again). Refused under the read-only root |
| `sudo tvlink overlay on\|off`, `tvlink overlay status` | The read-only root, from the next boot (below) |
| `tvlink tunnel` | The tunnel: `off`, `connected` or `not connected` |
| `sudo tvlink content sync`, `tvlink content status` | Sync `CONTENT_URL` now and print how it went; the last sync's result |
| `tvlink content manifest DIR` | A manifest for the files in DIR, to serve with them ([synced content](configuration.md#synced-content)) |

- Screenshot off the unit: the console's Status page. Without it, read it with `sudo` (only root, the kiosk and the
  console can read screenshots). With SSH, on your computer:
  `ssh <user>@<unit> sudo cat /run/tvlink/screen.jpg >screen.jpg`. In a Connect shell, run
  `sudo base64 /run/tvlink/screen.jpg`, copy all of its output, then on your computer run `base64 -d >screen.jpg`,
  paste and press Ctrl-D (on a Mac: `pbpaste | base64 -d >screen.jpg`).
- Wi-Fi changing at a site: add the new network as the second one before the switch, and the Pi moves over by
  itself. The password on stdin, so sudo's log and other accounts never see it:
  `read -rs p && printf 'WIFI2_SSID=New network\nWIFI2_PSK=%s\n' "$p" | sudo tvlink set --stdin` (paste, then Enter).
- Time zone: `sudo timedatectl set-timezone <zone>`, then `sudo systemctl restart tvlink tvlink-power`. Every time
  tvlink shows (the badge, the splash, the console, `tvlink doctor`, alerts) carries the zone's code, eg `14:17 AEDT`.
- Restart with the console's Reboot, `sudo tvlink reboot` or `sudo reboot` only. Never `poweroff` or `halt`: the Pi
  then needs someone on site to cycle its power. `sudo reboot` counts as a power cut, so `manual` modes wake the TV
  after it.
- SSH: public-key only. Once Connect works it can be turned off: `sudo systemctl disable --now ssh`.
- Network needs: inbound HTTP (80) from the site network for the console, outbound HTTPS (443), HTTP (80) to
  deb.debian.org and archive.raspberrypi.com for updates, and NTP (UDP 123); with a tunnel, outbound 7844 (UDP, or
  TCP) to Cloudflare; no captive portal, explicit proxy or TLS inspection (or the board's host and the ones below
  exempt from it); WPA2 Personal or WPA3 in transition mode. Updates and rollbacks of tvlink
  itself need github.com, codeload.github.com and api.github.com (443); cloudflared's need pkg.cloudflare.com. Where
  public NTP is blocked, set `NTP_SERVER` to the site's ([configuration](configuration.md)) and check that
  `timedatectl` says the clock is synchronized: a wrong clock breaks HTTPS and the tunnel. The Pi 5 keeps time across
  a power cut only with its RTC battery fitted.
- A page link that contains a key is readable by anyone with the Pi or its card. If a unit or card is lost, rotate the
  link where it was issued and set the new one.

## Pi heat and alerts

A Pi behind a TV runs hot. The console's Status page (Pi Heat), the fleet overview and `tvlink doctor` show its
temperature, the fan's speed with the Active Cooler, and the state; doctor adds the firmware's throttled flags:

```text
Pi heat: 52.1 °C, fan 3200 rpm; throttled=0x0
```

| Temperature | Level | Shown as |
| --- | --- | --- |
| Under 75 °C | ok | eg `52.1 °C, fan 3200 rpm` |
| 75 to under 80 °C | warn | `hot` |
| 80 °C or more | bad | `throttling`: the CPU slows down to cool |
| 85 °C or more | bad | `critical`: throttling harder (alert severity critical) |

Undervoltage now (a weak power supply or cable) is bad too, whatever the temperature. A unit that can't read the
sensors (eg not a Pi) shows `Unknown`. In `throttled=0x...` the low bits are now (`0x1` undervoltage, `0x2` CPU
capped, `0x4` throttled, `0x8` soft temperature limit) and `0x10000` up the same since boot: `throttled=0x50000`
means undervoltage and throttling earlier, not now.

### Alerts

With `ALERT_URL` set ([configuration](configuration.md#alerts)), tvlink-watch checks every 5 min and posts:

| Event | When | Severity |
| --- | --- | --- |
| `heat` | `hot` (75 °C), `throttling` (80 °C, or the firmware says throttled or capped now), 85 °C | `warning`; `critical` from 85 °C |
| `power` | Undervoltage now | `warning` |
| `kiosk` | 3 or more kiosk restarts since the last check: the page or browser is crashing in a loop | `warning` |
| `tunnel` | A tunnel that is set but has not connected for two checks in a row | `warning` |
| `update` | The last install failed: on each new failure, then daily while it is still the last install | `warning` |
| `tv` | Another TV on HDMI (its model and serial differ from the last one seen): once, never cleared | `info` |
| `standby` | The TV did not go to standby: a standby command has had no answer for 30 min or more (OLED panels need standby for their compensation) | `warning` |
| `wake` | The TV did not turn on: a wake in on-time (or an `on` override) has had no answer for 30 min or more, eg unplugged at the wall | `warning` |
| `board` | The board has not been on screen for 10 min (3 checks): the badge not live (Offline, Cached, Board Not Found, Clock Not Set), the splash, or no browser; the alert says what the TV shows | `warning` |
| `clock` | The clock has not synced an hour after boot, so on-hours may be wrong (no RTC battery and NTP blocked) | `warning` |
| `updates` | No OS security updates on fresh package lists for 14 days (or since the install), or updates paused for 7 | `warning` |

- Each is sent when it starts, again when it gets worse (eg `hot` to `throttling`), once a day while it lasts, and
  once when it clears (`back to normal`, severity `info`). `sudo tvlink alert test` sends `test`.
- A send that fails (no network, the webhook refusing) is tried again at the next check. Console and tunnel
  restarts come first; alerts run in a subshell, so a failure there stops no other duty (the kiosk reboot check
  follows them).
- Heat clears (`back to normal`) once under 70 °C, 5 °C below hot, so it doesn't flap.
- The journal has a line for each alert sent or failed, never the URL: `journalctl -u tvlink-watch` (the console's
  Logs page, Recovery). The state is in `/var/lib/tvlink/alerts`, so a reboot neither repeats an alert nor loses
  its clear; any alert clears only after 3 good checks in a row (15 min), so a marginal power supply doesn't flap.
- A unit that is off or offline can't say so: `HEARTBEAT_URL` (a check that alerts when its pings stop) or
  Cloudflare's tunnel health notifications cover that ([configuration](configuration.md#alerts),
  [Cloudflare](cloudflare.md)). `Heartbeat failed:` and the host in tvlink-watch's journal when a ping fails.
- The board can be on screen and still wrong: a login page, or data that stopped refreshing, is a live page to
  tvlink. Check the console's screenshot, or the fleet's ([configuration](configuration.md#the-board-link)).

## Hour meters and the TV

Like an engine's hour meter, each unit counts **Run Hours** (the Pi on, since tvlink was installed) and **TV On
Hours** (the TV saying it is on), and keeps a record of each TV it has been plugged into: the console's Status page
(Run Hours, TV On Hours on this TV, TV Model, Earlier TVs), the fleet's cards, and `/api/status`.

- tvlink watch counts every 5 min: the time the Pi has been up since its last count, and the TV's own when
  `tvlink status` says `on` (CEC or `signal`; with IR or `none` the TV's power is not known, so TV On Hours stay 0).
- The TV is known by its EDID: maker, model, serial number and the year it was made. With a captured EDID
  (`tvlink edid capture`) the kernel shows that one, not the TV's, so the TV's CEC vendor and name stand in, which
  say the model but not the serial (capturing or clearing one keeps the TV's hours, and alerts nothing).
- Another TV is said in tvlink watch's journal and alerted (`tv`; a send that fails is tried again at the next
  run). Each TV keeps its own hours, and its first and last day once the clock is set.
- The count is in `/run/tvlink-hours.json`, in `/var/lib/tvlink/hours.json` hourly, and on the boot partition
  (`tvlink-hours.json`, so the read-only root keeps it) daily, on a new TV and whenever tvlink-power stops (a reboot,
  a shutdown, a settings change): a power cut loses an hour at most (a day with the read-only root on), and the boot
  partition, which has no journal, is written seldom. Moving the SD card to a new Pi takes the hours with it; a new
  card starts again at 0.

## Updates

unattended-upgrades installs at 02:30 (every night on canary units, weekly on `UPDATE_DAY` on the rest) and the 03:30
reboot loads it all: Debian's security updates, every update in the Raspberry Pi repo (Chromium, the kernel, firmware,
cage and the rest, not only security fixes), and on units with a tunnel, cloudflared.

- **Staged by the timer alone.** Canary units (`UPDATE_DAY` blank) upgrade every night; a unit with `UPDATE_DAY`
  upgrades only on that day, so the canaries have run most upgrades for days first. That is all the staging there is:
  on its `UPDATE_DAY` a unit installs whatever is newest then, which may be a version that came out the day before
  and that no canary has run. The canaries give early warning; they do not pin the versions the other units get.
- **Stopping a bad package.** When a canary shows a bad upgrade, hold the package on every unit before their
  `UPDATE_DAY`, or pause their updates altogether, from each unit's Update page (or the fleet's, unit by unit; there
  is no fleet-wide button), and release it once a fixed version is out. From a shell:

  ```bash
  sudo tvlink hold <package>      # sudo tvlink unhold <package> later
  sudo tvlink updates pause       # sudo tvlink updates resume later
  ```

  `tvlink doctor` says when updates are paused, warns once they have not run for 14 days, and lists the held
  packages.
  Under the read-only root ([below](#read-only-root-optional)) a hold or a paused timer made while it is on lasts only
  until the next reboot, so it is gone once the reboot that turns it off for a night of updates is done: turn it off
  and reboot first, then hold the package (or pause the timer) and check `tvlink doctor`, then let the updates run.
- **Not the bootloader.** `rpi-eeprom` is left out, so a bootloader is never flashed at the nightly reboot; update it
  by hand when a release note asks: `sudo apt install rpi-eeprom && sudo rpi-eeprom-update -a`, then reboot.
- **cloudflared only from Cloudflare.** Its repo is pinned to that one package
  (`/etc/apt/preferences.d/tvlink-cloudflared`), so it can't replace libc, sudo or anything else; its key is checked
  against the fingerprint tvlink ships.

There are no releases: `main` is always the version to install, and it changes only through pull requests that pass
CI ([CONTRIBUTING](../CONTRIBUTING.md); a maintainer can still merge what CI passed). To update tvlink
itself, install it again the way it was installed ([setup](setup.md#provisioning-a-unit)): the one-line installer on
the unit, or a new copy of the folder and its install.sh. Either restarts the services; reboot only if it says
`Reboot to apply`. Fixes reach a unit by themselves only with `AUTO_UPDATE=1` (below): otherwise watch the repo's
security advisories ([SECURITY.md](../SECURITY.md#for-operators)) and update when one is published.

```bash
curl -fsSL https://raw.githubusercontent.com/seslhq/tvlink/main/get.sh | sudo bash
```

The console's Update page asks GitHub where `main` is (Check for Updates) and, if the unit is behind, installs that
commit once you confirm (with your password): `sudo tvlink update main` from a shell. It checks no hash you give it, so
it trusts GitHub over HTTPS, as the one-line installer does, and refuses if `main` has moved on since the check.

For a fleet, install a commit of `main` by its archive URL (or the commit alone) and SHA-256 instead, from the Update
page or a remote shell, so every unit gets exactly the same code (get the hash on your computer with
`curl -sL <url> | shasum -a 256`):

```bash
sudo tvlink update https://github.com/seslhq/tvlink/archive/<commit>.tar.gz <sha256>
```

It takes only a commit (7 to 40 hex digits; not a branch, a tag or another site) through this repo's GitHub archive
URL, over HTTPS redirects included, and refuses a wrong checksum or an archive of another commit than the one named.
It then unpacks the archive whole, as get.sh does, and runs its install.sh as its own unit, so a dropped session
can't stop it halfway: `journalctl -u tvlink-update -f`. Another host (a mirror) works from a root shell only:
`sudo TVLINK_ARCHIVE=https://<host>/<path>/archive tvlink update <commit> <sha256>`; the console can't name one.
The URL does not limit the code, though: GitHub serves a commit pushed to any fork of tvlink through this repo's
archive URL too, so whoever can run `tvlink update` (a console login or token included) can run any code as root.

Either way the install is safe to cut short:

- **One at a time.** install.sh holds a lock (`/run/tvlink.lock`) from start to end; `tvlink set`, `tvlink boot`,
  `tvlink edid` and `tvlink overlay on|off` take the same one, so a settings change waits for an install and the
  other way round. While an install runs, the nightly reboot skips that night, `tvlink reboot` (and the console's
  Reboot) refuses, and a second `tvlink update` refuses. Only root can open the lock (mode 600), so another user
  (the kiosk, say) cannot hold it to stop reboots and updates.
- **Whole files.** Each program, unit, the sudoers file, the udev rule and the splash go in beside the old one, are
  flushed to the card, then renamed over it, and everything is flushed again before a service restarts: a power cut
  leaves the old file or the new one, never an empty one.
- **The previous version kept.** install.sh first copies the installed files to `/var/lib/tvlink/prev`. If anything
  after that fails, the console or the kiosk does not come up and stay up, or a tunnel that was connected does not
  connect again within 60 s, it puts them back and restarts the services on the old version.
- **Rollback.** Once an install works, install.sh keeps its files in `/var/lib/tvlink/release` and the release before
  in `release.prev`. The Update page's Roll Back (or `sudo tvlink rollback`) installs that one again, with no
  download; rolling back again returns to the newer one. A unit updated from a release older than this keeps none
  until its next install.
- **The result.** `tvlink doctor` (and the console's Status page) shows the last install: when, the version, and
  whether it worked or was put back (`Last install: 2026-12-08 10:15 AEDT installed 66cd5b5`). The console restarts
  at the end of a good install, so its Update page only says the install started.

**Auto-update** (`AUTO_UPDATE=1`, Settings, Maintenance): at 02:00 (within 15 min) on `UPDATE_DAY`, or every night
on canary units, the unit asks GitHub where `main` is and installs it as `tvlink update main` does, once every check
GitHub ran on that commit finished and passed; a commit CI has not run on yet waits for the next night. The install is
undone by itself as above when it fails, and `tvlink doctor` and the failed-install alert say so; each start, or a
start that fails, sends an alert too (`ALERT_URL`). A commit that failed to install, or that the unit was rolled back
from (Roll Back), is not tried again until `main` moves on. It skips a unit under the read-only root. By hand:
`sudo tvlink autoupdate`, and `journalctl -u tvlink-autoupdate`. It trusts what lands on `main` as the Update page
does: for a fleet where every unit must run the same reviewed commit, leave it off and update by commit.

Installed either way, the version (`tvlink doctor`, the console, the fleet and the splash) is the commit, eg
`66cd5b5`; install.sh run from a clone or copied folder shows `dev`, as it can't know which commit it is.

What you trust: the code comes from GitHub over HTTPS, and nothing signs it. Whoever controls this repository, a
maintainer's account or GitHub itself could ship code that runs as root on every unit installed or updated after
that. The SHA-256 makes every unit get the same bytes, not good ones: check the commit (read its diff, or wait for CI)
before you roll it out, and update by commit rather than `main` for a fleet. Check too that the commit is on `main`:
GitHub shows a commit pushed to a fork under this repository's URL as well, with a note that it does not belong to any
branch of it.

## Troubleshooting

- Logs survive a reboot (48 MB, 2 weeks at most): `tvlink logs` and the console's Logs page span it, and
  `journalctl -b -1` is the boot before, eg the night before the 03:30 reboot or a crash.
- The splash says what it is waiting for, and the kiosk log has the same: `journalctl -t tvlink -b`.
  `Splash: network` means no route, `Splash: waiting 000` no answer (DNS, connection, or a wrong clock breaking
  HTTPS: check `timedatectl`), `Splash: waiting 5xx` the server is up but failing. All retry by themselves.
- The console's Logs page shows the kiosk, TV power and Wi-Fi logs below; its Status page shows `tvlink doctor`.
  `journalctl -u tvlink-console -b` has its own log, if the console itself is down: `systemctl status tvlink-console`.
- Badge changes and page recoveries are in the same log: `journalctl -t tvlink -b | grep 'Badge\|Recover'`.
- `Tunnel: not connected` in `tvlink doctor`: the console's Logs page (Tunnel), or `journalctl -u tvlink-tunnel -b`
  ([Cloudflare](cloudflare.md)).
- The unit mends itself where it can: tvlink-watch (every 5 min) restarts a console or tunnel that is running but has
  stopped answering, and reboots once a day at most for a kiosk that keeps failing to start; the nightly reboot also
  runs when the tunnel is not connected, as the fault may be the unit's. Both log under Recovery on the Logs page.
- Setup hotspot: `journalctl -u tvlink-hotspot -b` says when it started and stopped, and why (it never logs the name or
  password); the console's Logs page has it under Network. The TV and the console's Network page show how to join.
- `journalctl -u tvlink-power -b`: power mode, clock, wakes and standbys, `TV reports ...`, motion sensor problems.
- Synced content: `tvlink content status`, then `journalctl -u tvlink-content -b` (it logs changes, not every
  unchanged sync). `Failed ...: <file>: checksum does not match` means the server's file and manifest differ:
  regenerate the manifest. The unit keeps playing the set it had.
- A USB stick that does not play: `USB_CONTENT=1`, a `tvlink` folder at its root, FAT or exFAT;
  `journalctl -u 'tvlink-usb@*' -b` says why it was not used, and `tvlink doctor` names the stick in use.
- A new page link that does not show: `journalctl -t tvlink -b | grep 'Page switch'` (the old page stays while the new
  one fails to load).
- `tvlink status` says `unknown`: CEC is off in the TV menu, or the TV does not answer power queries. With
  `POWER_METHOD=ir` it always does: IR is one-way.
- IR does nothing: `sudo tvlink doctor` should name a transmitter on its `TV power` line (else the overlay is not
  loaded: reboot after setting `POWER_METHOD=ir`, check the wiring); point the LED at the TV's IR window; try the other
  brand codes or learn them. A phone camera shows the LED flash during `sudo tvlink ir test on`.
- Signal off but the TV stays on: the TV has no no-signal standby, or it is set long; use CEC or IR. The kiosk log
  shows `HDMI signal off (HDMI-A-1)` when it acts.
- No picture or the wrong modes after a cut while the TV was off or on another input: `sudo tvlink edid capture` and
  `HDMI_FORCE_HOTPLUG=1` ([setup](setup.md#tv-settings-and-hdmi-cec)); `sudo tvlink doctor` says `(reboot to apply)`
  until the kernel uses them.
- A server page such as 404 on the TV: the page answered, so tvlink shows its answer, with `Board Not Found` on the
  badge; an empty 404 or 410 shows as Chromium's error page then, the one browser error the TV shows. A 5xx page
  goes back to the splash instead.
- `Can't Show the Board` on the splash: the probe says the page answers but Chromium keeps failing to show it (eg a
  certificate only the system trusts, or a server whose HEAD works and GET fails); the kiosk log has `Recovering the
  page`. It tries again at the time shown, waiting longer each time up to 30 min. `sudo tvlink reload` tries now, and
  a new `BOARD_URL` ends the wait: the splash hands over to it as soon as it answers.
- Black screen: the HDMI cable in HDMI0, the TV input, and `systemctl status tvlink`.
- Undervoltage or heat: `sudo tvlink doctor`'s `Pi heat` line should be under 75 °C with `throttled=0x0`
  ([Pi heat](#pi-heat-and-alerts)). Undervoltage: the official 27 W supply, in a wall socket, not the TV's USB port.
  Heat: the Active Cooler, and air around the Pi.
- 4K output on a 4K TV: the TV refused `RESOLUTION`; check `journalctl -t tvlink -b | grep "Can't set"`.
- `sudo tvlink doctor` shows the page's host, never its key; redact IP addresses and Wi-Fi names before posting it.
- No mouse cursor on the TV, even with a mouse plugged in: the agent hides it on every page.
- The page sits a few pixels off and moves every 3 min, and the badge dims: that is `SCREEN_SHIFT=1`, against
  burn-in. For a page whose edge pixels matter, `sudo tvlink set SCREEN_SHIFT=0` (the kiosk restarts).
- `standby` alert: `POWER_METHOD` got no answer to standby; turn the TV off by hand, check its CEC setting
  ([setup](setup.md#tv-settings-and-hdmi-cec)), or try another method. `journalctl -u tvlink-power -b` has the tries.

## On site

- The TV shows the page, or the tvlink logo with a message saying what is wrong: no network, can't reach the page,
  or no files.
- Check the power supply is in a wall socket, the HDMI cable is in the Pi's port next to the power socket, Ethernet
  is plugged in if the site has it, and the TV is on the right input.
- Wi-Fi password changed: with `HOTSPOT=1`, wait for the TV to show `Wi-Fi setup: join tvlink-...`, join that
  network from a phone with the password shown, open `http://10.42.0.1`, log in, and set the network on the Wi-Fi
  page; the hotspot stops and the unit joins it. Without it: fix it from the card (below). Turn `HOTSPOT=1` on for a
  unit on Wi-Fi where nobody technical is on site: someone with a phone can then be talked through it.
- A Wi-Fi change made from the console that leaves the unit unreachable for 2 min goes back by itself, as does a tunnel
  token that does not connect where the old one did. Reachable means 5 looks in a row over 8 s, so a link that comes up
  and drops is not kept; the way back runs even if the SSH session that made the change is cut, and frees the radio from
  the setup hotspot.

### Fixing a unit from its card

Short of imaging a new card: power the unit off, take out the SD card and put it in any computer. The boot
partition (`bootfs`) opens on Windows, macOS and Linux.

- **Settings:** edit `tvlink.conf` (values in double quotes), eg `WIFI1_SSID` and `WIFI1_PSK` for a new network, or
  `BOARD_URL`. Put the card back and power on: they apply at once.
- **HDMI and IR settings** (`HDMI_FORCE_HOTPLUG`, `RESOLUTION`, `POWER_METHOD=ir` and its pins): the unit writes
  them into the boot files as it starts, so they take effect from the boot after: power it on, wait two minutes, then
  power-cycle it once more.
- **No picture after a boot change:** copy `cmdline.txt.orig` (tvlink keeps the first `cmdline.txt` it found) over
  `cmdline.txt`, or remove `drm.edid_firmware=...` or `vc4.force_hotplug=1` from its one line.
- **Read-only root stuck on:** remove `overlayroot=tmpfs` from `cmdline.txt`.
- **Not on the card's boot partition:** the tunnel token, the console password and API tokens are on the root
  partition, which Windows and macOS can't open; a reimage needs them set again.
- With `USB_CONTENT=1`, a USB stick with a `tvlink` folder of images or videos plays while it is plugged in (when the
  page is down, or with `SOURCE=folder`), no PC needed.
- A full-screen picture with a red `Offline, From ...` badge is the last good screen (`LAST_GOOD=1`): the page has not
  answered since the Pi started.
- To report a fault, give the device name and IP shown at the bottom left of the logo screen.

## Replacing a unit

- Dead Pi: move its card to a spare Pi (same name and settings). Connect is tied to the Pi's serial number and signs
  out, so run `rpi-connect signin` on site.
- Dead card: image a new one and provision it with the same hostname and page link; set `TUNNEL_TOKEN` again (it
  lives on the card's root partition, not in tvlink.conf). A spare card per site, provisioned ahead, makes this a
  card swap.

## Read-only root (optional)

Raspberry Pi OS's overlay file system keeps the root partition as it is at every boot: what is written goes to RAM
and is gone at the next reboot, so a power cut can't damage the system. Consider it only where power cuts keep
corrupting cards; it is off by default, as below. Switch it from the console's Actions page or a shell; either way
it takes a reboot:

```bash
sudo tvlink overlay on       # raspi-config nonint enable_overlayfs; needs the network the first time (overlayroot)
sudo tvlink reboot
tvlink overlay status        # on, off, or eg "off, on after a reboot"
sudo tvlink overlay off      # then reboot
```

It covers the root partition only, not the boot partition (that would be raspi-config's `do_overlayfs`, which tvlink
does not use), so tvlink.conf, `tvlink set`, the console's Settings and Network pages and the local content folder work
as before. Set the unit up first: `tvlink overlay on` refuses while the console has no password, since every boot
would put it back in claim mode, its code on the TV. While it is on:

| Kept | Gone at the next reboot | Refused or paused |
| --- | --- | --- |
| tvlink.conf and the boot partition's files; everything on the root partition from before it was turned on | Overrides, learned IR codes, a console password made while on, API tokens revoked and console resets made while on (the old ones work again), the hourly last good screen, the Raspberry Pi Connect sign-in, network changes made outside tvlink.conf, package holds (`apt-mark hold`) and a paused update timer made while on | `tvlink update` and install.sh (turn it off, reboot, update, turn it on, reboot); `TUNNEL_TOKEN` changes; new API tokens, so a fleet can't add the unit (its token would go at the next reboot); `tvlink edid capture` and `clear` (the files would not match `cmdline.txt` after a reboot); content sync (the set from before plays); nightly security updates (the reboot would undo them, and they would fill RAM first) |

`tvlink doctor` and the console's Status page show it, and after 14 days without updates say so; `tvlink override`,
`tvlink ir learn`, `tvlink console reset` and the console's claim and API Tokens pages say when what they keep (or
remove) won't last. A leaked token or password under the read-only root: revoke or reset it at once (it holds until the
next reboot), then turn the read-only root off, reboot, revoke or reset it again, and turn it back on.
