# Audit resolution log, 2026-12-08 audit

The findings in this folder were fixed in sequential clusters on branch `claude/kind-cerf-q7d7v7`. Each cluster
was reviewed independently, and review issues were fixed in further rounds before the cluster was committed. A final
sweep checked for missed findings and open review issues.

Commits (`git log main..HEAD --oneline`):

```
c99d311 Show the TV's own badge in the fleet and add the security model
b2c7d56 Pin the CI image, verify units and sudoers, test the API and loops
86c67b3 Wait past the unit's save limit in the fleet and document get.sh's OS check
9d9d92e Sandbox the root services and kiosk, and load Wi-Fi before network-online
14f937a Keep the USB lock from mount's FUSE daemon and rewrap testing.md
02dafa7 Keep the power-cut settle window when a manual override is in force
d24a076 Bound the setup hotspot's hold and treat iw failure as unknown
779df9f Back off failing pages and reboot when the unit's own network is down
6e98acb Read tvlink show without newline translation and drop control characters
a6d5709 Match cloudflared's socket by both addresses and ports
a9bccdf Keep secrets and screenshots off other local accounts
737faff Make the shared lock root-only so other users cannot hold it
9314819 Add audit reports: 19 audits with verified findings
```

Statuses: fixed (code or docs changed so the finding no longer holds), duplicate (same root cause as another
finding, resolved there), mitigated (risk reduced, residual listed below), documented (kept on purpose and
described), no change (informational, nothing to do), open (not addressed). Totals: 91 fixed, 17 duplicate,
11 mitigated, 8 documented, 3 no change, 0 open.

A review regression left open by the console cluster (three docs prose lines over 120 columns in docs/console.md
and docs/testing.md) was fixed by later rewrapping and confirmed in the final sweep. The CI width check now covers
Markdown, so it cannot come back unnoticed.

Two cross-group regressions were found and fixed later. The root-only CEC lock (737faff) with 12-03's checked lock
(02dafa7) made `tvlink status` without sudo always say `unknown`, and `tvlink on|off` say "CEC busy": only root now
takes the CEC lock. 06-06's drop-in fixed sudo on systemd before 254, but `tvlink` still passed systemd-run's
`--expand-environment=no`, new in 254: there it now doubles each `$` instead. tests/cli-test.sh covers both.

A later cross-group review found staged updates' hold list (`53tvlink-stage`) outliving a reinstall of a commit from
before them, and the fixes that followed (a block in `52tvlink`, a lock of its own) brought more. Superseded: the
hold list was removed altogether (see [Staged-updates gate removed](#staged-updates-gate-removed)).

13-05's iw log line (d24a076) said "iw lists the hotspot's phones again" each time the hotspot went down, though iw
was not run while it was down: with iw still broken, the journal alternated between the two lines. The hotspot now
logs an iw change only on a tick where it ran iw; tvlink-hotspot's test mode covers it.

## Findings

| ID | Severity | Title | Status | Resolution |
|----|----------|-------|--------|------------|
| 01-01 | Low | `update *` lets tvlink-console run any code as root, so the sudo allow-list contains nothing | duplicate | Same root cause as 05-04, handled there (737faff) |
| 01-02 | Low | Wi-Fi PSKs written by root into a world-readable conf, readable by the kiosk user | documented | Wi-Fi passwords stay on the FAT boot partition by design; documented in design.md, configuration.md and tvlink.conf.example (a9bccdf) |
| 02-01 | Low | Any client can lock the owner out of login and claim by spending the global failure cap | fixed | Per-client blocks, a known-browser cookie with its own bucket, claims slowed not refused, anonymous sessions not stored (a6d5709) |
| 02-02 | Low | No Host or Origin validation, so DNS rebinding reaches the console | fixed | host_allowed() returns 421 for unknown Host; foreign Origin on non-GET gets 403; Cf-Connecting-IP trusted only from cloudflared (a6d5709) |
| 02-03 | Low | Non-ASCII CSRF token makes compare_digest raise TypeError (dropped connection, traceback) | fixed | same() compares UTF-8 bytes; route() catch-all answers 500 (a6d5709) |
| 02-04 | Low | Unbounded thread-per-connection server (slowloris) and limiter map that never shrinks | fixed | Connection caps (64 total, 16 per address), 30 s request deadline, bounded limiter memory (a6d5709) |
| 02-05 | Info | Any console credential means root; on the LAN password and cookie go over plain HTTP | mitigated | Password asked again for Update and New Token; reset --tokens; plain-HTTP warning; loopback-only drop-in documented (a6d5709) |
| 03-01 | Medium | BOARD_URL with `[ ]` or `{ }` is accepted but curl globs it | fixed | board_up runs curl -g so [ ] and { } are not globbed (6e98acb) |
| 03-02 | Low | Values containing `'` are always refused (SSIDs, passphrases) | fixed | Apostrophes allowed in values; round trip tested (6e98acb) |
| 03-03 | Low | Python `splitlines()` lets a value inject keys bash never sees | fixed | Python read_conf reads bytes and splits at \n only; check_conf resets values with control characters (6e98acb) |
| 03-04 | Low | Wi-Fi PSKs in a world-readable file on the FAT boot partition | mitigated | Local pages are http from loopback and cannot open file://; the FAT exposure is accepted (see 01-02) (a9bccdf) |
| 03-05 | Low | Documented CLI puts tunnel token or PSK on sudo's logged cmdline | fixed | Docs pass secrets with set --stdin; tvlink set warns when a secret is a command-line argument (6e98acb) |
| 03-06 | Low | WIFI?_PSK length checked in characters, not bytes | fixed | PSK length counted in bytes (8 to 63) and a 64-hex-digit key accepted (6e98acb) |
| 04-01 | Low | Local index.html can read secrets in /run/tvlink/status.js | duplicate | Same root cause as 08-01, fixed there (a9bccdf) |
| 04-02 | Low | Stacked FAT mounts at /run/tvlink-usb are never unmounted | duplicate | Same root cause as 12-01, fixed there (14f937a) |
| 04-03 | Low | Deeply nested manifest raises RecursionError and crash-loops tvlink-content | fixed | RecursionError reported as a nested-manifest error and a failed sync (14f937a) |
| 04-04 | Low | No free-space check before sync (up to ~2 GiB on root fs) | fixed | Free-space check with a 512 MB reserve before any download (14f937a) |
| 05-01 | Medium | Non-atomic, unsynced replacement of live programs and units | fixed | install.sh stages each file as TARGET.tvlink-new, syncs, renames over the target and syncs before daemon-reload and restarts (737faff) |
| 05-02 | Low | No rollback or kept previous version; console restart is unconditional | fixed | Previous files kept in /var/lib/tvlink/prev and restored by an EXIT trap if a step fails or the console does not stay up; last-install shown by doctor and Status (737faff) |
| 05-03 | Low | `tvlink update` allows https-to-http redirects; no shared install lock | fixed | curl --proto =https --proto-redir =https; install.sh holds the shared /run/tvlink.lock; update refuses while an install runs (737faff) |
| 05-04 | Info | Console login or token can install root code from any URL and ref | mitigated | Update takes only a commit through the upstream archive URL and checks the pax commit; docs say console access equals root and fork commits are served too (737faff) |
| 05-05 | Info | Authenticity rests only on TLS to GitHub; unpinned `main`, TOFU hash | documented | No signing infrastructure; commit pinning, pax commit check and https-only added; trust described in operations.md and design.md (737faff) |
| 06-01 | Low | Console unit skips sudo-compatible hardening; stated reason does not hold | fixed | Console unit gains sudo-compatible protections; design.md reason corrected (9d9d92e) |
| 06-02 | Low | Root services power, net, hotspot, lastgood unsandboxed; `/run/user` reason stale | fixed | power, net, hotspot and lastgood units sandboxed; stale /run/user reason replaced (9d9d92e) |
| 06-03 | Low | Kiosk unit lacks NoNewPrivileges and RestrictSUIDSGID | fixed | Kiosk unit gains NoNewPrivileges, RestrictSUIDSGID and kernel protections (9d9d92e) |
| 06-04 | Low | tvlink-tunnel has no syscall filter or remaining cheap protections | fixed | Tunnel unit gains a @system-service syscall filter and other protections (9d9d92e) |
| 06-05 | Low | Conf Wi-Fi profiles load after network-online.target can be reached | fixed | tvlink-net ordered before network-online and waits up to 15 s with nm-online (9d9d92e) |
| 06-06 | Info | systemd < 254 (bookworm, `--force`): ProtectHostname=yes sets NNP and breaks console sudo | fixed | install.sh adds a drop-in that relaxes the console unit on systemd older than 254 (9d9d92e) |
| 06-07 | Info | tvlink-content and tvlink-fleet well sandboxed; a few cheap directives missing | fixed | Content and fleet units gain the remaining cheap directives (9d9d92e) |
| 07-01 | Low | Anyone who can reach the console can lock every user out of login and claim | duplicate | Same global-cap lockout as 02-01, fixed there (a6d5709) |
| 07-02 | Low | Hotspot PSK shown publicly and console is plain HTTP on it (evil twin or sniffing) | mitigated | Hotspot state file root:kiosk 0640; password on the TV and plain HTTP on the hotspot documented (a9bccdf) |
| 07-03 | Low | A joined station keeps the hotspot up forever; Wi-Fi never retried; PSK reused | fixed | 30 min HOLD cap retries known networks; a fresh password on every start (d24a076) |
| 07-04 | Low | Fleet console trusts Cf-Connecting-IP from every client (loopback-only listener) | fixed | peer_uid() matches the full address pair in /proc/net/tcp{,6} against cloudflared's socket (a6d5709) |
| 07-05 | Info | Unclaimed unit: public claim code plus console on every interface gives bystanders root | duplicate | Fixed by the claim time limit under 19-02 (a6d5709) |
| 07-06 | Info | Unit console not loopback-only; Access protects only the tunnel path | mitigated | Host validation (02-02) and a documented loopback-only drop-in; console listens on every interface by design (a6d5709) |
| 07-07 | Info | Fleet trust model: pull-only bearer tokens that each equal root, http units allowed | mitigated | http:// unit URLs need Plain HTTP ticked; token power and revocation documented; no token scopes (a6d5709) |
| 08-01 | Medium | Local-content index.html at file:// can read status.js secrets and send them off the unit | fixed | Local content is served by a loopback-only content server in tvlink-agent, not file:// (a9bccdf) |
| 08-02 | Low | Documented tunnel-token command puts the token on sudo's command line (logged, visible in ps) | duplicate | Same issue as 03-05, fixed there (6e98acb) |
| 08-03 | Low | Claim code is readable by every local account, which allows claim then root via `tvlink update` | fixed | Claim file root:kiosk 0640, status.js under umask 027 in a 0750 /run/tvlink (a9bccdf) |
| 08-04 | Info | Screenshots of the live board are world-readable, in RAM and on the card | fixed | Screenshots and the lastgood copy are 0640; docs fetch them with sudo (a9bccdf) |
| 09-01 | Medium | Nightly reboot skipped up to a week when the unit's own network is broken | fixed | Nightly reboot skipped only when the network is up and the board is down (new net_up()) (779df9f) |
| 09-02 | Medium | Update replaces binaries without fsync; power cut can leave empty programs and a black screen | duplicate | Same root cause as 05-01, fixed there in install.sh (737faff) |
| 09-03 | Low | 5xx error page loaded during an outage is never recovered and labelled 'Cached' | fixed | A top-level 5xx page counts as broken and goes back to the splash (779df9f) |
| 09-04 | Low | No backoff when handover probe and Chromium disagree: endless splash/error/restart cycle | fixed | Recovery state survives Chromium restarts; backoff from 60 s to 30 min shown on the splash (779df9f) |
| 09-05 | Low | HEAD-only probe: a board that rejects HEAD with 5xx is never shown | fixed | board_up retries with GET when HEAD gets a 5xx (779df9f) |
| 09-06 | Low | Tab crash within 60 s of the previous recovery is discarded | fixed | A tab crash stays pending until a recovery runs (779df9f) |
| 09-07 | Low | Setup hotspot never retries real Wi-Fi while any device stays associated | duplicate | Same root cause as 07-03, fixed there (d24a076) |
| 09-08 | Low | Nightly reboot gate ignores a running tvlink update | duplicate | Same gap as 12-07, fixed there (737faff) |
| 10-01 | Low | A CEC TV that stops answering status queries while on gets its input taken every 5 minutes | fixed | Silent TV rechecked after 30 s; after two misses tvlink wake sends Image View On only (02dafa7) |
| 10-02 | Low | A failed wake at the start of on-time is never retried for IR or silent TVs; tv() ignores failures | fixed | tv() reports failed sends; Power.send() retries with a growing wait while still wanted (02dafa7) |
| 10-03 | Low | An override set before the clock is trusted takes its end time from the wrong clock | fixed | override() refuses while the clock is not set; clearing still works (02dafa7) |
| 10-04 | Low | The post-power-cut wake in manual modes is dropped after a single tvlink timeout | fixed | STARTED stores a monotonic deadline so a restart continues the wake or settle window (02dafa7) |
| 10-05 | Low | PLANNED/STARTED power-cut markers go wrong while POWER_METHOD=none or after a method change | fixed | after_power_cut() runs before the POWER_METHOD=none return (02dafa7) |
| 10-06 | Low | MOTION_PIN is not checked against IR pins or the GPIO range; a conflict silently disables motion wake | fixed | MOTION_PIN limited to GPIO 2 to 27 and checked against IR pins; doctor shows sensor state (02dafa7) |
| 10-07 | Info | Manual modes: after a power cut with an untrusted clock, an 'off' override is ignored and the loop blocks up to 10 min | fixed | An override in a manual mode cancels the wake but keeps the settle window; sim cases added (02dafa7) |
| 10-08 | Info | The built-in test does not exercise main(); it re-implements the loop | fixed | Loop moved into a Power class driven by the self-test (02dafa7) |
| 11-01 | Medium | Failing content sync rewrites the whole set on every retry | fixed | Verified files kept in content/.verified and reused on the next try (14f937a) |
| 11-02 | Medium | Token revocations and console reset revert under the overlay | mitigated | overlay on refuses without a console password; resets and revocations under the overlay warn they last until reboot (14f937a) |
| 11-03 | Low | `edid capture/clear` under overlay desyncs cmdline.txt and firmware | fixed | edid capture and clear refuse under the read-only overlay (14f937a) |
| 11-04 | Low | Root state files renamed into place without fsync | fixed | settle() helper syncs, renames and syncs again; used by atomic(), tunnel token, ir, edid, lastgood and the key; console fsyncs the folder (737faff) |
| 11-05 | Info | Volatile journal not enforced; console logs every request | fixed | journald drop-in with volatile storage; console logs only 5xx (14f937a) |
| 12-01 | Medium | Concurrent USB mounts stack on /run/tvlink-usb and cannot be unmounted | fixed | usb() holds a flock across check, mount and unmount; mount and umount do not inherit the lock fd (14f937a) |
| 12-02 | Low | Settings/boot-file lock not shared, and update replaces the locked file | fixed | write_lock uses /run/tvlink.lock (mode 600); boot, overlay and install.sh take it; TVLINK_LOCKED prevents deadlock (737faff) |
| 12-03 | Low | CEC lock timeout ignored, caller proceeds without lock | fixed | tv_cec fails with "CEC busy" on lock timeout; tvlink-power retries (02dafa7) |
| 12-04 | Low | `tvlink set` checks IR pins against values read before the lock | fixed | set_conf rereads and rechecks the conf after taking the lock (6e98acb) |
| 12-05 | Low | Kiosk request slot holds one request, concurrent requests overwrite | fixed | One request file per call, at most 20 waiting (14f937a) |
| 12-06 | Low | Override and signal state files use fixed temp names with no lock | fixed | Override and signal files use a lock, unique temp names and atomic renames (02dafa7) |
| 12-07 | Low | Nightly reboot gate and `tvlink reboot` ignore an install in progress | mitigated | installing() blocks the nightly reboot, tvlink reboot and update during installs; lock is root-only 600 so other users cannot hold it (737faff) |
| 12-08 | Info | First TUNNEL_TOKEN save can fail or time out because of apt locks | fixed | Tunnel token save gets 720 s; fleet waits past the unit's limit (86c67b3) |
| 13-01 | Low | Console subprocess timeouts kill only sudo; root command keeps running | fixed | Subprocesses run in their own session; timeout kills the process group; tvlink runs in a named systemd-run unit (a6d5709) |
| 13-02 | Low | Login/claim rate limiter keeps one entry per client IP forever | duplicate | Limiter map bounded under 02-04 (a6d5709) |
| 13-03 | Low | Agent leaves BrokenPipeError from Browser.send uncaught at most call sites | fixed | Browser.send raises RuntimeError on OSError or a gone browser; reader fails pending answers at EOF (779df9f) |
| 13-04 | Low | Pre-auth HTTP server: unbounded threads, per-read timeout | duplicate | Thread and timeout limits added under 02-04 (a6d5709) |
| 13-05 | Low | Hotspot treats failed `iw` as "nobody joined"; install.sh lacks iw | fixed | stations() returns None when iw fails and the AP is held; install.sh installs iw (d24a076) |
| 13-06 | Low | Fleet mode: error reading HTTP error body escapes Remote.call | fixed | Remote.rest() turns OSError, HTTPException and ValueError into UnitError (a6d5709) |
| 13-07 | Info | Four diverged `tvlink show` parsers; no static checks in CI | fixed | One identical read_conf in the four Python programs, with defined failure handling; pyflakes3 in CI (6e98acb) |
| 13-08 | Info | tvlink-power shebang differs from other root-run programs | fixed | Shebang is #!/usr/bin/python3 -s (02dafa7) |
| 14-01 | Low | File modes depend on caller's umask (policy, polkit rule, HDMI signal unreadable) | fixed | umask 022 in install.sh, get.sh and tvlink; private files set explicit modes (a9bccdf) |
| 14-02 | Low | `tvlink set` and console refuse values containing an apostrophe | duplicate | Same root cause as 03-02 (PSK byte length under 03-06) (6e98acb) |
| 14-03 | Low | Kiosk settings reread never resets to defaults | fixed | read_conf resets every key to its default before reading (6e98acb) |
| 14-04 | Low | `tvlink set` reports success when restarts fail | fixed | Failed restarts print "Saved, but can't restart X" and return 1 (6e98acb) |
| 14-05 | Low | Settings lock is on the script inode, which install.sh replaces; install.sh boot is unlocked | duplicate | Same root cause as 12-02, fixed there (737faff) |
| 14-06 | Low | `tvlink doctor` miscounts local files whose names contain a comma | fixed | doctor reads a file count line instead of splitting JSON on commas (14f937a) |
| 14-07 | Info | CEC lock timeout or failure is ignored | duplicate | Same root cause as 12-03, fixed there (02dafa7) |
| 14-08 | Info | `tvlink update` differs from get.sh (ownership, install.sh choice, DEBIAN_FRONTEND) | fixed | Update unpacks into $dir/src with --no-same-owner and runs its install.sh with DEBIAN_FRONTEND and TVLINK_COMMIT (737faff) |
| 14-09 | Info | get.sh refuses branch names containing a slash | fixed | get.sh accepts slash-separated refs and refuses .., empty parts and parts starting with . or - (737faff) |
| 14-10 | Info | ShellCheck: CI baseline clean, `-o all` finds only style items | no change | Informational: shellcheck clean in CI (b2c7d56) |
| 15-01 | Low | Console API auth and CSRF/claim gating have no CI coverage | fixed | test_api() covers auth, CSRF and claim gating over real HTTP (b2c7d56) |
| 15-02 | Low | Page recovery and the 3-in-10-min browser restart never exercised | fixed | test_run() covers recovery and the browser restart (b2c7d56) |
| 15-03 | Low | `tvlink update` has no automated test | fixed | cli-test.sh covers update refusals and failures (b2c7d56) |
| 15-04 | Low | `tvlink set --stdin` and the injection guards are not in the fast suite | fixed | cli-test.sh covers set --stdin and injection guards; console refuses control characters (b2c7d56) |
| 15-05 | Low | Nightly reboot gate (`tvlink check`) is untested | fixed | cli-test.sh covers the reboot gate (b2c7d56) |
| 15-06 | Low | /api/update rejects an upper-case SHA-256 that the Update page accepts | fixed | update() strips and lower-cases the SHA-256 for page, API and fleet (a6d5709) |
| 15-07 | Info | Hotspot and content-sync service loops are untested | fixed | test_main() for hotspot and content loops (b2c7d56) |
| 15-08 | Info | No check that the console's root calls match the sudoers list | fixed | test_api() checks every root argv against the sudoers list (b2c7d56) |
| 15-09 | Info | Overlayfs root in the CI container trips the read-only-root guards | fixed | TVLINK_MOUNTS lets tests run on an overlayfs root (b2c7d56) |
| 15-10 | Info | Already covered: content checksum failure, override expiry, login rate limit | no change | Informational: already covered (b2c7d56) |
| 16-01 | Low | CI container image pinned by mutable tag, not digest | fixed | CI image pinned by digest (b2c7d56) |
| 16-02 | Low | The sudoers file and systemd units are never validated in CI | fixed | CI runs visudo and systemd-analyze verify on the sudoers file and units (b2c7d56) |
| 16-03 | Info | apt packages in CI are unpinned | documented | apt left unpinned on purpose; reason in checks.yml (b2c7d56) |
| 16-04 | Info | The 120-column check misses tvlink.service, tvlink.conf.example, Markdown | fixed | 120-column check covers tvlink.*, .github/*.yml and Markdown outside tables (b2c7d56) |
| 16-05 | Info | No automated updates for the SHA-pinned action | fixed | dependabot.yml for github-actions (b2c7d56) |
| 16-06 | Info | Fork PR trigger and token scope are safe | no change | Informational: triggers and token scope already safe (b2c7d56) |
| 16-07 | Info | No stated requirement that main is protected, yet main is the default install target | documented | CONTRIBUTING.md states the required main branch ruleset (86c67b3) |
| 16-08 | Info | VM test harness downloads unpinned image and keyring without checksums | documented | Checksums could not be looked up; testing.md says the VM image rests on HTTPS (b2c7d56) |
| 17-01 | Medium | Staged updates have no fixed version set | documented | Staging is by the apt-daily-upgrade timer alone: a unit with UPDATE_DAY installs whatever is newest that night, so canaries warn but do not pin versions; a bad package is held by hand (apt-mark hold) or updates paused (operations.md, design.md, security.md). tvlink stage's hold list (86c67b3) was removed after review rounds 2 to 9 kept finding regressions in it |
| 17-02 | Medium | Cloudflare apt key trusted on first use, never refreshed | fixed | Cloudflare key pinned by fingerprint and refreshed on every token set and install (86c67b3) |
| 17-03 | Low | Read-only root stops security updates indefinitely, no age signal | fixed | doctor and /api/status show an Updates line and warn past 14 days (86c67b3) |
| 17-04 | Low | Cloudflare repo not pinned to the cloudflared package | fixed | apt preferences pin pkg.cloudflare.com to cloudflared only (86c67b3) |
| 17-05 | Low | RPi origin pattern auto-installs every RPi package, not just security | mitigated | rpi-eeprom blacklisted; other Pi packages follow the UPDATE_DAY timer, canaries first (86c67b3) |
| 17-06 | Info | Runtime binaries assumed from the Pi OS image; get.sh accepts Debian | fixed | install.sh installs network-manager, wireless-regdb and systemd-timesyncd; get.sh refuses non Pi OS without --force (86c67b3) |
| 18-01 | Low | Bad POWER_MODE, TV_ON/TV_OFF, WIFI_COUNTRY do not fall back to defaults | fixed | check_conf falls back to defaults for bad POWER_MODE, TV_ON/TV_OFF, WIFI_COUNTRY, IDLE_MIN and MOTION_PIN (6e98acb) |
| 18-02 | Low | Hand-edit LAST_GOOD=0 never deletes the saved screen | fixed | tvlink-lastgood.service also runs when last.jpg exists, so LAST_GOOD=0 deletes it (6e98acb) |
| 18-03 | Low | "Never a browser error page" contradicted by 404/410 handling | fixed | README and design.md name the 404/410 exception; operations.md updated (779df9f) |
| 18-04 | Low | Fleet badge does not match the TV badge | fixed | Agent saves its badge to badge.json; console and fleet show the TV's own badge (c99d311) |
| 18-05 | Info | OVERLAY_CORNER=off does not hide every badge | documented | Kept on purpose; docs say OVERLAY_CORNER=off leaves the hotspot line and last good date (c99d311) |
| 18-06 | Info | "Only port tvlink opens" omits cloudflared metrics listener | fixed | README and design.md list the hotspot DHCP/DNS and loopback-only listeners (9d9d92e) |
| 18-07 | Info | Playable file types omit .jpeg and .webm | fixed | Docs list jpeg and webm (c99d311) |
| 18-08 | Info | POST /api/action doc omits HTTP 500 on failure | fixed | console.md documents 500 and 400 for POST /api/action (c99d311) |
| 18-09 | Info | Manual-mode power-cut wake described inaccurately | fixed | Docs say a power cut is any unplanned boot (02dafa7) |
| 18-10 | Info | Documented `tvlink edid capture` needs sudo | fixed | operations.md uses sudo tvlink edid capture (c99d311) |
| 19-01 | Low | Local content index.html can read status.js secrets (page key, claim code, hotspot password) | duplicate | Same root cause as 08-01, fixed there (a9bccdf) |
| 19-02 | Low | Unclaimed console stays claimable by anyone who sees the TV and reaches port 80, no time limit | fixed | Claim code expires after 60 minutes on a monotonic clock; tvlink console claim issues a new one (a6d5709) |
| 19-03 | Low | Global login/claim limit lets remote clients lock the owner out | duplicate | Same global-cap lockout as 02-01, fixed there (a6d5709) |
| 19-04 | Low | Root-equivalent console credentials travel over plain HTTP on the LAN | mitigated | Same work as 02-05; LAN traffic stays plain HTTP (no certificates) (a6d5709) |
| 19-05 | Low | SECURITY.md has no supported-version or response policy; fixes do not reach units | fixed | SECURITY.md states supported version, response targets and how fixes reach units (86c67b3) |
| 19-06 | Low | Install and update trust GitHub HTTPS alone; update SHA-256 proves consistency only | duplicate | Same supply-chain trust gap as 05-05, documented there (737faff) |
| 19-07 | Low | Wi-Fi PSKs stored in plaintext on the world-readable FAT boot partition | documented | Same accepted FAT limitation as 01-02 (a9bccdf) |
| 19-08 | Low | BOARD_URL accepts plain http (MITM can replace content and read page key) | mitigated | tvlink set, doctor and the console warn about plain-http boards; https recommended (6e98acb) |
| 19-09 | Info | Threat model for a tvlink unit | fixed | New docs/security.md threat model, linked from SECURITY.md, README and design.md (c99d311) |

## Residual risk

Mitigated items:

- 05-04: anyone with console access can run any code as root through `tvlink update`, old flawed commits and fork
  commits served through the upstream archive URL included. There is no downgrade check and no token scopes.
- 12-07: a user who opened /run/tvlink.lock while an older version made it 0644 keeps that fd, and so can hold the
  lock, until the next reboot.
- 03-04: the Wi-Fi passwords on the FAT boot partition are readable by every local account and by anyone with the
  card (accepted, see 01-02).
- 07-02: the hotspot password is shown on the TV by design, and the console is plain HTTP on the hotspot.
- 02-05, 19-04: LAN console traffic is still plain HTTP, and any console credential gives root.
- 07-06: the console listens on every interface, IPv6 included, by default so a unit can be set up from a phone.
- 07-07: fleet tokens have no scopes; a unit token can do anything, including making more tokens.
- 19-08: an operator can still choose a plain-http BOARD_URL (warned about, not refused).
- 11-02: a revocation or console reset made under the read-only overlay is undone at reboot (warned about).
- 17-05: kernel, firmware and Chromium still update automatically (on canaries nightly, on the rest on their
  `UPDATE_DAY`), and the wlr-randr and cec-ctl parsers do not log when their output format changes.

Documented and accepted:

- 01-02, 19-07: Wi-Fi passwords stay in tvlink.conf on the FAT boot partition.
- 05-05, 19-06: install and update trust GitHub over HTTPS; there are no signed releases.
- 16-03: CI apt packages are unpinned (fixed within the Trixie release, archive signed, image digest-pinned).
- 16-07: the main branch ruleset is stated in CONTRIBUTING.md but cannot be set or checked from the repository.
- 16-08: the VM test image and Pi keyring rest on HTTPS alone (test VM only).
- 18-05: OVERLAY_CORNER=off leaves the setup hotspot line and the last good screen's date.
- 17-01: staging is by the timer alone. A unit with `UPDATE_DAY` installs whatever is newest on that day, which may be
  newer than anything a canary ran; a bad package is held on each unit by hand (`sudo apt-mark hold <package>`) or
  updates are paused (`sudo systemctl disable --now apt-daily-upgrade.timer`). There is no fleet-wide hold.

Other residuals noted in fixed items:

- 05-02: an install that works but has a broken kiosk is not rolled back automatically.
- 02-01: a browser that has never logged in can still be refused during a login attack.
- 09-01: a default route whose traffic is dead still looks like a board outage, so the nightly reboot is skipped.
- 09-04: if Chromium itself exits, the kiosk restarts and the backoff streak starts again.
- 17-02: the pinned Cloudflare fingerprint was not confirmed from pkg.cloudflare.com; if wrong, the check fails
  closed.
- 06-01, 06-02, 06-03, 16-02, 18-02: unit hardening was checked with systemd-analyze verify (systemd 255) only, not
  on a Pi or Trixie's systemd 257; device allowlists and capability bounding sets were left out pending hardware
  tests. The VM test (tests/vm-test.sh) is not run in CI.
- 13-07: clock_ok and read_status are still duplicated across the Python programs (informational only).
- 12-03: the console does not cache `tvlink status`.

Open: none.

## Post-fix regression review

Each fix cluster above was reviewed on its own, so how the clusters interact was never reviewed. A later review
covered the whole branch from 9314819 to HEAD. Eight reviewers each took one dimension (the `tvlink` CLI, install.sh,
tvlink-console, tvlink-agent, tvlink-power, tvlink-hotspot, the docs and the tests) and reported regressions. Three
skeptics checked each report, and a finding counted only when two of them confirmed it. Confirmed findings were
fixed in groups, and each group's fix was reviewed independently before it was committed. The review then ran again
over the new HEAD, and this repeated until a round found nothing new. Duplicates (the same root cause reported by
more than one reviewer) are listed with the commit that fixed them. Superseded: a report that concerned only the
staged-updates gate (`tvlink stage`), since removed, listed with the commit that once fixed it.

| Round | Regression | Status | Commit |
|---|---|---|---|
| 1 | `tvlink status` without sudo always printed `unknown` under CEC because the CEC lock is root-only | fixed | a1fb2fc |
| 1 | The Bookworm console sudo fix was incomplete: `tvlink` still passed systemd-run `--expand-environment=no`, which systemd before 254 rejects | fixed | a1fb2fc |
| 1 | The systemd < 254 console workaround is dead code because the sudo rerun needs systemd 254 | not a bug (fixed by a1fb2fc) | none |
| 1 | Going back to a commit from before staged updates left `53tvlink-stage` frozen, holding its packages for good | superseded | 94a1e11 |
| 1 | POST /tokens without a `revoke` field crashed with KeyError (HTTP 500) | fixed | 9ce34fa |
| 1 | The fleet hid the new 421 Host refusal behind "answered HTTP 421, not as a tvlink console" | fixed | 9ce34fa |
| 1 | The console's 330 s limit for `tvlink set` was below set's own worst case for a BOARD_URL change | fixed | 9ce34fa |
| 1 | The content server ignored Range requests, so videos in a local index.html could not seek | fixed | fb7b5ec |
| 1 | The content server answered 304 from mtime alone, so a file replaced by an older one stayed stale | fixed | fb7b5ec |
| 1 | Client aborts on the content server printed full tracebacks to the journal | fixed | fb7b5ec |
| 1 | The content server did not check the Host header (DNS rebinding could read local content) | fixed | fb7b5ec |
| 1 | The agent's loopback content server did not check Host (DNS rebinding from a board page) | duplicate | fb7b5ec |
| 1 | manual+motion: an on override's failed on or wake kept retrying after the override ended | fixed | d520bf3 |
| 1 | An override file with Infinity or a huge `until` crashed tvlink-power on every start and `tvlink override` | fixed | d520bf3 |
| 1 | The hotspot logged "iw lists the hotspot's phones again" each time it went down while iw was failing | fixed | c254781 |
| 1 | docs/console.md said API errors are `{"error": ...}`, but a failed POST /api/update returns `{"ok": false, "message": ...}` | fixed | 5d9566a |
| 2 | `tvlink stage` failed open when the write lock was busy over 300 s, so new upgrades were not held | superseded | 36e0772 |
| 2 | stage holding the write lock made installing() report an install, so the reboot gate, update and reboot refused | superseded | 36e0772 |
| 2 | stage holding the install lock read as an install to the nightly reboot gate and `tvlink update`/`reboot` | superseded | 36e0772 |
| 2 | stage holding the shared write lock made update, reboot and the 03:30 gate report an install | superseded | 36e0772 |
| 2 | read_override still crashed on an override whose `until` is a huge integer (OverflowError) | fixed | bb92f25 |
| 2 | The hotspot test's first iw assertion checked the HOTSPOT=0 run, so it tested nothing | fixed | 7ccf104 |
| 2 | Content server: a `%00` in the path raised ValueError, dropping the client and logging a line per request | fixed | 02fedc6 |
| 2 | docs/testing.md did not list the content-server self-tests (Host, byte-range, no-304) | fixed | d8ebf9f |
| 3 | A `tvlink stage` running across an install that makes the unit a canary wrote the hold list back for good | superseded | fc09d0f |
| 3 | A stage waiting while install.sh made the unit a canary wrote its hold list back afterwards | superseded | fc09d0f |
| 3 | A stage already running when install.sh made the unit a canary left packages held until the next install | superseded | fc09d0f |
| 3 | A stage in flight when a unit switches to canary could leave packages held on it for good (install.sh view) | superseded | fc09d0f |
| 3 | The splash back-off hold ignored a new BOARD_URL, so a fixed link stayed behind "Can't Show the Board" | fixed | 425a6a9 |
| 3 | The content server still dropped the client and logged for a lone surrogate or an over-long Range | fixed | 40395ac |
| 3 | The content server still dropped the client for a lone-surrogate path such as `%ED%A0%80` | duplicate | 40395ac |
| 3 | read_override still crashed on a deeply nested override file (RecursionError) | fixed | 5a96d43 |
| 3 | The CLI test "nightly reboot: due while tvlink stage runs" never ran while stage held a lock | superseded | a13d999 |
| 4 | `tvlink stage` read a missing or unreadable tvlink.conf as a canary and wiped the hold list and apt-seen | superseded | a06a390 |
| 4 | stage read a missing or unreadable tvlink.conf as canary and wiped the seen history before an upgrade run | superseded | a06a390 |
| 4 | stage failed open: a missing conf, or an UPDATE_DAY hand edit not yet applied, wiped the hold list | superseded | a06a390 |
| 4 | stage acted on a hand-edited UPDATE_DAY before install.sh was rerun, so a revert restarted every clock | superseded | a06a390 |
| 4 | Console JSON parsing missed RecursionError, so a deeply nested unit answer, status.js or API body gave a 500 | fixed | c24eb77 |
| 4 | After a Chromium restart onto a waiting splash, a reload or new BOARD_URL in the first 30 s did not end the wait | fixed | f01b6a8 |
| 4 | For 30 s after a Chromium restart the agent did not see the waiting splash | duplicate | f01b6a8 |
| 4 | A new BOARD_URL just after a Chromium restart or a recovery reset the streak but left the back-off wait | duplicate | f01b6a8 |
| 4 | tvlink-power kept its silent state past an on-time ending, so the next day's first miss woke at once | fixed | b9850d9 |
| 4 | docs/design.md recovery section did not say a new BOARD_URL or `tvlink reload` ends the splash wait | fixed | 566c0b9 |
| 5 | `tvlink stage` took an empty or half-written apt-daily-upgrade drop-in for a canary and wiped the hold list | superseded | 4793e1b |
| 5 | stage read an empty or half-written drop-in as a canary, clearing the hold list and the seen dates | superseded | 4793e1b |
| 5 | install.sh rewrote the drop-in stage reads in place, outside the lock, so a stage during a re-install cleared holds | superseded | 4793e1b |
| 5 | stage could read install.sh's drop-in mid-rewrite, take the unit for a canary and wipe the hold list | superseded | 4793e1b |
| 6 | install.sh still wrote 52tvlink in place, so a power cut mid-write could stop every apt command for good | fixed | d2470b2 |
| 6 | POST /api/settings answered "Unknown setting" for a known key whose value was a JSON number or boolean | fixed | a4ad00e |
| 6 | A crashed or frozen local index.html, now in an out-of-process iframe, was no longer detected or recovered | fixed | 9852d19 |
| 7 | install.sh left 52tvlink.tvlink-new behind if it failed between writing and renaming it; the EXIT trap missed it | fixed | be62ac4 |
| 7 | A leftover 52tvlink.tvlink-new was not silent to apt: every apt run printed a notice, and finish() never removed it | fixed | be62ac4 |
| 7 | The new non-string setting value error suggested a misleading example ("5", "inf", "1e+16") whatever the value | fixed | bd05dd4 |
| 7 | The type error for a setting's value said "is a string" and suggested "5" for any non-number | fixed | bd05dd4 |
| 7 | Crashes or freezes of the splash's local index.html fed the board's recovery streak, holding a working board off for up to 30 min | fixed | 14fc65f |
| 7 | Local index.html recoveries on the splash added to the streak, so a board back after an outage could be held off | duplicate | 14fc65f |
| 7 | A crashing or freezing local index.html drove the board's back-off streak, and the splash blamed the board | duplicate | 14fc65f |
| 7 | One missed check of the local frame carried over to the board, so its first (loading) check counted as frozen | fixed | 14fc65f |
| 7 | An override in schedule/motion mode with a blank TV_ON/TV_OFF: the console's default end failed, and each override warned | fixed | 3ffb29a |
| 8 | `tvlink stage` still wrote 52tvlink beside itself as 52tvlink.tmp, which apt names in every run, and left it on failure | superseded | 556940b |
| 8 | stage, the other writer of 52tvlink, kept the .tmp name after install.sh moved to a silent name, despite its comment | superseded | 556940b |
| 8 | stage wrote the hold list as 52tvlink.tmp, named by apt in every run, and did not remove it when the write failed | superseded | 556940b |
| 8 | stage still used a temp name apt reports (.tmp); only install.sh was moved to .dpkg-tvlink | superseded | 556940b |
| 9 | stage now shared install.sh's temp file, which install.sh's exit trap deletes without taking the apt lock | superseded | 89ded95 |
| 9 | install.sh's finish removed the shared 52tvlink.dpkg-tvlink without the lock, so it could delete stage's new hold list | superseded | 89ded95 |
| 9 | `tvlink override` locked a world-readable folder, so any local account could block every override set or clear | fixed | 84ebd19 |
| 9 | An override clear was not flushed, so a power cut soon after it could bring the cleared override back | fixed | 84ebd19 |

Rounds 4 to 6 used the same method over each new HEAD; their reviewers covered the `tvlink` CLI, install.sh,
tvlink-console, tvlink-agent, tvlink-power and the docs. Round 7 ran over the branch at d3ed7bb (the code of 9852d19),
round 8 over 3ffb29a and round 9 over 556940b, each with the same method; their confirmed reports were in install.sh,
tvlink-console, tvlink-agent, tvlink-power and the `tvlink` CLI. Most came from the round before them: the round 6
fixes to 52tvlink and the local frame watch led to rounds 7 and 8, and the round 8 temp name led to round 9's race
with install.sh's exit cleanup. Round 10, over the branch at 84ebd19, came back empty: no reviewer reported a new
regression, so the review stopped there.

Totals: 67 reports, 36 fixed, 6 duplicates, 24 superseded, 1 not a bug, 0 open. Rounds 1 to 3: 33 reports, 20 fixed,
2 duplicates, 10 superseded, 1 not a bug. Rounds 4 to 6: 17 reports, 7 fixed, 2 duplicates, 8 superseded. Rounds 7
to 9: 17 reports, 9 fixed, 2 duplicates, 6 superseded. The 24 superseded were 9 fixes and 15 duplicates before the
gate was removed.

Open review problems: none. Every fix group's review closed with nothing left open, in rounds 7 to 9 as before. Limits
that remain, since this container is not a Pi:

- The systemd < 254 path of the console sudo rerun (a1fb2fc) was tested against stubs and checked against the systemd
  252 source only, since this container runs systemd 255; it has not run on a real Bookworm unit.
- The whole-file writes of 52tvlink and the apt drop-ins (d2470b2, be62ac4, and as kept after the gate's removal)
  were checked with apt-config and extracted install.sh blocks in a temp dir; no real power cut was tried.
- Which temp names apt reports was checked with apt 2.8.4 in this container. It reported 52tvlink.tmp in apt.conf.d
  but not a .tmp file in sources.list.d or preferences.d, so the cloudflared source and pin moves in 556940b are for
  consistency and cleanup on failure. Other apt versions were not tried.
- The iframe watch (9852d19) was checked end to end with headless Chrome on this container, not with the Pi's
  Chromium on a real display. Its streak and missed-check fixes (14fc65f) were checked with the agent's built-in tests.

### Review of the gate removal

The gate's removal (8b140f5, described in the next section) was reviewed in further rounds with the same method,
numbered on from round 9. Round 10 here ran over 8b140f5, after the empty round 10 above over 84ebd19. Its confirmed
reports were in install.sh, tvlink-agent, tvlink-power and docs/operations.md, each fixed in its own group and that
fix reviewed on its own before it was committed. Round 11 ran over the result, be597a6, and came back empty: no
reviewer reported a new regression, so the review stopped there.

| Round | Regression | Status | Commit |
|---|---|---|---|
| 10 | A stage from a build that read the conf could still write a hold list after install.sh cleared it, and nothing removed it | fixed | 54975f3 |
| 10 | A local index.html without `<meta charset>` showed garbled text, as the content server sent text/html with no charset | fixed | ee888a6 |
| 10 | manual+motion: a failed arrival wake's retry backoff carried over, so a later arrival's failed wake waited an hour | fixed | 179e814 |
| 10 | The new manual `apt-mark hold` and timer-pause advice was silently lost on units with the read-only root | fixed | be597a6 |

Notes on these fixes:

- 54975f3: install.sh writes apt's settings and removes the gate's files at the original point, then again once the
  new tvlink is in place, `systemctl daemon-reload` has run and no old `tvlink stage` process is left (5 min at most).
- ee888a6: the content server now sends `; charset=utf-8` with text types, SVG, JavaScript and JSON. A header charset
  overrides a page's `<meta charset>`, so local files must be saved as UTF-8; docs/configuration.md says so.
- 179e814: each manual+motion arrival starts its own retry sequence at 30 s, as the docs describe.
- be597a6: docs/operations.md and docs/security.md say to turn the read-only root off and reboot before holding a
  package or pausing the timer. `tvlink doctor` and the console's Status page list held packages, with a note when
  the read-only root is on.

Totals for the review of the gate removal: 4 reports, 4 fixed, 0 duplicates, 0 open. Open review problems: none.
Every fix group's review closed with nothing left open. The limits above still apply; in addition, the wait for an
old `tvlink stage` in 54975f3 was checked with pgrep against a real process command line and a static order check in
tests/cli-test.sh, not with an install over a unit running an old build.

## Staged-updates gate removed

17-01 was first fixed with a gate (86c67b3): `tvlink stage`, run by apt's own units, noted each upgrade on offer and
kept the ones a unit with `UPDATE_DAY` had seen for under 3 days in an unattended-upgrades blacklist. It kept producing
regressions: review rounds 2 to 9 kept finding new ones in it (its lock, the hold list's place in `52tvlink`, how it
told a canary, its temp names and their cleanup), 24 of the 67 reports in all. It was removed, and staging went back to
main's: the apt-daily-upgrade timer alone, canaries nightly and the rest on `UPDATE_DAY`. 17-01 is now documented: the
canaries give early warning but do not pin the versions later units get, and a bad package is held by hand
(`sudo apt-mark hold <package>` on each unit) or updates paused. The docs (operations.md, design.md, configuration.md,
security.md, README.md, tvlink.conf.example) say so.

Removed: the `tvlink stage` subcommand and its state (`/var/lib/tvlink/apt-seen`), its lock (`/run/tvlink-apt.lock`),
its temp name (`.dpkg-tvstage`), the hold-list block in `52tvlink`, the `tvlink stage` lines in apt's units, the canary
step in install.sh, the "waiting for staging" count in `tvlink doctor`, and their tests. Kept: `52tvlink` and apt's
drop-ins written whole (beside them under a name apt or systemd skips, flushed, renamed; removed by install.sh's exit
on failure), the rpi-eeprom blacklist (17-05), the Cloudflare key fingerprint and repo pin (17-02, 17-04), the update
age in `tvlink doctor` (17-03) and the shared install lock. A unit that ran a build with the gate is cleaned up by the
next install.sh: it writes apt's drop-ins without `tvlink stage`, waits for the old lock if one is there, writes
`52tvlink` without the block, and removes `53tvlink-stage` (and a `.tmp` of it), `52tvlink.tmp`, `52tvlink.tvlink-new`,
`52tvlink.dpkg-tvstage`, `apt-seen` and the lock. A stage of the old build can still run after that (the old tvlink and
units stay in place until later in the install), and builds before a06a390 decided canary status from `UPDATE_DAY`
alone, so would write a list back. So install.sh does all of this again after the new tvlink is in place and
`systemctl daemon-reload` has run, once no old `tvlink stage` process is left (waited for, 5 min at most): any stage
from then on runs the new tvlink, which has none. tests/cli-test.sh checks install.sh's apt settings hold back nothing
but rpi-eeprom (read with apt-config), that its drop-ins carry the read-only root's condition alone, and that the
settings are written again in that order; tests/vm-test.sh checks the same after a real install, and that nothing of
the gate is left.

## VM run

The first run of tests/vm.sh (Lima 2.3, Debian 13 arm64, real systemd, NetworkManager, cage and Chromium) after the
gate's removal: 316 checks passed and 4 failed. Then by hand as root in the VM: `journalctl -b` held no EACCES, EPERM,
read-only file system, permission or seccomp errors from any unit; `systemd-analyze security` matched audit 06 (5.4 to
6.2 for the root units and the console, 1.5 to 1.9 for content, fleet and tunnel); the console in a browser (claim,
a wrong password refused, login, a bad setting refused with its key, a setting saved, the update page refusing a wrong
password and a wrong checksum, the login limit after 5 failed tries). Each problem below was fixed in its own commit.

| Problem | Status | Commit |
|---|---|---|
| `tvlink-content test` failed: its syncs ran in `/tmp`, a tmpfs of half the RAM on Debian 13 and Pi OS (484 MB on 1 GB), under the 512 MB kept spare | fixed (the test) | eecbeb1 |
| A screenshot asked for while a page loads (eg just after a reload) got no answer in 10 s or `Not attached to an active page`; the agent dropped it, so `tvlink screenshot` waited 30 s and failed | fixed | 77167ac |
| `API token: last screenshot` answered 404: the failed screenshot above had removed the last one | duplicate | 77167ac |
| vm-test's tunnel check counted `TUNNEL` in tvlink.conf, whose comments from tvlink.conf.example name it | fixed (the test) | 3ebe0a2 |
| shellcheck 0.10, as in CI's Debian 13, failed at HEAD: SC2015 in tvlink and install.sh, SC2120 and SC2119 in cli-test.sh | fixed | 42ff073 |
| `tvlink doctor`'s Wi-Fi line listed `lo`: NetworkManager 1.52 lists loopback as an active connection | fixed | eb7e794 |
| The console's Update page showed `sha256sum`'s `<temp file>: FAILED` for a wrong checksum, not tvlink's message: it shows stdout first | fixed | d21fec9 |
| Each command the console runs that fails (eg a refused setting) logs `tvlink-console-N.service: Failed` at warning level | not a bug (expected refusals) | none |

## Audit 20: recovering an unresponsive unit

Fixed on main, one commit per change, checked by tests/cli-test.sh, the self-tests and the VM sections they touch.

| ID | Status | Resolution | Commit |
|---|---|---|---|
| 20-01 | fixed | `tvlink check` lets the nightly reboot run while a configured tunnel is not connected | f5ac198 |
| 20-02 | fixed | A tunnel token or Wi-Fi change that leaves a reachable unit unreachable for 2 min is put back | 7587129 |
| 20-03 | fixed | install.sh also checks the kiosk and the tunnel come back; the release before is kept; `tvlink rollback` and the Update page's Roll Back | 9597410, 46ef3d9 |
| 20-04 | fixed | tvlink-watch reboots once a day at most for a kiosk that keeps failing; `tvlink updates pause`, `hold` and `unhold`, also from the console | 9597410, 46ef3d9 |
| 20-05 | fixed | tvlink-watch restarts a console or tunnel that runs but stopped answering, after two checks 5 min apart | 9597410 |
| 20-06 | fixed | Logs for the tunnel, console, installs and OS updates, and recovery; the network log names the connection in use | 9597410, 46ef3d9, 70b244e |
| 20-07 | documented | Keep an API token per unit as break-glass where no shell reaches it (operations.md) | 6fe977c |
| 20-08 | fixed | `NTP_SERVER`, applied by `tvlink set` and at each boot | 9a58c6a |
| 20-09 | documented | Cloudflare's tunnel health notifications (cloudflare.md, fleet.md) | 6fe977c |
| 20-10 | documented | `HOTSPOT=1` advised for Wi-Fi units with nobody technical on site | 6fe977c |
| 20-11 | fixed | tvlink-boot applies the conf's boot settings and NTP at each start; Fixing a unit from its card (operations.md) | 9597410, 6fe977c |
| 20-12 | accepted | No A/B boot: kernel and firmware come through apt, the canaries catch a bad one, and updates can be paused or held (design.md) | 6fe977c |
| 20-13 | fixed | tvlink-net retries on failure | 9597410 |
| 20-14 | fixed | install.sh runs `dpkg --configure -a` first | 9597410 |
| 20-15 | partly fixed | OOMScoreAdjust=-500 for the console and tunnel; `BROWSER_RESTART` stays blank by default, as the nightly reboot gives a fresh browser | 9597410 |
| 20-16 | fixed | design.md says Pi OS supplies the zram swap | 6fe977c |

Asked for alongside: confirmations in a dialog over the page and title-case placeholders (4c53ff1), Check for Updates
against main on the Update page (46ef3d9), Wired or Wi-Fi in the splash footer (1fc7c30), and less cage start-up
noise in the kiosk log (70b244e).

## Audit 21: lean

Fixed on main, one commit per change, each commit checked alone (shellcheck, pyflakes, self-tests, cli-test), then the
full VM suite.

| ID | Status | Resolution | Commit |
|---|---|---|---|
| 21-01 | fixed | testing.md says what runs where and points at the scripts | 8f11ff3 |
| 21-02 | fixed | Module docstrings: usage plus a pointer to the docs | 4647760 |
| 21-03 | fixed | read_conf tested in tvlink-power; CI diffs the other copies against it | d0f47dc |
| 21-04 | fixed | VM checks the CLI and self-tests already cover removed | c3ee408 |
| 21-05 | fixed | cli-test runs on Linux only: no stat or flock fallbacks | 8e471f8 |
| 21-06 | fixed | One run() tail for the console's tvlink calls | 76c7c4b |
| 21-07 | fixed | loopback() for from_tunnel, plain and Server.client | 069616f |
| 21-08 | fixed | One route for GET, POST and DELETE | 28d09ca |
| 21-09 | fixed | Store base for Tokens and Units | f9a6235 |
| 21-10 | fixed | body() and a dead reset removed | 6b044f1 |
| 21-11 | fixed | The check gate's rules live in tvlink-reboot.service only | c44cb3d |
| 21-12 | fixed | Defaults every caller overrides removed | 52e1ef6 |
| 21-13 | fixed | anon() one line, docstring corrected | 1fb2744 |
| 21-14 | fixed | uptime() reads with read_file | 33feb70 |
| 21-15 | fixed | An unknown command prints the header's usage | 120af52 |
| 21-16 | fixed | The update-age warning said once in operations.md | 4bc3402 |
| 21-17 | fixed | cloudflare.md points at console.md for trusted headers | a61571c |
| 21-18 | fixed | setting() looks up schema values | fce24b6 |
| 21-19 | fixed | signal() writes with atomic | 123ddda |
| 21-20 | fixed | The splash's unused status override removed | 9bc1746 |
| 21-21 | fixed | The failed-sync fact said once in design.md | d9536e1 |
| 21-22 | fixed | keys() fallback, the timer's Unit=, TVLINK_KIOSK_REBOOT and the HEAD guard dropped; LOGS a dict; a.button trimmed | 3d721b3, 669daea, 35cffb5, 45d014b, 77950d6, 732e948 |
