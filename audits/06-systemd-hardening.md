# 06. systemd unit hardening

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Every `*.service`, `*.timer` and `tvlink-usb@.service`: User/Group, NoNewPrivileges, ProtectSystem, ProtectHome,
PrivateTmp, PrivateDevices, CapabilityBoundingSet/AmbientCapabilities, RestrictAddressFamilies, SystemCallFilter,
ReadWritePaths, RestartSec/StartLimit loops, WatchdogSec, dependency ordering (After/Wants network-online), timer
accuracy and persistence. `systemd-analyze verify` was run on scratch copies (nothing installed). Per-unit directive
sets are recommended only where they are confidently compatible (kiosk needs DRM/input, power needs CEC/IR/GPIO).

## Summary

| Severity | Count |
|----------|-------|
| Critical | 0 |
| High | 0 |
| Medium | 0 |
| Low | 5 |
| Info | 2 |

Key takeaways:

1. The documented reasons for skipping hardening are wrong on systemd 257 (Trixie): seccomp-type settings no longer
   imply NoNewPrivileges for the sudo-using console, and no root service touches `/run/user`. Both docs mislead.
2. The LAN-facing console (8.2) and the four root services (9.4) can take compatible directive sets that lower
   offline exposure to 5.4-6.2 without breaking sudo, device or netlink access.
3. The kiosk (Chromium on remote content) can add NoNewPrivileges and RestrictSUIDSGID, cutting the browser-escape
   to setuid-root path.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 06-01 | Low | Console unit skips sudo-compatible hardening; stated reason does not hold | tvlink-console.service:10-28, docs/design.md:178-182 |
| 06-02 | Low | Root services power, net, hotspot, lastgood unsandboxed; `/run/user` reason stale | tvlink-power/net/hotspot/lastgood.service, docs/design.md:189-190 |
| 06-03 | Low | Kiosk unit lacks NoNewPrivileges and RestrictSUIDSGID | tvlink.service:10-28 |
| 06-04 | Low | tvlink-tunnel has no syscall filter or remaining cheap protections | tvlink-tunnel.service:12-26 |
| 06-05 | Low | Conf Wi-Fi profiles load after network-online.target can be reached | tvlink-net.service:4-13, tvlink-content.service:8-9, tvlink-tunnel.service:8-9, tvlink-content:291 |
| 06-06 | Info | systemd < 254 (bookworm, `--force`): ProtectHostname=yes sets NNP and breaks console sudo | tvlink-console.service:26, get.sh:27-28 |
| 06-07 | Info | tvlink-content and tvlink-fleet well sandboxed; a few cheap directives missing | tvlink-content.service:18-29, tvlink-fleet.service:14-28 |

## 06-01. Console unit skips sudo-compatible hardening; stated reason does not hold (Low)

**Location:** tvlink-console.service:10-28, docs/design.md:178-182

**Evidence:** The unit comment says "so no NoNewPrivileges, nor the settings that imply it (eg PrivateDevices,
SystemCallFilter, RestrictSUIDSGID)"; design.md:181 says "sudo is setuid, so the unit can't use NoNewPrivileges or the
settings that imply it". Yet the unit already sets ProtectHostname=yes (line 26), which systemd counts as a seccomp
setting (v257 `src/core/exec-invoke.c` `context_has_seccomp()`, l.1338-1355). Since v254, for a User= service whose
filter still allows capget/capset/prctl, systemd keeps CAP_SYS_ADMIN through setup (`keep_seccomp_privileges`,
l.5274-5293, 5337-5354), so `context_has_no_new_privileges()` (l.1357-1367) does not set NNP (l.5448).
tests/vm-test.sh:424-440 drives sudo through this unit and passes on Trixie. Offline score: 8.2 EXPOSED. Missing:
ProtectKernelTunables, ProtectKernelModules, ProtectKernelLogs, LockPersonality, RestrictRealtime, RestrictNamespaces,
SystemCallArchitectures, RestrictAddressFamilies.

**Impact:** The only LAN-facing service (also reachable via the tunnel). Code execution in it can reach kernel tunables
and logs, create user namespaces (common kernel LPE entry) and open any socket family. The comment and doc make
maintainers believe these settings are impossible.

**Recommendation:** Add to tvlink-console.service (no device access needed; sudo and the systemd-run re-exec over
D-Bus keep working):

```ini
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
LockPersonality=yes
RestrictRealtime=yes
RestrictNamespaces=yes
SystemCallArchitectures=native
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
```

Keep AF_NETLINK (sudo uses it for getifaddrs and audit). Do not add SystemCallFilter, PrivateDevices, ProtectClock,
DeviceAllow or CapabilityBoundingSet without testing sudo on hardware: root under sudo inherits the bounding set and
device policy. Scratch score 8.2 to 6.0; verify clean. Update the unit comment and design.md:181 to say only
NoNewPrivileges= itself, and a SystemCallFilter blocking capset/prctl, are off limits.

**Verification:** 1/1 upheld. Confirmed against systemd v257 source: seccomp settings do not imply NNP for this
User= service, and the VM test already relies on it; defense-in-depth gap plus misleading docs.

## 06-02. Root services power, net, hotspot, lastgood unsandboxed; `/run/user` reason stale (Low)

**Location:** tvlink-power.service:7-12, tvlink-net.service:8-13, tvlink-hotspot.service:11-18,
tvlink-lastgood.service:9-11, docs/design.md:189-190

**Evidence:** design.md:189-190 justifies no sandbox with "cec-ctl, ir-ctl, nmcli and the kiosk's Wayland socket
(`/run/user`)". Nothing in tvlink or tvlink-* references /run/user, WAYLAND_DISPLAY or XDG_RUNTIME_DIR. Root reaches
the display only via `ask()` (tvlink:789-798, runuser to kiosk writing /run/tvlink/request). Actual needs:

- power: writes /run/tvlink-power, /run/tvlink-cec.lock, /run/tvlink-display, cwd /run (lgpio notify files), removes
  /boot/firmware/.tvlink-planned-reboot (tvlink-power:43-44,139-147; tvlink:334,397); opens /dev/cec*, /dev/lirc*,
  /dev/gpiochip*; mktemp in /tmp (tvlink:450); runuser.
- net: writes /run/NetworkManager/system-connections and /run/tvlink-wifiN (tvlink:493-510); nmcli, `iw reg set`.
- hotspot: writes only its RuntimeDirectory (tvlink-hotspot:25,85-92,105); nmcli, ip, iw.
- lastgood: writes /var/lib/tvlink (tvlink:690-705); runuser.

None needs /home, kernel modules or tunables, or IP sockets. Offline exposure 9.4 UNSAFE each.

**Impact:** A flaw in anything these root processes run (nmcli, iw, cec-ctl, ir-ctl, gpiozero/lgpio, PAM via runuser)
yields full root with writable /etc, /usr and /var. The stale doc discourages hardening.

**Recommendation:** These sets verify clean and lower scores from 9.4 to 5.4-6.2.

tvlink-power.service (no PrivateDevices):

```ini
NoNewPrivileges=yes
ProtectSystem=strict
ReadWritePaths=/run -/boot/firmware
ProtectHome=yes
PrivateTmp=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
ProtectHostname=yes
RestrictAddressFamilies=AF_UNIX AF_NETLINK
RestrictNamespaces=yes
LockPersonality=yes
RestrictRealtime=yes
SystemCallArchitectures=native
```

tvlink-net.service:

```ini
NoNewPrivileges=yes
ProtectSystem=strict
ReadWritePaths=/run
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
RestrictAddressFamilies=AF_UNIX AF_NETLINK
RestrictNamespaces=yes
LockPersonality=yes
RestrictRealtime=yes
SystemCallArchitectures=native
```

tvlink-hotspot.service: same as net without ReadWritePaths (RuntimeDirectory stays writable).
tvlink-lastgood.service: same as net with `ReadWritePaths=-/var/lib/tvlink` instead of /run.

Verify on hardware before adding, for power, DeviceAllow=char-cec/char-lirc/char-gpiochip with DevicePolicy=closed
or ProtectKernelTunables; for net and hotspot, CapabilityBoundingSet=CAP_NET_ADMIN. Power and lastgood use runuser
(CAP_SETUID/CAP_SETGID), so leave their bounding set alone. Correct design.md:189-190.

**Verification:** 1/1 upheld. Units have no sandbox directives; /run/user appears only in the doc and a test; root
never uses the Wayland socket. Hardening gap, not an exploit.

## 06-03. Kiosk unit lacks NoNewPrivileges and RestrictSUIDSGID (Low)

**Location:** tvlink.service:10-28

**Evidence:** tvlink.service runs `tvlink kiosk` as User=kiosk: cage, then Chromium on arbitrary pages
(tvlink:277-325). No NoNewPrivileges, RestrictSUIDSGID, ProtectKernelModules, ProtectKernelLogs, ProtectControlGroups or
LockPersonality. Offline 9.0 UNSAFE. install.sh:28-41 restricts the account, but setuid-root programs (sudo, su, mount,
passwd, chfn) remain executable. Nothing in the kiosk path needs privilege gain; PAM/logind setup happens before NNP
(exec-invoke v257 l.4947 setup_pam, before l.5448).

**Impact:** After a browser-sandbox escape to the kiosk user, any setuid-root bug (eg CVE-2021-3156 in sudo) is a path
to root.

**Recommendation:** Add to tvlink.service (verify clean; score 9.0 to 7.8):

```ini
NoNewPrivileges=yes
RestrictSUIDSGID=yes
ProtectKernelModules=yes
ProtectKernelLogs=yes
ProtectControlGroups=yes
LockPersonality=yes
```

Chromium's namespace and seccomp-bpf sandboxes work under no_new_privs (assumes unprivileged user namespaces stay
available, as on the Pi kernel). Do NOT add: ProtectHome= (hides /run/user, the Wayland socket); PrivateDevices=,
ProtectClock= or DeviceAllow= (device allowlist blocks /dev/dri/renderD*); RestrictNamespaces= (Chromium sandbox);
MemoryDenyWriteExecute= (V8 JIT); ProtectSystem=strict (read-only XDG runtime dir).

**Verification:** 1/1 upheld. No sandboxing directive in the unit and no sudo/setuid use in the kiosk path; needs a
sandbox escape first, so low.

## 06-04. tvlink-tunnel has no syscall filter or remaining cheap protections (Low)

**Location:** tvlink-tunnel.service:12-26

**Evidence:** DynamicUser=yes (implies ProtectSystem=strict, PrivateTmp, NoNewPrivileges, RestrictSUIDSGID), empty
CapabilityBoundingSet= and RestrictAddressFamilies are set. Missing: SystemCallFilter, SystemCallArchitectures,
LockPersonality, RestrictNamespaces, RestrictRealtime, ProtectKernelLogs, ProtectClock, ProtectHostname,
MemoryDenyWriteExecute. Offline 4.2. cloudflared parses attacker-reachable traffic and proxies it to the console;
tvlink-content.service already uses SystemCallFilter=@system-service.

**Impact:** A cloudflared bug runs with the full syscall surface, including user-namespace creation.

**Recommendation:** Add (score 4.2 to 1.5, verify clean):

```ini
SystemCallFilter=@system-service
SystemCallArchitectures=native
LockPersonality=yes
RestrictNamespaces=yes
RestrictRealtime=yes
ProtectKernelLogs=yes
ProtectClock=yes
ProtectHostname=yes
MemoryDenyWriteExecute=yes
```

ProtectClock is safe since PrivateDevices=yes already closes the device policy; Go needs no W+X memory.

**Verification:** 1/1 upheld. Directives confirmed absent, no drop-in adds them; requires a cloudflared bug first.

## 06-05. Conf Wi-Fi profiles load after network-online.target can be reached (Low)

**Location:** tvlink-net.service:4-13, tvlink-content.service:8-9, tvlink-tunnel.service:8-9, tvlink-content:291

**Evidence:** tvlink-net has only After=/Wants=NetworkManager.service, with no Before=network-online.target or
NetworkManager-wait-online.service. `tvlink net` returns after `nmcli connection load` without waiting for activation
(tvlink:509). tvlink-content and tvlink-tunnel (also tvlink-fleet) order on network-online.target, which
`nm-online -s` reaches once NM finishes startup with its existing profiles. A unit whose only network is
WIFI1/2_SSID from tvlink.conf can reach network-online with no link; the first content sync fails and main() sleeps
`min(every, 60 * 2 ** min(fails, 4))`, 120 s.

**Impact:** First sync after boot fails and logs an error; up to 2 minutes delay for synced content. cloudflared
retries on its own. Nothing breaks permanently.

**Recommendation:** Add `Before=network-online.target NetworkManager-wait-online.service` to tvlink-net.service. Also
have `tvlink net` wait briefly for activation (eg `nmcli -w 15 connection up tvlink-wifi1` when the profile changed,
within TimeoutStartSec=20), or retry the first failed content sync sooner.

**Verification:** 1/1 upheld. No ordering against network-online anywhere in the repo; no activation wait; backoff
matches 120 s.

## 06-06. systemd < 254 (bookworm, `--force`): ProtectHostname=yes sets NNP and breaks console sudo (Info)

**Location:** tvlink-console.service:26, get.sh:27-28

**Evidence:** In systemd v252 `src/core/execute.c`, `c->protect_hostname` is among settings implying NNP for
unprivileged users (l.1443), and there is no keep_seccomp_privileges path. With User=tvlink-console and no
CAP_SYS_ADMIN, NNP is set (l.5005) and sudo refuses ("no new privileges flag is set"). get.sh refuses non-Trixie only
without `--force`.

**Impact:** On a forced bookworm install every sudo-backed console action (settings, reboot, update, on/off) fails.
Trixie (systemd 257) is unaffected.

**Recommendation:** Document that the console needs systemd 254 or later, or have install.sh drop ProtectHostname= via
a drop-in when `systemctl --version` is below 254. Note 06-01's additions have the same constraint.

**Verification:** 1/1 upheld. Confirmed in v252 and v257 source; only on a platform refused without `--force`.

## 06-07. tvlink-content and tvlink-fleet well sandboxed; a few cheap directives missing (Info)

**Location:** tvlink-content.service:18-29, tvlink-fleet.service:14-28

**Evidence:** Both have an empty CapabilityBoundingSet, PrivateDevices, ProtectKernelTunables/Modules/ControlGroups,
ProtectProc=invisible, RestrictAddressFamilies and SystemCallFilter=@system-service. content runs as root with no
capabilities, NoNewPrivileges=yes and ProtectSystem=strict; fleet uses DynamicUser=yes (implies NNP, RestrictSUIDSGID,
ProtectSystem=strict). Offline 3.3 and 2.8. Neither sets ProtectKernelLogs, ProtectClock, ProtectHostname,
LockPersonality, RestrictRealtime, RestrictNamespaces or SystemCallArchitectures; content lacks RestrictSUIDSGID.

**Impact:** Small residual kernel attack surface for processes fetching and parsing remote data.

**Recommendation:** Add ProtectKernelLogs=yes, ProtectClock=yes, ProtectHostname=yes, LockPersonality=yes,
RestrictRealtime=yes, RestrictNamespaces=yes, SystemCallArchitectures=native, plus RestrictSUIDSGID=yes on content.
Scores go to 1.9 and 1.5; verify clean. Fleet is not installed by install.sh (fleet servers only); a drop-in
TVLINK_CONSOLE_PORT below 1024 cannot bind with the empty bounding set (docs/fleet.md:37-38 suggests 8090, fine).

**Verification:** 1/1 upheld. Missing directives confirmed; evidence slightly misstated content as DynamicUser
(it is root with NNP), which does not change the conclusion.

## Rejected during verification

- **Oneshot units have no start timeout (tvlink-usb@, tvlink-lastgood, tvlink-reboot):** a stop job replaces a
  running start job (so usb_apply is not blocked), BindsTo=dev-%i.device stops the unit on unplug, and a D-state hang
  would ignore a TimeoutStartSec kill anyway; no outcome would change.

## Coverage

Read in full: every `*.service`, `*.timer`, tvlink-usb@.service, 90-tvlink-usb.rules, tvlink-console.sudoers,
install.sh, the tvlink CLI (1034 lines), tvlink-content, tvlink-hotspot, tvlink-power (main and test). Read the
sandbox-relevant parts of tvlink-console and tvlink-agent (paths, subprocess/sudo use, bind address, claim-file
perms), plus docs/design.md (privilege model), docs/fleet.md, tests/vm-setup.sh, relevant tests/vm-test.sh and
.github/workflows/checks.yml.

Commands:

- `systemd-analyze verify` (systemd 255) on scratch copies with rewritten paths, plus instantiated tvlink-usb@sda1: no
  warnings. A deliberately broken unit confirmed verify reports errors.
- `systemd-analyze security --offline=true` before: console 8.2, content 3.3, fleet 2.8, tunnel 4.2, kiosk 9.0,
  power/net/hotspot/lastgood/reboot/usb@ 9.4. With recommendations (scratch only): console 6.0, kiosk 7.8, power 6.2,
  net 5.4, hotspot 5.4, lastgood 5.5, tunnel 1.5, content 1.9, fleet 1.5; all verify clean.
- systemd source (v252 execute.c, v255/v257 exec-invoke.c) checked for the NNP question.
- Built-in tests of tvlink-console, tvlink-content, tvlink-hotspot, tvlink-power, tvlink-agent: all ok.

Checked, no issue: Restart/StartLimit (RestartSec 5-60 s stays under the default limit; tvlink.service sets
StartLimitIntervalSec=0 on purpose); timers (reboot 03:30 without Persistent, intentional; lastgood hourly, gated by
ConditionPathExists); ordering (console binds `::`, network.target suffices; kiosk After getty/user-sessions with
Conflicts=getty@tty1; hotspot After tvlink-net and NetworkManager); RuntimeDirectory/StateDirectory modes and UMask;
tunnel token via LoadCredential; WatchdogSec (no program sends WATCHDOG=1, so adding it would kill them).

Not checked: behaviour on Pi 5 hardware (CEC, IR, GPIO, DRM) or under systemd as PID1 (container PID1 is not
systemd). Device allowlists, capability bounding sets for root services and ProtectKernelTunables for power are
marked as needing hardware verification.
