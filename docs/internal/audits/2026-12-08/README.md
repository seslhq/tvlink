# tvlink audit run, 2026-12-08

Branch: `claude/kind-cerf-q7d7v7`

Resolution log: [FIXES.md](FIXES.md) records how each finding was fixed, mitigated or documented.

## Method

This run covers 19 independent audits, each focused on one area of the codebase. One to three skeptic reviewers then tried to disprove every finding, with more reviewers for more severe findings. Only findings that held up are counted below. Each report lists its rejected findings and the reason each one was dropped.

## Audits

| # | Report | Title | Critical | High | Medium | Low | Info | Rejected |
|---|--------|-------|---------:|-----:|-------:|----:|-----:|---------:|
| 01 | [01-console-privilege-boundary.md](01-console-privilege-boundary.md) | Console privilege boundary (sudoers + tvlink root commands) | 0 | 0 | 0 | 2 | 0 | 0 |
| 02 | [02-console-web-api.md](02-console-web-api.md) | Console web UI and JSON API security | 0 | 0 | 0 | 4 | 1 | 0 |
| 03 | [03-config-injection.md](03-config-injection.md) | Config file parsing and value injection | 0 | 0 | 1 | 5 | 0 | 0 |
| 04 | [04-content-sync.md](04-content-sync.md) | Content sync, USB content and manifest handling | 0 | 0 | 0 | 4 | 0 | 0 |
| 05 | [05-update-chain.md](05-update-chain.md) | Install and update chain integrity | 0 | 0 | 1 | 2 | 2 | 0 |
| 06 | [06-systemd-hardening.md](06-systemd-hardening.md) | systemd unit hardening | 0 | 0 | 0 | 5 | 2 | 1 |
| 07 | [07-hotspot-fleet-tunnel.md](07-hotspot-fleet-tunnel.md) | Setup hotspot, fleet console and tunnel | 0 | 0 | 0 | 4 | 3 | 0 |
| 08 | [08-local-attack-surface.md](08-local-attack-surface.md) | Local attack surface: kiosk user, Chromium, files and permissions | 0 | 0 | 1 | 2 | 1 | 0 |
| 09 | [09-recovery-paths.md](09-recovery-paths.md) | Self-recovery and watchdog logic | 0 | 0 | 2 | 6 | 0 | 0 |
| 10 | [10-power-cec.md](10-power-cec.md) | TV power control correctness (tvlink-power) | 0 | 0 | 0 | 6 | 2 | 0 |
| 11 | [11-sd-wear-readonly.md](11-sd-wear-readonly.md) | SD card wear, atomic writes and read-only root | 0 | 0 | 2 | 2 | 1 | 0 |
| 12 | [12-concurrency.md](12-concurrency.md) | Concurrency, locking and races | 0 | 0 | 1 | 6 | 1 | 0 |
| 13 | [13-python-quality.md](13-python-quality.md) | Python code quality and robustness | 0 | 0 | 0 | 6 | 2 | 0 |
| 14 | [14-bash-quality.md](14-bash-quality.md) | Bash code quality and robustness | 0 | 0 | 0 | 6 | 4 | 0 |
| 15 | [15-test-coverage.md](15-test-coverage.md) | Test coverage gaps | 0 | 0 | 0 | 6 | 4 | 0 |
| 16 | [16-ci-supply-chain.md](16-ci-supply-chain.md) | CI configuration and supply chain | 0 | 0 | 0 | 2 | 6 | 1 |
| 17 | [17-runtime-dependencies.md](17-runtime-dependencies.md) | Runtime dependencies and platform risk | 0 | 0 | 2 | 3 | 1 | 2 |
| 18 | [18-docs-drift.md](18-docs-drift.md) | Documentation drift | 0 | 0 | 0 | 4 | 6 | 0 |
| 19 | [19-threat-model.md](19-threat-model.md) | Security policy and threat model | 0 | 0 | 0 | 8 | 1 | 0 |
| | **Total** | | **0** | **0** | **10** | **83** | **37** | **4** |

Two of the 10 medium findings share a root cause (install.sh replaces files non-atomically, found by both 05 and 09), so there are 9 distinct medium issues.

## Priority fixes

### Critical and high

None. No audit reported a critical or high finding that survived verification.

### Medium findings by theme

#### Update and install robustness

- **install.sh replaces live files non-atomically and never syncs** (audits 05 and 09, same root cause). A power cut soon after an update can leave empty or truncated binaries, units, sudoers or rules files. Because the kiosk keeps restarting, a broken binary gives a black screen that never recovers.
  Location: `install.sh:46`, `install.sh:48`, `install.sh:52-54`, `install.sh:57`, `install.sh:60`, `install.sh:107-113`, `tvlink:834`.
  Fix: install each file to a temporary name in the same directory, fsync it, then rename it over the target. At minimum, run `sync` after all files are installed and before services restart.
- **Staged updates have no fixed set of versions** (audit 17). UPDATE_DAY units install whatever is newest that night, so a bad package reaches them as fast as it reaches canaries.
  Location: `install.sh:65-71`, `install.sh:22-26`, `docs/design.md:151-152`, `docs/operations.md:55-56`.
  Fix: tie each stage to the versions the canaries approved, or to a minimum package age or a dated snapshot mirror, not only to the timer. Add a fleet-wide hold action.
- **Cloudflare apt key is trusted on first use and never refreshed** (audit 17). A key problem then makes every `install.sh` rerun (`tvlink update`) fail.
  Location: `tvlink:612-621`, `install.sh:15`.
  Fix: check the key against a fingerprint shipped in the repo, refresh it on every install.sh run, and make a failing cloudflared source only a warning, not a failed core `apt-get update`.

#### Self-recovery

- **Nightly reboot is skipped for up to a week when the unit's own network is broken** (audit 09). A local fault that a reboot would fix can last up to 7 days.
  Location: `tvlink:992-997`, `tvlink-reboot.service:8-10`.
  Fix: skip the reboot only when the network is up and the board is down. Reboot anyway when there is no default route, the hotspot is up, or local content is already showing.

#### SD card and read-only root

- **A content sync that keeps failing rewrites the same files to the SD card on every retry** (audit 11).
  Location: `tvlink-content:175-201`, `tvlink-content:283-291`.
  Fix: keep verified downloads across failed attempts (staging folder or sha256 cache) and stop re-downloading while the manifest is unchanged since the last failure.
- **Under the read-only root, token revocations and `tvlink console reset` are undone at reboot, and a unit claimed under the overlay returns to claim mode every night** (audit 11).
  Location: `tvlink-console:151-157`, `tvlink-console:1273-1276`, `tvlink-console:1439-1442`, `tvlink-console:681-718`, `tvlink:854-862`, `tvlink:527-556`.
  Fix: refuse or warn about password and token changes and `console reset` while the overlay is on, refuse `tvlink overlay on` while the console is unclaimed, and document the behaviour.

#### Secrets exposure on the unit

- **Local-content index.html runs at file:// and can read /run/tvlink/status.js** (audit 08). That file holds the board link key, the console claim code and the hotspot password, and the page can send them off the unit.
  Location: `tvlink:239-245`, `tvlink:211-226`, `splash.html:108,114-115,130,161-162`, `tvlink-content:41,66-68`, `tvlink:322-324`.
  Fix: keep secrets out of any file a file:// page can load (have tvlink-agent pass them to the splash over CDP), and show local content in a sandboxed iframe or from a separate origin.

#### Config handling

- **A BOARD_URL containing `[ ]` or `{ }` passes validation, but curl treats them as glob patterns, so board_up always fails** (audit 03).
  Location: `tvlink:171`, `tvlink:129-130`, `tvlink:908-909`, `tvlink:250`, `tvlink:995`.
  Fix: pass `-g` (`--globoff`) to every curl call that takes a config-derived URL.

#### Concurrency

- **Two USB volumes mounting at once stack on /run/tvlink-usb, and then neither can be unmounted** (audit 12).
  Location: `tvlink:641-660`, `tvlink-usb@.service:10-14`, `90-tvlink-usb.rules:5-6`, `tvlink:664-667`.
  Fix: take a `flock` across the check, mount and unmount steps in `usb()`, and compare each line of the `findmnt` output on unmount.

## Later audits

| # | Report | Title | Critical | High | Medium | Low | Info |
|---|--------|-------|---------:|-----:|-------:|----:|-----:|
| 20 | [20-unit-recovery.md](20-unit-recovery.md) | Recovering an unresponsive unit on a locked-down site | 0 | 4 | 7 | 4 | 1 |
| 21 | [21-lean.md](21-lean.md) | Lean: what can be deleted or made smaller | 0 | 3 | 1 | 18 | 0 |
