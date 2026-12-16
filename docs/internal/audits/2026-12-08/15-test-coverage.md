# 15. Test coverage gaps

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

This audit maps each program's built-in `test` mode, tests/cli-test.sh and tests/vm-*.sh to the features they cover.
It runs the tests that work here (`python3 X test` for each program and tests/cli-test.sh) and reports the results.
It then ranks the most important untested behaviours by risk (console API auth, update flow, config injection,
override expiry, content checksum failure, recovery) and suggests concrete test cases for each.

## Summary

| Severity | Count |
|----------|-------|
| Critical | 0 |
| High | 0 |
| Medium | 0 |
| Low | 6 |
| Info | 4 |

Key takeaways:

1. CI never tests the console's API authorisation, its session CSRF check or its claim gating. Only the Mac-only
   VM suite covers them, and they guard root-equivalent actions (settings, update, reboot, tokens).
2. No automated test covers `tvlink update` (checksum refusal, unpack, install), the agent's page-recovery loop or
   `tvlink set --stdin`. The current code is correct, but a regression in any of them would pass CI.
3. The CI container's root filesystem is overlayfs, so tests for update and tunnel need a seam for the mounts file
   (`TVLINK_MOUNTS`) before they can run in CI.

All tests that can run here pass. Two minor product defects turned up: /api/update does not normalise the case of
the SHA-256, and the console reports a value containing a NUL as saved even though bash drops the NUL.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 15-01 | Low | Console API auth and CSRF/claim gating have no CI coverage | tvlink-console:1376-1443, 999-1066 |
| 15-02 | Low | Page recovery and the 3-in-10-min browser restart never exercised | tvlink-agent:341-488 |
| 15-03 | Low | `tvlink update` has no automated test | tvlink:818-839 |
| 15-04 | Low | `tvlink set --stdin` and the injection guards are not in the fast suite | tvlink:897-910 |
| 15-05 | Low | Nightly reboot gate (`tvlink check`) is untested | tvlink:992-997 |
| 15-06 | Low | /api/update rejects an upper-case SHA-256 that the Update page accepts | tvlink-console:1433-1435 |
| 15-07 | Info | Hotspot and content-sync service loops are untested | tvlink-hotspot:95-158, tvlink-content:269-291 |
| 15-08 | Info | No check that the console's root calls match the sudoers list | tvlink-console.sudoers:10-14 |
| 15-09 | Info | Overlayfs root in the CI container trips the read-only-root guards | tvlink:524, install.sh:8-9 |
| 15-10 | Info | Already covered: content checksum failure, override expiry, login rate limit | tvlink-content:365-376 |

## 15-01 Console API auth and page-level CSRF/claim gating have zero coverage in CI (Low)

**Location:** tvlink-console:1376-1443 (`api()`), 999-1036 (`pages()`), 1038-1066 (`claim_page`);
.github/workflows/checks.yml:22-28.

**Evidence:**

- Coverage of `python3 tvlink-console test` (coverage.py, branch mode) is 66%.
- Lines 1377-1443 never run. That is the whole `api()` dispatcher, including the Bearer check and the session
  `X-CSRF-Token` 403.
- Lines 1011-1036 never run. They hold the `pages()` auth redirect, the form `csrf_ok` 403 and the route table.
- Lines 1039-1066 never run. They hold `claim_page` and its rate limiter.
- `test_server()` only sends requests to `/login`.
- The checks that do cover these paths are in tests/vm-test.sh:403-422 and 469-471. That suite needs Lima `vz` on an
  Apple-silicon Mac, and CI never runs it.
- A local harness confirmed the current behaviour:
  - unclaimed, no auth: 401
  - unclaimed, valid Bearer: 200, as documented in docs/console.md
  - lowercase `bearer`: 401

**Impact:** CI would still pass if a change did any of the following: dropped the session CSRF check on POST or
DELETE, swapped the Bearer/session precedence, let an anonymous session through, or removed the claim redirect.

**Recommendation:** Add `test_api(tmp)` using the pattern from `test_server`: a Handler subclass with its own
`Tokens`, `Sessions` and `Limiter`, and a `tvlink` stub that records each call. Cases:

1. No cookie and no token: GET /api/status returns 401 and nothing is recorded.
2. Valid Bearer returns 200. Valid Bearer plus 1 char returns 401. `Authorization: Basic x` returns 401.
3. An authenticated session can GET /api/settings without a CSRF token.
4. POST /api/action and DELETE /api/tokens/x return 403 with a missing or wrong CSRF token, and `tvlink` is not
   called. With the token from the response header they return 200.
5. An anonymous session (from GET /login) with its own CSRF token gets 401.
6. An invalid Bearer plus a valid session cookie gets 401 (no fallback to the session).
7. Unclaimed: GET /settings redirects (303) to /claim. The 6th wrong code returns "Too many tries".
8. Claimed: a page POST to /actions without a CSRF token returns 403 and `tvlink` is not called.
9. Bodies `[]`, `"x"` and invalid JSON return 400. Content-Length 70000 returns 400.
10. A token minted through the API can be revoked with DELETE and is refused after that.
11. Unclaimed with a valid token still works. Pinning this documented behaviour means any change to it is deliberate.

**Verification:** 2/2 upheld, downgraded from medium. The gap is real, but the current code enforces the checks
correctly, so this is a missing test rather than a defect.

## 15-02 Page recovery (crash, freeze, chrome-error, 5xx) and the 3-in-10-min restart are never exercised (Low)

**Location:** tvlink-agent:341-488 (`run()`), 432-444; tests/vm-test.sh:648-650.

**Evidence:**

- `python3 tvlink-agent test` covers 41%, and only the pure helpers (`recover()`, `badge()`, `next_restart()`).
- `run()` and `Browser` have 0% coverage. Untested wiring:
  - navigating to the splash page after a recovery
  - terminating the browser and returning 1 on "restart"
  - freeze detection (`misses >= 2`)
  - the 60 s retry after a failed page switch
- The only VM check on recovery is negative: it asserts no recovery happens while the screen is dark.
- A harness of about 40 lines (fake Browser, fake clock) drove `run()` with a crash every 61 s:
  - the first three crashes each logged a recovery and navigated to the splash page
  - the fourth, at t=220 s, logged a browser restart, terminated the browser and returned 1

**Impact:** A regression in the loop would pass both CI and the VM suite. Examples: the session not refreshed after
a swap, the health check never re-armed, or the restart never returned. Any of these leaves an unattended screen
showing a crashed or frozen page.

**Recommendation:** Add `test_run()` with a FakeBrowser (an events queue, scripted `send()` replies, a recorder for
`proc.terminate`) and a patched `time`. Cases:

- Crash events 61 s apart: the first three navigate to the splash page, the fourth (within 10 min) returns 1.
- Two `queue.Empty` in a row from Runtime.evaluate: a "frozen" recovery. A single one: no recovery.
- A `chrome-error://` URL: recovery. A 404: no recovery, and the badge shows "Board not found".
- `dark()` is true: no health checks and no recovery.
- The URL changes while a board is shown:
  - a RuntimeError keeps the old target, retries after 60 s and logs once
  - on success the old target is closed and the new session is used from then on
- Request files for reload, screenshot and identify each trigger the matching CDP call, and an exception in one does
  not stop the loop.

**Verification:** 2/2 upheld, downgraded from medium. The loop logic reads correctly; this is a test gap.

## 15-03 tvlink update has no automated test; only a manual on-Pi checklist item (Low)

**Location:** tvlink:818-839; tests/cli-test.sh; docs/testing.md (On a Pi checklist).

**Evidence:**

- The VM suite only checks a failed download (vm-test.sh:433-436) and the read-only refusal (vm-test.sh:864-865).
- Nothing tests the `sha256sum -c`, the `install.sh` lookup or the `systemd-run` call.
- A probe with stub `curl` and `systemd-run`, run as root:
  - wrong sum: "Checksum does not match", rc 1, temp folder removed
  - upper-case sum: usage error
  - good sum: `systemd-run` called with the archive's install.sh and the `ExecStopPost` cleanup

**Impact:** The Update page, /api/update and fleet updates all promise that a wrong checksum installs nothing.
A regression there would ship unnoticed and could run an unverified archive as root.

**Recommendation:** Add an "== Update" section to cli-test.sh. Stub `curl` to copy a local tarball to its `-o`
target, and stub `systemd-run` to log its argv. Checks:

- An http:// URL or a 63-hex sum gives a usage error, and `curl` is not called.
- A wrong sum fails with no `systemd-run` call and no temp folder left behind.
- An archive without install.sh fails with "No install.sh", and the temp folder is removed.
- A good archive: the log names `<dir>/<top>/install.sh` and the `ExecStopPost` `rm -rf`.
- A `curl` failure gives "Download failed", and the temp folder is removed.

This depends on 15-09 (a mounts seam), because the CI root is overlayfs.

**Verification:** 2/2 upheld, downgraded from medium. The current code is correct; this is a test-coverage gap.

## 15-04 tvlink set --stdin and the quote/newline injection guards are not in the fast suite (Low)

**Location:** tvlink:897-910, 905-906; tests/cli-test.sh:28-42; tvlink-console:242-257.

**Evidence:**

- cli-test.sh only tests `set` with arguments. `--stdin`, the path the sudoers rule allows, is never used.
- Also untested there:
  - the single-quote/newline guard
  - TUNNEL_TOKEN validation
  - IR_TX_PIN==IR_RX_PIN
  - the SSID 32-byte limit
  - the PSK 8..63 limit
- Probes show all of these behave correctly, including all-or-nothing saving on stdin.
- One quirk: the console's `save()` rejects only `[\r\n]`. A JSON `\u0000` gets through, bash `read` drops the NUL,
  and `ab` is saved while the API reports success.

**Impact:** `--stdin` is the one path by which untrusted console input reaches a config file written as root, and
it has no regression test outside the VM. The NUL case saves a different value from the one the API reports.

**Recommendation:** Add these cases to cli-test.sh:

- A stdin with blank lines and no final newline saves every key, and `x=y` values are kept.
- A bad second line is refused and nothing is written.
- `--stdin` with an extra argument gives a usage error.
- A quote, or an embedded newline followed by `TUNNEL_TOKEN=x`, is refused and the conf is left byte-identical.
- SSIDs of 33 bytes and of 36 UTF-8 bytes are refused.
- PSKs of 7 and of 64 characters are refused.
- IR TX set equal to RX is refused.

In the console, make `save()` reject `[\x00-\x1f\x7f]` and assert that in its test.

**Verification:** 1/1 upheld. The NUL behaviour was reproduced with `bash read`.

## 15-05 Nightly reboot gate (tvlink check) is untested anywhere (Low)

**Location:** tvlink:992-997; tvlink-reboot.service (`ExecCondition=/usr/local/bin/tvlink check`).

**Evidence:** No test calls `tvlink check`. Probes with TVLINK_UPTIME and stub `curl`/`systemctl` give:

| Case | Result | Effect |
|------|--------|--------|
| uptime 100 | 1 | skip |
| 5000 s, no board | 0 | reboot |
| 5000 s, board down | 6 (curl's rc) | skip |
| 700000 s, board down | 0 | reboot |
| SOURCE=folder | 0 | reboot |
| apt-daily-upgrade activating | 1 | skip |

All of these are correct today.

**Impact:** A regression would either reboot units in the middle of an outage, replacing the last good board with
the splash page, or never reboot them, so updates are never applied.

**Recommendation:** Add a "== Reboot gate" section to cli-test.sh covering the six cases. Also normalise with
`|| exit 1` so that a curl rc above 254 cannot leak, because ExecCondition treats 255 as a failure, not a skip.

**Verification:** 1/1 upheld. Nothing in tests/ calls `check`.

## 15-06 /api/update rejects an upper-case SHA-256 that the Update page accepts (Low)

**Location:** tvlink-console:1258-1259, 1433-1435; tvlink:822.

**Evidence:**

- The page applies `.strip().lower()` to the sum before passing it on.
- The API passes `data["sha256"]` through unchanged.
- tvlink requires `^[0-9a-f]{64}$`, so an upper-case sum fails with a usage error, which the API returns as a 400.

**Impact:** Clients that copy upper-case hex (for example from `certutil` or `Get-FileHash`) get a misleading
usage error. No security impact.

**Recommendation:** Normalise inside `update()` (strip, lower-case) so the page, the API and fleet updates share
it. Add a console test that checks the recorded argv for an upper-case, space-padded sum.

**Verification:** 1/1 upheld. Fleet updates are not affected, because they forward values the page has already
lower-cased.

## 15-07 Setup hotspot and content-sync service loops are untested; only their pure helpers are (Info)

**Location:** tvlink-hotspot:95-158; tvlink-content:269-291.

**Evidence:**

- Coverage: hotspot 49% (`start`, `stop` and `main` are missed), content 82% (`main` and some edge paths missed).
- Untested hotspot behaviour:
  - a new password for each offline spell
  - the retry (stop, `nmcli device connect`, restart with the same password)
  - `since = up_at` after a failed start
- Untested content behaviour: the backoff `min(every, 60 * 2 ** min(fails, 4))`, the pause while the overlay is on,
  and logging only on change.
- Content edge-path probes were all correct: a short body, a corrupt live manifest, and files differing only in case.

**Impact:** Regressions in retry or backoff timing would go unnoticed. Examples: the hotspot never retrying known
networks, or a sync storm against a failing CDN.

**Recommendation:**

- Hotspot: test `main()` with a fake clock. Cases:
  - offline for 5 min: start once
  - back online: stop, and the password is cleared
  - offline again: a different password
  - up for 600 s with no station: retry, keeping the same password
  - a failed start: the next start waits another HOTSPOT_MIN
- Content:
  - make `sync` fail 5 times and assert the sleeps are 120, 240, 480, 960, 960, then `every`
  - overlay on: the state is "paused" and no sync runs
  - add `sync()` cases for a short body, a corrupt live manifest and the link fallback

**Verification:** 1/1 upheld, downgraded from low. The decision logic (`decide`) is already unit-tested; the loops
are mostly glue code.

## 15-08 No check that the console's root calls match the sudoers allow-list (Info)

**Location:** tvlink-console.sudoers:10-14; tvlink-console:222-230 and the `root=True` callers.

**Evidence:**

- Every root call must exactly match a `TVLINK_CONSOLE` entry. They all match today.
- install.sh only runs `visudo -c`, and the VM suite only checks the refused cases.
- Nothing in tests/ or CI reads the sudoers file.

**Impact:** A new action or log part added without a sudoers line fails only on a real unit, and only as a generic
"Failed".

**Recommendation:**

- In the console test, stub `subprocess.run` to capture argv for every local function, and every ACTIONS entry.
- Assert that each argv matches an entry parsed from the sudoers file: an exact match, or a prefix match for entries
  ending in ` *`.

**Verification:** 1/1 upheld. No current call falls outside the allow-list.

## 15-09 CI container root is overlayfs, so the read-only-root guards trip future CI tests (Info)

**Location:** tvlink:524; install.sh:8-9; .github/workflows/checks.yml:9.

**Evidence:**

- `overlay_on()` greps `/proc/mounts` directly, with no way to substitute another file.
- CI runs in `container: debian:trixie`, whose root is Docker's overlay2 mount.
- tvlink-content already avoids this with `overlay(mounts=...)`.

**Impact:** Update, tunnel and install tests cannot run in CI as things stand. A naive test would either fail or be
written to accept the refusal, and so test nothing.

**Recommendation:** Read `${TVLINK_MOUNTS:-/proc/mounts}` in tvlink and install.sh, following the existing
`TVLINK_UPTIME`/`TVLINK_BOOT` seams. In cli-test.sh, point it at a temp file with an ext4 root.

**Verification:** 1/1 upheld. The CI container's mounts were not checked directly, because the sandbox root is ext4;
the overlay2 root is standard Docker behaviour.

## 15-10 Already covered: content checksum failure, override expiry, login rate limiting (Info)

**Location:** tvlink-content:365-376; tvlink-power:473-488, 407-425; tests/vm-test.sh:242-252;
tvlink-console:1595-1636.

**Evidence:**

- Content: a bad sha256, an oversized file, a 404 and a broken manifest are each refused, the live set is kept and
  stale sets are pruned. The VM also checks content on screen.
- Override: expiry at the exact instant, bad files ignored, a 0600 file, and set/show/clear through the CLI. The VM
  checks expiry across a restart.
- A harness driving `main()` with a fake clock showed "on" at 0 min, and "Override over" then "off" at 60 min.
- Login: 20 parallel wrong guesses check the password exactly TRIES times, and a negative Content-Length is refused.

**Impact:** None.

**Recommendation:** Optionally move the power-loop harness into tvlink-power's test, so that `main()`'s held
transitions are tested directly.

**Verification:** 1/1 upheld.

## Rejected during verification

None.

## Coverage

**Read:**

- In full: tvlink-console, tvlink-agent, tvlink-content, tvlink-power, tvlink-hotspot, tests/cli-test.sh,
  tests/vm-test.sh, tests/vm.sh, vm.yaml, vm-setup.sh, install.sh, .github/workflows/checks.yml,
  tvlink-console.sudoers, the main units and docs/testing.md.
- The tvlink CLI sections that matter here. `doctor()` was only skimmed.

**Tests run here (Python 3.13.18):**

- `python3 tvlink-power|agent|console|content|hotspot test`: all print ok.
- `tests/cli-test.sh`: "All passed", including the Lock section.
- shellcheck 0.11.0 on tvlink, install.sh, get.sh and tests/*.sh: clean.
- The CI line-length and no-em-dash checks: pass.
- The console test passed 5 runs in a row and 6 parallel runs, so there is no sign of flakiness.
- The VM suite could not run here: it needs Lima vz on an Apple-silicon Mac.

**Line coverage (coverage.py 7.18, branch mode):**

| Program | Coverage |
|---------|----------|
| tvlink-console | 66% |
| tvlink-agent | 41% |
| tvlink-content | 82% |
| tvlink-hotspot | 49% |
| tvlink-power | 76% |

**Harnesses (scratch only, the repo was not modified):**

- console API
- `tvlink update` with stubs
- status.js escaping (robust)
- `tvlink set` validation
- the reboot gate
- the agent recovery loop
- the power override expiry
- content sync edge paths

**Risk ranking of untested behaviour:**

1. Console API auth
2. Agent recovery
3. Update flow
4. Config injection through `--stdin`
5. Reboot gate
6. Hotspot and content loops
7. Sudoers drift

The CI overlayfs root (15-09) has to be fixed before the update and tunnel tests can run in CI.

**Not checked:** splash.html behaviour, get.sh internals beyond the VM tests, and real hardware paths (CEC, IR, USB,
nmcli).
