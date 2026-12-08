# 07. Setup hotspot, fleet console and tunnel

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

- tvlink-hotspot: when it opens, open vs WPA network, how long it stays up, which services are reachable on it
  (is the console unauthenticated?), how it closes, captive portal behaviour.
- tvlink-agent and tvlink-fleet.service: auth between agent and fleet server, transport security, what the fleet
  can command a unit to do, replay, data the agent sends.
- tvlink-tunnel.service and docs/cloudflare.md: token storage, Access assumptions (is the console safe if Access is
  misconfigured), loopback-only binding.

## Summary

| Severity | Count |
|----------|-------|
| High     | 0     |
| Medium   | 0     |
| Low      | 4     |
| Info     | 3     |

Key takeaways:

1. No authentication bypass found. The console trusts no Access header, so a misconfigured Access exposes only a
   password-protected login (min 10 chars, global cap of 20 failures per 5 min).
2. The global rate-limit bucket lets any unauthenticated client lock the web login and claim out indefinitely
   (07-01), and fleet-mode clients on loopback can pick their own rate-limit key (07-04).
3. The setup hotspot puts its WPA2 PSK on a public screen while the console is plain HTTP on it, so a bystander can
   capture the reusable console password (07-02); a joined station can also hold the unit offline (07-03).

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 07-01 | Low  | Anyone who can reach the console can lock every user out of login and claim | tvlink-console:198-217, 1046-1050, 1078-1083 |
| 07-02 | Low  | Hotspot PSK shown publicly and console is plain HTTP on it (evil twin or sniffing) | tvlink-hotspot:85-111, splash.html:186-188 |
| 07-03 | Low  | A joined station keeps the hotspot up forever; Wi-Fi never retried; PSK reused | tvlink-hotspot:76-82, 131-157 |
| 07-04 | Low  | Fleet console trusts Cf-Connecting-IP from every client (loopback-only listener) | tvlink-console:926-935, 48 |
| 07-05 | Info | Unclaimed unit: public claim code plus console on every interface gives bystanders root | tvlink-console:48, 691-718 |
| 07-06 | Info | Unit console not loopback-only; Access protects only the tunnel path | tvlink-console:47-48, docs/cloudflare.md |
| 07-07 | Info | Fleet trust model: pull-only bearer tokens that each equal root, http units allowed | tvlink-console:441-545 |

## 07-01. Anyone who can reach the console can lock every user out of login and claim indefinitely (Low)

**Location:** tvlink-console:198-217, tvlink-console:1046-1050, tvlink-console:1078-1083

**Evidence:** `Limiter.blocked()` returns True for any client once the shared `"*"` bucket holds 4*TRIES (20)
failures in WINDOW (300 s):
`return len(self._recent(ip, now)) >= self.tries or len(self._recent("*", now)) >= 4 * self.tries`.
`login_page` refuses while blocked before `check_password` runs, so the correct password is refused too;
`claim_page` does the same. Every failure counts against `"*"`. The built-in test (lines 1513-1515) asserts a fresh
IP is blocked after failures from other IPs. A CSRF token only needs an anonymous GET /login.

**Impact:** An attacker on the site LAN, the hotspot, or the internet via a tunnel with missing or misconfigured
Access can send 20 wrong passwords per 5 minutes (about 4/min) and keep the web login and claim closed to the
legitimate admin. API tokens and `sudo tvlink` on the device still work.

**Recommendation:** Do not hard-block correct credentials on the global count. Past the global cap, delay or
serialise attempts instead of refusing; or apply the global cap only to IPs with recent failures; or check the
password and let a correct one through even while blocked, with a constant-time delay on failures.

**Verification:** 2/2 upheld (lowered from medium). Code confirmed; global cap is a deliberate anti-brute-force
trade-off, needs constant upkeep, only affects web login and claim.

## 07-02. Setup hotspot PSK is shown publicly and the console is plain HTTP on it (Low)

**Location:** tvlink-hotspot:95-111, tvlink-hotspot:85-92, tvlink-agent:451-453, splash.html:186-188,
tvlink-console:1159-1165

**Evidence:** The hotspot is WPA2-PSK only (`wifi-sec.key-mgmt wpa-psk`, `proto rsn`). `save()` writes SSID, PSK and
`http://10.42.0.1` to a 0644 state file; the splash prints them, and the agent forces the badge on even with
OVERLAY_CORNER=off: `"corner": "bottom-right" if setup and corner == "off" else corner`. The console on 10.42.0.1 is
plain HTTP and the cookie lacks Secure because `https()` is false.

**Impact:** Anyone who can see the TV while the unit is offline learns the PSK and can run an evil-twin AP with a fake
login, or decrypt captured handshakes, to obtain the console password an admin types. That password works on the LAN
and tunnel, and Update (`tvlink update URL SHA256`) runs arbitrary code as root.

**Recommendation:** Do not accept the reusable console password over the hotspot; require a one-time on-screen code
granting a session limited to the Wi-Fi page and only valid on the hotspot interface. Use WPA3-SAE (or transition
mode). Consider showing the PSK only on the splash, not over a live or cached board page.

**Verification:** 2/2 upheld (lowered from medium). Real, but HOTSPOT=0 by default, plain HTTP on LAN is documented,
and it needs presence plus an admin password login during the offline window.

## 07-03. A station staying joined keeps the hotspot up forever and the unit never retries its Wi-Fi (Low)

**Location:** tvlink-hotspot:76-82, tvlink-hotspot:131-157

**Evidence:** `decide()`: `return "retry" if up_s >= RETRY and not joined else None`, with `joined` from
`iw dev DEV station dump`. The test pins it: `decide(True, False, 900, RETRY * 3, True, 300) is None`. The PSK is
reset only when online and reused on restart after a failed retry (`psk = psk or password()`).

**Impact:** Any associated device (a remembered staff phone, or a bystander who read the PSK) keeps the single radio in
AP mode, so a Wi-Fi-only unit stays offline even after site Wi-Fi returns. Remembered devices rejoin after every
retry window because the PSK does not change.

**Recommendation:** Bound the hold (retry known networks at least every 30-60 min even with stations joined), or
defer only while there is recent authenticated console activity. Generate a new PSK on each restart after a failed
retry (the `password()` docstring already claims this).

**Verification:** 1/1 upheld. Intended per docstring, but the effect is real; Ethernet, `tvlink set` or a service
restart still recover it.

## 07-04. Fleet console trusts Cf-Connecting-IP from every client, since it only listens on loopback (Low)

**Location:** tvlink-console:926-935, tvlink-console:48, tvlink-fleet.service:1-2

**Evidence:** `client_ip()`: if the peer is loopback, return the parsed `Cf-Connecting-IP` header. In fleet mode
`ADDR = "127.0.0.1"`, so cloudflared, any local user and the documented `ssh -L 8080:localhost:8080` path are all
loopback and choose their own rate-limit key.

**Impact:** Non-Cloudflare clients can rotate the header to skip the 5-per-IP limit and fill the global cap faster
(triggering 07-01). The docs claim "no one on the network can pick their own", which is false for fleet local and
SSH-forwarded clients.

**Recommendation:** Trust Cf-Connecting-IP only from a known cloudflared path (dedicated listener, Unix socket, or a
shared header secret); otherwise use the peer address.

**Verification:** 1/1 upheld. Code confirmed; the attacker already needs shell or SSH on the fleet server and the
global cap still bounds guessing.

## 07-05. Unclaimed unit: claim code shown publicly and console on every interface (Info)

**Location:** tvlink-console:48, tvlink-console:691-718, tvlink:208-219, splash.html:98-101, tvlink:818-836

**Evidence:** Unit console binds `::` port 80. While unclaimed the splash shows `Console: http://NAME.local Code:
<claim>` whenever the board is not live. `claim()` checks only the code; the resulting session can mint API tokens or
use Update, and `tvlink update` runs any https tarball's install.sh as root with a caller-chosen SHA-256.

**Impact:** A unit deployed (BOARD_URL set) but never claimed stays in claim mode. Whenever its board is down (and
with HOTSPOT=1 the PSK is also on screen), anyone in the room can claim it and run code as root.

**Recommendation:** Time-limit claim mode (N minutes after boot or install, or after `sudo tvlink console claim` or a
physical action), stop showing the code once deployed, or refuse claims over the hotspot interface.

**Verification:** 1/1 upheld (lowered from low). Documented trust model (docs/design.md:170-174, docs/console.md);
risk exists only when an operator skips the claim step.

## 07-06. Unit console is not loopback-only: Access protects only the tunnel path (Info)

**Location:** tvlink-console:47-48, tvlink-console.service:1-6, tvlink-tunnel.service:13, docs/cloudflare.md:3-10,
docs/cloudflare.md:65-67

**Evidence:** The unit console listens on `::` port 80 and cloudflared forwards to localhost:80, the same socket. No
Host header validation. Auth is always a session cookie or bearer token; proxy headers only affect the Secure flag
and the rate-limit key.

**Impact:** With Access missing or misconfigured, internet visitors get the same login: min 10-char password, global
limit of 20 guesses per 5 min (about 5,760/day), plus the 07-01 lockout. No Access header is trusted, so no auth
bypass. No supported setting keeps the unit console on loopback; only a TVLINK_CONSOLE_ADDR drop-in.

**Recommendation:** Document a hardened mode (e.g. CONSOLE_LISTEN=loopback, hotspot interface only while up).
Consider validating Host against hostname, .local name, IP and 10.42.0.1 to blunt DNS rebinding.

**Verification:** 1/1 upheld. Every claim matches the code; observational, no bypass.

## 07-07. Fleet trust model: pull-only bearer tokens that each equal root, with plain-HTTP units allowed (Info)

**Location:** tvlink-console:441-462, tvlink-console:519-545, tvlink-console:1428-1438, tvlink:818-836

**Evidence:** There is no separate fleet agent; tvlink-agent is the kiosk browser agent with no network port. The
fleet console polls each unit's /api with `Authorization: Bearer <unit token>` (optional CF-Access-Client-Id/Secret),
NoRedirect, default TLS verification. `unit_from_form` accepts `http` URLs. Any unit token can call /api/update,
change TUNNEL_TOKEN and Wi-Fi settings, and mint tokens via `POST /api/tokens`.

**Impact:** No nonce or signature: security rests on TLS and token secrecy. Over http:// the token is sent in clear
and can be replayed (documented). A compromised fleet server or leaked token is root on every unit and can mint
tokens that survive revoking the leaked one.

**Recommendation:** Refuse http:// unit URLs unless explicitly confirmed. Consider scoped tokens (a fleet token that
cannot mint tokens or run updates by default) and note that revoking a token does not remove tokens it created.

**Verification:** 1/1 upheld. Accurate record of the trust model rather than a bug.

## Rejected during verification

None.

## Coverage

- Read in full: tvlink-hotspot, tvlink-agent, tvlink-console (claim, login, limiter, sessions, API, fleet Remote,
  unit_from_form, routing, server bind).
- Units: tvlink-hotspot.service, tvlink-fleet.service, tvlink-tunnel.service, tvlink-console.service,
  tvlink-console.sudoers.
- Docs: cloudflare.md, fleet.md, console.md, setup-hotspot section of configuration.md.
- tvlink CLI: put_status, tunnel_state, cloudflared_install, tunnel_set, TUNNEL_TOKEN validation, update, logs,
  console claim/reset. splash.html claim and hotspot rendering.
- Ran built-in tests (`tvlink-hotspot test`, `tvlink-agent test`, `tvlink-console test`): all ok. The global lockout
  is asserted by tvlink-console:1513-1515.
- Scope note: tvlink-agent is the kiosk/Chromium agent, not a fleet agent; fleet traffic is the fleet console pulling
  each unit's /api. No tvlink-fleet file exists besides the service unit.
- Not checked: real hardware behaviour (NetworkManager shared mode, dnsmasq, phone captive-portal detection),
  Cloudflare Access configuration, and other services (e.g. SSH) reachable from the hotspot subnet; install.sh sets
  up no firewall.
