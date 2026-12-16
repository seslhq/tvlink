# Design

tvlink is a player, not a signage platform: one page (or one folder) per screen, shown honestly, with the TV's power
handled and no site visits. The page is the content; tvlink keeps it on screen.

## Goals and non-goals

- Zero-touch after install: power cuts, network drops, browser crashes and TV power cycles recover by themselves.
- One setting per unit (the page link); everything else has a working default.
- An honest screen: never a browser error page (except a server's own empty 404 or 410, marked `Board Not Found`),
  and a visible marker when what is shown is not live.
- Remote first: change, restart, check and see the screen without visiting.

Out of scope: playlists and per-item scheduling, video walls, touch or interactive kiosks, anything drawn inside the
page itself (eg pixel shift or a night theme), captive portals and WPA-Enterprise, and TVs that answer neither CEC,
infrared discrete codes nor the HDMI signal.

## Parts

| Part | Runs as | Does |
| --- | --- | --- |
| `tvlink` | root or kiosk | The CLI, the settings parser and the kiosk launcher |
| `tvlink kiosk` (`tvlink.service`) | kiosk | Starts the status loop and cage with Chromium on tty1 |
| status loop (in `tvlink kiosk`) | kiosk | Probes the page (HTTP below 500 counts as up; HEAD, and GET when HEAD gets a 5xx), scans the local folder, and writes `/run/tvlink/status.js` |
| `splash.html` | Chromium | Shows what the loop reports, plays local content, and hands over to the page once it answers |
| `tvlink-agent` (in `tvlink.service`) | kiosk | Runs Chromium over a DevTools pipe: draws the badge (and saves it for the console and fleet), recovers crashed, frozen or error pages, switches page links, takes requests (screenshot, identify, reload, HDMI signal), serves a local `index.html` on loopback |
| `tvlink-power` (`tvlink-power.service`) | root | The only process that turns the TV on and off by itself (CEC, IR or the HDMI signal), and the only user of the motion sensor: power modes, overrides, clock trust, power-cut handling |
| `tvlink net` (`tvlink-net.service`) | root | Turns the Wi-Fi keys into NetworkManager profiles held in RAM, before `network-online.target`, and waits up to 15 s for a connection after loading one |
| `tvlink-console` (`tvlink-console.service`) | tvlink-console | The console: web pages and JSON API on port 80 ([console](../console.md)); root only through sudo for a fixed list of `tvlink` commands |
| `tvlink-hotspot` (`tvlink-hotspot.service`) | root | Optional: a NetworkManager hotspot on `wlan0` after `HOTSPOT_MIN` minutes with no network |
| `tvlink-tunnel.service` | a throwaway user | Optional: cloudflared, a Cloudflare Tunnel to the console ([Cloudflare](../cloudflare.md)) |
| `tvlink-content` (`tvlink-content.service`) | root, no capabilities | Optional: syncs the files `CONTENT_URL`'s manifest lists to `/var/lib/tvlink/content` |
| `tvlink usb` (`tvlink-usb@.service`, from a udev rule) | root | Optional: mounts a USB stick with a `tvlink` folder read-only at `/run/tvlink-usb` |
| `tvlink lastgood` (`tvlink-lastgood.timer`) | root | Optional: copies the kiosk's last live screenshot to the card, hourly |
| `tvlink autoupdate` (`tvlink-autoupdate.timer`) | root | Optional (`AUTO_UPDATE=1`): installs main at 02:00 on `UPDATE_DAY`, once GitHub's checks on it passed |
| `tvlink check` (`tvlink-reboot.timer`) | root | Gate for the nightly reboot at 03:30; skips it while an install runs, or while the page is down with the network and tunnel up |
| `tvlink watch` (`tvlink-watch.timer`) | root | Every 5 min: restarts a console or tunnel that has stopped answering; counts the hour meters (`tvlink-power meters`); reboots for a kiosk that keeps failing to start; then, with `ALERT_URL`, posts alerts |
| `tvlink boot` (`tvlink-boot.service`, at each start) | root | Writes `cmdline.txt` and `config.txt` from the settings; run at each start, by install.sh, `tvlink set` and `tvlink edid` |
| `tvlink update` (`tvlink-update`, a transient unit) | root | Downloads a commit's archive from this repo's GitHub URL, checks its SHA-256 and commit, unpacks it whole and runs its install.sh |
| `tvlink-console --fleet` (`tvlink-fleet.service`) | a throwaway user, on a server | Optional: the fleet console, every unit's pages through its API ([fleet](../fleet.md)) |
| `install.sh` | root | Installs or updates everything, under the shared lock; whole files only, and the previous version back if it fails; safe to rerun |
| `get.sh` | root | The one-line installer: downloads an archive of the repo over HTTPS, unpacks it whole, runs its install.sh |

One prober feeds everyone: the splash reads `status.js` as JSONP from `file://`, and the agent reads the same file for
the badge. The page never calls the Pi (Chrome's Local Network Access rules would block it); the agent pushes the
badge state in over the DevTools pipe instead. `status.js` carries the page link with its key, the claim code and the
hotspot password, so it is the kiosk's alone, mode 0640 in a 0750 `/run/tvlink`: the console reads it as a member
of the kiosk's group, and no other local account can.

## Decisions

The threat model these serve, with the accepted risks in one place, is in [security](../security.md).

- **cage and Chromium, Raspberry Pi OS Lite Trixie only.** cage shows one app full screen and hides the cursor
  without a mouse. It ignores `video=`, so the kiosk sets `RESOLUTION` with `wlr-randr` and repeats it every 30 s for
  TVs that come back from standby at their own mode.
- **DevTools over a pipe, not a port.** `--remote-debugging-pipe` gives the agent Chromium's protocol with no TCP
  port, no websocket library and no origin rules. The agent is Python standard library only and needs no root. The
  badge and identify run in a JavaScript world of their own: the page shares the DOM but not their globals or
  prototypes, so its scripts (or a third party's on it) can't read the hotspot password or the claim code, nor change
  the badge.
- **Recovery.** A crashed tab, two missed health checks in a row, a Chromium error page, or a 5xx page (also one a page
  reloaded into during an outage: a proxy's error page is no cached board): go back to the splash, which hands over
  again when the page answers. A local `index.html` comes from another site (`127.0.0.1`) than the splash, so it runs in
  a renderer of its own and can crash or freeze while the splash still answers: the agent attaches to that frame too,
  and while the splash shows, its crash or two missed checks of it in a row count as the page's. At most once a minute;
  a crash that comes sooner waits for it, never dropped. After three tries in 10 minutes Chromium restarts, as the daily
  restart does (cage and the agent stay, so the count does too). From the fifth recovery of the board in a row the
  splash waits before it hands over: 1 minute, doubling up to 30, showing local files, the last good screen or
  `Can't Show the Board`, until the page stays up 10 minutes or `BOARD_URL` changes (the count starts again for the new
  page); `tvlink reload` tries the board at once. This covers the probe and Chromium disagreeing (a CA only curl trusts,
  a server whose HEAD works and GET fails), which would otherwise flip between splash and error for good. A recovery of
  the splash itself or its local page says nothing of the board: it counts toward the Chromium restart but not toward
  that streak, and the splash it reloads keeps what was left of its wait, no more and no less; a missed check of the
  local page is not carried over to the board it hands over to. An empty 404 or 410 is the server's own answer, so it
  stays with `Board Not Found` on the badge.
- **The unit mends itself below the kiosk, and backs out of what cuts it off.** The site model is outbound only, so
  a unit nobody can reach waits for a site visit. tvlink-watch (a timer, every 5 min) restarts a console or tunnel
  that runs but has stopped answering, after two misses, and reboots at most once in 20 h for a kiosk that keeps
  failing to start. The nightly reboot also runs while the tunnel is down. A new tunnel token or Wi-Fi change that
  leaves a reachable unit unreachable for 2 min is undone, as is an install whose console, kiosk or tunnel does not
  come back; the release before stays on the unit for a rollback. tvlink-boot applies the card's boot settings and
  NTP at every start, so editing tvlink.conf on the card fixes them too. Not an A/B boot partition: Pi OS kernel and
  firmware updates go through apt like the rest, and the canaries catch a bad one first.
- **Badge order.** First match wins: `Clock Not Set`, red `Offline` (no route or no answer), amber `Cached` (the
  server answers with an error), amber `Board Not Found` (404 or 410); otherwise live, with the network type and the
  time the page last answered.
- **One settings file, never run.** `tvlink` holds the only parser: known keys only, a later line wins, quotes and
  notes handled, odd encodings tolerated, every key back to its default before each read. Everything else reads
  `tvlink show` with one `read_conf`, the same in each Python program: lines split at `\n` only, as bash prints
  them, blanks as unset, and a failed `tvlink show` an error (logged; the kiosk then uses the defaults). Writes go
  beside the file, then flush, rename and flush again, so a power cut leaves the old file or the new one. It lives
  on the FAT boot partition so any PC can edit it.
- **Clock trust.** On-hours run only once NTP has synced this boot or the RTC holds a sane date; until then the TV
  stays on. Motion timing uses the monotonic clock. On-hours compare instants, not wall time, so a `TV_ON` or
  `TV_OFF` in the hour repeated when clocks go back acts once.
- **TV power.** One process decides (`tvlink-power`), and `tvlink on|off|status` carries it out by `POWER_METHOD`, so
  every power mode works with every method. CEC through `cec-ctl`: a TV that drops hotplug in standby is woken from
  the unregistered address, the only message the kernel still lets through. The modes need only one thing from a
  method: whether `status` can be believed. `unknown` (IR, or a TV that never answered) means no re-wake checks, so a
  one-way method never loops; `standby` or `off` means wake again in on-time. A TV that answered and then misses two
  checks is woken with `tvlink wake` (Image View On only): it may be on and silent, so its input is not taken. A
  failed send (non-zero exit, or no CEC answer) is retried with a growing wait (30 s to an hour), never a storm.
  One CEC user at a time, as a status query reconfigures the adapter and can spoil a send: root's `tvlink` calls share
  `/run/tvlink-cec.lock`, root's alone like the shared lock. The admin user, in the video group that owns the
  adapters, runs `tvlink status` without sudo and without the lock.
- **Power cuts.** Any boot without the planned-reboot marker (nightly reboot, `tvlink reboot`) is a power cut. The
  marker is used up at the first start, whatever the method; the 10-minute window after a cut is kept in `/run` as
  a monotonic deadline, so a restart (eg after a hung `cec-ctl`) resumes it, and the loop runs it tick by tick, so
  clock trust, overrides and motion are handled meanwhile.
- **Overrides as instants, in tvlink-power.** An override replaces the mode's answer to "should the TV be on" and
  nothing else, so it reuses on-time and off-hours handling and works with every mode and method; manual modes, which
  have no answer, get one only while it lasts. Its end is stored as an absolute time (Unix seconds), not wall time, so
  restarts, reboots, clock changes and NTP jumps all leave it right; it is set and honoured only once the clock can
  be trusted. tvlink-power rereads the root-only file every second (cheap, no card writes) instead of being restarted,
  and its `override` subcommand holds the parsing, so the logic and its self-tests sit in one place. Without a length
  it ends at the next `TV_ON` or `TV_OFF`, the thermostat's "hold until the next change"; modes without hours need
  one, rather than a made-up default. One set or clear at a time, under a lock on `override.lock` beside it, root's
  alone like the shared lock (anyone can open the folder, so a lock on it could be held by any account); one waits
  up to 30 s, then says another is running. A set or a clear is flushed, folder and all, before it answers.
- **Infrared: discrete codes only, sourced or learned.** A toggle code can't be used without knowing the TV's state,
  which IR can't give, so the built-in table holds only discrete on and off codes with a cited source (IRDB, Tasmota's
  code list), and anything else is learned from the TV's own remote as raw pulses, which works for any protocol.
  `ir-ctl` from v4l-utils (already installed) sends through the kernel's `gpio-ir-tx` and records through `gpio-ir`,
  both `config.txt` overlays; the receiver maps no keys, so a remote can't type into the kiosk. Samsung's 32-bit
  protocol has no kernel encoder, so tvlink writes its pulses; the kernel's decoder reads them back as the same code.
- **Signal off through the kiosk.** tvlink-power is root and stays out of the kiosk's Wayland session: `tvlink on|off`
  writes the wanted signal to `/run/tvlink-display` (root's, readable by all) and asks the agent through a request
  file (one per request, so two at once never overwrite each other); the agent runs `tvlink mode` as the kiosk,
  which turns cage's outputs off or on with `wlr-randr`. It runs every 30 s and after every kiosk start too, so the
  signal stays as asked across browser restarts. cage keeps running with no output on; Chromium does too, but makes
  no page without one, so the kiosk starts with the output on and the agent turns it off once the page is up. The
  agent skips the frozen-page check while the signal is off.
- **Boot files from the settings.** `tvlink boot` owns tvlink's arguments on `cmdline.txt` (mode, quiet boot,
  `vc4.force_hotplug`, `drm.edid_firmware`) and a marked block at the end of `config.txt` (IR overlays), leaves the
  rest alone, and writes only on a change, beside then renamed. `vc4.force_hotplug` is a bitmask per port (bit 0:
  HDMI0, in the Pi kernel's `vc4_hdmi.c`): tvlink sets 1, HDMI0 only, so the free port never shows as a screen.
  Captured EDIDs live in `/lib/firmware/edid/` (where `drm.edid_firmware` looks) and an initramfs-tools hook copies
  them into the initramfs, for a display driver loaded before the root file system.
- **Local content: one source, never merged.** A USB stick, synced content, then the SD card's folder: the first with
  files plays, so the screen shows one whole set and a half-copied stick never mixes with the fallback. The stick wins
  because someone put it there on purpose; synced content beats the card because it is the managed copy. The status
  loop rescans every 2 s (cheap: one folder listing each), so a stick pulled out stops playing within seconds.
- **USB sticks through udev and systemd, not udisks.** A rule hands a USB drive's FAT or exFAT file system to
  `tvlink-usb@.service`, bound to the device, so pulling it out stops the unit, which unmounts. `tvlink usb` mounts
  only with `USB_CONTENT=1`, only a disk with nothing else mounted (never a Pi booted from USB), one stick at a time
  (under a lock: udev starts one unit per partition, all at once, and two must never mount one over the other; `mount`
  and `umount` don't inherit it, since an exFAT stick's FUSE daemon would hold it until the unmount that waits for it),
  read-only with `nosuid,nodev,noexec`, files readable by all, owned by root; a stick without a `tvlink` folder is let
  go. Nothing is mounted for the kiosk user or by it.
- **Synced content: https only, checked, swapped whole.** `tvlink-content` runs as root with no capabilities and
  writes only its own folders, so the kiosk can read the files and change none. Manifest and files come over https
  only, redirects included; there is no switch for plain HTTP, not even for tests: the VM test serves https with its
  own CA, through `SSL_CERT_FILE`, which Python's `ssl` honours. Each file is checked against its listed size while it
  downloads and its SHA-256 after, into a new set beside the live one; a symlink renamed over `current` swaps the set
  in one step, and any failure keeps the old one. Unchanged files are hard links to the live set, and an unchanged
  manifest writes nothing. Files a failed sync fetched and checked stay, hard linked by SHA-256 in a root-only
  `.verified` folder, so a retry fetches only what failed rather than the whole set (up to 1 GiB) again; they go once
  a sync succeeds or the manifest drops them. A sync whose files to fetch would leave less than 512 MB free on the
  root file system is refused before it fetches any. The set before stays until the next sync, so the splash never
  loses a file mid-show. A sync gets an hour, checked as each read returns, so a server that trickles bytes can't
  hold it. A service with its own loop, not a timer: the interval is a setting, and a restart is "sync now".
- **Local pages over loopback HTTP, never `file://`.** A page at `file://` can load any file the kiosk can read as a
  script, `status.js` included, and send it on. A local `index.html` comes from a USB stick or a manifest's host, so
  the agent serves it, and only regular files in the three content folders (links resolved first, no listings), from
  `http://127.0.0.1` on a free port it hands the splash as `?content=`. A web page can't open `file://` links at
  all. Images and videos stay `file://`: they run no script. Any `Host` but `127.0.0.1:<port>` gets 421, so a board
  page can't point a name of its own at the server and read it (DNS rebinding). Byte ranges work, so a page's videos
  can seek, and nothing is cached (`no-store`): a file copied over with an older time still shows.
- **Last good screen: the kiosk takes it, root keeps it.** The agent saves the live page (badge hidden) to its own
  `/run/tvlink` every 10 min; an hourly timer has root copy it to `/var/lib/tvlink/last.jpg`, root's and readable by
  the kiosk's group only (it shows the board), which the kiosk can read but not write. Screenshots in `/run/tvlink`
  are 0640 too. Root reads the kiosk's file as the kiosk (`runuser`, with a timeout), so a link or FIFO planted
  there gets root nothing, and keeps only a newer JPEG. The card sees one small write an hour at most.
- **New links without the splash.** The status loop rereads the settings every 2 s, so `tvlink set BOARD_URL` needs no
  kiosk restart; the agent notes which link the page on screen came from, and when status.js says a different one
  answers, it opens it in a background tab (with the badge script in first), waits for the load to finish, checks it
  is no error page or 4xx/5xx, then activates it and closes the old tab. A failure keeps the old page and is retried
  each minute. `tvlink set` waits up to 45 s for the agent's word in the journal and prints it.
- **Daily browser restart in the agent.** The agent runs Chromium, so it restarts it alone: cage and the agent stay,
  the splash shows until the page answers. The time is an instant, as in tvlink-power; never in the first hour after
  boot, and not while the HDMI signal is off (Chromium makes no page then).
- **Nightly reboot as the backstop.** At 03:30, never in the first hour after boot, never while an upgrade runs, and
  skipped for up to a week while a configured page is down with the unit's own network up (a default route, no setup
  hotspot), so an outage keeps the last good screen. With no route or the hotspot up the fault may be the unit's
  (wedged Wi-Fi, NetworkManager), so it reboots.
- **Read-only root: raspi-config's overlay, root partition only, updates refused.** `tvlink overlay` wraps `raspi-config
  nonint enable_overlayfs` and `disable_overlayfs` (overlayroot), never `do_overlayfs`, which also makes the boot
  partition read-only and so would freeze tvlink.conf, `tvlink set` and the local content folder. Under it `tvlink
  update`, install.sh, `TUNNEL_TOKEN` and new API tokens refuse with how to proceed, rather than tvlink running off,
  reboot, update, on, reboot by itself: that chain needs a marker that survives the overlay (on the FAT partition), two
  unattended reboots, and a network that holds between them, and a failure anywhere leaves a unit in a state nobody
  chose, either writable or with a half-done update; while a person turns it off, updates and turns it on, each step
  shows in the console. Nightly security updates are skipped (`ExecCondition` drop-ins on apt's units): they would fill
  RAM and the reboot would undo them. tvlink's state on the root partition (overrides, learned IR codes, the console's
  password and tokens, synced content, the last good screen) stays where it is: the secrets can't move to the FAT
  partition any PC reads, and the overlay is meant for units that are set up and left alone. What is written while it is
  on lasts until the next reboot, and the commands that write it say so; so does what is removed: a revoked API token or
  a reset console password works again after it, and the console and `tvlink console reset` say so. `tvlink overlay on`
  refuses while the console has no password (every boot would put it back in claim mode, its code on the TV), and
  `tvlink edid` refuses under it (the files would come back or go while `cmdline.txt`, on the boot partition, keeps the
  change). Content sync pauses, as a new set would sit in RAM.
- **A one-line installer, not an image.** A unit is stock Raspberry Pi OS plus `get.sh`, which fetches an archive of
  the repo over HTTPS only (redirects included) and runs its install.sh; the same line updates it. The script is one
  function called on its last line, so a download cut short runs nothing; the archive is unpacked whole into a
  root-only temporary folder before anything is installed, and install.sh is safe to rerun. HTTPS from GitHub is the
  trust, as for `git clone`; `tvlink update` takes a SHA-256 where every unit must get the same bytes. Nothing signs
  the code: a signing key and a release process to guard it are more than a project with no releases runs, so a
  compromised repository or maintainer account reaches every unit updated after it
  ([operations](../operations.md#updates) says what to check). The VM test points it at its own https server through
  `TVLINK_ARCHIVE`, which takes https links only; for `tvlink update` it can only be set from a root shell, never by
  the console. Fixing the URL does not fix
  the code: GitHub serves a commit pushed to any fork through the repo's own archive URL, and telling a commit of the
  repo's branches from a fork's needs GitHub's API (60 requests an hour per address, too few for a fleet behind one
  NAT), so `tvlink update` runs whatever commit it is given.
- **Installs land whole, one at a time, with the old version kept.** install.sh writes each file beside its target,
  flushes, then renames it over (a power cut within the card's writeback window must not leave an empty program and
  a black screen), and flushes again before restarting anything. It copies the installed files to
  `/var/lib/tvlink/prev` first and puts them back if a step fails or the console does not stay up: the console is the
  way back in, so a release that breaks it must not stay. One lock, `/run/tvlink.lock` (a file no install replaces,
  root's alone since any user who can open it can hold it), serializes install.sh, `tvlink set`, `tvlink boot`,
  `tvlink edid` and `tvlink overlay`; the nightly reboot and `tvlink reboot` wait while it is held or `tvlink-update`
  runs. Not a versioned folder and a symlink: the programs call each other by path, and a rename per file gives the
  same guarantee for far less. apt's settings (`52tvlink`) and its units' drop-ins are written the same way, since
  one cut short would stop every apt command, install.sh's own included.
- **Staged updates, by the timer alone.** unattended-upgrades for Debian security and the whole Raspberry Pi repo at
  02:30 (not `rpi-eeprom`: a bootloader flash at a nightly reboot is not needed for signage): canary units nightly,
  the rest weekly on `UPDATE_DAY`, so the canaries run most upgrades days ahead and a bad package can be held
  (`apt-mark hold`, unit by unit) before the rest upgrade. A unit installs whatever is newest on its night, so the
  canaries warn but do not pin the versions the rest get. A per-unit hold list of upgrades not yet seen for some days
  (`tvlink stage`) was tried and removed: it kept a second writer of apt's settings, a lock and state of its own, and
  each fix to it brought a new race. Pinning versions for real would need a snapshot or an approved version list on a
  server. Nothing upgrades under the read-only root, so `tvlink doctor` says when updates last ran.
- **Cards last.** The kiosk session's `HOME` is the service's runtime dir in RAM, emptied at every start: Chromium's
  profile and crash reports, NSS and Mesa's shader cache (capped at 16 MB) all land there. Component downloads are
  off, so `/run` never fills. The journal is on the card so the boot before can be read (48 MB and 2 weeks at most;
  in RAM with the read-only root), the console logs only its server errors, not a line a request, and
  boot-partition writes are rare and atomic.
- **The kiosk user is boxed in.** The browser runs as `kiosk`: the render group only, no polkit rights, no cron, a
  home owned by root that it can't write (so nothing it plants runs later: user units, Python's user site,
  autostart), a managed policy blocking DevTools, browser pages, file dialogs and downloads. Root hands it requests
  through files in `/run/tvlink`, without a controlling terminal.
- **A setup hotspot that takes turns with the Wi-Fi.** NetworkManager's own access point mode (`ipv4.method
  shared`: its dnsmasq hands out addresses) in a profile held in RAM, so nothing listens on it beyond its DHCP and
  DNS and the console, already on every interface. One radio can't serve the hotspot and join a network at once, so
  they take turns: a try of the known networks every 10 min with nobody joined, and at most every 30 min with
  someone setting it up (or `iw` failing, read as someone joined), so a phone left joined can't hold a Wi-Fi-only unit
  offline. Offline means no default route and no NetworkManager connection up, so a LAN without a gateway, where the
  console is reachable anyway, never starts it. A random password each time it comes up, so a phone that knew the last
  one can't rejoin by itself (12 characters without look-alikes, about 59 bits), shown only to someone at the TV or
  logged in:
  the splash, the badge and the console read `/run/tvlink-hotspot/state` (root's, readable by the kiosk's group
  only). The name is `tvlink-<hostname>`: broadcast anyway, and the hostname is how people know the unit. Accepted:
  anyone who sees the TV can join, and the console is plain HTTP on it, so a station that saw the admin's phone join
  can read the password typed (WPA2; WPA3 and HTTPS would need hardware support and certificates the unit lacks); the
  docs say to sign in over it only with nobody else near the screen. Timing and logs:
  [setup hotspot](../configuration.md#setup-hotspot).
- **Burn-in protection by moving the page, not by changing it.** `SCREEN_SHIFT=1` steps the top document through
  an 8-point ring up to 3 px out, every 3 min, with the CSS `translate` property (it composes with a page's own
  `transform`), and dims a steady `Live` badge; the board's pixels, colours and layout stay its own. Overlays that
  dim or invert would fight the page's design, and per-element tricks break pages tvlink does not control. Standby
  is the other half: OLED panels compensate there, so a TV that stops going to standby raises an alert.
- **Alerts pushed by each unit, to a webhook.** A unit knows its own heat, power and failures first, and the fleet
  console is optional and keeps no history, so each unit posts its own: tvlink-watch, after its restarts, in a subshell,
  one JSON POST with curl to `ALERT_URL`, worded for chat (`text` for Slack, `content` for Discord, ntfy by template).
  No mail server, queue or agent to run. State per event in `/var/lib/tvlink/alerts` (a few bytes, written only when
  one is sent or clearing), so a reboot keeps it: sent on start, on getting worse, daily while on, once when clear
  after 15 min; a failed send leaves it as it was, so the next run tries again. The
  URL is a secret kept in tvlink.conf like the Wi-Fi passwords, so a card swap keeps it; it reaches curl as a config on
  stdin, never on a command line. A unit that is down can't send: `HEARTBEAT_URL`, fetched each run for a check that
  alerts when the pings stop (eg healthchecks.io), or Cloudflare's tunnel health notifications cover that.
  The heat itself comes from sysfs, readable by any user, so the console shows it without root; only `vcgencmd
  get_throttled` (root) gives the firmware's throttled flags, in doctor and the watch.
- **Watchdog and Wi-Fi.** systemd's hardware watchdog reboots a hung kernel; Wi-Fi power save is off.
- **A console on every unit, on by default, claimed with a code.** Day-to-day management is the unit's own console;
  Raspberry Pi Connect or SSH stay as break-glass. It is on from the first install so a unit can be set up from a
  phone, but until a password is set it serves only the claim page, which needs a one-time code shown on the TV (and
  printed by `sudo tvlink console claim`): being on the network is not enough to take a unit. The code works for an
  hour from the console's start (a reboot or `tvlink console claim` makes a new one), so a unit put to work unclaimed
  does not stay claimable by anyone who sees its TV. Others' wrong guesses can't lock the owner out: past the limit
  from everyone, a browser that has logged in before still can, and claims only slow down. The code lives in
  `/run/tvlink-console` (0640, the kiosk's group, for the splash) and in `status.js`: no secret from anyone who can
  read the TV, but other local accounts can't read it, since with it a local process could claim the unit, then
  reach root through an update.
- **Wi-Fi passwords stay in tvlink.conf, on the card.** The boot partition is FAT, with no per-file permissions, so
  anyone with the card and every local account can read them (the page link's key too). Moving them root-only, as
  the tunnel token is, would break what the file is for: set up on any PC before the first boot, and Wi-Fi that
  survives the read-only root, where `/etc` changes vanish at the next reboot. A mount mask would hide the content
  folder and the settings from the kiosk and the console too. Accepted and documented; no local page can read the
  file (above).
- **Modes set, not inherited.** install.sh, get.sh and `tvlink` set `umask 022`, so a strict admin umask can't leave
  the polkit rule, Chromium's policy or the HDMI signal word unreadable; private files set their own mode (the status
  loop runs with `umask 027`, and the agent writes screenshots 0640).
- **Port 80, not 8080.** People type a unit's name, and a tunnel maps a hostname to it either way. The console binds
  port 80 as an unprivileged user through `AmbientCapabilities=CAP_NET_BIND_SERVICE`. It is the only port open to
  the network, beside the setup hotspot's DHCP and DNS while that is up; the agent's content server and cloudflared's
  metrics (`127.0.0.1:20241`, with a tunnel) listen on loopback only. Plain HTTP on the LAN; HTTPS is the tunnel's
  job.
- **Privilege model.** The console runs as `tvlink-console` in a systemd sandbox (read-only system, private `/tmp`, no
  home directories, other users' processes hidden), in the kiosk's group to read `status.js` and screenshots. Root is
  reachable only through `/etc/sudoers.d/tvlink-console`: an exact list of `/usr/local/bin/tvlink` subcommands, with
  `set --stdin` only, and wildcards only after `update`, `override`, `overlay`, `hold` and `unhold`, which check every
  argument themselves. `update` takes only a commit through this repo's archive URL, but GitHub serves fork commits
  there too, and it runs their install.sh as root: console access, or a console bug that can call `sudo tvlink update`,
  is root on the unit. The sudo list narrows the other commands, not that one. sudo is setuid, so the unit can't use
  `NoNewPrivileges`, nor a `SystemCallFilter` that blocks `capset` or `prctl`; since systemd 254 the kernel, namespace
  and address family settings no longer imply it, so the console has them (install.sh turns them off on an older
  systemd, which `--force` can reach, where sudo would refuse). A process started by sudo inherits the sandbox, so
  `tvlink` reruns itself with `systemd-run` (`--expand-environment=no`: a `$` stays as given; before systemd 254, which
  has no such switch, each `$` goes as `$$`, which systemd turns back into one) when sudo starts it for the console: its
  commands then run as from a root shell. sudo does not log these commands. Secrets stay off command lines, which any
  local user can read: settings reach `tvlink set --stdin` on stdin, `tvlink net` gives NetworkManager each Wi-Fi
  profile as a keyfile in its root-only `/run` folder, and the hotspot's password goes to nmcli in a root-only file.
  Machine-readable subcommands (`tvlink keys --json`, `tvlink logs`) keep the console from parsing human output; the
  settings form is built from `tvlink keys --json`, so a new key shows up by itself. tvlink-power, tvlink-net,
  tvlink-hotspot and tvlink-lastgood run as root (CEC, IR and GPIO devices, NetworkManager, `runuser` to the kiosk) but
  sandboxed: no new privileges, the system read-only but for the folders each writes (`/run`, the boot partition for the
  planned reboot marker, `/var/lib/tvlink`), no home directories, kernel settings, namespaces or IP sockets; all but
  tvlink-power without devices. The kiosk has no new privileges either, so a browser escape can't use a setuid program;
  it keeps its devices, namespaces (Chromium's sandbox) and `/run/user` (the Wayland socket). cloudflared,
  tvlink-content and the fleet console run without capabilities, to the usual service system calls. `tvlink` has no `set
  -e`: its loops outlive a failed command.
- **Tunnel: Cloudflare, one per unit, opt-in.** `TUNNEL_TOKEN` is the only setting: a unit without it has no
  cloudflared and no extra apt repo, so behaviour is unchanged. Setting it installs cloudflared from Cloudflare's own
  apt repo on demand (not in install.sh: most units never need it, and the token is set after install anyway), and
  unattended-upgrades then keeps it current with the unit's other updates. The key it downloads is kept only if its
  fingerprint is the one in `tvlink` (`CF_KEYS`; anything else in the file is dropped), and an apt pin lets that repo
  supply cloudflared alone, so neither a swapped key nor a bad package there reaches past cloudflared. Key, source and
  pin are written again at each install.sh run and token change, so a key roll needs only a tvlink update; a failure
  there only warns, and install.sh updates the other sources' lists apart, so Cloudflare's repo never stops an
  install. The token lives in `/etc/tvlink`, root-only,
  not on the FAT card any PC can read; systemd passes it to cloudflared (a `DynamicUser`) as a credential file for
  `--token-file`, so it is never on a command line. Remotely managed tunnels keep the hostname and the route to
  `http://localhost:80` in the dashboard, so the unit holds one secret and no tunnel config. cloudflared's `/ready`
  on loopback gives the state for `tvlink doctor` and the console. A tunnel per unit, not one shared: each can be
  revoked alone, and each unit gets a first-level hostname that Cloudflare's free certificate covers.
- **No trusted headers.** Cloudflare Access is a gate in front, not the console's login: a session or an API token is
  always needed. Headers only decide the cookie's `Secure` flag (`Cf-Visitor`, `X-Forwarded-Proto`) and, on
  connections from cloudflared's own user only (looked up in the kernel's socket table, with no setting to keep in
  step), which visitor the login limit counts (`Cf-Connecting-IP`). Only through the tunnel may `Host` be any name;
  otherwise it must be the unit's own name or an address, against DNS rebinding.
- **Fleet mode in the same file.** `tvlink-console --fleet` serves the same pages for any unit: the page code takes its
  data from a backend with the same calls, `LOCAL` (this unit, through `tvlink`) or `Remote` (a unit's JSON API with its
  API token and an Access service token), so there is one set of forms and one place to fix them. The fleet keeps its
  own password, claim code and units list (fleet user only), never follows redirects (they would carry the tokens),
  types every answer before a page uses it (a unit can send anything), and asks all units at once with a 4 s cap,
  keeping what each said last in memory. It needs nothing but Python 3, so it runs on any server; it listens on loopback
  for its own tunnel.
- **Logins kept simple.** One password per unit (PBKDF2-SHA256), sessions in memory, a CSRF token on every change, a
  login rate limit (one check at a time, so parallel guesses get no further, nor run PBKDF2 at once), and per-unit API
  tokens stored hashed for fleet tools. No accounts, no roles: anyone who can log in can do everything, including
  updates.

## Platform facts

| Fact | Consequence |
| --- | --- |
| Raspberry Pi OS Lite is Trixie: Python 3.13, NetworkManager, Chromium as `chromium`, cage 0.3 in the Raspberry Pi repo | Trixie only |
| cage takes the TV's preferred mode and ignores `video=`, but supports `wlr-randr` | Mode set inside cage |
| cage has no output power protocol, but `wlr-randr` can turn its only output off and on, and it keeps running | `POWER_METHOD=signal`; CEC by default |
| Chromium makes no page while no output is on | The kiosk starts with the signal on, then turns it off |
| `ir-ctl` encodes NEC, RC5, RC6, Sony, JVC, Sanyo, Sharp, iMON and RC-MM, not Samsung32 or Kaseikyo (Panasonic) | Samsung pulses built by tvlink; Panasonic learned |
| Chromium's debugging port has no authentication | Pipe instead of a port |
| The Pi 5 has no hardware H.264 decoder and Chromium has no HEVC path there | Local video is H.264 1080p30 |
| Each HDMI port has a CEC adapter; with hotplug down only Image View On from Unregistered gets through | Unregistered wake |
| The Pi 5 RTC keeps time across a power cut only with a battery | Clock trust rule; battery recommended |
| A Pi 5 boots by itself when power returns, but halt needs a power cycle | Reboot remotely, never halt |
| unattended-upgrades applies only Debian origins by default | install.sh adds `origin=Raspberry Pi Foundation` |
| The Raspberry Pi repo has no security suite: kernel, firmware, bootloader and Chromium updates come together | All of it on the `UPDATE_DAY` timer; `rpi-eeprom` by hand |
| A repo's `signed-by` key limits who signs, not which packages it can supply | Cloudflare's repo pinned to cloudflared, its key to a fingerprint |
| Pi OS calls itself `debian`; only its sources tell it from plain Debian | get.sh looks for `archive.raspberrypi.com` |
| Wi-Fi power save is on by default | Turned off in raspi-config's own file |
| Trixie keeps the journal in RAM and uses zram swap | Fewer card writes, but the nightly reboot lost the night's log; install.sh keeps it on the card, capped at 48 MB, Pi OS supplies the zram swap |
| Before systemd 254, kernel and namespace settings give a `User=` service no new privileges, so sudo refuses | install.sh turns them off for the console there |
| `NetworkManager-wait-online` waits for NetworkManager's start, not for profiles loaded after it | `tvlink net` loads first and waits up to 15 s for a connection |
