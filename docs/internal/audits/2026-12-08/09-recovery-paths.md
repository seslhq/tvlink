# 09. Self-recovery and watchdog logic

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Crash, freeze and error-page detection and return to splash; browser restart logic; hardware watchdog config;
nightly reboot and its skip-while-down rule (tvlink-reboot.*); tvlink-lastgood.* timer; tvlink-net.service;
recovery after a power cut mid-write; network loss during update or sync; restart loops and StartLimit exhaustion
leaving the unit dead; states where the TV shows a browser error or blank screen forever.

## Summary

| Severity | Count |
|----------|-------|
| High     | 0     |
| Medium   | 2     |
| Low      | 6     |

Key takeaways:

1. The nightly reboot gate cannot tell a local network fault from a board outage, so a fault only a reboot clears
   (wedged Wi-Fi, stuck NetworkManager) can persist for up to 7 days.
2. Updates replace binaries in place with no fsync or sync; a power cut within about 30 s can leave zero-length
   programs and a kiosk restart loop with a black screen that needs manual repair.
3. Browser recovery has gaps: 5xx pages during an outage are kept on screen, probe/browser disagreement loops
   forever with no backoff, and a crash inside the 60 s rate limit is dropped.

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 09-01 | Medium | Nightly reboot skipped up to a week when the unit's own network is broken | tvlink:992-997, tvlink-reboot.service:8-10 |
| 09-02 | Medium | Update replaces binaries without fsync; power cut can leave empty programs and a black screen | install.sh:48-60,107-113, tvlink:834 |
| 09-03 | Low | 5xx error page loaded during an outage is never recovered and labelled 'Cached' | tvlink-agent:169-173,218-226, tvlink:254-259 |
| 09-04 | Low | No backoff when handover probe and Chromium disagree: endless splash/error/restart cycle | tvlink:171,254, splash.html:184-191, tvlink-agent:218-226,433-436 |
| 09-05 | Low | HEAD-only probe: a board that rejects HEAD with 5xx is never shown | tvlink:171,254,997 |
| 09-06 | Low | Tab crash within 60 s of the previous recovery is discarded | tvlink-agent:223-224,350,367,427-431 |
| 09-07 | Low | Setup hotspot never retries real Wi-Fi while any device stays associated | tvlink-hotspot:76-82,136-137 |
| 09-08 | Low | Nightly reboot gate ignores a running tvlink update | tvlink:996, tvlink:834 |

## 09-01 Nightly reboot skipped up to a week when the unit's own network is broken (Medium)

**Location:** tvlink:992-997, tvlink-reboot.service:8-10

**Evidence:** `check` ends with
`[ "$SOURCE" = folder ] || [ -z "$BOARD_URL" ] || ((${up%.*} > 604800)) || board_up`. `board_up` (tvlink:171) is
only `curl -I` with a code below 500. No default-route or link check, although the status loop already makes that
distinction (`ip -4 route show default`, tvlink:258). Running `tvlink check` with uptime 7200 s and an unreachable
board exits 7, so ExecCondition skips the reboot without failing the unit.

**Impact:** Faults only a reboot clears (brcmfmac firmware crash, stuck NetworkManager or DHCP, tvlink-net hitting
its 20 s timeout so Wi-Fi profiles never load) make every nightly probe fail, so the reboot is skipped for up to 7
days. The watchdog covers only a hung kernel and the hotspot shares the same radio. The unit is unreachable remotely
for that period. With SOURCE=auto and local files the skip protects nothing, yet still applies.

**Recommendation:** Skip only when the network is up and the board is down. Reboot when there is no default route,
the hotspot is up, or NetworkManager reports no connection. Also reboot when SOURCE=auto and `content` returns files.

**Verification:** 3/3 upheld (original: high). Mechanism confirmed; skip is a documented tradeoff and a missing route
does not always mean a local fault, so bounded impact rates medium.

## 09-02 Update replaces binaries without fsync; power cut can leave empty programs and a black screen (Medium)

**Location:** install.sh:48, install.sh:52-54, install.sh:60, install.sh:107-113, tvlink:834

**Evidence:** `install -m 755 tvlink tvlink-power tvlink-agent ... /usr/local/bin/`. strace of coreutils install
shows `unlinkat` then `openat(O_WRONLY|O_CREAT|O_EXCL)`, no fsync, no rename. ext4 auto_da_alloc does not cover
unlink-then-create. install.sh never calls `sync` and restarts services immediately. `tvlink update` runs this path
via `systemd-run`. tvlink:91 already uses `sync` around config writes, so the omission is inconsistent.

**Impact:** A power cut within the writeback window (about 5-30 s) after an update can leave binaries and unit files
zero-length. tvlink.service then fails with 203/EXEC and, with Restart=always, RestartSec=5 and
StartLimitIntervalSec=0, loops forever; Conflicts=getty@tty1 leaves the TV black. Console and agent are dead too, so
only SSH, Pi Connect or re-imaging fixes it. A site power blip during a fleet update can hit many units.

**Recommendation:** Write each file to a temp name in the same directory, fsync, rename over the target, fsync the
directory; or at minimum run `sync` once after all files are installed and before restarting services. Apply the
same to unit files and splash.html. Optionally stage a versioned folder and switch a symlink.

**Verification:** 2/2 upheld. Code and strace confirm unsafe replace with no sync; narrow window but manual-repair
outcome, so medium.

## 09-03 5xx error page loaded during an outage is never recovered and labelled 'Cached' (Low)

**Location:** tvlink-agent:218-226, tvlink-agent:169-173, tvlink:254-259

**Evidence:** `recover()` treats `code >= 500` as broken only when `state == "ready"`. Once the 60 s probe sees the
outage, state is `waiting` with code 5xx. If the board page reloads itself while the origin is down, the proxy's
502/52x HTML page is committed, `recover()` returns None (the built-in test at tvlink-agent:524 asserts this), and
`badge()` shows 'Cached HH:MM'.

**Impact:** For the whole outage the TV shows a full-screen proxy error page labelled as cached content. A
chrome-error page in the same situation goes back to splash and the last good screen, so handling is inconsistent.

**Recommendation:** Treat any top-level document with responseStatus >= 500 as broken regardless of state and
navigate to the splash, keeping the once-a-minute limit and 3-in-10-minutes rule.

**Verification:** 2/2 upheld (original: medium). Code path confirmed; gating is documented, needs a self-reloading
page during an outage and self-heals, so low.

## 09-04 No backoff when handover probe and Chromium disagree: endless splash/error/restart cycle (Low)

**Location:** tvlink:171, tvlink:254, splash.html:184-191, tvlink-agent:218-226, tvlink-agent:433-436,
tvlink.service:8,27-28

**Evidence:** The splash hands over when a curl HEAD (system CA store) returns below 500. Chromium then GETs with its
own verifier. If curl succeeds and Chromium fails, `recover()` sends it to the splash, which navigates away at once
(`away` starts at 0 per document). The 4th recovery in 10 min returns 'restart', the agent exits 1, cage exits and
systemd restarts the kiosk. `recoveries` is in memory only, so the cycle restarts from scratch. Triggers: a private
CA trusted by curl but not Chromium (fresh HOME, no NSS DB), or a server answering HEAD 200 and GET 5xx.

**Impact:** Endless alternation between splash and error, kiosk teardown and HDMI drop every few minutes; nightly
reboot still runs. Only trace is in the journal.

**Recommendation:** Persist failure state across kiosk restarts (a file in /run outside the RuntimeDirectory); after
N failed handovers for the same URL back off exponentially and keep splash or last good screen with a message. Probe
with GET (`-r 0-0` or `-X GET`) to match Chromium.

**Verification:** 2/2 upheld (original: medium). Loop confirmed in code; trigger is operator misconfiguration where
the board is broken anyway, so low.

## 09-05 HEAD-only probe: a board that rejects HEAD with 5xx is never shown (Low)

**Location:** tvlink:171, tvlink:254, tvlink:997

**Evidence:** `board_up() { code=$(curl -sS -o /dev/null -I -m 10 -w '%{http_code}' "$BOARD_URL") && [ "$code" -lt 500 ]; }`.
Servers without HEAD support answer 501 (e.g. Python BaseHTTPRequestHandler with no do_HEAD), so every probe fails.

**Impact:** A board that works in any browser never appears; the splash says waiting, board_switch rejects it, and
the nightly reboot is skipped for a week at a time.

**Recommendation:** Probe with GET and discard the body, or fall back to GET on 405/501.

**Verification:** 1/1 upheld. No GET fallback anywhere; narrow trigger since most servers answer HEAD below 500.

## 09-06 Tab crash within 60 s of the previous recovery is discarded (Low)

**Location:** tvlink-agent:350, tvlink-agent:367, tvlink-agent:223-224, tvlink-agent:427-431

**Evidence:** `crashed = False` is reset each loop pass and set only by `Inspector.targetCrashed` in that pass. If the
60 s limit makes `recover()` return None, the crash is lost: `recover([100],140,True,...)` gives ([100], None), and
the next pass with stale href/page_status also gives None. Only the hung path remains, and an error reply from
Runtime.evaluate is swallowed at 429-430 so `misses` stays 0. The health check is also paused while HDMI is off.

**Impact:** A repeat renderer crash (e.g. OOM) leaves 'Aw, Snap' on screen for at least 60-90 s, or forever if
evaluate errors rather than hangs.

**Recommendation:** Keep a `crash_pending` flag across passes until a recovery runs, or set href to a sentinel on
targetCrashed.

**Verification:** 1/1 upheld. Crash dropping confirmed; the "forever" case depends on Chromium behaviour not
verifiable here.

## 09-07 Setup hotspot never retries real Wi-Fi while any device stays associated (Low)

**Location:** tvlink-hotspot:76-82, tvlink-hotspot:136-137

**Evidence:** `decide()` returns "retry" only if `up_s >= RETRY and not joined`, where `joined` is a non-empty
`iw dev wlan0 station dump`. The password is reused for the whole offline spell (`psk = psk or password()`), so a
phone that joined once rejoins automatically. No uptime cap exists.

**Impact:** A nearby phone that remembers the network keeps the radio in AP mode; the unit does not rejoin site
Wi-Fi after it is fixed. With a remote board, the reboot that would reset it is skipped for up to a week (09-01).

**Recommendation:** Retry known networks at least every 30-60 min even with a station joined, or retry when stations
have been idle for several minutes.

**Verification:** 1/1 upheld. Core confirmed; impact bounded to about a week by the reboot gate rather than forever.

## 09-08 Nightly reboot gate ignores a running tvlink update (Low)

**Location:** tvlink:996, tvlink:834

**Evidence:** `check` only tests `systemctl is-active apt-daily-upgrade.service`. `tvlink update` runs install.sh as
transient unit `tvlink-update`, which can take minutes (apt-get update retries up to 5 min at install.sh:15). The
reboot at 03:30 stops it partway.

**Impact:** A half-applied install (new binaries, old unit files, no daemon-reload) or, less likely, an interrupted
dpkg run.

**Recommendation:** In `check`, also skip while `tvlink-update.service` is active or activating.

**Verification:** 1/1 upheld. No guard on tvlink-update; needs overlap with the timer and rerunning fixes it.

## Rejected during verification

None.

## Coverage

Read in full: tvlink (status_loop, kiosk/browser, set_mode, check, lastgood, update, atomic/boot_write, net),
tvlink-agent, tvlink-power, tvlink-hotspot, tvlink-content (sync and main loop), splash.html, install.sh, get.sh,
all *.service and *.timer files and the udev rule. Relevant parts of tvlink-console (write_file, update and reboot
paths) and the recovery, reboot and watchdog sections of docs/design.md and docs/configuration.md.

Commands run:

- `python3 <prog> test` for tvlink-agent, tvlink-power, tvlink-content, tvlink-hotspot: all ok.
- `recover()` called directly to confirm a crash inside the 60 s window is dropped.
- `tvlink check` with uptime 7200 s and an unreachable BOARD_URL: exits 7, reboot skipped.
- strace of coreutils `install`: unlink then O_EXCL create, no fsync.

Checked and found OK:

- StartLimit: no unit can exhaust its limit (tvlink.service has StartLimitIntervalSec=0; others use RestartSec >= 5).
- Agent restart path: exit 1, cage exits, systemd restarts the kiosk.
- Hardware watchdog: RuntimeWatchdogSec=15, RebootWatchdogSec=10min, within Pi limits.
- tvlink-content sync is atomic (temp set, os.sync, symlink rename; interrupted sets pruned next run).
- Conf, boot-file, override and console-state writes are durable (fsync or sync, then rename).
- Planned-reboot marker handling and the lastgood copy.

Not verifiable without a Pi or Chromium:

- How Chromium answers Runtime.evaluate on a crashed target (decides 09-06 duration).
- Whether a given Chromium build distrusts a CA the system store trusts (one trigger for 09-04).
