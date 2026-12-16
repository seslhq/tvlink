# Testing

Three levels, from seconds to a real TV.

## Checks

Run before every change. CI's Test Suite (.github/workflows/test-suite.yml) runs the same on Debian Trixie (its
container image pinned by digest, bumped by hand) on every push and pull request, a job per layer: Lint (120 columns,
Markdown tables aside; no em dashes; shellcheck; pyflakes), Self-Tests (one job per program), CLI Tests and Consistency
(changelog commits and days; `read_conf` and `stamp` the same in every program), then `checks`, the gate the branch
ruleset requires, green only when every layer is. Dependabot proposes updates to the pinned GitHub Actions weekly.

```bash
shellcheck bin/tvlink bin/tvlink-motd install.sh get.sh tests/*.sh
tests/cli-test.sh
python3 bin/tvlink-power test
python3 bin/tvlink-agent test
python3 bin/tvlink-console test
python3 bin/tvlink-content test
python3 bin/tvlink-hotspot test
```

`tests/cli-test.sh` runs the `tvlink` CLI, install.sh and get.sh against temp files, with stand-ins for `id`,
`systemctl`, `systemd-run`, `curl` and `sync`: no root, Pi, network or VM, a few seconds, Linux only (CI's container
or the VM). `TVLINK_MOUNTS` gives it an ext4 root, as CI's container root is overlayfs, which tvlink and install.sh
take for the read-only root. Its last section checks the sudoers file with `visudo` and every unit with
`systemd-analyze verify`, any warning a failure; it is skipped where they are missing, except in CI, which installs
them. Every check prints `ok` or `FAIL` and its name.

Each Python program's `test` asserts its own logic against stand-ins (a browser, a clock, a content server, fleet units,
`tvlink` itself) and prints `ok`; tvlink-power's also runs `read_conf` against the real `tvlink`.

## The VM

`tests/vm.sh` runs tvlink in a Linux VM on an Apple silicon Mac, using the real `install.sh`, systemd units, cage,
Chromium, NetworkManager, `cec-ctl` and `ir-ctl`. Linux's own test drivers stand in for the TV (CEC and IR) and the
Wi-Fi, and gpiozero's mock pins for the motion sensor. Run it after a change to install.sh, get.sh, the units,
TV power, HDMI, Wi-Fi, the kiosk or the console; if you can't, say so in the pull request.

```bash
brew install lima
tests/vm.sh
```

- **First run:** makes the VM and installs (about 10 min), then runs the checks as below. It downloads Debian 13's
  generic arm64 image (about 0.5 GB) and the packages, including Chromium. The image (Debian's latest build) and the
  Raspberry Pi keyring package are trusted on HTTPS alone, with no pinned checksum: fine for a test VM, which is
  neither CI nor a unit. A window shows the VM's screen (tty1, where cage runs).
- **Later runs:** reinstall from this checkout and run the checks again, in about 12 min.
- **Some sections only:** `tests/vm.sh kiosk wifi`; the names are `all=` in `tests/vm-test.sh`. A failed check shows
  the command, its output and the section's unit log.
- **Exploring:** `limactl shell tvlink` opens a shell in the VM. The repo is mounted read-only at the same path.
- **Starting over:** `limactl delete -f tvlink`.

### Stand-ins

| On the Pi | In the VM | Driven by |
|---|---|---|
| Pi 5 1 GB, Pi OS Lite | Debian 13 arm64, 4 CPUs, 1 GiB, zram swap, Raspberry Pi apt repo (its cage, Chromium, gpiozero and lgpio builds) | `tests/vm.yaml`, `tests/vm-setup.sh` |
| Boot partition | 512 MiB FAT32 loop image at `/boot/firmware` | |
| TV on HDMI-CEC | `vivid`: its HDMI input is the TV, its output is the Pi, and `cec-follower` acts as the TV. The TV side's node is moved to `/dev/tvside`, so tvlink sees one adapter | `tv` in `tests/vm-test.sh` |
| Site Wi-Fi | `mac80211_hwsim`: `wlan0` is the Pi's radio; two access points run in the `ap` network namespace: `tvlink-open` (open) and `tvlink-hidden` (hidden, WPA2) | `ip netns exec ap ...` |
| A phone joining the setup hotspot | `wlan2` in the `ap` namespace (its access point stopped): `wpa_supplicant` and `dhcpcd` | `ip netns exec ap curl http://10.42.0.1/` |
| Ethernet unplugged | `ip route del default dev eth0`; plug it back in with `networkctl reconfigure eth0` | |
| IR LED, receiver and the TV's IR sensor | `rc-loopback`: what is sent on `/dev/lirc0` comes back on it, and the kernel's NEC and Sony decoders turn it into scancodes on its input device | `ir-ctl -d /dev/lirc0 -S nec:0x1234` (a remote) |
| HDMI EDID | Apple's virtual display gives `Virtual-1` no EDID: a stand-in connector `/run/tvlink-test-drm/card1-HDMI-A-1` holds vivid's TV EDID | `TVLINK_DRM=...` |
| Motion sensor | gpiozero's MockFactory, through a tvlink-power drop-in; GPIO17 follows the line written to the FIFO | `echo 1 >/run/pir17` (motion), `echo 0` (quiet) |
| Board | `python3 -m http.server` on 127.0.0.1:8080 | `systemctl stop tvlink-test-board` |
| GPU | wlroots software renderer (`WLR_RENDERER=pixman` drop-in) | |
| Cloudflare Tunnel | The real cloudflared from Cloudflare's repo, with a made-up token that Cloudflare refuses (the VM needs internet) | `tvlink set TUNNEL_TOKEN=...` |
| USB stick | `dummy_hcd` (a virtual USB controller) and `g_mass_storage` serving a partitioned FAT image with a `tvlink` folder: a real USB mass storage device, through usb-storage, udev and systemd as on a Pi | `modprobe g_mass_storage file=/run/tvlink-test-stick.img removable=1 ro=1` (plug in), `modprobe -r g_mass_storage` (pull out) |
| Content server | Python's https server on 127.0.0.1:8443 with a certificate from its own CA, which tvlink-content trusts through `SSL_CERT_FILE` (a drop-in) | `systemctl stop tvlink-test-content-server` |
| GitHub, for get.sh | The content server's `/archive`: get.sh and archives of this checkout, through `TVLINK_ARCHIVE` (https only), trusted through `CURL_CA_BUNDLE` | |
| Time since boot | `TVLINK_UPTIME` (a drop-in for the kiosk) points at a file saying 99999 s, so the browser restart runs however recently the VM started | |
| Fleet server | The VM itself: `tvlink-fleet.service` on port 8081 (a drop-in), pointed at the unit's console on `http://127.0.0.1` | `curl http://127.0.0.1:8081/...` |

`tests/vm-test.sh` reinstalls, then runs one section per area against the real services, in the order of `all=`:
each sets up what it needs, and the console's checks use curl against `http://127.0.0.1` inside the VM. The VM boots
its own kernel command line, not `cmdline.txt`, so the read-only root's boot is simulated: a chroot whose root is a
real overlay over the VM's, as overlayroot mounts it.

Faults to try by hand, as root in the VM (the power cut runs on the Mac):
- **TV unplugged at the wall:** `pkill cec-follower; cec-ctl -d /dev/tvside --clear`.
- **TV that acknowledges CEC but ignores it:** `pkill -x cec-follower; cec-ctl -d /dev/tvside --clear; cec-ctl -d
  /dev/tvside --tv`, then `cec-follower -d /dev/tvside --ignore-standby 1 --ignore-view-on 1 &`.
- **TV that drops hotplug in standby:** `v4l2-ctl -d /dev/videoN --clear-edid pad=0`. Restore it with
  `--set-edid pad=0,file=/run/tv-edid.hex`.
- **HDMI cable pulled:** `v4l2-ctl -d /dev/videoN --set-ctrl=hdmi_000_0_is_connected_to=1`. Plug it back in with
  `=2`.
- **Power cut:** `limactl stop --force tvlink`, then `limactl start tvlink`.

`/dev/videoN` is vivid's capture node, named `vivid-000-vid-cap`.

Restarts and the stand-ins:
- Restart the VM from the Mac with `limactl restart tvlink`. A reboot from inside it may just stop it, and that
  includes the 03:30 nightly reboot.
- After a restart, vivid, hwsim and the access points are gone until `tests/vm-test.sh` runs again.

## On a Pi

The VM can't show each TV model's CEC quirks, HDMI hotplug, EDID and overscan, Chromium's speed and memory on a 1 GB
Pi, the Pi's Wi-Fi chip, real motion sensors, or SD card behaviour after a power cut. Before relying on a TV model,
or after a change that touches them, check on the bench with a fresh card and record the results with
`sudo tvlink doctor`. Top to bottom is a sensible order.

**Install and boot**
- The one-line installer on a fresh card installs; run again, it updates; a quiet boot to the live page.
- `tvlink update` refuses a wrong checksum and installs a good commit; `tvlink doctor` then says `Last install: ...
  installed`. A commit whose console fails to start is put back (`failed, put back ...`), and a power cut a few
  seconds after an update leaves either version whole.

**Screen**
- Each splash state on the TV: setup, no network, waiting, empty, broken files, slideshow, and `Can't Show the Board`
  (a board whose certificate only curl trusts: recovered 4 times, Chromium restarted, then the splash waits 1, 2,
  4 min with no kiosk restart).
- `tvlink screenshot` matches the TV; `identify` and `reload` work.
- With a keyboard: F12, Ctrl+Shift+I, Ctrl+O and Ctrl+S do nothing useful.
- Link switch: a heavy real dashboard swaps in with no white flash; a link with a login redirect or a 404 keeps the
  old page.
- Browser restart: memory after it (`free -m`), and the page back within a minute.

**TV power**
- Each TV model over CEC: `tvlink on`, `off` and `status`; wake time; auto standby can be turned off;
  `sudo cec-ctl -M` during repeated `tvlink on` shows no on-screen banners.
- TV standby with the Pi running: does it drop hotplug, and are the CEC address and picture size right after a wake.
- IR on a Pi 5: the `gpio-ir-tx` and `gpio-ir` overlays load (`sudo tvlink doctor` names a transmitter and receiver);
  each built-in brand's codes on a TV of that brand from a few centimetres and across the room; learning on and off
  from a real remote, then `IR_CODES=learned`; the remote pressed near the receiver types nothing into the kiosk;
  `schedule` with IR across an on-time start and end, and a power cut in off-hours.
- Signal: on a TV that sleeps without a signal, `tvlink off` puts it to sleep and `tvlink on` wakes it; how long it
  takes; the page and badge after a night dark; a kiosk restart and the nightly reboot while dark (the TV may wake).
- Motion: a PIR wakes the TV outside on-hours and standby follows after `IDLE_MIN`; `manual+motion` wakes on arrival
  and leaves a TV switched off by hand alone.
- Overrides: `tvlink override off until` a time across the nightly reboot and a power cut, and `on` through a clock
  change; each ends on time and the mode takes over (`schedule` turns the TV back, `manual` leaves it).

**HDMI**
- A 4K TV: the default `1920x1080@60` holds after boot and after a wake; `RESOLUTION=auto` runs 4K.
- HDMI at boot on a Pi 5: `tvlink edid capture` and `HDMI_FORCE_HOTPLUG=1`, then boot with the TV off, on another
  input and unplugged: the right mode once it is back, and CEC keeps its address; check whether vc4 loads from the
  initramfs (`lsinitramfs`) and that the EDID is found there (`dmesg | grep -i edid`).

**Content**
- A 1080p30 H.264 MP4 plays smoothly for an hour; an `index.html`; the broken-files message.
- USB stick on a Pi 5: FAT32 and exFAT sticks with a `tvlink` folder play within seconds of plugging in and stop
  cleanly when pulled mid-video; a stick without the folder, a second stick, and a Pi booted from a USB drive are left
  alone; `ls /run/tvlink-usb` empty after.
- Synced content from a real https host (eg a CDN or object storage): a first sync of a few hundred MB, an unchanged
  sync writing nothing (`iostat` or the card's write counter), a changed file fetched alone, a server error keeping the
  set, and a power cut mid-sync leaving the old set playing.
- Last good screen: unplug the network and reboot: the last page shows with its Offline badge, and the time is right
  with and without the RTC battery.

**Network**
- `tvlink set WIFI2_SSID=... WIFI2_PSK=...` adds the network without a reboot, and the unit joins it when the first
  goes away; Wi-Fi power save is off.
- Setup hotspot on a Pi 5 with `HOTSPOT=1`: the Wi-Fi router off for `HOTSPOT_MIN`: the TV shows the hotspot; an
  iPhone and an Android phone join it, open `http://10.42.0.1` (the phone may warn the network has no internet: stay
  on it) and claim or log in; setting the Wi-Fi there stops the hotspot and the unit joins; the router back on with no
  one joined: the unit rejoins within about 10 min, and with a phone left joined within about 30 min; after a try
  that fails the hotspot has a new password; `WIFI_COUNTRY` set and blank; `journalctl -b | grep <password>` finds
  nothing.

**Management**
- Console from a phone on the site Wi-Fi: `http://<name>.local` resolves (else the IP), the claim code on the TV
  works once, every page reads well on a phone, the Status screenshot matches the TV, Reboot comes back on its own,
  an update from the Update page restarts the console, and a login takes under 2 s (PBKDF2 on the Pi).
- Tunnel, with a real Cloudflare account ([Cloudflare](../cloudflare.md)): the dashboard's token from the console's
  Settings installs cloudflared and says `Tunnel: connected` within a minute; the hostname opens the console over
  HTTPS behind Access, and logging in works (the cookie is `Secure`); it reconnects after a reboot and after the
  network drops; a revoked token says `not connected`; clearing the token stops it.
- As deployed, on an isolated network: the unit on Wi-Fi only (Ethernet out) on a guest or IoT network with client
  isolation, nothing inbound, and the laptop on another network or a phone hotspot. Status says `Wi-Fi <ssid>
  (wlan0)` and `Tunnel: connected`; `http://<name>.local` and the IP do not answer from the laptop; the tunnel's
  hostname does, behind Access: claim (Access first), every page, Take Screenshot, Settings, TV Off and On, the
  Update page, and a Reboot it comes back from. Then the router restarted and the Wi-Fi dropped for 10 min: the
  tunnel reconnects by itself, and the heartbeat and Cloudflare's tunnel mail say down, then up.
- Fleet console on a Debian or Ubuntu server behind its own tunnel and Access ([fleet](../fleet.md)): units added with a
  service token show Live; a unit unplugged shows Unreachable at the next look without slowing the page; a wrong
  service token says to check it; Settings and Actions through the fleet reach the unit; a unit added with its
  console password gets a `fleet ...` token on its API Tokens page, and a wrong password says so.
- Raspberry Pi Connect survives a reboot and a power cut.

**Reliability**
- 10 power cuts mid-page: it recovers by itself, the settings file is intact, one standby in off-hours, and `manual`
  retries its wake.
- `tvlink set` in a loop while pulling power: the settings file is always whole.
- The clock after a cut without the RTC battery: the TV stays on until NTP syncs.
- The nightly reboot runs with the page up, folder-only and blank; it is skipped while a configured page is down with
  the network up, and runs with the Ethernet cable out and no Wi-Fi.
- `wdctl` shows the watchdog.
- Alerts reach the channel: `sudo tvlink alert test`; the kiosk killed 3 times in 5 min (`kiosk`); the board's
  server stopped for 15 min (`board`, with what the TV shows); the TV unplugged at the wall in on-hours (`wake`, after
  30 min); the network pulled for 20 min (the heartbeat check, or Cloudflare's tunnel mail, says the unit is down).
- One night of OS upgrades with a kernel and a Chromium update: `tvlink logs update` shows the 02:30 run, then a clean
  03:30 boot (`journalctl --list-boots`), `Updates: last run today` (or `yesterday`: the older of the upgrade and the
  package list fetch, which runs at its own times), and the page and memory as before.
- A 72 h soak on 1 GB with a real page, and two weeks on the 1 GB and 2 GB Pis a deployment will use (a heavy
  dashboard on each): lowest available memory, zram use, OOM kills, temperature,
  `vcgencmd get_throttled`; `/home/kiosk` still empty and `du -sh /run/tvlink` small (the GPU's shader cache).
- Read-only root on a Pi 5: `tvlink overlay on` from the console, reboot: `findmnt /` says overlay, `tvlink set` and
  the console's Settings still save to tvlink.conf, a file written to `/var/lib/tvlink` is gone after a reboot, the
  nightly security update is skipped, `tvlink update` refuses; 20 power cuts mid-page with it on; then
  `tvlink overlay off`, reboot, and an update works.

Reports from your own hardware are welcome as issues: the Pi model, the TV model, and which of these passed.
