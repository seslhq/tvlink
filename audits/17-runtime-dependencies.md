# 17. Runtime dependencies and platform risk

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Inventory every package or binary that install.sh installs or the programs invoke (chromium, cage, cec-utils, IR
tools, cloudflared, NetworkManager/nmcli, etc.), how each is sourced (Debian/RPi repo, third-party repo, direct
download), pinning, signature verification of third-party repos, unattended-upgrades and staged update
configuration, and known breaking-change or EOL risks on Raspberry Pi OS Trixie. Flag binaries invoked by the
programs but not installed.

## Summary

Confirmed: 0 high, 2 medium, 3 low, 1 info. Rejected during verification: 2.

Key takeaways:

1. Staged updates are timer-only. Canaries and UPDATE_DAY units install the same newest candidate in the same
   02:30 window, so packages published the day before UPDATE_DAY get no canary period (17-01).
2. Nothing pins or narrows third-party and RPi origins: the Cloudflare repo can supply any package, and the RPi
   origin pulls kernel, firmware, EEPROM and compositor changes unreviewed (17-03, 17-05).
3. The Cloudflare key is trusted on first use and never refreshed (17-02); a read-only root silently freezes
   Chromium and all security updates (17-04).

## Findings

| ID    | Severity | Title                                                                 | Location                         |
|-------|----------|-----------------------------------------------------------------------|----------------------------------|
| 17-01 | medium   | Staged updates have no fixed version set                              | install.sh:65-71, 22-26          |
| 17-02 | medium   | Cloudflare apt key trusted on first use, never refreshed              | tvlink:612-621, install.sh:15    |
| 17-03 | low      | Read-only root stops security updates indefinitely, no age signal     | install.sh:72-79, tvlink:597-599 |
| 17-04 | low      | Cloudflare repo not pinned to the cloudflared package                 | tvlink:617-618, install.sh:25    |
| 17-05 | low      | RPi origin pattern auto-installs every RPi package, not just security | install.sh:20-26                 |
| 17-06 | info     | Runtime binaries assumed from the Pi OS image; get.sh accepts Debian  | install.sh:17-18, get.sh:27-29   |

## 17-01. Staged updates have no fixed set of versions (medium)

**Location:** install.sh:65-71, install.sh:22-26, docs/design.md:151-152, docs/operations.md:55-56

**Evidence:** The only staging is an apt-daily-upgrade.timer drop-in: `OnCalendar=%s*-*-* 02:30` with
`${UPDATE_DAY:+$UPDATE_DAY }`, RandomizedDelaySec=15m. 52tvlink sets `Update-Package-Lists "1"` and
`Unattended-Upgrade "1"`; apt-daily.timer is unchanged, so each unit refreshes lists on its own schedule and
installs the newest candidate from the live Debian and archive.raspberrypi.com mirrors. No snapshot, Pin-Priority
or package-age delay exists. The only brake is a manual `apt-mark hold` per unit over SSH (operations.md:56); the
console sudoers list cannot do it.

**Impact:** A regressed chromium, kernel or cage published Tuesday evening is installed by canaries and every
UPDATE_DAY=Wed unit in the same 02:30-02:45 window, then loaded by the 03:30 reboot. Canaries give no warning, so
the design claim (design.md:151-152, "a bad package can be held before it reaches everyone") holds only for
packages published earlier in the week.

**Recommendation:** Tie stages to a version set or package age: (a) canaries record `dpkg-query -W` output and
non-canaries hold anything not approved; (b) point non-canaries at snapshot.debian.org plus a dated RPi mirror;
or (c) a pre-hook enforcing a minimum package age. Add a console/API action to apply a fleet-wide hold.

**Verification:** 2/2 upheld. Code confirmed: timer is the only separation between canary and staged units.

## 17-02. Cloudflare apt key trusted on first use, never refreshed (medium)

**Location:** tvlink:612-621, install.sh:15

**Evidence:** tvlink:616-617 fetches `https://pkg.cloudflare.com/cloudflare-main.gpg` with curl and moves it into
/usr/share/keyrings with no `gpg --show-keys` fingerprint check. tvlink:614
(`command -v cloudflared >/dev/null && return`) means the key and .list are written only once. install.sh:15
retries `apt-get update` 30 times and then exits 1.

**Impact:** (1) The key trusted for the repo is whatever HTTPS returned at first install. (2) After a Cloudflare
key rotation, units with a tunnel stop getting cloudflared updates with no notice, and rerunning
`tvlink set TUNNEL_TOKEN` does not repair it. If `apt-get update` exits non-zero in that state, install.sh, and
therefore `tvlink update`, the console Update page and get.sh, fail on those units until fixed over SSH.
Note: one verifier argues apt only warns (exit 0) for an already-fetched repo with a bad signature, which would
limit impact to silently stale cloudflared; confirm on a real unit.

**Recommendation:** Ship the expected fingerprint (or keyring) and check with `gpg --show-keys --with-colons`.
Refresh the key and .list on every install.sh run when /etc/tvlink/tunnel-token exists. Update core sources
separately from the cloudflared source and only warn on the latter. Use /etc/apt/keyrings.

**Verification:** 1/2 upheld. Upheld: code matches and lacks recovery; dissent: TOFU matches vendor docs and apt
may not fail hard on rotation.

## 17-03. Read-only root stops security updates indefinitely, no age signal (low)

**Location:** install.sh:72-79, tvlink:527-557, tvlink:597-599, docs/design.md:132-145

**Evidence:** install.sh:73-78 adds `ExecCondition=/bin/sh -c '! grep -q " / overlay " /proc/mounts'` to
apt-daily.service and apt-daily-upgrade.service. doctor shows only "read-only root on" and a few package versions;
neither doctor nor /api/status reports time since last upgrade.

**Impact:** An overlay unit runs one Chromium build indefinitely while rendering internet-facing BOARD_URL pages,
and misses kernel, OpenSSL, NetworkManager and cloudflared fixes. The operator is told once when enabling the
overlay (tvlink:551-553), but gets no later reminder. Overlay is opt-in and off by default.

**Recommendation:** Report last successful upgrade age (/var/lib/apt/periodic/upgrade-stamp) in doctor and
/api/status, warn past e.g. 14 days. Document or automate an overlay-off/update/overlay-on window.

**Verification:** 2/2 upheld, downgraded from medium: documented opt-in trade-off; gap is the missing later signal.

## 17-04. Cloudflare repo not pinned to the cloudflared package (low)

**Location:** tvlink:617-618, install.sh:25

**Evidence:** Source line `deb [signed-by=$key] https://pkg.cloudflare.com/cloudflared any main`; 52tvlink allows
`"origin=cloudflared"` in unattended-upgrades. No /etc/apt/preferences.d entry exists anywhere.

**Impact:** signed-by restricts the signing key, not package names. A higher-versioned libc6, openssl or sudo from
that repo would become the candidate at priority 500 and be installed as root at 02:30. A compromise or mistake
at Cloudflare's repo grants root on every tunnel unit, not just control of cloudflared.

**Recommendation:** Add /etc/apt/preferences.d/tvlink-cloudflared: `Package: *` / `Pin: origin pkg.cloudflare.com`
/ `Pin-Priority: -1`, then `Package: cloudflared` / same pin / `Pin-Priority: 500`.

**Verification:** 1/1 upheld. No pinning exists; requires upstream compromise and only affects tunnel units.

## 17-05. RPi origin pattern auto-installs every RPi package (low)

**Location:** install.sh:20-26, docs/operations.md:55, docs/design.md:229

**Evidence:** `"origin=Raspberry Pi Foundation"` has no label, codename or suite filter, and archive.raspberrypi.com
has no separate security suite. Every new linux-image-rpi-*, raspi-firmware, rpi-eeprom, cage, chromium,
python3-gpiozero, python3-lgpio build is installed and loaded at the 03:30 reboot. operations.md:55 calls these
"security updates".

**Impact:** Feature and ABI changes reach units unreviewed: kernel vc4 HDMI/CEC behaviour (tvlink relies on
vc4.force_hotplug and drm.edid_firmware, tvlink:727-733), wlr-randr output format (awk parsing at tvlink:289-302),
cec-ctl output (tvlink:338, 350, 384). rpi-eeprom upgrades may flash the bootloader on next boot.

**Recommendation:** Document that the RPi repo is applied in full and fix the operations.md wording. Hold kernel,
firmware and rpi-eeprom on non-canaries until canaries have rebooted on them. Make wlr-randr and cec-ctl parsers log
once when the expected format is missing.

**Verification:** 1/1 upheld. Deliberate design choice plus doc mislabel; hardening gap, not exploitable.

## 17-06. Runtime binaries assumed from the Pi OS image; get.sh accepts plain Debian (info)

**Location:** install.sh:17-18, get.sh:27-29, tvlink:489-509, tvlink:532-550, tvlink:577, tvlink-hotspot:72,99-122,136

**Evidence:** install.sh installs only `cage wlr-randr chromium v4l-utils unattended-upgrades curl
python3-gpiozero python3-lgpio sudo dnsmasq-base`. The programs also call nmcli, iw, raspi-config (and overlayroot
via it), vcgencmd, update-initramfs, and rely on systemd-timesyncd's /run/systemd/timesync/synchronized
(tvlink-power:45, tvlink-agent:47). get.sh accepts any `ID=debian` trixie arm64 and its message names
"Debian trixie arm64" as supported. tests/vm-setup.sh:10-25 shows plain Debian lacks python3-lgpio,
network-manager and iw.

**Impact:** On the documented target (Pi OS Lite Trixie) all are present. On plain Debian install.sh fails loudly at
apt-get. If iw were missing, the hotspot `joined` check is always false and the 10-minute retry would drop a phone
mid-setup. raspi-config and update-initramfs are already guarded by `command -v`.

**Recommendation:** Add network-manager, iw, wireless-regdb, raspi-config/raspi-utils, initramfs-tools and
systemd-timesyncd to install.sh (no-ops on Pi OS), or check with `command -v` and fail clearly. Detect Pi OS in
get.sh (/etc/rpi-issue or archive.raspberrypi.com in sources) and fix its message.

**Verification:** 1/1 upheld, downgraded from low: facts correct, but target OS unaffected; mainly a wording gap.

## Rejected during verification

- **cloudflared auto-update depends on an unchecked Origin string, nothing shows stale cloudflared:** Cloudflare's
  release tooling sets Origin "cloudflared", so the pattern most likely matches; the doctor omission is info only.
- **Items to verify on a real unit (Cloudflare key under sqv):** not a defect; tests/vm-test.sh:478-500 already
  installs cloudflared from the real repo on Trixie apt.

## Coverage

Read in full: install.sh, get.sh, tvlink, tvlink-agent, tvlink-power (main code), tvlink-hotspot, all .service and
.timer units, the sudoers file, the udev rule, tests/vm-setup.sh. Read subprocess paths of tvlink-console and
tvlink-content (sudo, tvlink CLI, nmcli). Relevant parts of docs/design.md, docs/operations.md, docs/cloudflare.md.
Ran the built-in `test` mode of all five Python programs under Python 3.11, 3.12 and 3.13: all ok.

Dependency inventory:

| Component | Source | Notes |
|-----------|--------|-------|
| cage, wlr-randr, v4l-utils (cec-ctl, ir-ctl), unattended-upgrades, curl, sudo, dnsmasq-base, python3-gpiozero | Debian/RPi repo via install.sh | unpinned |
| chromium, python3-lgpio | RPi repo via install.sh | RPi repo only |
| cloudflared | Cloudflare apt repo, on demand | key over HTTPS, no fingerprint check, unpinned |
| overlayroot | installed at runtime by raspi-config | |
| network-manager (nmcli), iw, raspi-config, vcgencmd, initramfs-tools, systemd-timesyncd, iproute2, util-linux, procps, hostname, polkit | assumed from Pi OS image | not installed or checked |

No apt pinning or holds exist anywhere; the only staging is the timer.

Not checked (must be verified on a real unit or with network access): Release Origin fields and key format of
pkg.cloudflare.com and archive.raspberrypi.com (sandbox blocked both hosts); current Cloudflare key-rotation or
Trixie sqv advisories (web search found nothing specific); apt exit status on a rotated key for an
already-fetched repo (17-02). No repo files other than this report were modified.
