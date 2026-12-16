# Security model

What a tvlink unit protects, from whom, what stops each attacker and what is accepted. It sets what is in scope for
a report ([SECURITY.md](../SECURITY.md)): a way past a mitigation below is a vulnerability; an accepted risk is not,
unless you show a cheap way to close it. The reasons behind each choice are in [design](internal/design.md#decisions).

## Assets

| Asset | Where it lives | Who can read it |
| --- | --- | --- |
| Root on the unit | | Anyone with a console login or API token: `/api/update` runs a commit's install.sh as root |
| Wi-Fi passwords | `tvlink.conf` on the FAT boot partition; NetworkManager keyfiles in a root-only `/run` folder | Anyone with the card, every local account |
| Page link and its key | `tvlink.conf`; `/run/tvlink/status.js` (kiosk's, 0640) | Anyone with the card, every local account (the conf), the kiosk and the console |
| Alert URL (`ALERT_URL`) | `tvlink.conf`, as the Wi-Fi passwords | Anyone with the card, every local account; whoever has it can post to the alert channel |
| Heartbeat URL (`HEARTBEAT_URL`) | `tvlink.conf`, as the Wi-Fi passwords | Anyone with the card, every local account; whoever has it can ping the check, hiding a unit that is down |
| Tunnel token | `/etc/tvlink/tunnel-token`, root only; a systemd credential for cloudflared | Root |
| Console password hash, API token hashes | `/var/lib/tvlink-console` (0700): PBKDF2-SHA256, 600,000 rounds; SHA-256 | The console user |
| Claim code | `/run/tvlink-console/claim` and `status.js` (0640, kiosk's group); on the TV | Anyone who sees the TV, for an hour after the console starts |
| Setup hotspot password | `/run/tvlink-hotspot/state` (root's, 0640, kiosk's group); on the TV | Anyone who sees the TV while it is up |
| The screen and the TV's power | Chromium as `kiosk`; CEC, IR, the HDMI signal | Whoever controls the page, the console or root |
| Fleet server | `units.json` in `/var/lib/tvlink-fleet`: every unit's API token (made on the unit with its console password, which is used once and never kept), the Access service token | The fleet's own user |

## Trust boundaries

1. The network (LAN or setup hotspot) to the console on port 80, plain HTTP.
2. The internet to Cloudflare (Access, optional) to cloudflared to the console on loopback.
3. A board web page (any origin) to Chromium's renderer, running as `kiosk`.
4. Local content (SD card, USB stick, `CONTENT_URL`) to the splash: images and videos at `file://`, an `index.html`
   from the agent's server on `http://127.0.0.1`.
5. The kiosk user to root: request files in `/run/tvlink`, and files root reads as the kiosk (`runuser`).
6. The console user to root: the sudoers list, then `tvlink` rerun outside the console's sandbox.
7. GitHub to `get.sh` and `tvlink update`, which run install.sh as root.
8. The fleet server to each unit's API (Bearer token, Access service token).
9. Physical: the SD card, USB ports, HDMI and CEC, and line of sight to the TV.

## Attackers

**On the network (LAN or setup hotspot).** Stopped by: claim mode until a password is set, with a code shown on the TV
that works for an hour from the console's start; passwords as NIST SP 800-63B-4 asks (15 characters at least, no common
ones), stored as PBKDF2 hashes; a login limit per address (per /64 for IPv6) that others' guesses can't turn against a
browser that has logged in before; CSRF tokens and an `Origin` check on every change; `HttpOnly`, `SameSite=Strict`
cookies; a strict CSP (the console's own script and styles only) and `nosniff`; `Host` checked against the unit's names
and addresses (DNS rebinding gets `421`); connection and request-time limits; a sudo list with secrets on stdin and no
shell; `Cf-Connecting-IP` believed only from cloudflared's own user. Left: the console is plain HTTP, so someone
listening while you log in takes the password and with it root (the login and claim pages say so; use the tunnel, or
`TVLINK_CONSOLE_ADDR=127.0.0.1`); a unit left unclaimed can be claimed by anyone who sees its TV in the first hour after
a console start.

**Whoever controls the board page.** Stopped by: Chromium's sandbox; DevTools on a pipe, not a port; the badge and
identify in a JavaScript world of their own with a closed shadow root, so the page can't read the hotspot password or
claim code; a managed policy blocking DevTools, browser pages, downloads and file dialogs; a web page can't load
`file://`; the kiosk's home root-owned and in RAM, no polkit rights, no cron, no new privileges. Left: a renderer
escape runs as `kiosk`, which reads `status.js` (page key, claim code, hotspot password), the screenshots and
`tvlink.conf` (Wi-Fi passwords); a page can force recoveries (the splash, at most once a minute, then longer waits).

**Whoever supplies local content** (a USB stick with `USB_CONTENT=1`, the `CONTENT_URL` host or its manifest).
Stopped by: sticks mounted read-only, `nosuid,nodev,noexec`, only with a `tvlink` folder; sync over https only,
redirects included, each file checked against its size and SHA-256 and swapped in whole, by a service without
capabilities; an `index.html` served from `http://127.0.0.1`, never `file://`, so it can't load `status.js` or any
other file outside the content folders. That server answers only `Host: 127.0.0.1:<port>` (else 421), so a board
page can't read the content by DNS rebinding. Left: they choose what the screen shows while local content plays.

**Physical access.** Not stopped, by design: there is no disk encryption, so the card gives root, the Wi-Fi
passwords and the tunnel token (revoke the tunnel: [Cloudflare](cloudflare.md)); a USB stick replaces local content
when `USB_CONTENT=1`. A keyboard reaches only the kiosk, boxed in by cage and the policy.

**On the network path (MITM).** Stopped by: `CONTENT_URL` and `get.sh` https only, redirects included;
`tvlink update` takes only a commit through this repo's GitHub archive URL and checks its SHA-256; cloudflared from
Cloudflare's apt repo with its key pinned to a fingerprint, pinned to that one package. Left: an `http://` page link
can be changed or read on the way (`tvlink set` and `tvlink doctor` warn); so can an `http://` alert URL and what it
posts (use https); the console is plain HTTP on the LAN;
a fleet reaching an `http://` unit sends its token in clear, and its console password once when added (only with
Plain HTTP ticked).

**A compromised fleet server.** Holds unscoped, non-expiring API tokens that can call `/api/update`: root on every
unit it manages. The fleet side is hardened (no redirects followed, every answer typed and escaped, loopback only,
sandboxed), but the server must be guarded like the units ([fleet](fleet.md#security)).

**A compromised GitHub repository or maintainer account.** Nothing signs the code: `get.sh` installs `main` by
default and the SHA-256 for `tvlink update` comes from the same place, so it proves every unit got the same bytes,
not who made them. GitHub also serves a fork's commits through the repo's archive URL. Units never pull tvlink code by
themselves, so only new installs and updates someone runs are exposed. CI pins its actions and image and runs with
read-only permissions.

**Other local accounts** (eg one made for SSH). Stopped by: `status.js`, the claim code, the hotspot state and the
screenshots readable only by the kiosk and its group (the console); a root-only shared lock; the tunnel token
root-only; secrets never on a command line (the alert URL reaches curl on stdin, not as an argument). Left:
`tvlink.conf` on the FAT partition, Wi-Fi passwords, the alert URL and the page key included.

## Accepted risks

- Console access is root on the unit, and a fleet's tokens are root on every unit it manages.
- Physical access to the card is root.
- HTTPS from GitHub is the root of trust for installs and updates; there are no signed releases.
- The console is plain HTTP on the LAN and the setup hotspot; HTTPS is the tunnel's job.
- A unit's hostname left out of the Access application is flagged (Status, and the fleet's Overview), not prevented.
- Wi-Fi passwords, the alert URL and the page link sit in `tvlink.conf`, readable by anyone with the card and every
  local account. The alert URL is set on stdin, never on a command line, and never shown back (`tvlink show`, the
  console and `tvlink doctor` say only whether it is set, or its host); a leaked one lets someone post to the alert
  channel, not reach the unit: make a new webhook and set it.
- Anyone who sees the TV can claim an unclaimed unit in the first hour after a console start, and join the setup
  hotspot while it is up.
- Fixes reach a unit only when someone updates it ([SECURITY.md](../SECURITY.md#for-operators)).
- OS packages (Debian security, the whole Raspberry Pi repo, cloudflared) install unattended from their signed repos. A
  unit with `UPDATE_DAY` installs whatever is newest that night: canaries give early warning but do not pin the versions
  the rest get. A bad package is stopped only by hand, held on every unit (the Update page, or `sudo tvlink hold
  <package>`) or with updates paused ([operations](operations.md#updates)); under the read-only root either lasts only
  until the next reboot, so turn it off and reboot before holding.
