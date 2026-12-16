# 05. Install and update chain integrity

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

get.sh, install.sh and the `tvlink update` path. The audit covers:

- where code is downloaded from, and whether it is pinned to a tag or commit
- signature or checksum verification, TLS, and curl|bash risks
- the version stamp check
- atomicity of replacing running scripts (bash reading a file while it is replaced)
- rollback on failure and behaviour on network loss mid-update
- apt lock handling and privileges
- what an attacker who controls the network or the GitHub repo can do
- whether the console-triggered update argument can choose an arbitrary source or ref

## Summary

| Severity | Count |
|----------|-------|
| High     | 0     |
| Medium   | 1     |
| Low      | 2     |
| Info     | 2     |

Key takeaways:

1. install.sh replaces live programs and units by unlink plus create, with no fsync and no rename. A power cut within
   about 30 s of an update can leave zero-length files, so the kiosk and the console are dead after the reboot.
2. There is no rollback and no health check. A bad commit or a failure partway through leaves a half-updated unit,
   and the console reports the update as successful straight away.
3. Code authenticity depends only on TLS and GitHub (unpinned `main`, a trust-on-first-use SHA-256, no signatures).
   Any console credential can install code from any https URL and ref as root. This is by design, but it means a
   console login is equivalent to root on the unit.

## Findings

| ID    | Severity | Title                                                                  | Location                          |
|-------|----------|------------------------------------------------------------------------|-----------------------------------|
| 05-01 | Medium   | Non-atomic, unsynced replacement of live programs and units            | install.sh:46-60, 107-113         |
| 05-02 | Low      | No rollback or kept previous version; console restart is unconditional | install.sh:48-113, tvlink:834-838 |
| 05-03 | Low      | `tvlink update` allows https-to-http redirects; no shared install lock | tvlink:827, install.sh:5-15       |
| 05-04 | Info     | Console login or token can install root code from any URL and ref      | tvlink-console.sudoers:12, tvlink:823-836 |
| 05-05 | Info     | Authenticity rests only on TLS to GitHub; unpinned `main`, TOFU hash   | get.sh:12, get.sh:36-45           |

## 05-01 (Medium): install.sh replaces live programs non-atomically and never syncs

**Location:** install.sh:46, :48, :52-54, :57, :60, :107-113

**Evidence:** install.sh:48 runs
`install -m 755 tvlink tvlink-power tvlink-agent tvlink-console tvlink-content tvlink-hotspot /usr/local/bin/`.
The units (52-54), the udev rule (57), splash.html (60) and sudoers (46) are copied the same way. An strace of GNU
install 9.4 over an existing file shows `unlinkat(... "dst3", 0)` followed by `openat(... O_WRONLY|O_CREAT|O_EXCL)`.
There is no temp-plus-rename step, and nothing calls sync: not install.sh, not get.sh and not `tvlink update`. ext4
auto_da_alloc covers only rename-over and truncate-rewrite, so with delayed allocation the new directory entry can be
committed (about 5 s) before the data is written (about 30 s). Running processes are unaffected: a live test showed a
running script keeps the old inode. /usr/local/bin/tvlink is partly protected, but only when the commit stamp is
applied (the sed -i at line 51 renames).

**Impact:** a power cut soon after an update can leave tvlink-console, tvlink-power, tvlink-content or the .service
files empty. The result is a black screen and no console, so the remote recovery path is gone and the unit needs
SSH, Pi Connect or a reflash. Signage units lose power routinely (docs/testing.md tests 20 power cuts).

**Recommendation:** install each file to a temp name in the same directory, sync it, then `mv -f` it over the target.
The `atomic()` helper at tvlink:88-95 already follows this pattern. At minimum, run `sync` before the service
restarts.

**Verification:** 2/2 upheld. Neither verifier found a sync anywhere on the path. unlink+create is outside the
auto_da_alloc protection, and medium fits because a power cut must fall inside the short window.

## 05-02 (Low): No rollback; a failed or bad install leaves a half-updated unit

**Location:** install.sh:48-113, tvlink:834-838, get.sh:45

**Evidence:** install.sh runs under `set -euo pipefail` and replaces the binaries and units at lines 48-60. Steps
that can fail come afterwards: `udevadm control --reload` (58), `./tvlink show` (63), `./tvlink boot` (92),
`loginctl enable-linger` (105) and `systemctl enable` (108). Nothing saves the old files first. The
`systemctl restart tvlink-console.service` at line 113 runs unconditionally, with no health check afterwards.
`tvlink update` starts install.sh with `systemd-run --unit tvlink-update` and returns "Installing from ..." straight
away, and the console reports that as success (tvlink-console:413-415).

**Impact:** a commit whose console fails to start removes remote management from every unit it reaches, and recovery
needs a shell. A failure partway through (a full disk or a boot-partition write error) leaves a unit with mixed
versions. Network loss is handled safely: the download, the checksum and apt all finish before any file is replaced.

**Recommendation:** back up the current /usr/local/bin/tvlink* files and the units to /var/lib/tvlink/prev. Restore
them on an ERR trap or when `systemctl is-active tvlink-console` fails. Show the final result of the tvlink-update
unit in the console.

**Verification:** 1/1 upheld. The ordering of the failure points, the missing backup and the immediate success
report are all confirmed. Low fits because it needs a bad release or a failure partway through.

## 05-03 (Low): `tvlink update` allows https-to-http redirects; no install lock

**Location:** tvlink:827, get.sh:37, install.sh:5-15

**Evidence:** tvlink:827 runs `curl -fsSL -m 300 -o ... "$url"` without the `--proto =https --proto-redir =https`
that get.sh:37 uses, so the https check at tvlink:823 covers only the first URL. The hash check still blocks any
injected code. install.sh takes no flock. `tvlink update` is serialized only by its transient unit name, so a manual
get.sh or install.sh run can overlap it. Only apt is serialized, through DPkg::Lock::Timeout.

**Impact:** minor. A console admin can make root fetch from plain-HTTP internal hosts (a small SSRF). Overlapping
installs can interleave the copies and leave a mixed set of files.

**Recommendation:** add `--proto =https --proto-redir =https` at tvlink:827, and take `flock /run/tvlink-install.lock`
at the top of install.sh.

**Verification:** 1/1 upheld. The verifier confirmed the curl flags differ between the two downloads and found no
lock in install.sh. These are small hardening gaps that need an admin or root to trigger them.

## 05-04 (Info): Any console login or API token can run root code from any https URL and ref

**Location:** tvlink-console.sudoers:12, tvlink-console:1257-1260, tvlink-console:1428-1430, tvlink:823-836

**Evidence:** sudoers allows `/usr/local/bin/tvlink update *`. update() checks only
`[[ $url =~ ^https:// && $sum =~ ^[0-9a-f]{64}$ ]]`, with no restriction on the host, the ref, or the direction, so
older versions are allowed. The caller supplies the SHA-256 along with the URL. The verified archive's install.sh then
runs as root. Every token has full scope (docs/console.md:57).

**Impact:** a console password or API token is equivalent to root on the unit. The fleet console stores every unit's
token, so the fleet console is root on the whole fleet. The console password crosses the LAN over plain HTTP. This
answers the scope question: yes, the update argument can choose an arbitrary source and ref, including a known-
vulnerable old commit. It is documented as by design.

**Recommendation:** optionally restrict the URL to `https://github.com/seslhq/tvlink/archive/<40-hex>.tar.gz` or a
configured prefix. Refuse downgrades unless forced, and add token scopes.

**Verification:** 1/1 upheld. The code matches the claim, and this is the documented trust model, so the severity
is info.

## 05-05 (Info): Code authenticity rests only on TLS to GitHub

**Location:** get.sh:12, get.sh:36-45, docs/operations.md:58-71, tvlink-console:1263-1269

**Evidence:** get.sh defaults to `ref=main` and downloads it over https-only curl, with no signature or checksum. The
documented install and update path is `curl .../main/get.sh | sudo bash`. Truncation is guarded: the code is wrapped
in `main()`, which is called on the last line. For `tvlink update`, the docs tell admins to compute the hash with
`curl -sL URL | shasum -a 256` from the same URL, which is trust on first use. The version stamp (pax `comment`,
install.sh:50-51) is never compared with the requested ref.

**Impact:** whoever controls the repo, a maintainer's account or GitHub gets root on every new install and on every
unit updated afterwards. A network attacker cannot do this without breaking TLS.

**Recommendation:** publish signed releases (minisign, GPG or Sigstore) with a public key pinned in tvlink, and check
the signature in get.sh and `tvlink update`. Alternatively, accept a commit ID and compare it with the pax commit in
the archive.

**Verification:** 1/1 upheld. The verifier confirmed the unpinned ref, the missing signature check and the stamp
that is informational only. This is normal for a curl|bash installer, so the severity is info.

## Rejected during verification

None.

## Coverage

Read:

- get.sh (all of it) and install.sh (all of it)
- the tvlink update path: update() at 816-839, the dispatch at 990-1034 and cloudflared_install at 611-621
- tvlink-console.sudoers
- in tvlink-console: the tvlink() helper (220-229), update() (413-415), update_page (1257-1271) and /api/update
  (1428-1430)
- docs/design.md, operations.md, console.md and fleet.md
- the get.sh and update cases in tests/vm-test.sh

Run:

- strace of GNU install 9.4: it unlinks the target and recreates it with O_EXCL
- a live test replacing a running bash script: the script kept running the old contents

Verified safe:

- get.sh: https-only redirects, a root-only mktemp dir, --no-same-owner, a full unpack before anything runs,
  the main()-on-last-line guard, stdin from /dev/null, and a ref regex. sudo env_reset drops TVLINK_ARCHIVE.
- `tvlink update`: checks sha256 before tar, runs the install as a transient unit, and cleans up the temp dir.
- apt locking: a lists-lock retry loop plus DPkg::Lock::Timeout=300.
- Network loss before or during the download or apt changes nothing.
- The console passes arguments as a list, not through a shell.

Not checked:

- the VM test (it needs an arm64 VM)
- ext4 delayed-allocation loss reproduced with a real power cut (inferred from kernel semantics)
- the built-in Python test modes
