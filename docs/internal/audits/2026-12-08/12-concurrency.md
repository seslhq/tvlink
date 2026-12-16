# 12. Concurrency, locking and races

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Concurrent actors: console requests, agent, content sync timer, power daemon, lastgood timer, reboot timer,
apt/unattended-upgrades, `tvlink update`, `tvlink set`. Shared files and state (config, content dir, state
files), lock usage (flock scope, whether it covers the whole read-modify-write), races between update and
running services, console thread safety (ThreadingHTTPServer shared state), and double-start of operations.

## Summary

| Severity | Count |
|----------|-------|
| High     | 0     |
| Medium   | 1     |
| Low      | 6     |
| Info     | 1     |

Key takeaways:

1. Parallel `tvlink-usb@` instances can stack two mounts on `/run/tvlink-usb`. After that, neither can be
   unmounted and every later USB stick is refused until reboot.
2. The settings lock (`flock` on `$0`) is lost whenever install.sh replaces `/usr/local/bin/tvlink`. It is
   also not taken by `tvlink boot`, `tvlink overlay` or install.sh, so persistent config and boot files can
   be truncated or lose changes.
3. Several small state paths (CEC lock, kiosk request slot, override/signal files, IR pin checks) have
   check-then-act or fixed-temp-name races. Each one is narrow, but together they show no consistent locking
   pattern.

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 12-01 | Medium | Concurrent USB mounts stack on /run/tvlink-usb and cannot be unmounted | tvlink:641-660 |
| 12-02 | Low | Settings/boot-file lock not shared, and update replaces the locked file | tvlink:891-893 |
| 12-03 | Low | CEC lock timeout ignored, caller proceeds without lock | tvlink:334 |
| 12-04 | Low | `tvlink set` checks IR pins against values read before the lock | tvlink:124, 897-951 |
| 12-05 | Low | Kiosk request slot holds one request, concurrent requests overwrite | tvlink:789-798 |
| 12-06 | Low | Override and signal state files use fixed temp names with no lock | tvlink-power:233-238 |
| 12-07 | Low | Nightly reboot gate and `tvlink reboot` ignore an install in progress | tvlink:992-997 |
| 12-08 | Info | First TUNNEL_TOKEN save can fail or time out because of apt locks | tvlink:612-621 |

## 12-01 (Medium): Concurrent USB mounts stack on /run/tvlink-usb and cannot be unmounted

**Location:** tvlink:641-660, tvlink-usb@.service:10-14, 90-tvlink-usb.rules:5-6, tvlink:664-667

**Evidence:** `usb mount` checks, then mounts, with no lock:
`! mountpoint -q "$USB" || { echo "$dev: another stick is in use"; return 0; }` ... `mount -t "$fs" -o ro,...
"$dev" "$USB"`. udev starts one `tvlink-usb@%k.service` per FAT/exFAT partition, and systemd runs those
instances in parallel (two sticks at boot, one stick with two FAT partitions, or `usb_apply` running
`udevadm trigger --action=add` for all USB block devices). Both instances can pass `mountpoint -q` before
either mounts. Unmount tests `[ "$(findmnt -no SOURCE "$USB")" != "$dev" ]`; with stacked mounts findmnt
prints two lines (tested with stacked tmpfs), so the test never matches and neither ExecStop unmounts.
`[ -d "$USB/tvlink" ]` and `umount "$USB"` also act on whichever mount is on top, possibly the other device.

**Impact:** Pulled sticks leave stale vfat/exFAT mounts. `content()` lists their tvlink folder first, so the
splash shows broken files. `mountpoint -q` stays true, so every later stick is refused until reboot.

**Recommendation:** Take a lock in `usb()` across check, mount and unmount (eg
`exec 7>/run/tvlink-usb.lock && flock 7` before the lsblk and mountpoint checks). In unmount, match each line
(`findmnt -rno SOURCE "$USB" | grep -qx "$dev"`), or mount each device on its own path behind a symlink.

**Verification:** 2/2 upheld. No lock around check and mount; parallel template instances make the race
realistic at boot and in `usb_apply`; stacked-mount unmount failure reproduced.

## 12-02 (Low): Settings/boot-file lock not shared, and update replaces the locked file

**Location:** tvlink:891-893, tvlink:88-95, tvlink:718-745, tvlink:527-539, install.sh:48-51, install.sh:90-92

**Evidence:** `write_lock() { { exec 9<"$0" && flock -w 300 9; } || die ...; }` locks the inode of
/usr/local/bin/tvlink. install.sh replaces it twice (`install -m 755 ...`, then `sed -i`), each time with a
new inode. Tested: while one shell held flock on the old inode, a flock on the reinstalled file succeeded at
once. Two `tvlink set` runs then overlap in `atomic "$CONF" awk ...`, which writes a fixed `"$f.tmp"` with
`>` and then `mv`. install.sh also runs `./tvlink boot` (line 92) and appends to config.txt with `>>`
(line 90). `boot()` takes no lock by design, and `tvlink overlay on|off` (raspi-config, edits cmdline.txt,
allowed in sudoers) takes no lock either.

**Impact:** An update or overlay change overlapping a settings save can truncate tvlink.conf (losing
BOARD_URL or Wi-Fi settings), or drop a boot-file or overlay change. Narrow conditions, persistent damage.

**Recommendation:** Lock a fixed file that is never replaced (eg `exec 9>/run/tvlink-set.lock`). Take it in
install.sh around `tvlink boot` and the config.txt append, in `overlay on|off`, and in `boot` when no parent
holds it. Use `mktemp` beside the target instead of a fixed `.tmp` name.

**Verification:** 1/1 upheld. Inode replacement and unlocked `boot`/`overlay` paths confirmed in code.

## 12-03 (Low): CEC lock timeout ignored, caller proceeds without lock

**Location:** tvlink:334, tvlink:345, tvlink:381, tvlink-power:242-248

**Evidence:** `cec_lock() { { exec 8>>/run/tvlink-cec.lock; } 2>/dev/null && flock -w 30 8; }` returns
non-zero after 30 s, but `tv_cec` and `status` call it as a bare statement and continue (tested: printed
`proceeded rc=1`). The comment at line 333 says a status query can make a send fail. Each console status load
runs `tvlink status` and `tvlink doctor` (which holds the lock through its other checks), in a 16-thread pool,
uncached. flock is not FIFO, so tvlink-power can starve.

**Impact:** A standby at TV_OFF can collide with a status query and fail. tvlink-power sends "off" only on
the transition and does not retry outside the power-cut settle window, so the TV can stay on all night. The
60 s `subprocess.run` timeout in `tv()` can also raise and restart the service.

**Recommendation:** `cec_lock || { echo "CEC busy" >&2; return 1; }`. Retry a failed "off" in tvlink-power.
Cache `tvlink status` briefly in the console.

**Verification:** 1/1 upheld. Return value ignored at both callers; contention plausible with several
viewers; proceeding may be a deliberate fallback, hence low.

## 12-04 (Low): `tvlink set` checks IR pins against values read before the lock

**Location:** tvlink:124, tvlink:897-951

**Evidence:** The conf is read at script start (line 124). `set_conf` takes `write_lock` afterwards (line 899)
and sets `tx=$IR_TX_PIN rx=$IR_RX_PIN` from the stale values; the only cross-key check is `[ "$tx" != "$rx" ]`.
Reproduced in a scratch copy: concurrent `tvlink set IR_TX_PIN=5` and `tvlink set IR_RX_PIN=5` both succeeded
and stored TX=RX=5. `check_conf` does not reject equal pins, so `boot()` writes conflicting overlays. The
`BOARD_URL` unchanged check (line 965) uses the same stale value.

**Impact:** Concurrent console or API saves can store a combination one `tvlink set` would refuse, breaking
IR after reboot, or make a wrong kiosk restart decision.

**Recommendation:** Run `read_conf; check_conf` again right after `write_lock` in `set_conf`.

**Verification:** 1/1 upheld. No re-read after the lock; reproduced.

## 12-05 (Low): Kiosk request slot holds one request, concurrent requests overwrite

**Location:** tvlink:789-798, tvlink:802-814, tvlink-agent:106-114, tvlink-agent:373-392, tvlink-agent:402-419

**Evidence:** `ask` waits at most 5 s for the slot to empty (`for _ in {1..5}; do [ -e "$req" ] || break;
sleep 1; done`) and then overwrites with `mv -fT "$2.tmp" "$2"`, with no lock. The agent takes the slot once
per loop pass, which can block well over 5 s (`browser.load()` with a 30 s load timeout, or
`subprocess.run([CLI, "mode"], timeout=20)`). Callers: console reload/identify/screenshot, `/api/screenshot`,
tvlink-power with POWER_METHOD=signal.

**Impact:** A request is lost while the CLI reports success. `tvlink screenshot` fails after 30 s; a lost
`display on|off` waits for the next 30 s mode pass.

**Recommendation:** One file per request (eg `request.d/<timestamp>-<rand>`, read and deleted in order), or
flock around the check and write in `ask`.

**Verification:** 1/1 upheld. Unconditional overwrite confirmed; needs close timing or a slow agent pass.

## 12-06 (Low): Override and signal state files use fixed temp names with no lock

**Location:** tvlink-power:233-238, tvlink:395-398

**Evidence:** `override()` opens `f"{path}.tmp"` with O_TRUNC and then `os.replace`. `signal()` does
`echo "$1" >"$SIGNAL.tmp" && mv -f "$SIGNAL.tmp" "$SIGNAL"`. No lock. Two concurrent override sets (the
console is threaded and does not serialise) share the tmp inode: one rename publishes the other's contents,
and the second `os.replace` raises an uncaught FileNotFoundError (only ValueError is caught). For signal, the
console's `tvlink off` racing tvlink-power's `tvlink on` can leave "HDMI signal on" reported while the file
says off, or die with "Can't write".

**Impact:** Stored state can differ from what was reported; override requests can fail with a traceback.
Self-heals at the next check.

**Recommendation:** Unique temp names (`tempfile.mkstemp(dir=...)`, `mktemp "$SIGNAL.XXXXXX"`); optionally
flock a lock file in /run.

**Verification:** 1/1 upheld. Confirmed for two concurrent sets; "Force On racing Clear" alone does not
trigger it (Clear removes the real file).

## 12-07 (Low): Nightly reboot gate and `tvlink reboot` ignore an install in progress

**Location:** tvlink:992-997, tvlink:1027-1030, tvlink:818-839, tvlink-reboot.service:8-13

**Evidence:** `check` defers only for apt (`systemctl is-active apt-daily-upgrade.service` = activating).
Neither the transient `tvlink-update` unit nor a direct install.sh (get.sh) is checked, and console
`tvlink reboot` checks nothing. install.sh (`set -euo pipefail`) waits for apt up to about 5 minutes, then
replaces binaries, units, runs `tvlink boot`, daemon-reload, enable and restart. The fleet agent can start an
update at any time (tvlink-agent:414).

**Impact:** A reboot during an update can leave a mix of old and new files and enablement.

**Recommendation:** In `check` and `reboot`, refuse while `systemctl is-active tvlink-update` is active or
activating. Have install.sh hold a lock (eg `/run/tvlink-install.lock`) that `check` tests with `flock -n`.

**Verification:** 1/1 upheld. No serialisation between update and reboot; a rerun repairs it, hence low.

## 12-08 (Info): First TUNNEL_TOKEN save can fail or time out because of apt locks

**Location:** tvlink:612-621, install.sh:14-15, tvlink-console:252-253, tvlink:893

**Evidence:** `cloudflared_install` runs `apt-get -q -o DPkg::Lock::Timeout=120 update` once, without the
retry loop install.sh uses for the package lists lock held by apt-daily. It runs inside `tvlink set` under
`write_lock` (`flock -w 300`). The console calls it with `timeout=300`; lock wait plus two 120 s dpkg waits plus
downloads can exceed that. On TimeoutExpired only the sudo client dies; the systemd-run unit continues.

**Impact:** During apt-daily the save can fail ("Can't install cloudflared: token not saved"), or the console
reports `Not saved` for a save that completes later. Settings stay consistent; feedback is wrong.

**Recommendation:** Retry `apt-get update` as install.sh does. Give the console a timeout above the worst
case, or make the set fail fast with a clear "busy" message.

**Verification:** 1/1 upheld. Single unretried update confirmed; impact limited to feedback.

## Rejected during verification

None.

## Coverage

Read in full: tvlink (1034 lines), install.sh, get.sh, tvlink-power, tvlink-agent, tvlink-content,
tvlink-hotspot, all systemd units, the udev rule and the sudoers file. In tvlink-console: shared-state classes
(Tokens, Sessions, Limiter, Units), status/save/tvlink helpers, claim/login locking, fleet poll/BUSY/SEEN,
Handler request paths, API and server setup (CSS and form rendering skimmed). In splash.html: content/status
logic, to check whether a sync prune can delete on-screen files (old set survives until the next sync; window
of a few seconds; not reported).

Commands run:

- Built-in tests (`python3 -B <prog> test`) for console, agent, content, hotspot and power: all ok.
- GNU `install` and `sed -i` give a new inode; flock on the new file succeeds while the old inode is locked.
- `cec_lock`: caller proceeds after flock timeout (rc=1).
- Stacked tmpfs mounts: `findmnt -no SOURCE` prints two lines.
- Scratch copy of tvlink (TVLINK_CONF/TVLINK_BOOT redirected, systemctl/sync stubbed): two concurrent
  `tvlink set` calls stored IR_TX_PIN=5 and IR_RX_PIN=5.

Checked and sound:

- Console Tokens, Units, Sessions, Limiter and claim are each locked; the claim race is closed by the re-check
  under CLAIM_LOCK.
- POOL usage cannot deadlock (handlers submit; no pool job submits to the pool).
- tvlink-content swaps sets with an atomic symlink rename and cleans up a stopped sync.
- status.js writer, lastgood and the agent's last.jpg each have a single writer and rename atomically.
- `tvlink update` refuses a second start (fixed unit name).

Not verified:

- Real systemd/udev parallelism for `tvlink-usb@` instances (inferred from systemd semantics).
- How raspi-config's overlay commands edit cmdline.txt (from knowledge, not run).
- Whether DPkg::Lock::Timeout covers the lists lock (relied on the install.sh comment).
- sudo use_pty fork behaviour when the console's subprocess times out.

No hardware tests (CEC, IR, HDMI) and no VM tests were run.
