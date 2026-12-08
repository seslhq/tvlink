# 02. Console web UI and JSON API security

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

tvlink-console HTTP server: bind address/port, authn on every route (all routes enumerated), claim code generation
entropy/lifetime/brute-force limits, session tokens/cookies (flags, rotation, expiry), CSRF on state-changing routes,
Host/Origin checks, DNS rebinding, secret exposure in settings GET responses/logs/HTML, XSS in rendered pages (unit
name, SSID, logs), request size limits, path traversal in static/screenshot/log endpoints, timing-safe comparisons,
behaviour behind Cloudflare tunnel vs LAN.

## Summary

| Severity | Count |
|----------|-------|
| Critical | 0 |
| High | 0 |
| Medium | 0 |
| Low | 4 |
| Info | 1 |

Key takeaways:

1. Authentication, CSRF, session handling, escaping and file access are sound; no auth bypass or XSS was found.
2. The global login failure cap (20 per 5 minutes) lets any unauthenticated client lock the owner out of the browser
   console and block claiming; DNS rebinding (no Host/Origin checks) extends this to web pages and the kiosk browser.
3. Any console credential is root (via `/api/update`), and on the LAN it travels over plain HTTP; this sets the
   impact ceiling for every other console finding.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 02-01 | Low | Any client can lock the owner out of login and claim by spending the global failure cap | tvlink-console:53, 177-183, 208-217, 1046-1050, 1078-1085 |
| 02-02 | Low | No Host or Origin validation, so DNS rebinding reaches the console | tvlink-console:48, 926-935, 973-995 |
| 02-03 | Low | Non-ASCII CSRF token makes compare_digest raise TypeError (dropped connection, traceback) | tvlink-console:991-997, 1043, 1075, 1383 |
| 02-04 | Low | Unbounded thread-per-connection server (slowloris) and limiter map that never shrinks | tvlink-console:204-206, 862, 1446-1462 |
| 02-05 | Info | Any console credential means root; on the LAN password and cookie go over plain HTTP | tvlink-console:47-48, 413-415, 937-939; tvlink:818-834; tvlink-console.sudoers |

## 02-01 (Low): Any client can lock the owner out of login and claim by spending the global failure cap

**Location:** tvlink-console:53, 177-183, 208-217, 1046-1050, 1078-1085

**Evidence:** `TRIES, WINDOW = 5, 300`. `Limiter.blocked()` returns
`len(self._recent(ip, now)) >= self.tries or len(self._recent("*", now)) >= 4 * self.tries`. `login_page` checks
`self.limiter.blocked(ip)` before `check_password`, so after 20 failures from anyone in 5 minutes every login is
refused with "Too many tries", including a correct one. `claim_page` uses the same limiter. A guess only needs an
anonymous CSRF token, which `GET /login` gives anyone. A live harness (module loaded with a temp STATE, served on
loopback) sent 20 wrong logins with 20 different Cf-Connecting-IP values; the correct password from a 21st address
then got 401 "Too many tries". Separately, `Sessions.new()` evicts the oldest anonymous sessions past MAX_ANON=500,
so 500 `GET /login` requests invalidate another user's open login form ("The form expired").

**Impact:** Anyone on the LAN or setup hotspot, or on the internet via the tunnel hostname when Cloudflare Access is
not in front, can keep the owner out of the web console indefinitely with about 4 requests a minute, and can block a
legitimate claim before setup. API tokens and the CLI keep working. The docs mention the global cap but not that it
gives unauthenticated clients a lockout.

**Recommendation:** Do not let the global bucket block attempts that would succeed: (a) make the global cap add delay
(for example a growing sleep under LOGIN_LOCK) instead of refusing; (b) keep per-IP blocking and use a much higher
global threshold or a short per-request delay; or (c) when blocked, still check the password and accept a correct
one, relying on per-IP blocking against guessing. Exempt anonymous sessions with a pending form from eviction, or
use a signed (stateless) login CSRF token.

**Verification:** 2/2 upheld (lowered from medium): real and reproducible, but a documented anti-brute-force
trade-off with availability-only impact on browser login.

## 02-02 (Low): No Host or Origin validation, so DNS rebinding reaches the console

**Location:** tvlink-console:48, 926-935, 973-995

**Evidence:** `route()` never reads Host and does no Origin check; a request with `Host: attacker.example` got 200 on
`/login` in the harness. The unit listens on `::` port 80. `client_ip()` trusts `Cf-Connecting-IP` from any loopback
peer, and after rebinding a same-origin fetch can set that header (not a forbidden header name).

**Impact:** A web page visited by a LAN user, or a hostile board page in the unit's own Chromium (rebinding to
127.0.0.1), becomes same-origin with the console. It can read the anonymous CSRF token, post login and claim guesses,
trigger the 02-01 lockout, and from loopback rotate Cf-Connecting-IP to bypass the per-IP limit. It cannot use the
victim's session (cookie bound to the real host, SameSite=Strict; API needs a token), so the effect is limited to the
unauthenticated surface: guessing at the global cap and lockout.

**Recommendation:** Reject requests whose Host is not on an allowlist (unit hostname, hostname.local, unit IPs,
10.42.0.1, localhost, configured tunnel hostname; or any IP literal plus configured names). On POST, require
Origin/Referer, when present, to match Host. Trust Cf-Connecting-IP only with a cloudflared-specific signal, or point
cloudflared at a dedicated loopback port.

**Verification:** 1/1 upheld: every claim matches the code; impact correctly bounded to the unauthenticated surface.

## 02-03 (Low): Non-ASCII CSRF token makes compare_digest raise TypeError

**Location:** tvlink-console:991-997, 1043, 1075, 1383

**Evidence:** `return bool(self.sess and given and hmac.compare_digest(str(given), self.sess["csrf"]))`.
`hmac.compare_digest` raises `TypeError` for str arguments with non-ASCII characters. `route()` catches only
ValueError and UnitError. In the harness, `POST /login` with `csrf=%C3%A9` and a valid anonymous cookie dropped the
connection (RemoteDisconnected) and printed a full traceback to stderr (the journal under systemd). The API
X-CSRF-Token header path behaves the same but needs a session.

**Impact:** Unauthenticated clients can flood the journal with multi-line tracebacks. No auth bypass.

**Recommendation:** Compare bytes (`hmac.compare_digest(str(given).encode(), self.sess["csrf"].encode())`) or reject
non-ASCII tokens first. Add a catch-all in `route()` that returns 500 without dumping request data.

**Verification:** 1/1 upheld: TypeError confirmed locally; reaches socketserver's default handle_error.

## 02-04 (Low): Unbounded thread-per-connection server (slowloris) and limiter map that never shrinks

**Location:** tvlink-console:204-206, 862, 1446-1462

**Evidence:** `Server` subclasses ThreadingHTTPServer (daemon_threads) with no concurrent connection cap.
`Handler.timeout = 60` applies per recv, so a client sending one header byte every ~59 s holds a thread and fd
indefinitely. The service sets no LimitNOFILE/TasksMax. `Limiter._recent()` assigns `self.fails[key] = [...]` on
every `blocked()` call, so an empty list persists for every distinct IP that posts a valid login or claim form.

**Impact:** A LAN or hotspot client can exhaust threads and file descriptors (default soft limit about 1024) with a
few hundred slow connections; the console stops accepting connections until the attacker stops. Via the tunnel the
limiter map grows by one small entry per visitor IP, unbounded.

**Recommendation:** Cap concurrent connections (for example a semaphore in `process_request` that drops excess) and
enforce a total request read deadline. Delete limiter keys whose list becomes empty.

**Verification:** 1/1 upheld: code matches; temporary, availability-only DoS (not measured live).

## 02-05 (Info): Any console credential means root; on the LAN password and cookie go over plain HTTP

**Location:** tvlink-console:47-48, 413-415, 937-939; tvlink:818-834; tvlink-console.sudoers

**Evidence:** The console listens on `::` port 80 in cleartext; the cookie is Secure only when Cf-Visitor or
X-Forwarded-Proto says https. `/api/update` and the Update page run `sudo tvlink update URL SHA256`, which accepts
any `https://` URL (`[[ $url =~ ^https:// && $sum =~ ^[0-9a-f]{64}$ ]]`), checks only the caller-supplied SHA-256,
and runs the archive's install.sh as root via systemd-run. A 12-hour session can mint permanent API tokens
(`POST /api/tokens`), and `tvlink console reset` leaves existing tokens valid.

**Impact:** Anyone who sniffs the LAN or hotspot during an http login (or steals one session cookie) gets root on the
unit and can persist with a token that survives a password reset. Documented as a design choice; recorded because it
sets the impact of every other console finding.

**Recommendation:** Pin updates to the project's GitHub archive URL pattern or require signed releases. Have
`tvlink console reset` offer to revoke all API tokens. Re-ask for the password before update, token creation and
TUNNEL_TOKEN changes. Document the IPv6 exposure of `::` and consider a firewall default.

**Verification:** 1/1 upheld: each step of the chain confirmed in code and docs; documented design, so info.

## Rejected during verification

None.

## Coverage

Read in full: tvlink-console (1777 lines: unit mode, fleet mode, tests). Also read tvlink-console.service,
tvlink-console.sudoers, relevant parts of tvlink (keys --json secret handling, set --stdin validation, update,
console claim/reset, logs, put_status), tvlink-hotspot state file and logging, tvlink-tunnel.service (cloudflared
targets localhost:80), docs/console.md, docs/cloudflare.md, docs/design.md, SECURITY.md.

Routes enumerated and checked for auth:

- Public: `/console.css`; `/claim` (only while unclaimed); `/login`.
- Session plus CSRF on POST: `/`, `/settings`, `/wifi`, `/actions`, `/logs`, `/update`, `/screenshot.jpg`,
  `/tokens`, `/tokens/new`, `/logout`; fleet mode also `/`, `/units`, `/units/new`, `/u/NAME/*`.
- API (Bearer token, or session plus X-CSRF-Token on non-GET): GET/POST `/api/status`, `settings`, `action`,
  `screenshot`, `logs`, `wifi`, `override`, `overlay`, `update`, `tokens`; DELETE `/api/tokens/NAME`. Unknown paths
  return 401 before 404.

Checks that came out clean:

- Every route requires auth except claim/login pages and CSS.
- Claim code: 32^6 values via `secrets.choice`, compared with compare_digest, lives until claimed or service restart
  (RuntimeDirectory), behind the limiter.
- Session ids: 256-bit, rotated at login and claim, 12 h absolute expiry; cookie HttpOnly, SameSite=Strict, Secure
  behind the tunnel.
- CSRF checked on every state-changing page and API route.
- Secrets write-only in `keys --json` (value blanked, only "set" sent); logs avoid board keys.
- All interpolated HTML values go through `html.escape` (unit name, scanned SSIDs, logs, token names, flash messages,
  typed fleet unit data). CSP `default-src 'none'` with `frame-ancestors 'none'`; no-store and nosniff set.
- Request body capped at 64 KiB; negative Content-Length refused.
- Screenshot and status files read with O_NOFOLLOW from regular files only; no user-controlled file path.
- Token and password comparisons are constant-time.
- Fleet mode disables redirects and types unit answers before use.

Commands run:

- `python3 tvlink-console test`: passed ("ok").
- Live harness on loopback with temp STATE confirmed: global-cap lockout of the correct password (02-01), non-ASCII
  CSRF TypeError and dropped connection (02-03), arbitrary Host header served with 200 (02-02).

Not checked:

- A real Pi with cloudflared and Access; tunnel behaviour judged from code and docs.
- Slowloris and fd exhaustion were not measured; 02-04 rests on code reading.
- Kiosk browser exposure to `/run/tvlink/status.js` (claim code, hotspot PSK) belongs to another audit.
