# 13. Python code quality and robustness

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

All five Python programs (tvlink-agent, tvlink-content, tvlink-hotspot, tvlink-power, tvlink-console): overly broad
exception handling that hides bugs, subprocess calls (shell=False, timeouts, check, text decoding errors), resource
leaks, unbounded reads, blocking calls without timeouts (urllib), duplicated logic across scripts that has diverged,
dead code, incorrect type assumptions, Python 3.13 deprecations. ruff and mypy were run from a scratch venv.

## Summary

8 confirmed findings: 0 critical, 0 high, 0 medium, 6 low, 2 info. 0 rejected.

Key takeaways:

1. Console subprocess timeouts kill only sudo; the root work continues in a systemd-run unit while the console
   reports failure, inviting concurrent retries.
2. The console's pre-auth HTTP server has unbounded resources: one thread per connection with a per-read timeout,
   and a rate limiter dict that never forgets IPs.
3. Exception handling is inconsistent across call sites (agent BrokenPipeError, fleet HTTPError body read, hotspot
   treating a failed `iw` as "nobody joined"), and the `tvlink show` parser exists in four diverged copies.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 13-01 | low | Console subprocess timeouts kill only sudo; root command keeps running | tvlink-console:222-230 |
| 13-02 | low | Login/claim rate limiter keeps one entry per client IP forever | tvlink-console:198-217 |
| 13-03 | low | Agent leaves BrokenPipeError from Browser.send uncaught at most call sites | tvlink-agent:262-274 |
| 13-04 | low | Pre-auth HTTP server: unbounded threads, per-read timeout | tvlink-console:862, 1446-1465 |
| 13-05 | low | Hotspot treats failed `iw` as "nobody joined"; install.sh lacks iw | tvlink-hotspot:136-137 |
| 13-06 | low | Fleet mode: error reading HTTP error body escapes Remote.call | tvlink-console:528-536 |
| 13-07 | info | Four diverged `tvlink show` parsers; no static checks in CI | tvlink-agent:125-127 et al. |
| 13-08 | info | tvlink-power shebang differs from other root-run programs | tvlink-power:1 |

## 13-01 Console subprocess timeouts kill only sudo, so the root command keeps running (low)

**Location:** tvlink-console:222-230, 252-253, 403, 414; tvlink:99-101

**Evidence:** tvlink() runs `[SUDO, "-n", CLI] + args` via `subprocess.run(..., timeout=timeout)` and returns
`False, "", str(e)` on `TimeoutExpired`. subprocess.run SIGKILLs only the direct child (sudo). The root CLI then
`exec systemd-run --quiet --pipe --wait ...` (tvlink:100), so the work runs in a transient unit nothing stops.
Reproduced with a nested bash: TimeoutExpired at 0.3 s, grandchild still completed. Long calls at risk: `set`
(300 s, first tunnel runs apt), `overlay on` (300 s, installs overlayroot), `update` (330 s, curl -m 300).

**Impact:** Console/API report failure for an operation that keeps running as root and usually succeeds. Retries can
run a second `tvlink set` concurrently (atomic renames limit this to a lost change). The error text exposes the
sudo argv to the admin. Later output from the unit is lost.

**Recommendation:** Report a timeout as "still running, check the logs", not as failure. Run long commands
asynchronously (named systemd-run unit, then poll), or use start_new_session=True and kill the process group, while
still stopping the unit by name. Do not echo str(TimeoutExpired) to clients.

**Verification:** 2/2 upheld (originally medium, lowered to low): mechanism confirmed, but only an authenticated
admin under slow conditions triggers it, and `update` is barely reachable.

## 13-02 The login and claim rate limiter keeps one entry per client IP forever (low)

**Location:** tvlink-console:198-217, 1046-1050, 1078-1083

**Evidence:** `_recent()` always assigns `self.fails[key] = [...]`, storing a key even when empty; nothing deletes
keys. blocked() runs for every login/claim POST with a valid CSRF token, and sessions are not tied to an IP. After
the global '*' cap trips, blocked() returns before PBKDF2, so each new address is cheap. Scratchpad: 10,000 calls
from distinct IPv6 addresses left 10,001 keys.

**Impact:** Unbounded memory growth (about 200 bytes per address) in a long-running console; eventual OOM restart
drops all sessions. Reachable via rotating IPv6 on the LAN or Cloudflare visitor IPs.

**Recommendation:** In blocked(), read with .get() without storing; delete keys whose list is empty in fail() and
blocked(). Alternatively cap the dict and evict the oldest entries.

**Verification:** 1/1 upheld: `_recent()` writes unconditionally and no code path removes keys.

## 13-03 The agent leaves BrokenPipeError from Browser.send uncaught at most call sites (low)

**Location:** tvlink-agent:262-274, 326-331, 404-419, 422-430, 440-443, 454-457

**Evidence:** send() calls `os.write(self.cmd_w, ...)`, which raises BrokenPipeError once Chromium exits (Python
ignores SIGPIPE). Only the request handler (391) and last-good screenshot (468) catch OSError. Page switch, health
check, recover, overlay push and Browser.load's closeTarget catch only `queue.Empty`, RuntimeError and value errors.
Reproduced with Browser(["true"]). The loop sees the reader's None sentinel only at the next tick.

**Impact:** The agent dies with a traceback instead of the "Browser exited" / return 1 path. systemd restarts it
either way, but the journal shows a crash and any future post-loop cleanup would be skipped.

**Recommendation:** In send(), catch OSError around os.write and raise RuntimeError("browser gone"), so existing
handlers cover it. Or add OSError to each tuple.

**Verification:** 1/1 upheld: the race between event drain and later sends is real; nothing above run() catches it.

## 13-04 The console's pre-auth HTTP server makes one thread per connection with no limit (low)

**Location:** tvlink-console:862, 1446-1448, 1455-1465

**Evidence:** `class Server(ThreadingHTTPServer)` with `daemon_threads = True` has no connection cap.
`Handler.timeout = 60` becomes a per-recv socket timeout, so one header byte every 59 s holds a thread forever.
Listens on '::' port 80 before any auth. The service sets no TasksMax or MemoryMax.

**Impact:** Anyone on the LAN or reaching the tunnel hostname can exhaust threads/memory with slow connections; the
console stops answering until they leave or the service restarts. The kiosk is unaffected.

**Recommendation:** Bound concurrent handlers (BoundedSemaphore in process_request or a fixed pool) and refuse when
full. Add an overall deadline for the request line and headers.

**Verification:** 1/1 upheld: no semaphore, no process_request override, timeout is per read.

## 13-05 The hotspot treats a failed `iw` call as "nobody joined", and install.sh does not install iw (low)

**Location:** tvlink-hotspot:31-38, 82, 136-137; install.sh:17-18

**Evidence:** `joined = up and bool(run("iw", "dev", DEV, "station", "dump")[1].strip())`; run() returns
(False, "") on OSError, timeout or non-zero exit, and the ok flag is ignored. decide() returns "retry" once
`up_s >= RETRY and not joined`, tearing down the AP for a 45 s attempt. install.sh's apt line omits iw; only
tests/vm-setup.sh:25 installs it, though tvlink also calls iw (tvlink:489, 593).

**Impact:** Without a working iw, the setup hotspot drops every 10 minutes even while a phone is mid-setup. The iw
failure itself is never logged. Stock Raspberry Pi OS ships iw.

**Recommendation:** Add iw to install.sh. Distinguish failure from empty output: on failure assume joined, or log
once.

**Verification:** 1/1 upheld: code path confirmed; the retry cycle logs "Hotspot on", but not the iw failure.

## 13-06 In fleet mode, an error while reading an HTTP error body escapes Remote.call as a raw OSError (low)

**Location:** tvlink-console:528-536, 985-994

**Evidence:** `text = err.read(65536)` runs inside `except urllib.error.HTTPError`. An exception raised there is not
caught by the sibling `except (OSError, http.client.HTTPException, ValueError)`. Remote.json, the screenshot call,
route() (ValueError, UnitError only) and do_GET/do_POST do not catch it.

**Impact:** A unit that sends 4xx/5xx headers then stalls or resets kills that request's handler with a traceback;
the browser gets a dropped connection instead of the "Can't Reach the Unit" page. Server keeps running.

**Recommendation:** Read the body in its own try, or via a helper that maps (OSError, HTTPException) to UnitError.

**Verification:** 1/1 upheld: sibling except clauses do not cover a handler body; no caller catches OSError.

## 13-07 Four copies of the `tvlink show` parser with two meanings for blank values; no static checks in CI (info)

**Location:** tvlink-agent:125-127, tvlink-content:264-266, tvlink-hotspot:41-44, tvlink-power:52-55,
.github/workflows/checks.yml

**Evidence:** agent and content keep blank values (`dict(line.split("=", 1) ...)`); hotspot and power drop them
(`if v`). Hotspot goes through run() and swallows failures; the others raise on timeout or missing CLI. `show`
prints `KEY=` for unset keys, so blanks are real. clock_ok()/CLOCK_FLOOR are duplicated in tvlink-agent:49,153 and
tvlink-power:47,128; read_status() in tvlink-agent:130 and tvlink-console:281. CI has no py_compile, pyflakes or
ruff. ruff and mypy found no real bugs today.

**Impact:** No live bug (callers use `.get(K) or default`), but a new `conf.get(K, default)` would behave
differently per program. A failed `tvlink show` silently disables the hotspot for the boot: exit 0, no log, and
Restart=on-failure does not fire.

**Recommendation:** Unify behaviour (drop blanks, check return codes everywhere; hotspot logs and exits non-zero on
failure). Add `python3 -m py_compile` plus pyflakes or a minimal ruff rule set to checks.yml.

**Verification:** 1/1 upheld: every factual claim matched the code; info is appropriate since no live bug exists.

## 13-08 tvlink-power's shebang differs from the other root-run Python programs (info)

**Location:** tvlink-power:1, tvlink:1025

**Evidence:** tvlink-power uses `#!/usr/bin/env python3`; the other four use `#!/usr/bin/python3 -s`. It runs as
root from systemd and from `sudo tvlink override` (`exec "${0%/*}/tvlink-power" override`), so it picks the first
python3 on PATH (/usr/local/bin first) and loads root's user site-packages.

**Impact:** No privilege boundary crossed (only root writes those paths), but a stray python3 in /usr/local/bin
(pip, pyenv) would run or break the power daemon, for example if it lacks the distro lgpio.

**Recommendation:** Use `#!/usr/bin/python3 -s` like the other programs.

**Verification:** 1/1 upheld: shebang, root execution paths and PATH order confirmed; nothing rewrites it.

## Rejected during verification

None.

## Coverage

Read in full: tvlink-agent (573 lines), tvlink-content (454), tvlink-hotspot (191), tvlink-power (546),
tvlink-console (1777). Also read the related service units (hotspot, power, content, console, fleet, kiosk), the
CLI paths the Python calls (check_conf/show normalization, systemd-run rerun under sudo, on/off/status, ir_send,
update, logs), install.sh's package list, power/IR docs and .github/workflows/checks.yml.

Commands run:

- `python3 <prog> test` for all five with `-W error::DeprecationWarning` on Python 3.13: all ok, no deprecations.
- ruff (E,F,B,S,UP,PL, line length 120) and mypy (--ignore-missing-imports --check-untyped-defs) on .py copies in a
  scratch venv: only stylistic, test-only or intentional hits.
- Scratchpad experiments confirming 13-01 (grandchild survives timeout), 13-02 (key growth), 13-03 (BrokenPipeError)
  and that preexec_fn with threads gives no warning on 3.13.

Ruled out after checking:

- Numeric/time settings are normalized in check_conf before `show`, so int() and time parsing cannot crash.
- All urllib calls have timeouts (content 30 s plus a trickle deadline; fleet 15 to 360 s).
- Reads are bounded (manifest 1 MiB, files by listed size and 1 GiB total, status.js 1 MiB with O_NOFOLLOW,
  request bodies 64 KiB, unit responses 16 MiB).
- No shell=True anywhere; all decoding uses errors='replace' except tv() in tvlink-power, whose output is ASCII.
- tvlink-hotspot's runtime directory is provided by RuntimeDirectory.
- Repeated IR wakes after a power cut in manual modes are documented behaviour.

Not checked: behaviour on real Raspberry Pi hardware (Chromium DevTools pipe, gpiozero, nmcli/iw output), the VM
tests, and real sudo behaviour (13-01 rests on SIGKILL semantics plus the scratchpad reproduction).
