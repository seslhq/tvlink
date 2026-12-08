# 18. Documentation drift

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Compare README.md, docs/*.md (configuration, console, fleet, cloudflare, setup, operations, testing, design) and
tvlink.conf.example against the code: every documented setting exists with the documented default and semantics,
every setting in code is documented, documented commands/flags/API routes exist, and behaviour claims (eg recovery,
badges, overrides) match code. Each mismatch is reported with both locations.

## Summary

| Severity | Count |
|----------|-------|
| Low      | 4     |
| Info     | 6     |
| Rejected | 0     |

Key takeaways:

1. "A bad value falls back to its default" is false for POWER_MODE, TV_ON/TV_OFF and WIFI_COUNTRY: a hand-edit typo
   runs the TV 24/7 instead of the 06:00-22:00 default schedule.
2. Turning LAST_GOOD off by hand edit and reboot never deletes the saved screenshot, despite the docs.
3. Absolute claims ("never a browser error page", fleet badge "as on its TV", "only port tvlink opens") are not
   upheld by the code; operators can miss a broken screen in the fleet view.

All settings keys in code are documented, with defaults matching DEF_* and SPEC.

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 18-01 | Low  | Bad POWER_MODE, TV_ON/TV_OFF, WIFI_COUNTRY do not fall back to defaults | docs/configuration.md:16; tvlink:127-152 |
| 18-02 | Low  | Hand-edit LAST_GOOD=0 never deletes the saved screen | docs/configuration.md:211; tvlink-lastgood.service:5 |
| 18-03 | Low  | "Never a browser error page" contradicted by 404/410 handling | README.md:18-19; tvlink-agent:220-222 |
| 18-04 | Low  | Fleet badge does not match the TV badge | docs/fleet.md:14; tvlink-console:655-668 |
| 18-05 | Info | OVERLAY_CORNER=off does not hide every badge | docs/configuration.md:35; tvlink-agent:451-453 |
| 18-06 | Info | "Only port tvlink opens" omits cloudflared metrics listener | README.md:75-76; tvlink-tunnel.service:15 |
| 18-07 | Info | Playable file types omit .jpeg and .webm | docs/configuration.md:155-158; tvlink:238-240 |
| 18-08 | Info | POST /api/action doc omits HTTP 500 on failure | docs/console.md:74; tvlink-console:1403-1407 |
| 18-09 | Info | Manual-mode power-cut wake described inaccurately | docs/configuration.md:76; tvlink-power:139-147 |
| 18-10 | Info | Documented `tvlink edid capture` needs sudo | docs/operations.md:106; tvlink:760 |

## 18-01. Bad POWER_MODE, TV_ON/TV_OFF and WIFI_COUNTRY do not fall back to defaults (Low)

**Location:** docs/configuration.md:16, docs/configuration.md:79-80, tvlink:127-152, tvlink-power:112-125

**Evidence:** configuration.md:16 says "a bad value falls back to its default". `check_conf` (tvlink:127-152) has no
line for POWER_MODE, TV_ON, TV_OFF or WIFI_COUNTRY; only `tvlink set` validates them (tvlink:915-917, 939). tvlink-power
`settings()` turns an unknown mode, or schedule/motion with unparseable hours, into `always`. Tested: `POWER_MODE=Schedul`,
`TV_ON=7am` gives `tvlink show` output with the raw values and `settings()` returns `('always', None, 22:00, ...)`.
Defaults are `schedule` and 06:00 (tvlink:35). `WIFI_COUNTRY=australia` reaches `iw reg set` unchanged (tvlink:489).
configuration.md:79-80 documents the `always` fallback, contradicting line 16.

**Impact:** A typo keeps the TV on 24/7 rather than on the default schedule. `tvlink show` and the console display the
bad value as if in use.

**Recommendation:** Add these keys to `check_conf` (mode enum, HH:MM, country code) so they fall back to defaults, or
reword configuration.md:16 to name the exception.

**Verification:** 1/1 upheld. check_conf skips the keys and tvlink-power falls back to `always`; logged and partly
documented, so Low.

## 18-02. Hand-edit LAST_GOOD=0 never deletes the saved last good screen (Low)

**Location:** docs/configuration.md:211, docs/testing.md:141, tvlink-lastgood.service:5, tvlink:690-694,
tvlink-agent:343,458

**Evidence:** configuration.md:211: "Turning it off deletes the file." Only `tvlink set` (tvlink:969) and `lastgood()`
(tvlink:693) delete /var/lib/tvlink/last.jpg. tvlink-lastgood.service has `ConditionPathExists=/run/tvlink/last.jpg`;
with LAST_GOOD=0 the agent never writes that file (tvlink-agent:343, 458), and /run/tvlink is a RuntimeDirectory gone
after reboot. The documented "edit and reboot" path therefore never deletes it.

**Impact:** An old board screenshot stays on the card (privacy). If LAST_GOOD is re-enabled it can briefly show as
`Offline, from <old date>`. While off, put_status reports last=0, so it is not displayed.

**Recommendation:** Add `|ConditionPathExists=/var/lib/tvlink/last.jpg` (or drop the condition) so the hourly run can
delete it, or delete it at kiosk start; otherwise document that only `tvlink set`/console deletes it.

**Verification:** 1/1 upheld. No other delete path exists; tests/vm-test.sh:745 only covers `tvlink set`.

## 18-03. "Never a browser error page" is contradicted by the 404/410 handling (Low)

**Location:** README.md:18-19, docs/design.md:10, docs/design.md:57-58, docs/operations.md:109-110,
tvlink-agent:220-222

**Evidence:** README.md:18-19: "the TV never shows a browser error"; design.md:10: "never a browser error page".
`recover()` sets `broken = ... (href.startswith("chrome-error:") and code not in (404, 410))`, deliberately leaving
Chromium's error page for an empty 404/410. design.md:57-58 and operations.md:109 describe that exemption.

**Impact:** Operators are promised no Chromium error page, but an empty 404/410 leaves one on screen indefinitely with
only a `Board not found` badge.

**Recommendation:** Qualify the README and design goal ("except a server's own empty 404/410, marked Board not
found"), or show the splash in that case.

**Verification:** 1/1 upheld. Intended behaviour; documentation contradicts itself.

## 18-04. The fleet console's badge does not match the TV's badge (Low)

**Location:** docs/fleet.md:14, tvlink-console:655-668, tvlink-agent:163-178, tvlink-agent:58

**Evidence:** fleet.md:14: "its badge as on its TV". Fleet `badge(s)` returns `Live` whenever `state == "ready"`. The
agent's `badge()` returns `warn "Clock not set"` when the clock is untrusted and `warn "Board not found"` for
page_status 404/410 while ready. /api/status (tvlink-console:314-334) carries neither. A 404 board reaches ready since
`board_up` accepts codes below 500 (tvlink:171, 254). For `state == "folder"` the fleet shows `Offline` while the TV's
file:// splash shows no badge.

**Impact:** A unit showing a 404 page or an unsynced clock appears green Live in the fleet overview.

**Recommendation:** Expose the agent's badge level/text (or page_status and clock state) in /api/status and use it in
fleet `badge()`, or reword fleet.md.

**Verification:** 1/1 upheld. Confirmed via agent test at line 499; monitoring-only impact.

## 18-05. OVERLAY_CORNER=off does not hide every badge (Info)

**Location:** docs/configuration.md:35, tvlink.conf.example:51-52, tvlink-agent:451-453, splash.html:178

**Evidence:** Docs list `off` for "the status badge" with no exceptions. The agent sends `"corner": "bottom-right" if
setup and corner == "off"`, and splash `lastGood()` treats a non-matching `off` as bottom-right.

**Impact:** Sites using `off` still see the red setup badge and the `Offline, from ...` mark. Likely intended.

**Recommendation:** Document that `off` hides the live/cached badge but not the setup-hotspot line or last-good mark.

**Verification:** 1/1 upheld. Both override paths confirmed.

## 18-06. "The console is the only port tvlink opens" omits cloudflared's metrics listener (Info)

**Location:** README.md:75-76, docs/design.md:175-177, tvlink-tunnel.service:15, tvlink:23

**Evidence:** README.md:76 and design.md:176 claim no other listener. tvlink-tunnel.service runs `cloudflared ...
--metrics 127.0.0.1:20241`, used by `TUNNEL_READY` (tvlink:23). Hotspot dnsmasq also listens (design.md:161 notes it,
README does not).

**Impact:** Documentation only; the port is loopback and the unit runs only when a tunnel token is set.

**Recommendation:** Say "the only port open to the network" and mention the loopback metrics port and hotspot
DHCP/DNS.

**Verification:** 1/1 upheld. Listener confirmed; off by default and loopback only.

## 18-07. Playable file types in the docs omit .jpeg and .webm (Info)

**Location:** docs/configuration.md:155-158, tvlink.conf.example:8-9, tvlink:238-240, tvlink-content:41,
splash.html:130

**Evidence:** Docs list `jpg, png, webp, gif, svg` and MP4/H.264. `content()` matches `*.jpeg` and `*.webm`,
tvlink-content `KINDS` includes both, and splash plays `/\.(mp4|webm)$/i` as video.

**Impact:** Users do not know these are accepted (VP9 .webm may not decode well on a Pi 5).

**Recommendation:** Document .jpeg and .webm, or drop .webm from the code.

**Verification:** 1/1 upheld. Docs gap only.

## 18-08. POST /api/action doc omits HTTP 500 on failure (Info)

**Location:** docs/console.md:74 (finding originally cited :203, which does not exist), tvlink-console:1403-1407

**Evidence:** The doc row says only "`ok` and the command's `message`". Code returns `self.json(200 if ok else 500,
{"ok": ok, "message": msg})` and 400 with `error` for an unknown action. Other rows document their 400, and line 67
says errors are `{"error": ...}`, which a failed action does not follow.

**Impact:** Clients expecting 400/`error` may misread a failed action; the body still has `ok: false`.

**Recommendation:** Document the 400 and 500 responses, or align the status codes with other routes.

**Verification:** 1/1 upheld. Substance confirmed; doc line corrected to 74.

## 18-09. Manual-mode power-cut wake described as "any boot that was not the nightly reboot" (Info)

**Location:** docs/configuration.md:76, docs/operations.md:27,41, tvlink:1027-1030, tvlink-power:139-147

**Evidence:** `after_power_cut()` treats any boot without `$BOOT/.tvlink-planned-reboot` as a power cut. The marker is
created by tvlink-reboot.service:13 and `tvlink reboot` (tvlink:1029, also used by the console Reboot). `sudo reboot`,
listed at operations.md:41, creates none.

**Impact:** `sudo reboot` on a `manual` unit wakes the TV unexpectedly; `tvlink reboot` does not, unlike the doc's
wording.

**Recommendation:** Say "any boot that was not planned (nightly reboot, `tvlink reboot`, console Reboot); `sudo
reboot` counts as a power cut".

**Verification:** 1/1 upheld. Marker creators confirmed.

## 18-10. Documented command `tvlink edid capture` needs sudo (Info)

**Location:** docs/operations.md:106, tvlink:760

**Evidence:** operations.md:106 omits sudo; `edid()` does `[ "$(id -u)" = 0 ] || die "Run as root: ..."`.
operations.md:21 and setup.md:86 use sudo.

**Impact:** Trivial; the command fails with a clear message.

**Recommendation:** Write `sudo tvlink edid capture` at operations.md:106.

**Verification:** 1/1 upheld. Root check confirmed; dispatcher does not elevate.

## Rejected during verification

None.

## Coverage

Read in full: README.md, docs/configuration.md, console.md, fleet.md, cloudflare.md, operations.md, setup.md,
design.md, testing.md, brand.md, tvlink.conf.example, the whole tvlink CLI, tvlink-power, tvlink-agent,
tvlink-hotspot, tvlink-content (main logic), tvlink-console (routes, pages, API, fleet, part of tests), splash.html,
install.sh, get.sh, all *.service/*.timer units, the udev rule, the sudoers file, tests/cli-test.sh, tests/vm.sh and
.github/workflows/checks.yml. tests/vm-test.sh spot-checked against testing.md.

Cross-checks: every KEYS entry against configuration.md and the conf example (all documented, defaults match DEF_* and
SPEC); documented CLI commands against the dispatch case; API routes against `Handler.api`; sudoers against
console.md; console/fleet pages against NAV; override, power-mode and power-method claims against tvlink-power;
hotspot, synced content, USB and last-good claims against their code; badge and recovery claims against tvlink-agent
and splash.html; internal markdown links and anchors.

Commands run (read-only): `python3 tvlink-{power,agent,console,content,hotspot} test` (all ok); `tests/cli-test.sh`
(all passed); vermin confirms tvlink-console runs on Python 3.9 as fleet.md claims; `tvlink show` with a scratch conf
plus tvlink-power `settings()` confirmed 18-01.

Not checked: real hardware or VM behaviour (Chromium error page and responseStatus for an empty 404, journald
identifiers, cloudflared apt origin), the volatile Trixie journal claim, and remaining tests/vm-test.sh items.
