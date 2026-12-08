# 01. Console privilege boundary (sudoers + tvlink root commands)

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

`tvlink-console.sudoers` lets the tvlink-console user run these as root: `tvlink status/doctor/on/off/identify/
reload/screenshot/reboot/logs */set --stdin/update */override */overlay *`. The audit traced each allowed command
through the bash `tvlink` script. It checked:

- argument validation for update/override/overlay (injection, path traversal, option smuggling, globs, and
  sudoers `*` matching spaces)
- `set --stdin` parsing
- environment handling (sudo env_reset, PATH, secure_path)
- files written as root from input an attacker can influence
- symlink and TOCTOU issues on paths the tvlink-console user can write
- how tvlink-console calls sudo (argument lists, shell=True)

## Summary

- Critical: 0, High: 0, Medium: 0, Low: 2, Rejected: 0
- `update *` installs and runs any tarball as root, using a URL and SHA-256 that the caller supplies. So the
  sudo allow-list is effectively `ALL` for anything that runs as tvlink-console or holds a session or API token.
  The docs describe containment that does not exist.
- Wi-Fi PSKs are stored in the world-readable `/boot/firmware/tvlink.conf`, so the kiosk (Chromium) user and any
  other local account can read them.
- The rest of the sudo surface held up: wildcard matching, env handling, `set --stdin` validation, the argv-only
  sudo calls and symlink handling.

## Findings

| ID    | Severity | Title                                                                  | Location |
|-------|----------|------------------------------------------------------------------------|----------|
| 01-01 | Low      | `update *` lets tvlink-console run any code as root, so the sudo allow-list contains nothing | tvlink-console.sudoers:12-14, tvlink:818-839, tvlink-console:413-415, 1428-1430 |
| 01-02 | Low      | Wi-Fi PSKs written by root into a world-readable conf, readable by the kiosk user | tvlink:952-962, tvlink:124, tvlink-console:233-252 |

## 01-01. `update *` lets tvlink-console run any code as root, so the sudo allow-list contains nothing

**Severity:** Low

**Location:** tvlink-console.sudoers:12-14, tvlink:818-839, tvlink-console:413-415, tvlink-console:1428-1430

**Evidence:**

- The sudoers file allows `/usr/local/bin/tvlink update *`, and its comment says the commands "check their own"
  arguments.
- The only check `update()` makes is on format: `[[ $url =~ ^https:// && $sum =~ ^[0-9a-f]{64}$ ]]`
  (tvlink:823).
- The caller supplies both values. The console's `update(url, sha256)` calls `tvlink("update", url, sha256)`,
  which runs `sudo -n /usr/local/bin/tvlink update URL SUM`.
- tvlink downloads the tarball and checks it against that same caller-chosen hash (tvlink:828).
- It then runs the bundled install.sh as root through `systemd-run --unit tvlink-update ... "$inst"`
  (tvlink:834).
- Nothing restricts where the tarball comes from, and no signature is checked.

**Impact:**

- Each of the following can get unrestricted root by sending a self-hosted tarball and its own hash:
  - code execution as tvlink-console, for example through a bug in the network-facing Python console (port 80,
    with an unauthenticated claim mode on the LAN)
  - any API token (tokens have no scopes) or any session
  - a compromised fleet console, which holds every unit's token
- docs/console.md:42-47 and docs/design.md:28 describe the sudo list as a fixed, limited set of root commands.
- Because of `update *`, that list is equivalent to `ALL`, so the service sandbox and the narrow sudo list give
  no real containment.
- No authentication bypass was found. The issue is that the boundary is weaker than the docs say.

**Recommendation:**

- Make `update` check authenticity, not just integrity. Either:
  - (a) accept only archives from the project's own origin, for example
    `^https://github\.com/seslhq/tvlink/archive/[0-9a-f]{40}\.tar\.gz$`, or from a configured allow-list, or
  - (b) verify a detached signature against a public key installed with tvlink, and keep the caller's SHA-256 as
    a second check.
- Otherwise, state plainly in the docs that console or API access equals root, and remove the wording that
  suggests containment.

**Verification:** 1/1 upheld.

- The code confirms the finding: only the format is checked, and the caller chooses both the URL and the hash.
- It stays Low for two reasons:
  - the update path needs an admin session or token, and docs/console.md:57-58 already says tokens can run
    updates
  - installing arbitrary releases is what the feature is for
- The real gap is the documentation.

## 01-02. Wi-Fi PSKs written by root into a world-readable conf, readable by the kiosk user

**Severity:** Low

**Location:** tvlink:952-962, tvlink:124, tvlink-console:233-238, tvlink-console:240-252

**Evidence:**

- `tvlink set --stdin` runs as root and writes `WIFI1_PSK`/`WIFI2_PSK` into `$CONF=/boot/firmware/tvlink.conf`
  as `KEY='value'`, via `atomic "$CONF" awk ...` (tvlink:960-961).
- It does not tighten the file mode, and on the FAT boot partition it cannot.
- The design needs the file to be readable by everyone:
  - The console reads settings without root: `tvlink("keys", "--json", root=False)` (tvlink-console:235).
  - That works only because `[ -r "$CONF" ] && read_conf` succeeds for unprivileged users (tvlink:124).
- The tunnel token, by contrast, is kept root-only in /etc/tvlink/tunnel-token (tvlink:21-22, 631).
- The console UI shows secrets only as `(set)` or `(not set)` (docs/console.md:38).

**Impact:**

- Any local user can read the Wi-Fi passwords in plain text.
- That includes the `kiosk` user, whose Chromium renders the remote BOARD_URL and is the most exposed process on
  the unit, and the tvlink-console user.
- So a compromised renderer or console also leaks the site's Wi-Fi credentials.

**Recommendation:**

- Store the PSKs the way TUNNEL_TOKEN is stored: in a root-only file under /etc/tvlink, with only `(set)`
  markers left in the conf.
- Or mount /boot/firmware with `fmask=0077`/`umask=077` and run `tvlink keys --json` through the sudo list.
- If the conf must stay world-readable so it can be hand-edited, document that the PSKs in it are readable by
  every local account.

**Verification:** 1/1 upheld.

- The code matches the finding.
- Other secrets are handled more strictly:
  - the tunnel token is root-only
  - NetworkManager files are written with umask 077
  - docs/design.md:184-186 treats data that local users can read as exposed
- It stays Low for three reasons:
  - the docs accept that the FAT card is readable with physical access
  - exploiting it needs local code execution first
  - what leaks is the Wi-Fi password, not root

## Rejected during verification

None.

## Coverage

**Files read:**

- tvlink-console.sudoers, in full
- `tvlink`, all 1035 lines: the sudo re-exec at line 99, read_conf/check_conf, set_conf, update, overlay, logs,
  screenshot/ask, signal, status, doctor, reboot and the override dispatch
- tvlink-power, the override path: override(), until(), read_override(), read_conf(), settings() and main
- tvlink-console: the sudo helper `tvlink()` (222-231), save(), action(), override_args()/override(),
  overlay(), update(), the API dispatch (around 1375-1440) and update_page
- install.sh and the units tvlink-console.service, tvlink.service, tvlink-content.service and
  tvlink-fleet.service
- the security sections of docs/console.md and docs/fleet.md

**Commands run:**

- `python3 tvlink-console test`: ok
- `python3 tvlink-power test`: ok
- The system sudo is 1.9.15p5. Sudoers wildcard matching was not tested live, because that would mean
  installing a rule into the system's /etc/sudoers.d.

**Checked and found sound:**

- **Sudoers wildcards.** When `*` matches spaces, argv[1] matches no case arm, so tvlink dies.
  - The exact entries (`set --stdin`, `logs kiosk|power|net`, `override`) cannot be extended.
  - `overlay *` uses only $2, and accepts only on, off or status.
  - `override *` reaches tvlink-power, which accepts only on, off or clear plus a strict duration regex or
    `until HH:MM`. It writes a fixed root-only path in the root-owned /var/lib/tvlink.
- **Environment.** sudo's env_reset strips TVLINK_CONF/TVLINK_BOOT/TVLINK_EDID/TVLINK_DRM and BASH_ENV, and the
  sudoers grant has no SETENV.
  - The re-exec through `systemd-run --expand-environment=no` gets PID 1's clean environment and an absolute $0.
  - stdin passes through with `--pipe`.
- **set --stdin.**
  - Unknown keys are refused, values that contain `'` or a newline are refused, and every key has its own regex.
  - Values written with awk ENVIRON cannot break out of the quoting.
  - RESOLUTION and the IR pins are validated again (check_conf) before they reach cmdline.txt/config.txt.
  - The NetworkManager keyfile escapes `\` and spaces.
  - TUNNEL_TOKEN is checked by regex and goes into a root-only file.
- **Console invocation.** Argument lists only, no shell=True, `sudo -n`, an absolute CLI path, and console-side
  checks on actions, logs, override and overlay.
- **Symlink/TOCTOU.** No allowed root command writes through a path owned by tvlink-console.
  - Only `console claim|reset`, which is not in sudoers, touches /run/tvlink-console/claim and
    /var/lib/tvlink-console/password.
  - The kiosk-owned /run/tvlink is written only as kiosk, via runuser in ask().
  - screenshot's root `rm -f` and `du` do not follow links.
  - update's mktemp dir and its trap/ExecStopPost quoting are safe.

**Not covered:**

- console authentication and claim-mode logic
- CSRF and session handling
- the agent, hotspot and content programs, beyond how they relate to the sudo path
