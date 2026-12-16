# Fleet console

Every unit runs its own console, and that is all a unit needs. For many units, the fleet console puts them in one
place: the same console code in fleet mode (`tvlink-console --fleet`), on any Linux box, no Pi needed. It holds a
list of units and reaches each through its console's API, with an API token it makes on the unit from the unit's
console password (or one made there) and, behind Cloudflare Access, a service token.

![The fleet overview: each unit's screen, badge, TV state, last seen and version](images/fleet-overview.png)

## Pages

| Page | Shows or does |
| --- | --- |
| Overview | How many units are in each state (eg `3 units: 2 Live, 1 Unreachable`), then every unit, Unreachable and warnings first (and a unit reached through its tunnel without Cloudflare Access, saying so): its last screenshot, its badge as on its TV (Live, Cached, Offline, Board Not Found, Clock Not Set, or what the splash shows; also with `OVERLAY_CORNER=off`), TV state, Pi heat (eg `52.1 °C, fan 3200 rpm`, amber when hot, red when throttling), what it shows (the board's host or its local content), when the fleet console last heard from it, its hour meters (Run and TV On Hours) and its version; Unreachable, with what it said last, when it does not answer |
| Units | The units, their addresses and when each last answered; New Unit adds one, Edit changes one, Remove forgets one; New Access client secret sets a rotated secret for every unit with its client ID |
| A unit's pages | Click a unit: its Status, Settings, Actions, Logs, Network and Update pages, the same pages as on the unit, served by the fleet console through the unit's API |

The overview asks every unit at once and waits at most 4 s: a unit that is down shows as Unreachable without slowing
the page, and a slow answer shows on the next look. Wall View (`/?wall=1`) loads it again every minute, to keep it
open on a screen (the login still ends after 12 h). API tokens of a unit are managed on the unit itself.

## Install

On Debian or Ubuntu (any systemd Linux with Python 3.9 or later):

```bash
git clone https://github.com/seslhq/tvlink && cd tvlink
sudo install -m 755 bin/tvlink-console /usr/local/bin/
sudo install -m 644 systemd/tvlink-fleet.service /etc/systemd/system/
sudo systemctl daemon-reload && sudo systemctl enable --now tvlink-fleet
sudo cat /run/tvlink-fleet/claim # the claim code
```

`tvlink-fleet.service` runs it as a throwaway system user (systemd's `DynamicUser`) in a sandbox, listening on
`127.0.0.1:8080` only: put a tunnel with HTTPS and Access in front of it
([Cloudflare](cloudflare.md#the-fleet-console-behind-its-own-tunnel)).
Before the tunnel is up, reach it over SSH: `ssh -L 8080:localhost:8080 <server>`, then `http://localhost:8080`.
To listen elsewhere, add a drop-in (`sudo systemctl edit tvlink-fleet`) with eg
`Environment=TVLINK_CONSOLE_PORT=8090` or `Environment=TVLINK_CONSOLE_ADDR=::` (all addresses: only on a trusted
network, as it is plain HTTP).

Update: copy the new `bin/tvlink-console` over the old one and `sudo systemctl restart tvlink-fleet`.

## Claim it and add units

1. Open it, enter the claim code and choose its password (as a unit's: [console](console.md)). The code works for an
   hour after the fleet console starts; for a new one, `sudo systemctl restart tvlink-fleet`. Forgotten later:
   `sudo rm /var/lib/tvlink-fleet/password`, `sudo systemctl restart tvlink-fleet`, and claim it again.
2. In the fleet console, Units, New Unit: a name (eg `tv-lobby-01`), the unit's address (its tunnel's hostname, eg
   `https://tv-lobby-01.example.com`, or `http://tv-lobby-01.local` on the same network, with Plain HTTP ticked), the
   unit's console password, and, behind Access, the service token's client ID and secret
   ([Cloudflare](cloudflare.md#a-service-token-for-the-fleet-console)).
   The fleet console logs in to the unit with the password, as a browser would, makes its own API token there (named
   `fleet` and its server's hostname, eg `fleet fleet-01`, listed as used by that fleet on the unit's API Tokens page,
   at the foot of Settings), logs out and forgets the password. For a unit whose password you can't give, Use an API
   token instead takes a token made on that page.
   To change one, Edit it: left blank, its API token and Access secret stay, except that a new scheme, host or port
   needs the password (or a token) again, as a token is for its own unit. Given the password, the fleet makes its token
   again, replacing the old one. A unit with its read-only root on refuses, before its old token goes, as a token made
   then would be gone at its next reboot: turn the read-only root off, reboot, add it, then turn it back on.

Each unit's error says what to check: no answer, a login page from Access (the service token), a unit not claimed
yet, a refused console password (the unit's own message, eg Wrong password or Too many tries), a refused API
token, or a name the unit does not answer to (an address by another name in the site's DNS: use its IP or
`NAME.local`, or add the name to the unit's `TVLINK_CONSOLE_HOSTS`, as in [the unit console](console.md#security)).

## Security

- The fleet console holds every unit's API token, which can do anything on its unit: treat the server and its
  `/var/lib/tvlink-fleet` (only the service's user and root can read it) as you would those units. Put Access in front
  of it for the people who manage the fleet only; its own password is the second check.
- Tokens and secrets are never shown again once entered, and never leave the fleet console except to their unit. It
  never follows a redirect, so a unit's tokens can't be sent on elsewhere. A unit's console password is used once,
  when the unit is added, and never stored or logged.
- Removing a unit does not revoke its token on the unit: revoke it there (API Tokens), or Edit it with the password
  to replace it.
- Login, sessions, CSRF tokens, the login limit, the names it answers to and the connection limits work as in the
  [unit console](console.md#security). It counts visitors by `Cf-Connecting-IP` only on connections from the
  `tvlink-tunnel` service's user (systemd's dynamic user, found without nss-systemd), as set up
  [above](cloudflare.md#the-fleet-console-behind-its-own-tunnel); an SSH
  forward or a local account counts as itself. Behind a cloudflared run some other way, add the fleet's hostname with
  a drop-in: `Environment=TVLINK_CONSOLE_HOSTS=tvlink.example.com`.
- Plain HTTP units (`http://`) send their API token, and the console password when added, unencrypted: the Units
  page takes one only with Plain HTTP ticked. Use them on a trusted network only.
- Each unit's token can do anything on its unit, including updates and making more tokens; revoking it does not
  revoke tokens made with it (`sudo tvlink console reset --tokens` on the unit revokes them all).

## Example deployment

SES LHQ runs its fleet console at `tvlink.seslhq.com`, behind its own Cloudflare Tunnel and Access, with each unit
at its own first-level hostname such as `tv-lobby-01.seslhq.com`, reached with a service token and the unit's API
token. Nothing in tvlink depends on it: any domain on Cloudflare works the same way.

## Limits

- What the fleet console last heard from each unit, and the screenshots, are kept in memory: after a restart, a unit
  that is down shows no last seen until it answers again.
- Thumbnails are the units' full screenshots, fetched once per new screenshot.
- The fleet console sends no alerts: the overview shows the state when you look. Each unit sends its own: set
  `ALERT_URL` on every unit (the same webhook for all, or one per site), from its Settings page here, for heat,
  undervoltage, a kiosk crashing in a loop, the board off screen, a tunnel down or a failed install
  ([alerts](operations.md#alerts)). A unit that is off or offline can't send one: `HEARTBEAT_URL` or Cloudflare's
  tunnel health notifications cover that ([Cloudflare](cloudflare.md)), so turn on both.
