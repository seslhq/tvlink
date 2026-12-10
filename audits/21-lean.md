# 21. Lean: what can be deleted or made smaller

Audit date: 2026-12-10, main at 6fe977c

## Scope

Code, tests and docs that can go, or shrink, without losing behaviour a unit, an operator or a test relies on: dead
code, duplication, abstraction or options with one use, and comments or docs that restate something else. Not in
scope: security controls, validation at trust boundaries, error handling that prevents data loss or a black screen,
hardware calibration, and style nits.

Four finders each took one area (the bash CLI with install.sh, get.sh, the units and sudoers; tvlink-console; the
other Python programs and splash.html; tests and docs). A "dead" claim needed zero callers across the whole repo,
tests, units, sudoers and docs included. A separate skeptic per area then tried to refute each finding, re-running
the greps and recounting the lines saved. 33 findings were proposed: 22 survived, 11 were refuted (below). Nothing is
changed yet.

Lines saved are the skeptics' counts, net of any helper added. In all, about 300 lines, over half of them in docs and
tests.

## Findings

| ID | Severity | Title | Location | Lines |
|----|----------|-------|----------|-------|
| 21-01 | High | testing.md lists every check by hand, and is already out of date | docs/testing.md:21-230 | ~145 |
| 21-02 | High | Module docstrings restate design.md and configuration.md | tvlink-agent:4, tvlink-power:4, tvlink-content:4 | ~50 |
| 21-03 | High | The same read_conf stub test in four programs | tvlink-agent:980, tvlink-content:397, tvlink-hotspot:261 | ~40 |
| 21-04 | Medium | VM checks that repeat CLI and self-test coverage | tests/vm-test.sh:191,269,370,478,651 | ~15 |
| 21-05 | Low | macOS accommodations in cli-test.sh, which can't pass on macOS | tests/cli-test.sh:17,21,175,321,407 | ~8 |
| 21-06 | Low | Seven console wrappers repeat the same run-then-fallback tail | tvlink-console:568-654 | ~5 |
| 21-07 | Low | The is-loopback check written out three times | tvlink-console:1291,1437,1979 | ~5 |
| 21-08 | Low | do_GET, do_POST and do_DELETE only forward to route | tvlink-console:1211 | ~5 |
| 21-09 | Low | Units copies Tokens' `__init__` and load | tvlink-console:145,708 | ~4 |
| 21-10 | Low | `body()` accessor and a dead `self.raw = ""` | tvlink-console:1341,1360 | ~4 |
| 21-11 | Low | `check)` comment restates tvlink-reboot.service | tvlink:1462 | ~4 |
| 21-12 | Low | Defaults and attributes every caller overrides | tvlink-agent:122,125,563; tvlink-hotspot:109 | ~3 |
| 21-13 | Low | `anon()` is five lines, and its docstring names the wrong return value | tvlink-console:1319 | ~3 |
| 21-14 | Low | `uptime()` opens a file by hand beside `read_file` | tvlink-console:480 | ~3 |
| 21-15 | Low | Usage text kept twice, and already drifted | tvlink:3-7,1520 | ~3 |
| 21-16 | Low | operations.md gives the doctor's update-age warning three times | docs/operations.md:93 | ~3 |
| 21-17 | Low | cloudflare.md repeats console.md's trusted-headers section | docs/cloudflare.md:79 | ~3 |
| 21-18 | Low | Schema value lookup re-implemented in three places | tvlink-console:494,1605 | ~2 |
| 21-19 | Low | `signal()` re-implements `atomic()` | tvlink:498 | ~2 |
| 21-20 | Low | Unused `?status=` override in the splash, and a redundant `[hidden]` rule | splash.html:45,78 | ~2 |
| 21-21 | Low | design.md's failed-sync fact said twice | docs/design.md:236 | ~2 |
| 21-22 | Low | Trivia: six one-line leftovers | see below | ~6 |

## 21-01 testing.md lists every check by hand (High)

docs/testing.md:21-54 (cli-test), 56-109 (self-tests) and 155-230 (vm-test) describe, in prose, checks that each print
their own `ok` or `FAIL` line by name. The lists have already drifted: none mentions `NTP_SERVER`, `tvlink watch`,
rollback, tvlink-boot or `updates pause`. Replace each list with two or three lines: what the script runs against
(the stand-ins, `TVLINK_MOUNTS` for the ext4 root, the VM sections in `all=`), and that every check names itself. Keep
the anchors that other docs link to: `#checks` (CONTRIBUTING.md), `#the-vm` and `#on-a-pi` (README.md), plus the
Stand-ins table and the manual faults.

## 21-02 Module docstrings restate the docs (High)

tvlink-power:4-30 restates configuration.md's power modes almost line for line (re-wake, the 30 s, 2, 5 and 15 min
retries, re-sent for 10 min, the mmWave note). tvlink-agent:4-30 restates design.md's badge, recovery and back-off
sections, and tvlink-content:4-21 the synced-content section. `__doc__` is printed only on bad arguments, where the
usage line is all that matters. Cut each to its usage line plus a line or two and a pointer to the doc section. This
one is a style call: the repo uses these docstrings as in-code maps.

## 21-03 The same read_conf stub test in four programs (High)

`read_conf` is byte-identical in tvlink-agent, tvlink-content, tvlink-hotspot and tvlink-power, and so is the 14-line
stub test after it. Keep the test in tvlink-power, which also runs `read_conf` against the real sibling `tvlink`. Drop
the other three, and have CI diff the function across the four files, eg
`diff <(sed -n '/^def read_conf/,/^$/p' tvlink-power) <(sed -n '/^def read_conf/,/^$/p' tvlink-agent)`. Then
design.md:89 ("the same in each Python program") is enforced, not just tested four times.

## 21-04 VM checks that repeat CLI and self-test coverage (Medium)

- vm-test.sh:191-195 run the five self-tests again; CI runs them on Trixie already.
- 370-375 (a `BOARD_URL` with a control character) call only `tvlink set` and `show`; cli-test.sh:62-63 and 96-100
  cover them.
- 272-273 and 478-479 (bad override lengths, through the CLI and the API) are covered by tvlink-power's self-test.
  Keep line 274: it also resets `TV_ON` and `TV_OFF`.
- 651-656: keep the set and the doctor check; cli-test covers the once-only `cmdline.txt` edit, though not "the rest
  of the line kept" through `set`.

## 21-05 macOS accommodations in cli-test.sh (Low)

`tl` runs `./tvlink` with `#!/bin/bash` (bash 3.2 on macOS), so `${,,}` breaks it, and the script calls bare
`stat -c` and `sha256sum`. It can't pass on macOS, and CI runs it only on Debian. The flock stand-in (21), the three
`if [ ! -e "$t/bin/flock" ]` guards (175, 321, 407), the `|| stat -f %Lp` fallbacks (55, 490) and the "(macOS sync
takes no file)" note can go, and so can "(Linux)" in testing.md:48.

## 21-06 to 21-10, 21-13, 21-14, 21-18 Console helpers (Low)

- **21-06:** `action`, `override`, `overlay`, `update`, `update_main`, `rollback` and `updates` all end with
  `ok, out, err = tvlink(...); return ok, out or err or "Failed"`. One `run(*args, timeout)` helper replaces the
  tails. The only change: an ok run with empty output says Done, not Failed, which tvlink never produces.
- **21-07:** `from_tunnel`, `plain` and `Server.client` each wrap `ipaddress.ip_address(...).is_loopback` in a
  try/except. One `loopback(ip)` helper; `from_tunnel` is unchanged in meaning.
- **21-08:** `do_GET = do_POST = do_DELETE`, calling `self.route(self.command)`.
- **21-09:** Tokens and Units have byte-identical `__init__` and `load`: a small base class.
- **21-10:** `body()` returns `self.raw` (2 callers); `self.raw = ""` before `read_body` is dead, since a raise goes
  to `failed()`, which never reads it.
- **21-13:** `anon()` fits on one line; its docstring says it returns (session, cookie), but it returns the cookie.
- **21-14:** `uptime()` can use `read_file("/proc/uptime")`.
- **21-18:** The `next(k["value"] for k in sch["keys"] if ...)` lookup appears in `power_method` and
  `hotspot_min`; a `setting(sch, key)` helper, with `hotspot_min` (one caller) inlined.

## 21-11, 21-15, 21-19 CLI (Low)

- **21-11:** The 5-line comment on `check)` repeats tvlink-reboot.service:6-10 and design.md's table: one line
  pointing at the unit.
- **21-15:** The header (lines 3-7) and the fallback `die` both list the commands, and they already differ
  (`update COMMIT SHA256` is in the `die` only). Print the header instead:
  `*) sed -n '3,7s/^# \{0,8\}//p' "$0" >&2; exit 1 ;;`.
- **21-19:** `signal()` writes `$SIGNAL` with its own mktemp, chmod and mv; `atomic "$SIGNAL" echo "$1"` does the
  same under the lock it already holds.

## 21-12, 21-20 Agent, hotspot and splash (Low)

- **21-12:** `run(argv, conf, splash=SPLASH, memo=None)`: both callers pass both, so the defaults and the
  `memo is None` fallback (566) are dead. `Content.roots = CONTENT` (122) is dead, since `serve()` always subclasses
  with its own roots, and so is `self.left = None` (125), which `send_head` sets first. `save(..., path=None)` in
  tvlink-hotspot has no caller that passes `path`.
- **21-20:** No doc, test or agent argument passes `?status=` to the splash, and dropping it also removes a way to
  point the `file://` splash at another script. `#hotspot[hidden]` repeats the browser's own rule, since `#hotspot`
  sets no `display` (`#mark[hidden]` must stay).

## 21-16, 21-17, 21-21 Docs (Low)

- **21-16:** operations.md:93-95 ("Stopped updates show") repeats 83-87 and 270; delete it. The "canaries do not pin
  versions" caveat stays, as each doc states it for its own reader.
- **21-17:** cloudflare.md:79-83 repeat console.md#security on Cf-Visitor, Cf-Connecting-IP and Host; one line and
  the link already there.
- **21-21:** design.md:236-237 repeat 156-158 (a failed content sync keeps the files).

## 21-22 Trivia (Low)

- tvlink:277: `keys()` falls back for a key with no SPEC line; all 30 have one.
- tvlink-reboot.timer:8: `Unit=tvlink-reboot.service` is the default; the other timers rely on it.
- tvlink:32: `TVLINK_KIOSK_REBOOT` is set nowhere, not even in tests (`tvlink watch` is tested with `TVLINK_WATCH`).
- tvlink-console:1686: `logs_page` keeps a second list of the log names; make `LOGS` a dict of names.
- tvlink-console:1239: `reply`'s `if self.command != "HEAD"` can't be false: the handler has no `do_HEAD`, so
  `BaseHTTPRequestHandler` answers HEAD with a 501 itself.
- tvlink-console:1105: `a.button` repeats every property of `.button` except `text-decoration`.

## Refuted

| Proposed | Why kept |
|---|---|
| Drop install.sh's `tvlink stage` migration shim and its tests | The stage commits reached origin/main, so a unit may have installed one; without the shim a stale hold list blocks security upgrades for good, silently. Drop it once the fleet is known clean |
| Merge check_conf's and set_conf's validation | check_conf is lenient and resets to defaults (eg `H:MM`, lowercased modes); set_conf is strict, with per-key messages the tests match. Merging changes accepted input at the console's trust boundary |
| Drop the systemd < 254 path | get.sh's `--force` supports it, cli-test covers it, and the `$` doubling guards systemd-run against expanding console arguments |
| One helper for update's and rollback's tvlink-update launch | Different clean-up and messages: nets 1 to 3 lines on a root path |
| Glob the unit list in install.sh | The enable list stays by hand anyway, and a glob installs any future tvlink unit as root (tvlink-fleet is not for units) |
| The agent reads the link type from status.js, not the route | vm-test.sh:348 calls `network()` directly, and status.js is rewritten only every 60 s while the board is up, so the badge would show the wrong link for a minute after a failover |
| The fork-commit warning appears 6 times | Each is aimed at a different reader, and it is a root-equivalence warning |
| design.md's read-only root bullet repeats operations.md's table | design.md is the decision record: those are the reasons, operations.md the how-to |
| operations.md copies the Wi-Fi-over-stdin snippet | The runbook needs it inline at the site-change step |
| fleet.md's last Security bullet repeats the first | It adds that revoking a token does not revoke tokens made with it, and `console reset --tokens` |
| Tests for the stage migration's removal | Go with the shim above |
