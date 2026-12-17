# Configuration

All settings live in `/boot/firmware/tvlink.conf`, on the SD card's boot partition (the drive called `bootfs` on any
PC). Change them in the console's Settings and Network pages ([console](console.md)) or with `tvlink set`, which checks
each value, writes the file safely and restarts what uses it:

```bash
sudo tvlink set POWER_MODE=motion IDLE_MIN=20
sudo tvlink set TV_ON=07:00 TV_OFF=21:30
sudo tvlink set BOARD_URL=https://dashboard.example.com/board
tvlink show
```

After a hand edit, reboot to apply it. Put notes on their own line starting with `#`; quote values with spaces or `#`.
`tvlink show` prints what tvlink actually reads, with passwords, the alert URL and the tunnel token masked. The file is
only ever read, never run, and a bad value (eg `POWER_MODE=Schedul`, `TV_ON=7am`, `WIFI_COUNTRY=australia`) falls back
to its default; a key deleted or commented out goes back to its default too, and so does a value holding a control
character other than a tab (eg a stray carriage return mid line). `tvlink set` takes values with `'` and `"` (eg
`Joe's Cafe`), but not tabs or other control characters.

Passwords, the alert URL and the tunnel token are secrets: give them on stdin, not on the command line, which sudo logs
and other accounts can see while it runs. `tvlink set` warns when they come as arguments:

```bash
read -rs p && printf 'WIFI2_SSID=New network\nWIFI2_PSK=%s\n' "$p" | sudo tvlink set --stdin # paste, then Enter
```

`tvlink set` exits non-zero, after saving, when a part that uses a setting can't restart: the setting is then saved
but not in use until it does (eg the next reboot).

The boot partition is FAT, which has no per-file permissions: anyone with the SD card, and every account on the unit
(the browser's included), can read this file, Wi-Fi passwords, the alert URL and the page link's key too. That is the
price of a file any PC can edit, and of Wi-Fi that still works under the read-only root; the tunnel token, a key to the
console, is kept root-only on the unit instead. Where that matters, give the screens a Wi-Fi network of their own.

| Key | Default | Meaning |
| --- | --- | --- |
| `BOARD_URL` | (blank) | http(s) page to show full screen. Blank: local content only. Prefer https: with plain http anyone on the network path can change what the screen shows (`tvlink set` and `tvlink doctor` warn). It must show with no sign-in and refresh its own data ([below](#the-board-link)). |
| `SOURCE` | `auto` | `auto` (the page, else local content) or `folder` (local content only). |
| `SLIDE_SECONDS` | `10` | Seconds per image in local content. |
| `FIT` | `contain` | `contain` (whole image) or `cover` (fill, crop the edges). |
| `POWER_MODE` | `schedule` | `always`, `schedule`, `motion`, `manual` or `manual+motion` (below). |
| `TV_ON` | `06:00` | Start of on-hours, Pi local time. Blank: always on. |
| `TV_OFF` | `22:00` | End of on-hours. Earlier than `TV_ON` runs past midnight. |
| `IDLE_MIN` | `15` | `motion`: minutes without motion before standby outside on-hours. `manual+motion`: quiet minutes before motion wakes the TV again. |
| `INPUT_RETURN` | `0` | `cec`: in on-hours (always, schedule, motion; not a motion wake outside them), switch the TV back to the Pi after this many minutes on another device's input. Checked each minute, so `1` takes 1 to 2 min; before the clock is set (no RTC battery, no network yet) it works all day; an override, or the end of on-hours, starts the wait over; never in the manual modes, nor when the TV is on its own apps or tuner (they don't answer over CEC). `0`: off, it stays there |
| `MOTION_PIN` | `17` | GPIO (BCM number, 2 to 27) wired to the motion sensor's output; not an IR pin with `ir`. |
| `POWER_METHOD` | `cec` | How the Pi turns the TV on and off: `cec`, `ir`, `signal` or `none` ([below](#power-methods)). The old `CEC=0` still means `none` when this key is absent. |
| `IR_CODES` | `learned` | `ir`: a brand's built-in codes (`lg`, `samsung`, `sony`, `toshiba`), or `learned` (`tvlink ir learn`). |
| `IR_TX_PIN` | `18` | `ir`: GPIO (BCM number) driving the IR LED. Reboot to apply. |
| `IR_RX_PIN` | `23` | `ir`: GPIO (BCM number) of the IR receiver, to learn codes; blank: none. Reboot to apply. |
| `RESOLUTION` | `1920x1080@60` | HDMI mode, eg `1280x720@60`; `auto`: the TV's preferred mode. |
| `HDMI_FORCE_HOTPLUG` | `0` | `1`: HDMI0 counts as connected while the TV is off, on another input or unplugged (`vc4.force_hotplug=1` on the kernel command line). Reboot to apply. |
| `OVERLAY_CORNER` | `bottom-right` | Corner of the status badge: `bottom-right`, `bottom-left`, `top-right`, `top-left` or `off`. `off` hides the badge, but not the setup hotspot's details while offline (`HOTSPOT=1`) or the date on the last good screen (`LAST_GOOD=1`): those show bottom-right. |
| `SCREEN_SHIFT` | `1` | `1`: the page moves up to 3 px every 3 min and a steady badge dims, against burn-in on OLED TVs ([below](#the-screen)). `0`: off, eg for a page whose edge pixels matter. |
| `WIFI_COUNTRY` | (blank) | Wi-Fi country code, eg `AU`: the channels and power the radio may use there (a wrong one can hide a network on a channel it doesn't allow). Blank keeps the one set in Imager. |
| `WIFI1_SSID`, `WIFI1_PSK` | (blank) | A Wi-Fi network (up to 32 bytes) and its password: 8 to 63 bytes, or the raw key as 64 hex digits; blank: an open network. Hidden networks work. Tried first. |
| `WIFI2_SSID`, `WIFI2_PSK` | (blank) | A second network, tried when the first is out of range, eg the next one when a site changes its Wi-Fi. A network set in Imager is tried after both. |
| `HOTSPOT` | `0` | `1`: after `HOTSPOT_MIN` minutes with no network, a Wi-Fi hotspot to reach the console from a phone ([below](#setup-hotspot)). |
| `HOTSPOT_MIN` | `5` | Minutes with no network before the setup hotspot starts. |
| `USB_CONTENT` | `0` | `1`: a USB stick with a `tvlink` folder plays as local content while it is in ([below](#local-content)). |
| `CONTENT_URL` | (blank) | https link to a manifest of files, synced to the unit and played as local content ([below](#synced-content)). Blank: off. |
| `CONTENT_SYNC_MIN` | `15` | Minutes between syncs of `CONTENT_URL`. |
| `LAST_GOOD` | `0` | `1`: keep a screenshot of the live page, hourly; a start with no network and no local content shows it, marked `Offline, From` when it was taken. |
| `BROWSER_RESTART` | (blank) | Restart the browser daily at this time, eg `04:00`; not in the first hour after boot. Blank: never. |
| `NTP_SERVER` | (blank) | Time servers, by name or address, separated by spaces, eg `ntp.example.com`, for a network that blocks public NTP; a wrong clock breaks HTTPS and the tunnel. Applied by `tvlink set` and at each boot. Blank: Debian defaults. |
| `TUNNEL_TOKEN` | (blank) | A Cloudflare Tunnel token: the console from anywhere over HTTPS ([Cloudflare](cloudflare.md)). Kept root-only in `/etc/tvlink/tunnel-token`, never in this file; set and cleared only with `tvlink set` or the console. Blank: no tunnel. |
| `ALERT_URL` | (blank) | A webhook that gets the unit's alerts: a JSON POST with the message in `text` ([below](#alerts)). A secret, kept in this file like the Wi-Fi passwords; set it on stdin. Blank: no alerts. |
| `HEARTBEAT_URL` | (blank) | Fetched every 5 min by `tvlink watch`, eg a [healthchecks.io](https://healthchecks.io) check or an Uptime Kuma push monitor, which alerts when the pings stop: the way to hear of a unit that is off or offline ([below](#alerts)). A secret, as `ALERT_URL`. Blank: none. |
| `UPDATE_DAY` | (blank) | Blank: updates every night (canary units). `Mon` to `Sun`: weekly on that day, days after the canaries, with whatever is newest then: canaries warn, they don't pin versions; hold a bad package by hand ([operations](operations.md#updates)). `tvlink set` (or the console's Update Day) rewrites the upgrade timer at once; a hand edit, at the next boot. |
| `AUTO_UPDATE` | `0` | `1`: install tvlink's `main` at 02:00 on `UPDATE_DAY` (every night when blank) once every GitHub check on that commit passed; a failed install goes back by itself and alerts ([operations](operations.md#updates)) |

Settings that change `cmdline.txt` or `config.txt` (`RESOLUTION`, `HDMI_FORCE_HOTPLUG`, `POWER_METHOD`, the IR
pins) say `Reboot to apply` when they do; `tvlink set` writes those files the same safe way as the settings file.

Pages are best designed at 1920x1080: 1080p keeps a 4K TV sharp enough and the Pi cool. A mode the TV refuses is
logged and the TV's own mode stays.

## Alerts

With `ALERT_URL` set, `tvlink watch` (every 5 min) posts when something needs a look: the Pi hot or throttling,
undervoltage, a kiosk restarting in a loop, the board off screen for 10 min, a TV that won't go to standby or turn on,
the clock not synced, OS updates stalled, a tunnel down, a failed install; again once a day while it lasts, and once
when it is back to normal ([operations](operations.md#alerts)). Each is one JSON POST that chat services show as is:

```json
{"text": "tv-lobby-01: Pi at 81.2 °C, throttling", "content": "tv-lobby-01: Pi at 81.2 °C, throttling",
 "unit": "tv-lobby-01", "event": "heat", "severity": "warning", "state": "on", "version": "66cd5b5",
 "time": "2026-12-08T10:15:00+11:00"}
```

- Slack: on Slack's API site, Your Apps, Create New App, turn on Incoming Webhooks, Add New Webhook, pick the channel
  and copy its URL. Slack shows `text`.
- Discord: the channel's Settings, Integrations, Webhooks, New Webhook, Copy Webhook URL. Discord shows `content`.
- ntfy: a topic URL with templating on, eg `https://ntfy.example.com/<topic>?tpl=yes&m=%7B%7B.text%7D%7D`
  (`{{.text}}`, its braces encoded as curl needs). On a public ntfy server anyone who knows the topic can read it: pick
  one nobody can guess.
- Anything else that takes a JSON POST (eg a script behind HTTPS) gets every field.

Set it, then send a test (the console's Settings page has Send Test Alert):

```bash
read -rs u && printf 'ALERT_URL=%s\n' "$u" | sudo tvlink set --stdin # paste, then Enter
sudo tvlink alert test # Alert sent, or Alert failed: and why
```

The URL is the only key to the channel: keep it off command lines and out of tickets, and make a new one if it leaks.
Use one per fleet or per site, as you like: each alert names its unit.

A unit that is off, unplugged or offline can't send anything. For that, set `HEARTBEAT_URL` to a check that alerts
when its pings stop (eg healthchecks.io: a check with a 5 min period and a 15 min grace), or, on a unit with a tunnel,
add Cloudflare's Tunnel Health Alert ([Cloudflare](cloudflare.md)). A unit left alone needs one of the two:

```bash
read -rs u && printf 'HEARTBEAT_URL=%s\n' "$u" | sudo tvlink set --stdin # paste the check's ping URL, then Enter
```

## The board link

The kiosk starts a fresh browser at every boot (03:30 nightly), every browser restart and every recovery: no cookies,
no saved logins, and no one to type a password or a code. So `BOARD_URL` must:

- Show the board with no sign-in, in a fresh private window. A link that redirects to a login shows the login page,
  and the badge still says live, as the link answers. Use the service's share or kiosk link with its key in the URL,
  eg a Grafana public dashboard or anonymous viewer, Power BI Publish to web, Looker Studio sharing, a signed link.
- Refresh its own data, eg Grafana's `&refresh=1m`, a `<meta http-equiv="refresh">`, Power BI page refresh. tvlink
  reloads it only at a boot, a `BROWSER_RESTART`, a recovery or `tvlink reload`, and the badge's time is when the link
  last answered, not how fresh its data is. Set `BROWSER_RESTART` (eg `04:00`) for a page that slows down over days.
- Be reachable from the site's network as it is: a network that inspects TLS breaks HTTPS unless the board's host is
  exempt, and explicit proxies and captive portals (eg guest Wi-Fi) are not supported ([operations](operations.md)).
- Ask for nothing: notifications and the location are refused, and a cookie banner comes back at every start, so
  prefer a page you control or the service's embed or kiosk view.

Before leaving a unit, run `sudo tvlink reboot` and check the console's Status screenshot shows the board, not a login.

## Power modes

Consumer TVs are built for a few hours a day, so pick the least on-time that suits the room.

| Mode | The TV is on | The Pi sends standby | Use when |
| --- | --- | --- | --- |
| `always` | 24/7 | Never | The page must be visible at all hours |
| `schedule` | `TV_ON` to `TV_OFF` | At `TV_OFF` | The site is staffed at set hours |
| `motion` | As `schedule`, plus whenever the sensor sees someone outside those hours | At `TV_OFF`, and after `IDLE_MIN` without motion outside on-hours | Anyone who walks in should see the page |
| `manual` | Whenever someone turns it on with the TV remote | Never | People decide; the Pi stays out of the way |
| `manual+motion` | As `manual`, and the sensor wakes it when someone arrives after `IDLE_MIN` with nobody seen | Never | No fixed hours, but people should see the page as they come in |

- On-time starts by waking a TV in standby and switching it to the Pi's input; a TV already on keeps its input.
  During on-time a TV that reports standby is woken again within 5 min, whatever put it there, including the remote.
  One that drops the HDMI link as it goes (most do; not seen with `HDMI_FORCE_HOTPLUG=1`) is checked 10 s later and
  woken then, by CEC or IR. Switching inputs can drop it briefly (a Samsung: some 12 s), so a TV that has answered
  CEC gets 30 s more for the link to come back and to report on. The Pi can't tell its remote from its own Auto
  Power Off (TVs turn themselves off after hours without their remote), so the journal says both; twice in 24 h, it
  says to turn Auto Power Off off.
  One that answered before and then misses two checks 30 s apart is woken too, but keeps its input, since it may be
  on and just silent (eg someone is using another HDMI source).
- An on or off that does not get through (no CEC answer, the CEC adapter busy, IR can't send) is sent again after
  30 s, then 2, 5 and 15 min, then hourly, while it is still wanted; the journal says so each time.
- A TV that never answers CEC power queries is woken when on-time starts only, so its input is not grabbed every
  5 min.
- Any start in off-hours sends one standby. After a power cut it is re-sent for 10 min, because many TVs come back
  on by themselves a little later.
- On-hours need the right time: until the clock has synced over the network (or the RTC battery holds it), the TV
  stays on and the log says so.
- `manual` wakes the TV after a power cut, retrying for up to 10 min. A power cut here is any boot that was not
  planned: the nightly reboot, `sudo tvlink reboot` and the console's Reboot are planned, `sudo reboot` is not. A
  restart of tvlink-power in those 10 min carries on where it was. An off override on file holds the wake while the
  clock is not set yet (it can't tell whether the override has ended), for up to 10 min. An override in force
  replaces the wake: an off one is handled as off-hours after a power cut (standby re-sent for 10 min), and no wake
  follows when it ends.
- `manual+motion` never sends standby: a TV switched off while people are still in the room stays off until the next
  arrival. With a PIR, people sitting still for `IDLE_MIN` count as gone; use an mmWave sensor where people sit.
- `schedule` and `motion` need different `TV_ON` and `TV_OFF` (blank: always on); otherwise the Pi uses `always` and
  logs why. An unknown mode or a time that is not `HH:MM` falls back to its default (`schedule`, `06:00`, `22:00`).
  Times may be typed `2200`, `600` or `6:00`: they are saved as `22:00` and `06:00`.

### Overrides

An override forces the TV on or off over the power mode for a while, eg on for an evening event or off while a site
is closed, from the console's Actions page or a shell:

```bash
sudo tvlink override on 4h               # d, h and m: 30m, 1h30m, 2d (up to 31d)
sudo tvlink override off until 07:00     # the next 07:00
sudo tvlink override on                  # schedule and motion: until the next TV_ON or TV_OFF
sudo tvlink override                     # what is in force: eg "on until Tue 10 Nov 07:00", or none
sudo tvlink override clear
```

- While it lasts the TV is handled as in on-time (on: woken again within 5 min if it goes to standby) or off-hours
  (off: standby once, then left alone; motion and `manual+motion` wakes wait). It works with every mode and power
  method except `none`.
- Without a length it ends at the next `TV_ON` or `TV_OFF`, as a thermostat's hold ends at the next scheduled
  change; `always`, `manual` and `manual+motion` have no such time, so they need a length or `until`. Nor do
  `schedule` and `motion` with a blank (or the same) `TV_ON` and `TV_OFF`, which run as `always`: the console then
  leaves Until TV On or TV Off out of its choices.
- It ends at a fixed instant, kept in `/var/lib/tvlink/override` (root only): it holds through restarts, reboots and
  power cuts, and a clock change in between counts real hours. Then the mode takes over again: `schedule` turns the
  TV on or off as the hours say, `manual` modes leave it as it is (a send of the override's that has not got through
  yet is dropped, not tried again later).
- Like on-hours it waits for the clock: until NTP has synced (or the RTC battery holds the time) the TV stays on,
  and setting one is refused (its end would come from the wrong clock).

## Power methods

Every power mode works with every method; only what the Pi can learn about the TV differs.

| Method | On and off | `tvlink status` | Use when |
| --- | --- | --- | --- |
| `cec` | HDMI-CEC: wake and switch to the Pi's input, standby | `on`, `standby` or `unknown`, from the TV | The TV's CEC works (test it first: [setup](setup.md#tv-settings-and-hdmi-cec)) |
| `ir` | Infrared discrete power on and power off codes, from an IR LED on `IR_TX_PIN` | `unknown`: IR is one-way | CEC is missing or unreliable and the TV has discrete codes ([wiring](setup.md#ir-transmitter-and-receiver)) |
| `signal` | The Pi's HDMI output off and on | `on` or `off`, as last sent | The TV sleeps when it loses the signal and wakes when it comes back |
| `none` | Nothing | `unknown` | The TV's own timers or people handle it |

- `ir` with a TV that never reports its state: codes are sent when on-time starts and ends, at any start in off-hours,
  and after a power cut (standby re-sent for 10 min, `manual` wakes retried for 10 min), as for a TV that never
  answers CEC. There is no 5-minute re-wake: the Pi can't see a TV turned off by hand.
- `ir` codes: built-in discrete codes for `lg`, `samsung`, `sony` and `toshiba` (sources in `tvlink`), sent three
  times 40 ms apart. Other brands, or a model that ignores them, use learned codes
  ([learning](setup.md#ir-transmitter-and-receiver)). `sudo tvlink ir test on` sends once.
- `ir` remote (Actions, `sudo tvlink key KEY`): the arrows, OK, Back, Home, Menu, volume, Mute and Input, once a
  press (Sony's three times, as its TVs want). Built in for Samsung (all), LG (no Home), Sony (no Menu) and Toshiba
  (volume, Mute and Input only); a key with no code: `sudo tvlink ir learn KEY`, used where the brand has none.
  CEC can't do this: most TVs ignore keys from the devices on their inputs (a 2021 Samsung did).
  Panasonic (Kaseikyo, which `ir-ctl` can't encode), Philips, Hisense and TCL have no built-in codes: learn them.
- `signal`: the Pi knows only what it sent. A signal turned off from the console in on-time comes back within 5 min;
  a TV turned off with its own remote still has a signal, so the Pi can't wake it. The signal also comes on whenever
  the Pi boots (including the nightly reboot at 03:30) and for a few seconds when the kiosk restarts, so such a TV may
  wake then and sleep again on its own no-signal timer. The page keeps running in the dark; a crashed page is still
  recovered, and the frozen-page check pauses, so a dark screen is never taken for a fault.

## Setup hotspot

`HOTSPOT=1` is for units that may lose their Wi-Fi where nobody can edit the SD card, eg after a site changes its
network: turn it on for a unit on Wi-Fi where nobody technical is on site. Once the unit has had no network for
`HOTSPOT_MIN` minutes (no default route and no connection up, so a network without internet still counts as one), its
Wi-Fi becomes a hotspot:

- named `tvlink-<hostname>` (eg `tvlink-tv-lobby-01`), WPA2, with a new random password each time it comes up
  (also after each try of the networks below), on 2.4 GHz channel 6 under `WIFI_COUNTRY`'s rules;
- the TV shows the name, the password and the console's address, `http://10.42.0.1`: across the top of the splash,
  over local content and the last good screen, or in the badge of a page shown offline. The console's Network page
  shows them too. The password is in no log; the name only in NetworkManager's, as for any network (it is broadcast
  anyway). On the unit only root, the kiosk and the console can read it;
- a phone that joins gets an address and opens the console (claiming it with the code on the TV, if it has no
  password yet: the code works for an hour after the unit starts, so restart it if the code has gone), where the
  Network page sets the network.

The Pi has one radio: it can be the hotspot or join a network, not both. So the hotspot stops when the unit is online
again (eg Ethernet plugged in), when a Wi-Fi setting is saved (the unit tries the networks at once; the phone loses
the hotspot then, and if no network answers it comes back after `HOTSPOT_MIN` minutes with a new password), and
every 10 minutes while no one is joined (every 30 minutes even with a phone joined, or when `iw` can't list them),
for a 45-second try of the networks it knows, so a site network that comes back on its own is joined again, and a
phone left joined can't hold the unit off it. If none answers the hotspot comes back with a new password, so a phone
mid-setup rejoins with the one now on the TV. A unit with no network at all keeps falling back to it, which costs
nothing.

Anyone who can see the TV can join the hotspot, and the console is plain HTTP on it (WPA2: a station that knows the
password can read the traffic of others it saw join). So claim or sign in over it only while nobody else is near the
screen, and if you are unsure, change the console's password once the unit is back on its own network.

## Local content

Put files in the `tvlink` folder on the boot partition (`/boot/firmware/tvlink/` on the Pi). New files show within
a few seconds.

- Images (`jpg` or `jpeg`, `png`, `webp`, `gif`, `svg`) show for `SLIDE_SECONDS` each; `name.30s.jpg` sets its own
  time. Size them to 1920x1080.
- Videos: MP4, H.264, 1080p at 30 fps, about 8 Mb/s or less. They play muted to the end; a single video loops. HEVC,
  VP9 and 4K do not play in Chromium on a Pi 5. A `.webm` (VP8) plays too, but only H.264 MP4 is tested.
- Files play in name order, so prefix numbers: `01-welcome.png`, `02-safety.mp4`.
- An `index.html` there is shown as a web page. The agent serves it, and the files beside it, from
  `http://127.0.0.1` (a free port), never from `file://`, so its scripts can't read the unit's files: link to files
  beside it by relative links, not `file://` ones. Text files (HTML, CSS, scripts, SVG) are sent as UTF-8, which
  overrides a `<meta charset>`: save them as UTF-8.
- Keep the folder under 200 MB: kernel updates share that partition.

With `SOURCE=auto` the folder covers outages: on a cold boot without network it plays until the page answers. Once
the page is up it stays on the page. A single fallback image is a good default for any site.

Local content can come from three places. They are not merged: the first that has files plays, so what is on screen
is always one whole set.

1. A USB stick (`USB_CONTENT=1`): FAT or exFAT, with a `tvlink` folder at its root. It is mounted read-only (no
   devices, setuid or programs) while it is plugged in; pulled out, the next source plays within a few seconds. A
   stick wins because someone put it there on purpose. Anyone who can reach the Pi's USB ports can then change the
   screen, so leave it off where that matters.
2. Synced content (`CONTENT_URL`, [below](#synced-content)).
3. The `tvlink` folder on the SD card: the fallback that is always there.

## Synced content

`CONTENT_URL` is an https link to a manifest: a JSON list of files. The unit fetches it at start and every
`CONTENT_SYNC_MIN` minutes, downloads what changed into a new set beside the live one, checks each file's size and
SHA-256, and swaps the new set in with one rename. Anything wrong (no network, an HTTP error, a file that is larger
than listed or does not match its checksum, more than 1 GiB in all) keeps the set it had and tries again after 2, 4,
8 then 16 minutes, never later than `CONTENT_SYNC_MIN`. Unchanged files are not fetched again; an unchanged manifest
writes nothing to the card. Files a failed sync already fetched and checked are kept for the next try, which fetches
only what failed. A sync refuses to start fetching when its files would leave less than 512 MB free on the card's
root partition (the live set stays until the new one is complete, so a full set takes twice its size for a moment).

```json
{"files": [
  {"name": "01-welcome.png", "url": "01-welcome.png", "size": 48213,
   "sha256": "9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08"},
  {"name": "02-safety.mp4", "url": "https://cdn.example.com/safety-v3.mp4", "size": 7340032,
   "sha256": "60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752"}
]}
```

- `name`: the file name on the unit, which sets the play order; images, videos or an `index.html`, as in the folder.
- `url`: relative to the manifest or an absolute https link (redirects only to https); left out, it is the name.
- `sha256` and `size` (bytes): a file is used only if both match.

Make one for a folder and serve both side by side on any https host: `tvlink content manifest DIR >DIR/manifest.json` on
a unit, or `bin/tvlink-content manifest DIR` from a checkout on any machine with Python 3 (the folder's playable files,
by name). `sudo tvlink content sync` syncs now and prints the result, `tvlink content status` the last one; the
console's Status page shows it too. Clearing `CONTENT_URL` removes the synced files.

## The screen

- A new `BOARD_URL` set with `tvlink set` or the console while the page is up loads in the background and swaps in
  once it has loaded: no splash, no browser restart. If it fails to load (no answer, an error page, HTTP 400 or more),
  the old page stays, `tvlink set` says why, and it is tried again each minute while the link answers.
- `LAST_GOOD=1`: every 10 minutes while the page is live, the kiosk keeps a screenshot in RAM (without the badge), and
  once an hour root copies it to `/var/lib/tvlink/last.jpg`: at most one small card write an hour. When the splash
  would say `No Network` or `Can't Reach the Board`, and there is no local content, it shows that screen instead,
  with a red `Offline, From <date> <time>` badge. Turning it off deletes the file: at once with `tvlink set` or the
  console, within the hour after a hand edit and reboot.
- `BROWSER_RESTART=04:00`: Chromium restarts at that time every day, a fresh browser for pages that leak memory; the
  splash shows for a few seconds until the page answers. Not in the first hour after boot (the nightly reboot already
  gave a fresh one), and while the HDMI signal is off only once it is back on. A time in the hour repeated when
  clocks go back runs once; one in the hour skipped when they go forward runs an hour late.
- `SCREEN_SHIFT=1`: every 3 min the whole page (badge included) steps to the next point on a small ring, at most 3 px
  from where it was drawn, so no pixel shows the same thing all day; a `Live` badge that has not changed for a minute
  dims to 45% and comes back at once when it does. The page itself is not changed, only moved (the CSS `translate`
  property on its top document), and the splash does the same. A page that scrolls is left in place: moving it would
  take its fixed header (and the badge) along when it scrolls. The last good screenshot is taken unshifted; others
  show the page as the TV does. With `0` nothing moves or dims. tvlink also alerts when the TV stops going to standby
  ([alerts](operations.md#alerts)): OLED panels run their compensation in standby.
