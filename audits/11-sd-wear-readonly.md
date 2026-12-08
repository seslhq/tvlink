# 11. SD card wear, atomic writes and read-only root

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

All writes to persistent storage across all programs: logs volume, state files, screenshots, content cache,
Chromium profile, journald config. Checked tmpfs usage, write frequency, atomic write patterns (temp file +
fsync + rename, fsync of directory), and behaviour with overlayroot/read-only root (the `overlay` command):
which features break, where state must persist and whether it does.

## Summary

Confirmed: 5 (critical 0, high 0, medium 2, low 2, info 1). Rejected: 0.

Key takeaways:

1. A content sync with one bad manifest entry (or a flaky link) rewrites up to 1 GiB to the card on every
   retry, forever (up to about 96 GiB/day at the default 15 minute interval).
2. Under the read-only root, token revocations and `tvlink console reset` are silently undone at the nightly
   03:30 reboot, so leaked credentials become valid again.
3. Several root-partition writes skip the existing `atomic()` helper, leaving zero-length files possible
   after a power cut.

## Findings

| ID    | Severity | Title                                                              | Location                         |
|-------|----------|--------------------------------------------------------------------|----------------------------------|
| 11-01 | Medium   | Failing content sync rewrites the whole set on every retry         | tvlink-content:175-201, 283-291  |
| 11-02 | Medium   | Token revocations and console reset revert under the overlay       | tvlink-console:151-157, tvlink:854-862 |
| 11-03 | Low      | `edid capture/clear` under overlay desyncs cmdline.txt and firmware | tvlink:758-784, 729-734          |
| 11-04 | Low      | Root state files renamed into place without fsync                  | tvlink:631-632, 473-476, 768-769 |
| 11-05 | Info     | Volatile journal not enforced; console logs every request          | install.sh:68-87, tvlink-console:860-864 |

## 11-01 Failing content sync rewrites the whole set on every retry (Medium)

**Location:** tvlink-content:175-201, tvlink-content:283-291

**Evidence:** sync() builds each attempt in a fresh `tempfile.mkdtemp(prefix="set-", dir=root)`. Only files
whose sha256 matches the live set are hard-linked (`if had.get(name) == sha: os.link(...)`); all else is
downloaded again. Any failure raises `ValueError`, and `except BaseException: shutil.rmtree(new, ...)` deletes
everything fetched in that attempt; prune() removes leftovers. main() retries forever with
`min(every, 60 * 2 ** min(fails, 4))` (2, 4, 8 min, then CONTENT_SYNC_MIN, 15 by default). A stand-in test
(one valid 20 MiB file, one wrong sha256) wrote 20 MiB per attempt: 20,971,530, 41,943,060, 62,914,590 bytes
after 3 attempts, leaving nothing.

**Impact:** One bad entry (wrong sha256/size, 404, CDN serving a newer object) or a Wi-Fi drop mid-set
rewrites up to MAX_TOTAL (1 GiB) per retry, up to about 96 GiB/day, unattended. Card life drops from years to
months; bandwidth is wasted. Contradicts the docs' "Unchanged files are not fetched again".

**Recommendation:** Keep verified downloads across failed attempts (staging folder or sha256-named cache,
hard-linked on the next attempt, pruned after a successful swap or manifest change). Skip file downloads
when the manifest bytes are unchanged since the last failure, or cap retries per manifest hash.

**Verification:** 2/2 upheld. Code path is exact; medium because waste depends on manifest order and needs a
broken upstream or network, causing gradual wear rather than compromise.

## 11-02 Token revocations and console reset revert under the read-only root (Medium)

**Location:** tvlink-console:151-157, tvlink-console:1273-1276, tvlink-console:1439-1442,
tvlink-console:681-718, tvlink:854-862, tvlink:527-556

**Evidence:** Tokens.revoke() and claim() save via write_file() under STATE=/var/lib/tvlink-console on the
root partition (tmpfs upper layer under overlayroot). tvlink-console never checks the overlay; the /tokens
form and DELETE /api/tokens revoke without warning. `tvlink console reset` runs `rm -f "$pw"` with no
overlay_on check, unlike `ir learn` (478) and `override` (1024). Docs and overlay messages only say
passwords or tokens *made* while on are lost. `tvlink overlay on` does not refuse on an unclaimed console.

**Impact:** An admin revokes a leaked token or resets a compromised password; after the nightly 03:30 reboot
(tvlink-reboot.timer) the old credential is valid again, with no warning. A token can change settings,
BOARD_URL and run actions. A unit claimed under the overlay returns to claim mode each boot, showing a claim
code on the TV to anyone on the LAN who can see it. Fleet consoles lose tokens made under the overlay.

**Recommendation:** Refuse, or clearly warn on, password set/reset and token create/revoke while overlay_on()
(as the CLI already does for TUNNEL_TOKEN, tvlink:944). Add an overlay check to `tvlink console reset`.
Refuse `tvlink overlay on` while unclaimed. Document that revocations and resets made under the overlay are
undone.

**Verification:** 2/2 upheld. Revocation/reset reversal is a real defect under the opt-in overlay; the
claim-mode case is weaker (documented "set the unit up first") and is a hardening gap.

## 11-03 `tvlink edid capture|clear` under the overlay desyncs cmdline.txt and firmware (Low)

**Location:** tvlink:758-784, tvlink:729-734, install.sh:94-102

**Evidence:** edid() writes `$EDID/tvlink-*.bin` under /lib/firmware/edid (root, RAM under overlay), then
boot() persists `drm.edid_firmware=...` into /boot/firmware/cmdline.txt on FAT and runs
`update-initramfs -u -k all`. No overlay_on check, unlike `ir learn`, `override`, `update` and TUNNEL_TOKEN.
The docs' Kept/Gone table omits EDIDs.

**Impact:** After capture and reboot, cmdline.txt names an EDID file no longer on the root; whether it applies
depends on initramfs loading. After clear and reboot, the files reappear but are unreferenced, and
`tvlink doctor` shows `EDID tvlink-HDMI-A-1.bin` with no "(reboot to apply)", misreporting the active state.

**Recommendation:** Refuse `tvlink edid capture|clear` while overlay_on(), with the same "turn it off and
reboot first" message used for TUNNEL_TOKEN and update.

**Verification:** 1/1 upheld. Missing check confirmed; low since overlay is opt-in and impact is confusing
display state only.

## 11-04 Root state files renamed into place without fsync (Low)

**Location:** tvlink:631-632, tvlink:473-476, tvlink:768-769, tvlink:697-699, tvlink-console:111-120

**Evidence:** tvlink defines `atomic()` (87-95): temp file, `sync`, `mv`, `sync -f`. Only boot files and
tvlink.conf use it. tunnel_set (`$TUNNEL.tmp`), `ir learn` (`$f.tmp`), edid capture (`cat ... >tmp`) and
lastgood (`$LAST.tmp`) all `mv -f` with no sync. Edid capture is followed by a durable cmdline.txt write
referencing the unsynced file. Console write_file() fsyncs the file but not the directory after os.replace.

**Impact:** ext4 auto_da_alloc covers replace-over-existing but not first creation. A power cut shortly after
first setting TUNNEL_TOKEN or learning an IR code can leave a zero-length file (tunnel fails, `ir_send` finds
no code); the boot line can reference an empty EDID. A password or token change can revert after a crash.
Narrow window, but power cuts are this product's core scenario.

**Recommendation:** Route these writes through `atomic()`, or add `sync "$f.tmp"` before mv and `sync -f "$f"`
after. In write_file(), fsync the parent directory after os.replace (`os.open(dir, os.O_RDONLY)`, os.fsync).

**Verification:** 1/1 upheld. Each site confirmed with no later sync; low since recoverable by redoing the step.

## 11-05 Volatile journal not enforced; console logs every request (Info)

**Location:** install.sh:68-87, docs/design.md:155, docs/design.md:231, tvlink-console:860-864

**Evidence:** docs/design.md says "The journal is volatile" and "Trixie keeps the journal in RAM". install.sh
writes drop-ins for systemd, apt, NetworkManager and chromium, but no journald.conf.d. get.sh accepts Debian
trixie arm64 (and anything with --force). Handler does not override log_message (only test classes at 1608,
1682 do), so every request hits the journal. Each sudo'd console command starts a transient systemd-run unit
(tvlink:99-101), logged by PID 1.

**Impact:** With persistent journald storage (plain Debian), per-request and per-unit lines wear the card (or
fill the RAM overlay). With Pi OS's volatile default there is no wear, but pre-reboot logs are lost, a
documented trade-off.

**Recommendation:** Install /etc/systemd/journald.conf.d/tvlink.conf with Storage=volatile and a RuntimeMaxUse
cap. Optionally override log_message in the console to log errors only.

**Verification:** 1/1 upheld. All claims confirmed; info since impact is narrow and partly accepted by design.

## Rejected during verification

None.

## Coverage

Read in full: tvlink (1034 lines), tvlink-content, tvlink-agent, tvlink-hotspot, tvlink-power main logic and
tests, install.sh, get.sh, all systemd units, timers and udev rules, tvlink-console.sudoers,
tvlink.conf.example. tvlink-console lines 1-1470 (write_file, Tokens, Units, claim/login, all pages, API).
Overlay and wear sections of docs/design.md, docs/operations.md, docs/testing.md.

Ran all built-in tests (`python3 X test` for console, agent, content, hotspot, power): all pass. A stand-in
script importing tvlink-content with a fake fetch confirmed 11-01.

Checked and sound:

- Chromium profile, HOME, Mesa cache, screenshots, status.js, requests and hotspot state live in /run (tmpfs).
- tvlink.conf and boot files are written atomically with sync (FAT rename not crash-atomic in theory,
  acknowledged in code).
- Content set swap does os.sync before the symlink rename; unchanged syncs write nothing; unchanged files are
  hard-linked.
- Status loop and agent log only on change; sudo logging and PAM session are off.
- Override file is fsynced; last-good screenshot written at most hourly.
- apt timers, update, install.sh, TUNNEL_TOKEN and content sync are refused or paused under the overlay.
- Planned-reboot marker is on FAT and survives the overlay.

Not verifiable here: actual Pi OS Trixie journald and zram/swap defaults, overlayroot tmpfs sizing, real vfat
rename behaviour on power loss, and whether vc4 loads EDID firmware from the initramfs or the root.
