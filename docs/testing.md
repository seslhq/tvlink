# Testing

Three levels, from seconds to a real TV.

## Checks

Run before every change; CI runs the same on Debian Trixie (its container image pinned by digest, bumped by hand),
plus a 120-column check (Markdown tables aside), a no-em-dash check and pyflakes over the Python programs, on every
push and pull request. Dependabot proposes updates to the pinned GitHub Actions weekly.

```bash
shellcheck tvlink tvlink-motd install.sh get.sh tests/*.sh
tests/cli-test.sh
python3 tvlink-power test
python3 tvlink-agent test
python3 tvlink-console test
python3 tvlink-content test
python3 tvlink-hotspot test
```

`tests/cli-test.sh` runs the `tvlink` CLI against temp files with stand-ins for `id`, `systemctl`, `systemd-run`, `curl`
and `sync` (no root, Pi, network or VM, a few seconds; `TVLINK_MOUNTS` gives it an ext4 root, as CI's container root is
overlayfs, which tvlink and install.sh take for the read-only root): `tvlink set` (values with `#`, quotes, backslashes,
`$` and spaces saved and read back as given, `'` in a name or password, duplicate or spaced keys merged into one line,
bad values, control characters, a password over 63 bytes and unknown keys refused, 64 hex digits taken, a warning for a
password as an argument, a note for a plain http board, nothing left beside the file, a part that can't restart failing
the set; `--stdin`, the console's way: blank lines and no last newline taken, `=` in a value kept, a bad later line or
an extra argument refusing the lot, a newline smuggling in another key refused with the file byte for byte as it was;
SSIDs over 32 bytes, in characters or bytes, passwords under 8 or of 64 non-hex characters and the IR pins the same
refused), `BOARD_URL` with `[ ]` and `{ }` probed with curl's globbing off, hand-edited values (a power mode, times, the
country code, a control character mid value, a motion pin off the header) falling back to defaults, `MOTION_PIN` checked
against the header and the IR pins, `tvlink boot`'s `cmdline.txt` and `config.txt` rewrites (once, the original kept, IR
overlays gone again byte for byte), `keys --json` (parses, every key, escaping), `tvlink update` (another site, a
branch, an http link, a checksum in upper case or short (before any download), a wrong checksum or another commit's
archive refused; a failed download or an archive without install.sh leaving no working folder; https redirects only; a
commit's archive unpacked whole, not owned as in the archive, its install.sh started with the commit and
noninteractive), the nightly reboot gate (never in the first hour after boot; skipped while the board fails with a
route, due with none, after a week up whatever the board, and with `SOURCE=folder`; a board that refuses HEAD with 501
probed again with GET) and `tvlink reboot` held back while `tvlink-update` runs, get.sh's branch names (a slash allowed;
`..`, an empty or dotted part refused) and a commit installed through it, `tvlink doctor` counting a file name with a
comma once, install.sh's apt settings (written beside them under a name apt skips silently, never in place; no hold
list, the bootloader the only package held back, as apt-config reads them; apt's units with the read-only root's
condition alone; an earlier build's hold list and its files removed), `tvlink doctor`'s update age and its warning past
14 days (naming the read-only root) and its held packages (a new hold said to go at the reboot under the read-only
root), `tvlink tunnel repo` (only the pinned key kept from a file of two, the source signed by it, the repo pinned to
cloudflared, only its lists updated; a key not pinned refused, the trusted one kept),
`tvlink usb unmount` finding its stick under another, `tvlink edid` refused under the read-only root and `tvlink overlay
on` while the console has no password, and, where `flock` exists (Linux), two sticks mounted at once ending with one
mounted and the lock not passed to `mount` (an exFAT stick's FUSE daemon would keep it), two `tvlink set`s at once both
saved, a set rereading the settings once it holds the lock (the IR pins as they are then, a key commented out back to
its default), and the install lock holding back the reboot gate, `tvlink reboot` and `tvlink update`, with `tvlink set`
waiting for it, the console's calls run in a unit of their own, stopped when the console gives up on them, and, where
`systemd-analyze` and `visudo` exist (CI installs them, and the section fails there without them), the sudoers file
checked by `visudo` and every unit by `systemd-analyze verify` with its programs in place, any warning a failure.

The self-tests cover the settings parser (through `tvlink show`, including `CEC=0` as `POWER_METHOD=none`, typos as the
default, and a value with `\x1c` adding no keys), `read_conf`, the same in each program (lines split at `\n` only,
blanks unset, a failed `tvlink show` an error), the power modes, presence and clock logic (including clock changes),
tvlink-power's own loop with every power mode and power method through a day (no re-wake loop with IR), failed sends
retried with a growing wait, a silent CEC TV woken without taking its input, manual modes' wake after a power cut (it
stops once a wake gets through; an off override holds it until the clock is set; a restart resumes the window; `none`
still uses up the planned-reboot marker), overrides (over each mode through a day, their end by length, time or the next
on-hours boundary across clock changes, refused before the clock is set, the root-only file with no temp file left, a
bad file's end (Infinity, years off, an int past a float) ignored, an on override's failed sends not retried in
`manual+motion` once it ends,
the console's arguments), the read-only root's state from the next boot, the badge, page recovery (what counts as
broken, a 5xx page whatever the probe said, at most one a minute, the browser restarted after more than 3 in 10 min, the
splash's back-off after that, a command to a browser that has gone an error; the agent's own loop with a stand-in
browser and clock: crashes a minute apart recovered three times and the browser restarted at the fourth, a page frozen
for two checks but not one, the splash's local page in its own renderer recovered when it crashes or freezes for
two checks (one gone dropped, a board's frames left alone) without adding to the board's streak or the splash's wait,
and its missed check not carried over to the board, an error page recovered and a 404 badged (and told to
the console; `{}` once the splash shows), no checks while dark, a new `BOARD_URL` that fails kept
out, logged once and tried a minute later, then swapped in with the old tab closed, a new one ending the splash's wait
and the streak at once and a reload the wait, and requests, one failing without stopping the rest) and the dark-screen
check, and the console's password hashing, sessions (anonymous ones never
stored), CSRF tokens (non-ASCII ones too), the login rate limit (bounded; the visitor's address only from cloudflared's
socket, by both ends in the kernel's table; over HTTP, parallel guesses get no further, failures from many addresses
refuse a new browser but not a known one), the claim code's expiry, `Host` and `Origin` checks, the password again for a
new API token, a negative Content-Length refused at once, a client that trickles its request cut off at the deadline and
one past the connection limit closed at once, tvlink's calls (the update checksum in any case; a timeout ends the whole
call, TERM first), status.js read safely (no link, FIFO or more than 1 MiB), the agent's badge (only while fresh, only
of the right shape), settings forms, power methods and API
tokens; the API over HTTP (nothing without a session or a token, a token only as issued and in the Bearer scheme, a
session's changes only with its CSRF header, an anonymous session no one, a wrong token refused even beside a session
cookie, bodies that aren't a JSON object or are too large refused, a token made with the password again then revoked),
claim gating (the pages lead to the claim while a token still works, the form's CSRF token, the claim limit holding even
for the right code) and the pages' CSRF token, with every call the console makes as root checked against
tvlink-console.sudoers; values with a control character refused before `tvlink set`, a NUL included; the daily browser
restart's timing (once on the day clocks go back, an hour late when they go forward, never in the first hour after boot
or while dark); synced content's manifest checks (a deeply nested one refused, not a crash), https-only redirects, and
syncs against a stand-in server (only changed files fetched, the rest linked; a bad checksum, an oversized, short or
missing file refused with the live set kept; files a failed sync checked kept for the next try, dropped with the
manifest's entry, fetched again if a power cut left them short, gone once a sync succeeds; a live set whose own manifest
is corrupt fetched again whole; too little free space refused before any fetch; older sets pruned; a server that
trickles bytes refused at the deadline) and `manifest`; tvlink-content's loop (a blank `CONTENT_URL` clears, the
read-only root pauses, failures back off 2, 4, 8 and 16 min but never past the sync interval, and only changes are
logged); the agent's requests (two at once both taken, oldest first, one still being written left); the agent's content
server (only regular files in the content folders: links, `..`, folders, a NUL, a lone surrogate and other paths 404;
one byte range, 206 or 416, a range with If-Range, several or over 18 digits ignored; HEAD; never 304 and no
Last-Modified, `no-store`; any `Host` but `127.0.0.1:<port>` 421, so DNS rebinding gets nothing; a client gone mid-file
not logged, any other error one line); the
console's journal lines (server errors only) and its read-only root warning on a revoked token; the setup hotspot's
start, stop and retry timing, and its loop with a stand-in clock (on after `HOTSPOT_MIN` offline, a try of the networks
after 10 min with nobody joined, off once online, a new password each time it starts, a failed start waiting another
`HOTSPOT_MIN`), its name and passwords, what counts as online, and the badge's setup line; and the fleet console's unit
checks, its calls to stand-in units (the tokens it sends, redirects refused, each failure's message, an error answer
that stalls), the overview not waiting on a slow or dead unit, its badges (the TV's own when a page is on screen, eg
Board not found), and a unit that sends wrong types (typed before any page sees them).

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

`tests/vm-test.sh` checks:
- install (apt holding back nothing but the bootloader, its units without `tvlink stage`, nothing left of an
  earlier build's hold list) and the self-tests;
- CEC on, off and status, an unplugged TV, and a TV that drops hotplug in standby;
- motion wake in `manual+motion`;
- overrides: on in off-hours wakes the TV, holds through a tvlink-power restart, and ends back in standby; the file
  root-only; clear; off until a time in on-hours; a bad length refused, and `always` asking for one; through the
  console's API (Status shows it, Actions offers Clear Override) and through the fleet;
- IR: the transmitter and receiver overlays in `config.txt` (gone again with `cec`), status `unknown`, each built-in
  brand's on and off codes decoded as sent, a brand without codes refused, learning on and off from a stand-in remote
  (stored root-only) and sending them, and tvlink-power sending the on code at start;
- Wi-Fi join, Wi-Fi country, a rerun that leaves the link up, power save, fallback to the hidden WPA network, and the
  Ethernet-out network check;
- the splash handing over to the board, the live badge (saved for the console too), and a screenshot; the badge
  and identify out of the page's reach (the test board's own script reports what it can see: not tvlink's global,
  nor their shadow roots); a `BOARD_URL` with a control character refused, and ignored in a hand-edited conf;
- the kiosk user's limits: the render group only, no polkit rights, and a home it can't write;
- nothing written to the kiosk's home, and `/run/tvlink` staying small;
- the console: the claim code from `tvlink console claim` and on the splash, a wrong code refused, claiming sets a
  PBKDF2 password, login (a wrong password refused), a form without its CSRF token and an API call without its CSRF
  header refused, the API refused with no session or token, the console user unable to run other commands as root (nor
  `tvlink set` with settings as arguments), its `tvlink` getting `$` in arguments as given and settings on stdin saved
  as given, a Wi-Fi password set through the API on no command line meanwhile (sampled from `/proc`) and in
  NetworkManager as given, a new API token needing the password again, an API token (stored hashed only) reloading
  the page and fetching the screenshot, then revoked and refused, a settings round trip through the API
  (`OVERLAY_CORNER`, not logged by sudo, a bad value refused with its key), and the claim code gone from the splash
  once claimed. The checks use curl against `http://127.0.0.1`
  inside the VM;
- the console behind a tunnel: Access and proxy headers alone don't authenticate, and the cookie is `Secure` with
  `Cf-Visitor` or `X-Forwarded-Proto` saying HTTPS, and not otherwise; another site's name in `Host` refused (DNS
  rebinding), the unit's own `.local` name answered;
- the tunnel: a malformed token refused; a made-up one set through the console API installs cloudflared from
  Cloudflare's repo (so its key matched the pinned fingerprint), with the repo pinned to cloudflared, is stored
  root-only and not in tvlink.conf, shows only as `(set)`, and starts `tvlink-tunnel` (not as root, the token not on its
  command line); Cloudflare refuses it and `tvlink tunnel`, `tvlink doctor` and the console's status say `not
  connected`; the token is in no log; clearing it stops and disables the service and removes the file;
- the fleet console: on loopback only, a root-only claim code, claimed; this unit added with an API token (stored for
  the fleet user only; its `http://` URL refused until Plain HTTP is ticked) and an unreachable one (`192.0.2.1`);
  the overview shows the unit Live and the other Unreachable without waiting on it; the screenshot, Status (with
  health), Settings (a bad value's error) and Logs pages through the fleet; a Reload through it reaches the TV;
  nothing without a login;
- the HDMI signal: tvlink-power turns it on at start, `tvlink off` turns cage's output off and `tvlink on` back on,
  status and the console follow, the kiosk keeps running and logs no recovery for a minute in the dark, a kiosk
  restart keeps it off, and the page shows again after;
- HDMI at boot: `HDMI_FORCE_HOTPLUG` adds and removes `vc4.force_hotplug=1` once, leaving the rest of `cmdline.txt`,
  and a second set changes nothing; `tvlink edid capture` refuses the VM's own display (no EDID) and a corrupt EDID,
  saves the stand-in's byte for byte, adds `drm.edid_firmware` once and the file to the initramfs; `clear` removes
  all three; `tvlink doctor` shows both;
- a new `BOARD_URL` swapped in without restarting cage or Chromium and showing on screen, a 404 link refused with the
  old page kept, and back again;
- synced content: `tvlink content manifest`, an http link refused, `tvlink content sync` fetching the files (root's,
  readable by all) that then play and show, a bad checksum refused with the set before kept on screen, and the
  console's Status saying so;
- a USB stick: not mounted with `USB_CONTENT=0`, mounted read-only with `nosuid,nodev,noexec` once it is 1, the kiosk
  unable to write it, played ahead of synced content and on screen; pulled out: unmounted, back to synced content;
  clearing `CONTENT_URL` removes the synced files;
- the last good screen: the agent's screenshot without the badge, copied root-owned by `tvlink lastgood`, a link
  planted in its place not followed; with the board down after a kiosk restart, the splash shows it full screen with
  the red Offline marker; `LAST_GOOD=0` deletes it;
- the daily browser restart: a new Chromium at `BROWSER_RESTART` in the same cage, and the page back;
- the one-line installer, fetched with curl and piped to bash as on a Pi: refused when not root, for an http archive
  link, a malformed commit, Debian bookworm (`--force` goes on), a missing commit and an archive without install.sh,
  leaving nothing behind; a commit's archive installs that commit, and a rerun with `main` updates back, with the
  services running;
- the read-only root: raspi-config from the Raspberry Pi repo (`raspi-config-core`); `tvlink overlay on` installs
  overlayroot and puts `overlayroot=tmpfs` in `cmdline.txt` once (kept by `tvlink boot`), status says it is on after
  a reboot, the console shows it and offers Turn Off, which the API then does. The VM boots its own kernel command
  line, not `cmdline.txt`, so the overlay boot itself is simulated: a chroot whose root is a real overlay over the
  VM's, as overlayroot mounts it. There `tvlink overlay status` says it is on, and `tvlink update`, install.sh,
  `TUNNEL_TOKEN` and `tvlink edid` refuse, and apt's units would be skipped;
- the setup hotspot: with `HOTSPOT_MIN=1`, the unit's Wi-Fi set to a network that isn't there and Ethernet's route gone,
  the hotspot starts within a minute or so, named after the host, WPA2, its password given to nmcli in a file and on no
  command line; status.js, the splash (across the top) and the console's Wi-Fi page show its name and password; a phone
  (`wlan2` in the `ap` namespace) joins with the password from status.js, gets an address from it and opens the
  console's login page; the working network set through the console's API over the hotspot stops it, and the unit joins
  that network; the password is in no log.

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
- Tunnel, with a real Cloudflare account ([Cloudflare](cloudflare.md)): the dashboard's token from the console's
  Settings installs cloudflared and says `Tunnel: connected` within a minute; the hostname opens the console over
  HTTPS behind Access, and logging in works (the cookie is `Secure`); it reconnects after a reboot and after the
  network drops; a revoked token says `not connected`; clearing the token stops it.
- Fleet console on a Debian or Ubuntu server behind its own tunnel and Access ([fleet](fleet.md)): units added with a
  service token show Live; a unit unplugged shows Unreachable at the next look without slowing the page; a wrong
  service token says to check it; Settings and Actions through the fleet reach the unit.
- Raspberry Pi Connect survives a reboot and a power cut.

**Reliability**
- 10 power cuts mid-page: it recovers by itself, the settings file is intact, one standby in off-hours, and `manual`
  retries its wake.
- `tvlink set` in a loop while pulling power: the settings file is always whole.
- The clock after a cut without the RTC battery: the TV stays on until NTP syncs.
- The nightly reboot runs with the page up, folder-only and blank; it is skipped while a configured page is down with
  the network up, and runs with the Ethernet cable out and no Wi-Fi.
- `wdctl` shows the watchdog.
- A 72 h soak on 1 GB with a real page: lowest available memory, zram use, OOM kills, temperature,
  `vcgencmd get_throttled`; `/home/kiosk` still empty and `du -sh /run/tvlink` small (the GPU's shader cache).
- Read-only root on a Pi 5: `tvlink overlay on` from the console, reboot: `findmnt /` says overlay, `tvlink set` and
  the console's Settings still save to tvlink.conf, a file written to `/var/lib/tvlink` is gone after a reboot, the
  nightly security update is skipped, `tvlink update` refuses; 20 power cuts mid-page with it on; then
  `tvlink overlay off`, reboot, and an update works.

Reports from your own hardware are welcome as issues: the Pi model, the TV model, and which of these passed.
