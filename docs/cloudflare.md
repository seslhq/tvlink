# Cloudflare Tunnel and Access

A unit's console is plain HTTP on the site network. To reach it from anywhere, give each unit a Cloudflare Tunnel:
the unit dials out to Cloudflare (no open ports, no public IP, works behind any NAT), Cloudflare serves it over HTTPS
on a hostname of yours, and Cloudflare Access decides who gets as far as the console's own login. A free Cloudflare
account and a domain on Cloudflare are enough.

```
browser or fleet ── HTTPS ── Cloudflare, Access ── tunnel ── cloudflared on the unit ── localhost:80
```

The examples use `example.com` and a unit called `tv-lobby-01`.

## One tunnel per unit

In the Cloudflare dashboard, under Zero Trust, Networks, Tunnels:

1. Create a tunnel of type Cloudflared, named after the unit (`tv-lobby-01`).
2. Of the install commands it shows, copy only the token: the long string starting `eyJ`. Don't run the commands;
   tvlink installs and runs cloudflared itself.
3. Add a public hostname (a published application route): subdomain `tv-lobby-01`, domain `example.com`, service
   `HTTP` and `localhost:80`; under Additional application settings, Access, Protect with Access (below).

Use a first-level hostname, `tv-lobby-01.example.com`, not `tv-lobby-01.tv.example.com`: Cloudflare's free
certificate covers one level of subdomain only.

One tunnel per unit, not one shared tunnel: each unit then has its own token, revoked on its own if the unit or its
card is lost, and the dashboard shows each unit's connection.

## Set the token on the unit

In the unit's console, Settings, paste the token into Tunnel Token and Save; or on the unit:

```bash
read -rs t && printf 'TUNNEL_TOKEN=%s\n' "$t" | sudo tvlink set --stdin # paste, then Enter
```

The token goes on stdin: kept out of the shell's history, sudo's log and other accounts' view of running commands.

The first time, tvlink installs cloudflared from Cloudflare's apt repository (`pkg.cloudflare.com`, signed by its key),
which takes a minute; after that it updates with the unit's other updates. It then runs `tvlink-tunnel.service`.
tvlink keeps Cloudflare's key only if its fingerprint is the one tvlink ships, and pins the repository to the
cloudflared package alone. Key, source and pin are written again by every install.sh run and token change: if
Cloudflare rolls its key, update tvlink (a newer one knows the new key). Until then the token save fails on a unit
without cloudflared, and elsewhere install.sh and token changes only warn (`Cloudflare's apt source not refreshed`).
Within a few seconds the console's Status and `tvlink doctor` say `Tunnel: connected`, and
`https://tv-lobby-01.example.com` opens the console.

- The token is a key to the unit's console from the internet, so it is kept as a root-only file,
  `/etc/tvlink/tunnel-token`, never in `tvlink.conf` on the SD card's FAT partition (which any PC can read). Pages,
  the API and `tvlink show` only say `(set)`. A new card needs it set again. A `TUNNEL_TOKEN=` line put in
  tvlink.conf is ignored, and `tvlink doctor` and the console's Status say to delete it.
- cloudflared gets it from systemd as a credential only it can read, runs as a throwaway user, and never has it on its
  command line.
- Turn the tunnel off by clearing Tunnel Token (tick Clear and Save) or `sudo tvlink set TUNNEL_TOKEN=`: the service
  stops and stays off, and the file goes. cloudflared stays installed.
- `Tunnel: not connected` for more than a minute: `journalctl -u tvlink-tunnel -b`. A wrong or revoked token shows as
  `Register tunnel error`; the network needs outbound UDP 7844 (QUIC) or TCP 7844 (HTTP/2) to Cloudflare.
- A new token that does not connect within 2 min, where the old one was connected (mistyped, or revoked), is not
  kept: the old one goes back and the console says so. With no connected tunnel before, the new token stays.
- A tunnel that stays not connected: tvlink-watch restarts cloudflared after two checks 5 min apart, and the nightly
  reboot runs even while the page is down, as the fault may be the unit's.
- Cloudflare ends a request after 100 s. A change that takes longer (eg waiting on another, or cloudflared's first
  install) answers at 80 s that it is still applying, and a tunnel token or Wi-Fi change answers within 3 s, before
  the way in restarts; Logs (Console) then says how it ended. Don't send it again meanwhile.
- A unit or card lost: delete its tunnel (or refresh its token) in the dashboard, and revoke the unit's API tokens.
- Be told when a unit goes dark: in the Cloudflare dashboard, Notifications, add one for Tunnel Health Alert (a
  tunnel going down or degraded), by email or webhook. Each unit sends its own alerts too (heat, power, kiosk,
  tunnel, install) to `ALERT_URL` ([configuration](configuration.md)); this covers a unit that can't.

## Claim through the tunnel

A unit for a site you can't reach on its network is set up on a bench ([setup](setup.md#set-up-on-a-bench)), but its
console can be claimed from anywhere once the tunnel is up: put Access in front of its hostname first (below), set the
token over SSH, then open `https://HOST` and enter the code from `sudo tvlink console claim`. With Access, only people
it lets in see the claim page; never leave a unit with a tunnel unclaimed.

## Access in front of every unit

Without Access, anyone who finds the hostname gets the console's login page. With it, they never reach the unit
unless Cloudflare has already checked who they are. Under Zero Trust, Access, Applications:

1. Add a self-hosted application named eg `tvlink units` with the wildcard `*.example.com` as its hostname, so a new
   unit is behind Access from the moment its route exists, whether or not the rest of its setup was done (it fails
   closed). A wildcard covers every other host of the zone too (not the bare `example.com`), so give the units a
   domain of their own (a few dollars a year): no prefixes, nothing else behind the wildcard, the main domain left
   for mail and sites. Listing each unit's hostname instead works, but a unit whose hostname was left out is open
   to the internet, its console password the only lock.
2. Login methods: only the identity provider people use (eg Google, added under Integrations, Identity providers),
   with Instant Auth on, so the page goes straight to it.
3. An Allow policy for people, named for who it lets in: eg `Owner email only (owner@example.com)`, emails ending in
   `@example.com`, or an identity provider group. They log in to Access, then to the console with its own password.
4. If a fleet console manages the units: a Service Auth policy that includes its service token (below).

Then lock each unit's route to the application: in the tunnel, Routes, the route's `...` menu, Edit, Additional
application settings, Access: turn on Protect with Access and pick `tvlink units`. The tunnel then refuses any
request without that application's Access token, so even a hostname Access does not cover never reaches the unit.

The console trusts no header that Access or a proxy sets: every request still needs its session or an API token
([console](console.md#security)). It only notes whether Access's `Cf-Access-Jwt-Assertion` came with requests through
the tunnel: one without it, and for a day its Status marks the tunnel *Without Cloudflare Access* and the fleet's
Overview puts the unit up front, saying so. That catches a hostname left out of the application.

## A service token for the fleet console

The [fleet console](fleet.md) calls each unit's API from a server, where no one can log in to Access. Under Zero
Trust, Access, Service credentials (Service Auth), create a service token named eg `tvlink-fleet` and copy its client
ID and client secret (the secret is shown once). Add a Service Auth policy with it to the units' application, as
above, and enter both in the fleet console with each unit. The fleet console sends them as `CF-Access-Client-Id` and
`CF-Access-Client-Secret`, with the unit's own API token. Refresh extends a token's expiry and changes nothing in the
fleet; after Rotate (a new secret, the same client ID), enter the new secret once under Units, New Access client
secret, and every unit with that client ID gets it.

Leave Bot Fight Mode off for these hostnames (or skip it for them in a WAF rule): it can challenge the fleet console,
which is not a browser.

## The fleet console behind its own tunnel

The fleet console runs on a server of your own on `127.0.0.1:8080` ([fleet](fleet.md)). Give it a tunnel the same way:

1. A tunnel named eg `tvlink-fleet`, public hostname `tvlink.example.com`, service `HTTP` and `localhost:8080`.
2. On the server, install cloudflared from `pkg.cloudflare.com` (Cloudflare's instructions for Debian and Ubuntu) and
   run it as units do, from this repo's unit file:

   ```bash
   read -rs t && echo "$t" | sudo install -D -m 600 /dev/stdin /etc/tvlink/tunnel-token # paste the token, Enter
   sudo install -m 644 systemd/tvlink-tunnel.service /etc/systemd/system/
   sudo systemctl daemon-reload && sudo systemctl enable --now tvlink-tunnel
   ```

3. An Access application for `tvlink.example.com` with an Allow policy for the people who manage the fleet only.
