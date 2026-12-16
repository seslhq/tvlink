# 14. Bash code quality and robustness

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

`tvlink`, `install.sh`, `get.sh`, `tests/*.sh`: `set -euo pipefail` coverage and pitfalls (errexit in
functions, subshells, conditionals), quoting of config-derived values, word splitting and globbing, trap
cleanup, temp files (mktemp), ignored command substitution failures, locale assumptions, idempotency of
install.sh on re-run, error messages. ShellCheck run at the CI baseline and with `-o all`.

## Summary

| Severity | Count |
|----------|-------|
| High     | 0     |
| Medium   | 0     |
| Low      | 6     |
| Info     | 4     |

Key takeaways:

1. install.sh and `tvlink` never set a umask, so a hardened admin umask (027/077) at first install or on a
   manual `sudo tvlink off` silently produces unreadable Chromium policy, polkit rule and HDMI-signal files.
2. `tvlink set` is fragile around edge cases: it refuses apostrophes the parser already handles, reports
   success when the restarts that apply settings fail, and locks an inode that install.sh replaces.
3. ShellCheck is clean at the CI baseline; `-o all` adds only style items, none a defect.

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 14-01 | Low  | File modes depend on caller's umask (policy, polkit rule, HDMI signal unreadable) | install.sh:38-40, 68-69, 86-87; tvlink:397 |
| 14-02 | Low  | `tvlink set` and console refuse values containing an apostrophe | tvlink:911, 960-961, 115-116, 940-942 |
| 14-03 | Low  | Kiosk settings reread never resets to defaults | tvlink:105-123, 264-270 |
| 14-04 | Low  | `tvlink set` reports success when restarts fail | tvlink:980-988 |
| 14-05 | Low  | Settings lock is on the script inode, which install.sh replaces; install.sh boot is unlocked | tvlink:891-893; install.sh:48, 51, 92 |
| 14-06 | Low  | `tvlink doctor` miscounts local files whose names contain a comma | tvlink:568-570, 237 |
| 14-07 | Info | CEC lock timeout or failure is ignored | tvlink:334, 345, 381 |
| 14-08 | Info | `tvlink update` differs from get.sh (ownership, install.sh choice, DEBIAN_FRONTEND) | tvlink:829-834; get.sh:38, 45 |
| 14-09 | Info | get.sh refuses branch names containing a slash | get.sh:22 |
| 14-10 | Info | ShellCheck: CI baseline clean, `-o all` finds only style items | tvlink, install.sh, get.sh, tests/*.sh |

## 14-01 File modes depend on the caller's umask (Low)

**Location:** install.sh:38-40, install.sh:68-69, install.sh:86-87, tvlink:397

**Evidence:** install.sh sets no umask. It writes `/etc/polkit-1/rules.d/10-tvlink.rules` and
`/etc/chromium/policies/managed/tvlink.json` with plain `>` redirections and creates the policy directory with
`mkdir -p`. `signal()` writes `/run/tvlink-display` via `echo "$1" >"$SIGNAL.tmp" && mv -f ...`; the kiosk
reads it through `signal_off` (`head -c 3 "$SIGNAL"`, line 168). Under `umask 027` this yields 0750 dirs and
0640 root:root files (verified), unreadable by polkitd (rules.d is root:polkitd 0750) and the kiosk user.
`curl | sudo bash` and `sudo tvlink off` carry the caller's umask through. The console path is unaffected
(systemd-run re-exec, UMask 0022); so are `tvlink update` and tvlink-power.service.

**Impact:** On a first install or manual off under a strict umask: Chromium blocklist and download/file-dialog
restrictions silently not applied, polkit NO rule ignored, and with POWER_METHOD=signal the HDMI output comes
back within 30 s. No error is reported. Reruns keep existing file modes; Raspberry Pi OS defaults to 022.

**Recommendation:** `umask 022` near the top of install.sh, get.sh main and tvlink (after the re-exec), or use
`install -m 644 /dev/stdin DEST` and `install -d -m 755`.

**Verification:** 2/2 upheld (downgraded from medium): mechanism real, but needs a non-default admin umask at
first install or manual off.

## 14-02 Apostrophes refused in `tvlink set` and the console (Low)

**Location:** tvlink:911, tvlink:960-961, tvlink:115-116, tvlink:940-942

**Evidence:** `case $value in *"'"* | *$'\n'*) die "Value for $key can't contain ' or a newline" ;; esac`.
read_conf already reads a quoted value to the last matching quote (`v=${v%"$q"*}`): `WIFI1_SSID='Bob's net'`
round-trips via `tvlink show`, but `tvlink set "WIFI1_PSK=it'sasecret"` exits 1. The PSK length check counts
characters in the caller's locale (the SSID check uses LC_ALL=C) and the 64-hex raw PSK form is refused.

**Impact:** Networks with an apostrophe in SSID or passphrase (e.g. "Bob's iPhone") cannot be set from the
console, API, fleet or CLI; only a hand edit works. A non-ASCII passphrase near 63 characters passes
validation, then fails later in `nmcli connection load` with only "can't add".

**Recommendation:** Drop `'` from the forbidden set, keep refusing newlines. Count the PSK in bytes
(LC_ALL=C) and optionally accept 64 hex digits.

**Verification:** 1/1 upheld: writer, reader and net() all handle `'` correctly; the refusal is unnecessary.

## 14-03 Settings reread never resets to defaults (Low)

**Location:** tvlink:105-123, tvlink:264-270

**Evidence:** status_loop rereads every 2 s with `read_conf; check_conf`. read_conf only assigns keys present
in the file; `#BOARD_URL=...` yields key `#BOARD_URL`, which is skipped. Defaults are set once (tvlink:35).

**Impact:** After a hand edit that deletes or comments out a key, the running kiosk keeps the old BOARD_URL,
SOURCE, FIT, etc. while `tvlink show`, doctor and the console report the default. Lasts until kiosk restart.
`tvlink set KEY=` is unaffected.

**Recommendation:** At the start of read_conf, reset every key from `DEF_$k`, then apply the file.

**Verification:** 1/1 upheld: neither read_conf nor check_conf restores defaults for valid stale values.

## 14-04 `tvlink set` reports success when restarts fail (Low)

**Location:** tvlink:980-988

**Evidence:** After writing the conf, the `systemctl restart` calls (tvlink-power, tvlink, tvlink-content,
tvlink-net/hotspot) and `usb_apply` are unchecked; tvlink has no `set -e` by design. The function status
comes from the last line, `[ "$tunnel" = - ] || ...`, which is 0 when TUNNEL_TOKEN was not requested. Only the
boot step has `|| die`. tvlink-console save() treats rc 0 as "Saved."

**Impact:** Console, API and fleet show "Saved." and the CLI exits 0 while the setting is not in effect.
For Type=simple units `systemctl restart` may return 0 anyway; oneshot units like tvlink-net do report failure.

**Recommendation:** Collect failures (`rc=0; systemctl restart X || { echo "Can't restart X" >&2; rc=1; }`)
and `return $rc`.

**Verification:** 1/1 upheld: only the boot step is checked; exit status is from an unrelated last line.

## 14-05 Settings lock on a replaced inode; install.sh boot unlocked (Low)

**Location:** tvlink:891-893, install.sh:48, install.sh:51, install.sh:92

**Evidence:** `write_lock() { { exec 9<"$0" && flock -w 300 9; } || die ...; }` locks
/usr/local/bin/tvlink. install.sh replaces it with `install -m 755` and `sed -i`, both creating a new inode
(verified: an old fd shows "(deleted)"). install.sh:92 runs `./tvlink boot` with no lock, and boot() takes
none. Both writers use fixed temp names `$BOOT/cmdline.txt.tmp` and `$BOOT/config.txt.tmp` in atomic().
install.sh:90 also appends to config.txt unlocked.

**Impact:** A `tvlink set` during an update can race the installer's boot rewrite: lost cmdline.txt or
config.txt change, a mixed file, or "Can't write". Narrow window.

**Recommendation:** Lock a fixed path installs do not replace (`exec 9>>/run/tvlink-set.lock`) and take it
in install.sh around `./tvlink boot`.

**Verification:** 1/1 upheld: installer boot is never serialized against `tvlink set`, independent of inodes.

## 14-06 `tvlink doctor` miscounts files with commas (Low)

**Location:** tvlink:568-570, tvlink:237

**Evidence:** content() joins JSON-escaped names with `,` without escaping commas; doctor counts with
`tr ',' '\n' <<<"$files" | grep -c .`. `"a,b.jpg","c.png"` counts as 3.

**Impact:** Wrong number in a diagnostic line used for remote support.

**Recommendation:** Return the count from content(), or count `","` separators plus one.

**Verification:** 1/1 upheld: reproduced (3 instead of 2).

## 14-07 CEC lock timeout or failure ignored (Info)

**Location:** tvlink:334, tvlink:345, tvlink:381

**Evidence:** `cec_lock() { { exec 8>>/run/tvlink-cec.lock; } 2>/dev/null && flock -w 30 8; }`; tv_cec and
status() call it without checking. The comment says concurrent use can make a send fail.

**Impact:** After a 30 s timeout (stuck adapter) or unwritable /run, CEC calls run unserialized. cec_send
reports failure as "no answer", so the worst case is "no answer" or "unknown", not a false state.

**Recommendation:** `cec_lock || { echo "CEC busy, skipping" >&2; return 1; }`; `echo unknown` in status().

**Verification:** 1/1 upheld (downgraded from low): real, but outcome is a reported failure, not false state.

## 14-08 `tvlink update` differs from get.sh (Info)

**Location:** tvlink:829-834, get.sh:38, get.sh:45

**Evidence:** update runs `tar -xzf` as root without `--no-same-owner` (get.sh passes it); picks
`find "$dir" -maxdepth 2 -name install.sh | head -n 1`; `systemd-run` passes only TVLINK_COMMIT, not
`DEBIAN_FRONTEND=noninteractive`, and returns before install.sh runs, so failures show only in
`journalctl -u tvlink-update`.

**Impact:** Not exploitable (sha256-pinned tarball in a 0700 mktemp dir). Archive uids land on files; a
multi-folder archive could run the wrong install.sh; debconf noise in the unit log.

**Recommendation:** Match get.sh: `--no-same-owner`, `--strip-components=1` and `$dir/src/install.sh`,
`-E DEBIAN_FRONTEND=noninteractive`.

**Verification:** 1/1 upheld: all differences confirmed (get.sh line numbers corrected to 38 and 45).

## 14-09 get.sh refuses branch names containing a slash (Info)

**Location:** get.sh:22

**Evidence:** `[[ $ref =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "Not a commit, branch or tag: $ref"`.
`feature/x` is refused although GitHub serves `/archive/feature/x.tar.gz`.

**Impact:** Installing from a namespaced branch fails with a misleading message. The strict regex is
reasonable hardening.

**Recommendation:** Allow `/` while refusing `..` and a leading `-`, or document "branch without /".

**Verification:** 1/1 upheld: behaviour confirmed (line corrected from 138 to 22).

## 14-10 ShellCheck results (Info)

**Location:** tvlink, install.sh, get.sh, tests/*.sh

**Evidence:** shellcheck 0.11.0 (shellcheck-py): `shellcheck tvlink install.sh get.sh tests/*.sh` exits 0.
With `-o all`: SC2250 (813), SC2312 (322), SC2292 (172), SC2249 (5: tvlink:230, 385, 548, 911, 912),
SC2248 (2: tests/cli-test.sh:77, tests/vm-test.sh:79). SC2312 hits in the set -e scripts (install.sh:6, 35,
115; get.sh:21) are `id -u`, `stat` and version-echo cases where masking is harmless; in tvlink they are
deliberate best-effort probes.

**Impact:** None; no extra check reveals a defect.

**Recommendation:** No change needed. Optionally enable `-o check-extra-masked-returns` for install.sh and
get.sh only.

**Verification:** 1/1 upheld: counts and locations reproduced exactly.

## Rejected during verification

None.

## Coverage

- Read in full: tvlink (1034 lines), install.sh, get.sh, tests/cli-test.sh, tests/vm.sh, tests/vm-setup.sh,
  tests/vm-test.sh. Context: checks.yml, tvlink-console.sudoers, systemd units (tvlink, tvlink-net,
  tvlink-content, tvlink-power, tvlink-hotspot, tvlink-console, tvlink-lastgood, tvlink-usb@, tvlink-reboot),
  90-tvlink-usb.rules, tvlink()/save() in tvlink-console.
- Run: shellcheck 0.11.0 baseline (clean) and `-o all`; tests/cli-test.sh (all passed).
- Verified directly: bash runs EXIT traps on INT/TERM/HUP (get.sh and update cleanup hold); umask 027
  behaviour of mkdir/redirection vs `install`; coreutils install replaces the inode; read_conf round-trips
  `'Bob's net'` while `tvlink set` refuses it; the `(LC_ALL=C && [ ${#v} -le 32 ])` subshell counts bytes.
- Checked, no issue: errexit handling in install.sh/get.sh (apt retry loop, `!` checks, `||` chains); quoting
  of config-derived values (validated by check_conf/set_conf; UPDATE_DAY before OnCalendar; TVLINK_COMMIT
  hex-checked before sed); mktemp -d with expand-now traps; fixed .tmp names in root-only dirs; install.sh
  rerun idempotency (conf kept, VERSION stamped once, cron.deny/disable_splash guarded, boot files written
  only on change); console umask 0077 reset by the systemd-run re-exec.
- Not checked: real Pi/VM behaviour (tests/vm.sh needs Lima). Whether ir-ctl output is localized (would break
  the `grep "Device can send raw IR"` probe) could not be confirmed; not reported.
