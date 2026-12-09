# Operations

## Remote management

Use the unit's console first ([console](console.md)): `http://<name>.local` on the site network, or from elsewhere
through its tunnel (`TUNNEL_TOKEN`, [Cloudflare](cloudflare.md)). It shows the screen and the unit's health, changes
settings and Wi-Fi, runs the actions below, shows the logs and installs updates. A [fleet console](fleet.md) shows all
units on one page and opens each one's pages.

Keep a shell as break-glass, for when the console can't be reached or its password is lost
(`sudo tvlink console reset`). Raspberry Pi Connect is the recommended one: it is preinstalled on Raspberry Pi OS Lite,
needs no open ports, and install.sh keeps it running without a login. Use a shared fleet Raspberry Pi ID with 2FA, or
Connect for Organisations past a handful of units. Any other remote shell works too; tvlink needs nothing from it.

| Command | Does |
| --- | --- |
| `tvlink show`, `sudo tvlink set KEY=value` | Read and change settings ([configuration](configuration.md)); `set --stdin` takes `KEY=value` lines on stdin, off the command line |
| `sudo tvlink on`, `sudo tvlink off`, `tvlink status` | TV power by `POWER_METHOD`, and what is known of the TV: CEC's answer, the signal last sent, or `unknown` (IR) |
| `sudo tvlink override on\|off [4h\|until 07:00]`, `sudo tvlink override clear` | Force the TV on or off for a while, over the power mode; `sudo tvlink override` shows it ([overrides](configuration.md#overrides)) |
| `sudo tvlink ir learn on\|off`, `sudo tvlink ir test on\|off` | Record a power code from the TV's remote; send one once ([IR](setup.md#ir-transmitter-and-receiver)) |
| `sudo tvlink edid capture\|clear` | Keep the TV's EDID for boot, or forget it; reboot to apply |
| `sudo tvlink doctor` | Health on one screen: page, services, clock, power and heat, memory, disk, HDMI, CEC or IR, motion sensor, Wi-Fi, last install and updates |
| `sudo tvlink screenshot` | Saves what the TV shows to `/run/tvlink/screen.jpg` |
| `sudo tvlink identify` | Puts the unit's name and IP across the screen for up to 60 s |
| `sudo tvlink reload` | Reloads the page (on a splash that waits, tries the board now) |
| `sudo tvlink update URL SHA256` | Installs a commit of `main` by its archive URL or the commit alone (below) |
| `sudo tvlink reboot` | Reboots in 3 s, as a planned reboot (`manual` mode does not wake the TV after it, unlike `sudo reboot`); refused while an install runs |
| `sudo tvlink console claim`, `sudo tvlink console reset [--tokens]` | The console's claim code (a new one once it has expired, after an hour); back to claim mode after a lost password (`--tokens`: revoke every API token too) |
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
- Time zone: `sudo timedatectl set-timezone <zone>`, then `sudo systemctl restart tvlink tvlink-power`.
- Restart with the console's Reboot, `sudo tvlink reboot` or `sudo reboot` only. Never `poweroff` or `halt`: the Pi
  then needs someone on site to cycle its power. `sudo reboot` counts as a power cut, so `manual` modes wake the TV
  after it.
- SSH: public-key only. Once Connect works it can be turned off: `sudo systemctl disable --now ssh`.
- Network needs: inbound HTTP (80) from the site network for the console, outbound HTTPS (443), HTTP (80) to
  deb.debian.org and archive.raspberrypi.com for updates, and NTP (UDP 123); with a tunnel, outbound 7844 (UDP, or
  TCP) to Cloudflare; no captive portal; WPA2 Personal or WPA3 in transition mode. Where public NTP is blocked, put
  `[Time]` and `NTP=<server>` in `/etc/systemd/timesyncd.conf.d/tvlink.conf` (`sudo mkdir -p` the folder first), run
  `sudo systemctl restart systemd-timesyncd`, and check that `timedatectl` says the clock is synchronized.
- A page link that contains a key is readable by anyone with the Pi or its card. If a unit or card is lost, rotate the
  link where it was issued and set the new one.

## Updates

unattended-upgrades installs at 02:30 (every night on canary units, weekly on `UPDATE_DAY` on the rest) and the 03:30
reboot loads it all: Debian's security updates, every update in the Raspberry Pi repo (Chromium, the kernel, firmware,
cage and the rest, not only security fixes), and on units with a tunnel, cloudflared.

- **Staged.** A unit with `UPDATE_DAY` installs an upgrade only once it has seen it on offer for 3 days (seen on Monday:
  installed from Thursday), so canary units run each one for at least a night and a reboot first. A package whose
  upgrades have waited 14 days goes ahead with its newest version (Chromium can release faster than every 3 days).
  `tvlink stage` keeps the list, run by apt's own units after each list update and before each upgrade run; what waits
  is a block at the end of `/etc/apt/apt.conf.d/52tvlink`, and `tvlink doctor` counts it (`Updates: last run 2 days ago,
  4 waiting for staging`). Every install.sh writes that file whole, so installing a version from before staged updates
  holds nothing back. On a canary (`UPDATE_DAY` blank) `tvlink stage` clears the list instead, also when an install made
  the unit a canary while it ran. Canary is what install.sh last applied, not the conf as it is now: an edit to
  `UPDATE_DAY` waits for install.sh, and a conf that is missing or can't be read (the boot partition not mounted) keeps
  the list. install.sh writes `52tvlink` and apt's drop-ins whole (beside them, flushed, renamed over them), so a power
  cut leaves the old file or the new one, and only a whole canary drop-in (without `tvlink stage`) counts: one that is
  missing, empty or cut short keeps the list too. Watch the canaries in that window, and hold a bad package on each unit
  with `sudo apt-mark hold <package>` (there is no fleet-wide hold).
- **Not the bootloader.** `rpi-eeprom` is left out, so a bootloader is never flashed at the nightly reboot; update it
  by hand when a release note asks: `sudo apt install rpi-eeprom && sudo rpi-eeprom-update -a`, then reboot.
- **cloudflared only from Cloudflare.** Its repo is pinned to that one package
  (`/etc/apt/preferences.d/tvlink-cloudflared`), so it can't replace libc, sudo or anything else; its key is checked
  against the fingerprint tvlink ships.
- **Stopped updates show.** `tvlink doctor` (and the console's Status page) says when unattended-upgrades last ran,
  and past 14 days that security fixes are not reaching the unit: under the read-only root none run, so turn it off
  for a night now and then ([below](#read-only-root-optional)).

There are no releases: `main` is always the version to install, and it changes only through pull requests that pass
CI ([CONTRIBUTING](../CONTRIBUTING.md); a maintainer can still merge what CI passed). To update tvlink
itself, install it again the way it was installed ([setup](setup.md#provisioning-a-unit)): the one-line installer on
the unit, or a new copy of the folder and its install.sh. Either restarts the services; reboot only if it says
`Reboot to apply`. Fixes never reach a unit by themselves: watch the repo's security advisories
([SECURITY.md](../SECURITY.md#for-operators)) and update when one is published.

```bash
curl -fsSL https://raw.githubusercontent.com/seslhq/tvlink/main/get.sh | sudo bash
```

From the console's Update page or a remote shell, install a commit of `main` by its archive URL (or the commit
alone) and SHA-256, so every unit gets exactly the same code (get the hash on your computer with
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
  (the kiosk, say) cannot hold it to stop reboots and updates. `tvlink stage` (from apt's units, at any hour) is not
  an install: it and install.sh write the hold list under a lock of its own (`/run/tvlink-apt.lock`, root's alone),
  held only for that write, and stage waits for it as long as it takes, so an upgrade run never starts on an old list.
- **Whole files.** Each program, unit, the sudoers file, the udev rule and the splash go in beside the old one, are
  flushed to the card, then renamed over it, and everything is flushed again before a service restarts: a power cut
  leaves the old file or the new one, never an empty one.
- **The previous version kept.** install.sh first copies the installed files to `/var/lib/tvlink/prev`. If anything
  after that fails, or the console does not come up and stay up, it puts them back and restarts the services on the
  old version. To go back after an install that worked, install the earlier commit the same way (one from before
  staged updates also drops their hold list: the unit then installs whatever is on offer on its `UPDATE_DAY`).
- **The result.** `tvlink doctor` (and the console's Status page) shows the last install: when, the version, and
  whether it worked or was put back (`Last install: 2026-12-08 10:15 installed 0.1.0+66cd5b5`). The console restarts
  at the end of a good install, so its Update page only says the install started.

Installed either way, the version (`tvlink doctor`, the console, the fleet and the splash) names the commit, eg
`0.1.0+66cd5b5`; install.sh run from a clone or copied folder shows `0.1.0` alone.

What you trust: the code comes from GitHub over HTTPS, and nothing signs it. Whoever controls this repository, a
maintainer's account or GitHub itself could ship code that runs as root on every unit installed or updated after
that. The SHA-256 makes every unit get the same bytes, not good ones: check the commit (read its diff, or wait for CI)
before you roll it out, and update by commit rather than `main` for a fleet. Check too that the commit is on `main`:
GitHub shows a commit pushed to a fork under this repository's URL as well, with a note that it does not belong to any
branch of it.

## Troubleshooting

- The splash says what it is waiting for, and the kiosk log has the same: `journalctl -t tvlink -b`.
  `Splash: network` means no route, `Splash: waiting 000` no answer (DNS, connection, or a wrong clock breaking
  HTTPS: check `timedatectl`), `Splash: waiting 5xx` the server is up but failing. All retry by themselves.
- The console's Logs page shows the kiosk, TV power and Wi-Fi logs below; its Status page shows `tvlink doctor`.
  `journalctl -u tvlink-console -b` has its own log, if the console itself is down: `systemctl status tvlink-console`.
- Badge changes and page recoveries are in the same log: `journalctl -t tvlink -b | grep 'Badge\|Recover'`.
- `Tunnel: not connected` in `tvlink doctor`: `journalctl -u tvlink-tunnel -b` ([Cloudflare](cloudflare.md)).
- Setup hotspot: `journalctl -u tvlink-hotspot -b` says when it started and stopped, and why (it never logs the name or
  password); the console's Logs page has it under Wi-Fi Networks. The TV and the console's Wi-Fi page show how to join.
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
- A server page such as 404 on the TV: the page answered, so tvlink shows its answer, with `Board not found` on the
  badge; an empty 404 or 410 shows as Chromium's error page then, the one browser error the TV shows. A 5xx page
  goes back to the splash instead.
- `Can't Show the Board` on the splash: the probe says the page answers but Chromium keeps failing to show it (eg a
  certificate only the system trusts, or a server whose HEAD works and GET fails); the kiosk log has `Recovering the
  page`. It tries again at the time shown, waiting longer each time up to 30 min. `sudo tvlink reload` tries now, and
  a new `BOARD_URL` ends the wait: the splash hands over to it as soon as it answers.
- Black screen: the HDMI cable in HDMI0, the TV input, and `systemctl status tvlink`.
- Undervoltage or heat: `vcgencmd get_throttled` should say `throttled=0x0`.
- 4K output on a 4K TV: the TV refused `RESOLUTION`; check `journalctl -t tvlink -b | grep "Can't set"`.
- `sudo tvlink doctor` shows the page's host, never its key; redact IP addresses and Wi-Fi names before posting it.
- The mouse cursor shows only while a mouse is plugged in.

## On site

- The TV shows the page, or the tvlink logo with a message saying what is wrong: no network, can't reach the page,
  or no files.
- Check the power supply is in a wall socket, the HDMI cable is in the Pi's port next to the power socket, Ethernet
  is plugged in if the site has it, and the TV is on the right input.
- Wi-Fi password changed: with `HOTSPOT=1`, wait for the TV to show `Wi-Fi setup: join tvlink-...`, join that
  network from a phone with the password shown, open `http://10.42.0.1`, log in, and set the network on the Wi-Fi
  page; the hotspot stops and the unit joins it. Without it: take out the SD card, open `tvlink.conf` on any PC, set
  `WIFI1_SSID` and `WIFI1_PSK` to the new network (in double quotes), put the card back and power on.
- With `USB_CONTENT=1`, a USB stick with a `tvlink` folder of images or videos plays while it is plugged in (when the
  page is down, or with `SOURCE=folder`), no PC needed.
- A full-screen picture with a red `Offline, from ...` badge is the last good screen (`LAST_GOOD=1`): the page has not
  answered since the Pi started.
- To report a fault, give the device name and IP shown at the bottom left of the logo screen.

## Replacing a unit

- Dead Pi: move its card to a spare Pi (same name and settings). Connect is tied to the Pi's serial number and signs
  out, so run `rpi-connect signin` on site.
- Dead card: image a new one and provision it with the same hostname and page link; set `TUNNEL_TOKEN` again (it
  lives on the card's root partition, not in tvlink.conf).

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
does not use), so tvlink.conf, `tvlink set`, the console's Settings and Wi-Fi pages and the local content folder work
as before. Set the unit up first: `tvlink overlay on` refuses while the console has no password, since every boot
would put it back in claim mode, its code on the TV. While it is on:

| Kept | Gone at the next reboot | Refused or paused |
| --- | --- | --- |
| tvlink.conf and the boot partition's files; everything on the root partition from before it was turned on | Overrides, learned IR codes, a console password or API tokens made while on, API tokens revoked and console resets made while on (the old ones work again), the hourly last good screen, the Raspberry Pi Connect sign-in, network changes made outside tvlink.conf | `tvlink update` and install.sh (turn it off, reboot, update, turn it on, reboot); `TUNNEL_TOKEN` changes; `tvlink edid capture` and `clear` (the files would not match `cmdline.txt` after a reboot); content sync (the set from before plays); nightly security updates (the reboot would undo them, and they would fill RAM first) |

`tvlink doctor` and the console's Status page show it, and after 14 days without updates say so; `tvlink override`,
`tvlink ir learn`, `tvlink console reset` and the console's claim and API Tokens pages say when what they keep (or
remove) won't last. A leaked token or password under the read-only root: revoke or reset it at once (it holds until the
next reboot), then turn the read-only root off, reboot, revoke or reset it again, and turn it back on.
