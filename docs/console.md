# Console

Every unit hosts its own console: web pages and a JSON API on port 80, for the unit's status, settings, actions,
logs, Wi-Fi, updates and API tokens. It works from a phone on the same network as the unit, or from anywhere through a
tunnel in front of it ([Cloudflare](cloudflare.md)). No other server is needed; a [fleet console](fleet.md) can show
many units in one place, added with each unit's console password: it makes its own API token on the unit
([New Unit](fleet.md#claim-it-and-add-units)).

![The Status page: a screenshot of the TV, the screen state, TV power and health](images/console-status.png)

## Claiming a unit

The console is on from the first install, but until it has a password it shows only a claim page. Claiming needs a
one-time code, so someone on the network who can't see the TV can't take the unit over.

1. Find the code. The splash shows it with the console's address, eg `Console: http://tv-lobby-01.local Code: K7M-4QX`.
   A unit already showing its page puts it on screen with `sudo tvlink identify`; on the unit, `sudo tvlink console
   claim` prints it.
2. Open the address (or `http://<IP>` where `.local` names don't resolve), enter the code and choose a password: 15
   to 256 characters, any you like (a few unrelated words make a good one), but not a common password, a run or
   repeat (`1234...`, `abab...`), or the unit's name, as NIST SP 800-63B-4 asks of a password that is the only factor.
   The code then stops working and leaves the splash. A password set before these rules still logs in.

The code works for an hour after the console starts (at boot), then leaves the splash, so a unit put to work without
being claimed can't be claimed later by whoever sees its TV. For a new code, restart the unit (unplug it and plug it
in again), or run `sudo tvlink console claim` on it, which restarts the console when the code has expired.

Forgotten the password: `sudo tvlink console reset` on the unit (eg over Raspberry Pi Connect) goes back to claim mode
and prints a new code. API tokens keep working; `sudo tvlink console reset --tokens` revokes them all too (after a
leak: a token made with a stolen login outlives a new password).

## Pages

| Page | Shows or does |
| --- | --- |
| Status | The last screenshot (Take Screenshot for a new one), the screen state as the badge on the TV says it (eg `Board Not Found`), the TV's power and the power method, an override in force, the Pi's heat (Pi Heat: temperature, fan and state, amber when hot, red when throttling: [Pi heat](operations.md#pi-heat-and-alerts)), the tunnel (marked *Without Cloudflare Access* for a day after a request came through it without Access), the read-only root (and what the next boot changes), the setup hotspot (Off, or On with its name), where local content plays from (USB stick, synced or SD card) and the last content sync, name, the network it is on (eg `Wired (eth0)`, `Wi-Fi Office (wlan0)`), IP, version, uptime, the hour meters (Run Hours, TV On Hours, TV Model, Earlier TVs: [hour meters](operations.md#hour-meters-and-the-tv)), and `tvlink doctor`'s health lines |
| Settings | Every setting `tvlink set` takes except the Network page's, as a form built from `tvlink keys --json`, in sections (Board, Local Content, Screen, TV Power, Remote Access and Alerts, Maintenance), the rarely changed ones under More. Board opens with what the TV shows now (from `status.js` and the badge) and the order it picks from: the board, local content, the last good screen. A `0`/`1` setting is a switch, a time a time picker, Resolution a list (other modes by `tvlink set`), links run across the section, and a setting that does nothing with the others as they are is dimmed, saying what it needs (eg the IR pins without Power Method `ir`). Each change saves by itself, with a note in the corner: a switch at once, a list or time a moment after its last change, a text field once you leave it or press Enter (the console's one script, `/console.js`; without it, Save saves what changed); values are checked by `tvlink set` and errors show beside the field; a change to the boot files says to reboot. Send Test Alert, beside Alert URL, runs `tvlink alert test` and shows what it said ([alerts](configuration.md#alerts)) |
| Actions | Reload Page, Identify, Take Screenshot, TV On and TV Off (by the power method, which the page names), Show This Unit (CEC: the TV switched to this unit's input now), Reboot (asks first, in a dialog), and Override: Force On or Force Off for a length (or until the next TV On or TV Off, where the power mode has on-hours) or until a time, and Clear Override ([overrides](configuration.md#overrides)); with `POWER_METHOD=ir`, a Remote: the TV remote's arrows, OK, Back, Home, Menu, volume, Mute and Input, each sent by infrared as it is pressed ([keys](configuration.md#power-methods)); the read-only root's Turn On or Turn Off (asks first, in a dialog; takes a reboot) ([operations](operations.md#read-only-root-optional)); Factory Reset (asks first, with the password again; ticked, the console's password and API tokens too) (`sudo tvlink factory-reset`, [operations](operations.md#remote-management)) |
| Logs | The last 200 lines of the kiosk (less cage's and Chromium's start-up noise), TV power, network (Wi-Fi and Ethernet: joins, drops, the connection in use, and the ones up now), tunnel, console, installs and OS updates, and recovery (tvlink-watch, the nightly reboot, tvlink-boot) logs. *Download Report* saves `tvlink report` as `tvlink-report-NAME-DATE.txt`, to send with a bug report |
| Network | What the unit is connected by now (eg `Wired (eth0)`, `Wi-Fi Office (wlan0)`), then Saved Networks in the order the unit tries them: Network 1, Network 2, then any set in Imager (shown, not changed here), the one it is on marked *Connected*; Remove asks first, and says so when it is the one in use. Below, the `WIFI*` and `HOTSPOT*` settings (Wi-Fi Country under More) and the networks the unit can see; while the setup hotspot is up, its name, password and address ([setup hotspot](configuration.md#setup-hotspot)). A new name for a network with a password saved needs its own password, or Clear for an open one; clearing a name removes its password too. A change that leaves a reachable unit unreachable for 2 min goes back by itself |
| Update | Check for Updates: where `main` is on GitHub, and if the unit is behind, Update to it (asks first, with the console password). Roll Back to the release installed before (asks first, with the password). OS Updates: Pause or Resume, and Hold or Release a package. Install a Commit: `tvlink update` with a commit's archive URL (or the commit alone), its SHA-256 (any case) and the password. Once one starts, the page says *Installing* and waits; when the install is done it says how it went (*Last install: ... installed* or *failed, put back*), or, as the restart logs everyone out of the unit's own console, asks you to log in again, after which Status shows it ([operations](operations.md#updates)) |
| Changelog | What changed for the people who use tvlink, newest first: each entry with its commit (linked to GitHub) and day, and the one this unit runs marked. From the [CHANGELOG.md](../CHANGELOG.md) installed with the unit; the fleet console has none, as a unit's may differ |
| API Tokens | Reached from the foot of Settings, not the menu: the API tokens, each with who uses it: a fleet's own, named `fleet HOST`, else *Made here* (a script, or a fleet given it); New Token makes one (shown once; asks for the console password again), Revoke removes one (asks first, in a dialog) |

![The Settings page: one field per setting, each with its hint and default](images/console-settings.png)

Secrets (`WIFI1_PSK`, `WIFI2_PSK`, `TUNNEL_TOKEN`, `ALERT_URL`, `HEARTBEAT_URL`) are write-only: the page shows
`(set)` or `(not set)`; a blank field keeps the current one, and Clear removes it.

## Security

- **Privileges.** The console runs as its own system user, `tvlink-console`, in a systemd sandbox (read-only system,
  private `/tmp`, no home directories, kernel settings or new namespaces), with only the capability to bind port 80. It
  is in the kiosk's group, to read the screen's state and screenshots, which other local accounts can't. It reaches root
  through sudo, for a fixed list of `tvlink` commands in `/etc/sudoers.d/tvlink-console` (`status`, `doctor`, `on`,
  `off`, `identify`, `reload`, `screenshot`, `reboot`, `logs`, `set --stdin`, `alert test`, `update`, `rollback`,
  `updates pause|resume`, `hold`, `unhold`, `override`, `overlay`). Settings go on stdin, never as arguments, since they
  can be secrets; arguments go to sudo as a list, never through a shell, and sudo does not log them. `update` runs a
  commit's install.sh as root, so it is the widest. It takes only a commit through this repo's GitHub archive URL (not
  another site, a branch or a tag), but GitHub serves a commit pushed to any fork of the repo through that same URL, and
  old commits too. A console login or API token can therefore run any code anyone pushes to a fork as root on the unit:
  treat the password and tokens as root access to the unit, not as a fenced-off role.
- **Logs.** The journal gets the console's server errors (5xx) only, not a line a request, so a busy console or a
  fleet's polling never wears the card.
- **Login.** One password per unit, stored as a PBKDF2-SHA256 hash (600,000 rounds) readable only by the console user.
  Sessions are in memory (a restart logs everyone out) and expire after 12 hours. The cookie is `HttpOnly` and
  `SameSite=Strict`, and `Secure` when the request came through an HTTPS tunnel or proxy (`Cf-Visitor` says
  `https`, or `X-Forwarded-Proto: https`). Update and New Token ask for the password again, so a stolen session cookie
  alone can't reach root or make a token that outlasts it.
- **Login limit.** Five wrong passwords or claim codes from one address in five minutes lock that address out until
  the window passes (an IPv6 address counts by its /64, which one machine can fill with addresses). Twenty from
  everyone lock out new browsers too, but never one that has logged in here before: logging in sets a year-long
  known-browser cookie (an HMAC under the stored password hash, so a new password forgets every browser), which has
  its own count of five. So others' wrong guesses can't keep the owner out of a browser they have used; from a new one
  during such an attack, use a known browser, an API token or `sudo tvlink` on the unit. Claims are never refused for
  others' tries; each waits a second instead. Tries are checked one at a time, so parallel ones get no further.
  Through cloudflared on the unit, the address is the visitor's (`Cf-Connecting-IP`), but only on connections from
  cloudflared's own user (`tvlink-tunnel`, systemd's dynamic user, found from `/run/systemd/dynamic-uid` with no
  need for nss-systemd, and its socket in the kernel's table, matched by both addresses and ports, so a local
  account using the same port on another loopback address isn't taken for it): the kiosk's browser, other local
  accounts and anyone on the network can't choose their own.
- **Forms.** Every change needs the session's CSRF token. A change from another site's page (its `Origin` not this
  console) is refused.
- **Names.** The console answers only to an IP address, `localhost`, the unit's hostname and `hostname.local`, and,
  through the tunnel, to any name. Any other `Host` gets `421`, so a web page whose name an attacker points at the unit
  (DNS rebinding), from a browser on the network or the kiosk's own, can't use the console as its own site. To reach
  it by another name on the network (eg a name in the site's DNS), add a drop-in (`sudo systemctl edit
  tvlink-console`) with `Environment=TVLINK_CONSOLE_HOSTS=tv-lobby-01.office.example.com` (names separated by spaces).
- **Connections.** At most 64 at once, 16 from one address (the tunnel's aside); a request must arrive whole, headers
  and body (at most 64 KiB), within 30 seconds. A client that sends a byte now and then can't hold the console's
  threads.
- **Tokens.** Random 256-bit, shown once when made, stored as SHA-256 only. A token can do everything the console can,
  including updates and making more tokens (revoking one does not revoke those made with it), so give each fleet or
  script its own and revoke it when done.
- **Plain HTTP.** On the local network, traffic (including the password, the session cookie and API tokens) is not
  encrypted, and the login and claim pages say so. Anyone who can listen on that network while you log in (or on the
  setup hotspot) can take the password, and with it root on the unit. The unit has no certificate a browser would
  trust, so HTTPS on the network is not offered: log in there only on a network you trust, and from elsewhere put a
  tunnel with HTTPS in front of it: `TUNNEL_TOKEN` and Cloudflare Access ([Cloudflare](cloudflare.md)). The console
  listens on every address, IPv6 included; to keep it off the network altogether (the tunnel only), add a drop-in
  (`sudo systemctl edit tvlink-console`) with `Environment=TVLINK_CONSOLE_ADDR=127.0.0.1` (the setup hotspot then
  can't reach it either); claim it first, through the network, its tunnel, or an SSH forward. No header authenticates
  anyone, including those Access adds: every request needs a session or an API token.

## API

JSON over HTTP under `/api/`. Authenticate with a token (`Authorization: Bearer TOKEN`), or with a logged-in session
plus the `X-CSRF-Token` header on changes (every page sends the token in that response header). Without either:
`401`. Errors are `{"error": "..."}`, except where the table says `"ok": false` and its `message`. A settings save,
`/api/overlay` or `/api/update` still running after 80 s (3 s for `TUNNEL_TOKEN` or Wi-Fi keys, which may cut the way
in) answers `ok` with a message saying it is still applying; how it ended goes to the console's log (Logs).

| Method and path | Body | Answer |
| --- | --- | --- |
| `GET /api/status` | | `name`, `network` (the connections now, eg `["Wired (eth0)"]`), `ip`, `version`, `state` and `screen` (badge state), `badge` and `badge_level` (the badge on the page as the TV shows it, eg `Board Not Found` and `warn`; `live`, `warn` or `bad`; both blank while the splash shows or the kiosk has not said for 90 s), `code`, `host`, `tv`, `method` (`POWER_METHOD`), `tunnel` (`off`, `connected`, `not connected`), `content` (eg `USB stick, 3 files`, or `None`), `sync` (`off`, or the last sync, eg `OK 14:05: 4 files, 12 MB, unchanged`), `override` (eg `on until Tue 10 Nov 07:00`, or `none`), `access` (`off`: a request came through the tunnel without Cloudflare Access within a day; `on`, or `unknown`), `overlay` (the read-only root: `on`, `off`, or eg `off, on after a reboot`), `hotspot` (`ssid`, `password` and `url` while the setup hotspot is up, else null), `updates` (`on` or `paused`), `rollback` (the version Roll Back puts back, or blank), `last_install` (install.sh's last result, eg `2026-12-16 16:03 AEDT installed d8c42f7`), `heat` (the Pi's: `temp` in °C or null, `fan` in rpm or null, `undervoltage` true, false or null, `level` `ok`, `warn`, `bad` or `unknown`, and `text`, eg `52.1 °C, fan 3200 rpm` or `Unknown`; in brief too), `uptime` (s), `run_hours` and `tv_hours` (whole hours: the Pi, and this TV on), `hours_since` (the day counting began), `tv_model` (eg `GSM LG TV SSCR2, serial 123`, or blank), `tvs` (the TVs before this one, a line each), `health` (lines), `screenshot` (time taken, or null). `?brief=1`: `health` empty, in a fraction of the time |
| `GET /api/settings` | | `version` and `keys`: `key`, `type` (`text`, `url`, `time`, `number`, `choice` with `choices`, `secret` with `set`), `label`, `hint`, `value`, `default` |
| `POST /api/settings` | `{"KEY": "value", ...}`, every value a string (`"5"`, not `5`) | `ok` and `message`, or `400` with `error` and the `key` it is about |
| `POST /api/action` | `{"action": "reload"}`: `reload`, `identify`, `screenshot`, `on`, `off`, `input` (CEC: Show This Unit) or `reboot` | `ok` and the command's `message`; `500` with `"ok": false` and its `message` when the command fails; `400` with `error` for another action |
| `POST /api/key` | `{"key": "volume-up"}`: a key of the TV's remote by infrared, one of `volume-up`, `volume-down`, `mute`, `input`, `home`, `menu`, `up`, `down`, `left`, `right`, `ok`, `back` | `ok` and `message`, or `400` with `error` |
| `POST /api/override` | `{"override": "on", "for": "4h"}`; `"until": "07:00"` instead of `for`; neither: until the next TV On or TV Off; `{"override": "clear"}` | `ok` and `message`, or `400` with `error` |
| `POST /api/overlay` | `{"overlay": "on"}` or `off`: the read-only root from the next boot | `ok` and `message`, or `400` with `error` |
| `GET /api/screenshot` | | The last screenshot (JPEG), or `404` |
| `POST /api/screenshot` | | Takes one, then answers as GET; `500` with `error` when taking it fails |
| `GET /api/logs?part=kiosk` | | `{"kiosk": "..."}`; `part` is `kiosk`, `power`, `net`, `tunnel`, `console`, `update` or `recovery`; without it, all of them |
| `GET /api/report` | | `tvlink report` as `text/plain`; `{"error": "..."}` (500) when it fails |
| `GET /api/wifi` | | `networks`: `ssid`, `signal` (%), `security`, `active` (the one the unit is on); `saved`: the networks set outside tvlink that the unit joins by itself (eg in Imager); `connected`: the connections now, as in `network` above. A unit before them sends none of these |
| `POST /api/update` | `{"url": "https://github.com/seslhq/tvlink/archive/COMMIT.tar.gz", "sha256": "..."}`; `url` may be the commit alone; with a session, also `"password"` | `ok` and `message` (the install started); `400` with `"ok": false` and its `message` (eg a bad checksum, not a commit, an install already running); `403` with a session and no or a wrong password |
| `GET /api/update` | | Where `main` is on GitHub: `main` (commit), `date` (the unit's local time, to the minute), `subject`, `installed` (the unit's commit), `current` and `behind` (commits on main it lacks, or null); or `error` |
| `POST /api/update` | `{"main": "COMMIT"}`: the commit `GET /api/update` found; with a session, also `"password"` | As above; `400` if `main` has moved on since |
| `POST /api/reset` | `{}`, or `{"console": true}` for the console's password and API tokens too; with a session, `"password"` as well | `ok` and `message` (a factory reset, as `tvlink factory-reset`; Wi-Fi, NTP and the tunnel kept) |
| `POST /api/rollback` | `{}`; with a session, `{"password": "..."}` | `ok` and `message` (the rollback started), or `400` (eg none kept) |
| `POST /api/updates` | `{"updates": "pause"}` or `resume`; `{"updates": "hold", "package": "chromium"}` or `unhold` | `ok` and `message`, or `400` with `error` |
| `GET /api/tokens` | | `tokens`: `name`, `created` |
| `POST /api/tokens` | `{"name": "fleet"}`; with a session, also `"password"` | `name` and `token`, shown only this once; `400` with `error` while the read-only root is on (the token would be gone at the next reboot); `403` with a session and no or a wrong password |
| `DELETE /api/tokens/NAME` | | `{"ok": true}`, and `warning` while the read-only root is on (the token works again after the next reboot), or `404` |

```bash
curl -H "Authorization: Bearer $TOKEN" http://tv-lobby-01.local/api/status
curl -H "Authorization: Bearer $TOKEN" -d '{"OVERLAY_CORNER": "top-left"}' http://tv-lobby-01.local/api/settings
curl -H "Authorization: Bearer $TOKEN" -d '{"action": "reload"}' http://tv-lobby-01.local/api/action
```
