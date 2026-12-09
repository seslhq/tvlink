#!/bin/bash
# Install tvlink on Raspberry Pi OS Lite 64-bit (Trixie). Safe to rerun; also how a unit is updated.
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 cpwillis (https://github.com/seslhq/tvlink)
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run as root: sudo ./install.sh" >&2; exit 1; }
# Files others read (the polkit rule, Chromium's policy, folders) get the same modes whatever umask sudo passed on;
# private ones set their own.
umask 022
# Under the read-only overlay every change here would vanish at the next reboot. TVLINK_MOUNTS: as in tvlink (tests).
! grep -q ' / overlay ' "${TVLINK_MOUNTS:-/proc/mounts}" ||
  { echo "The read-only root is on: turn it off (sudo tvlink overlay off) and reboot first" >&2; exit 1; }
cd "$(dirname "$0")"
BOOT=/boot/firmware
CONF=$BOOT/tvlink.conf
PREV=/var/lib/tvlink/prev           # the installed files this install replaces, put back if it fails
RESULT=/var/lib/tvlink/last-install # how the last install went, for tvlink doctor
# One install, tvlink set or boot file writer at a time: tvlink's lock, held until exit (the nightly reboot and tvlink
# reboot wait for it), and already held for the tvlink commands below. apt and its daemons don't get it (9>&-).
# Root's alone (0600): flock works on a read-only fd, so any user who could open it could hold it.
(umask 077 && : >>/run/tvlink.lock) && chmod 600 /run/tvlink.lock
exec 9>>/run/tvlink.lock
flock -w 600 9 || { echo "Another install or tvlink set is running: try again" >&2; exit 1; }
export TVLINK_LOCKED=1

# Each file goes in beside its target (a name sudo, systemd and udev skip), is flushed, then renamed over it: a power
# cut leaves the old file or the new one, never an empty one. Mode, file here, target; three at a time.
put=(440 tvlink-console.sudoers /etc/sudoers.d/tvlink-console
  644 90-tvlink-usb.rules /etc/udev/rules.d/90-tvlink-usb.rules 644 splash.html /usr/share/tvlink/splash.html)
for f in tvlink tvlink-power tvlink-agent tvlink-console tvlink-content tvlink-hotspot; do
  put+=(755 "$f" "/usr/local/bin/$f")
done
for f in tvlink.service tvlink-power.service tvlink-net.service tvlink-reboot.service tvlink-reboot.timer \
  tvlink-console.service tvlink-tunnel.service tvlink-content.service tvlink-usb@.service tvlink-lastgood.service \
  tvlink-lastgood.timer tvlink-hotspot.service; do
  put+=(644 "$f" "/etc/systemd/system/$f")
done
targets=() added=() placed=0
for ((i = 2; i < ${#put[@]}; i += 3)); do targets+=("${put[i]}"); done
# apt's settings and the drop-ins of its units, each written beside it first: under a name apt skips without a notice
# (.dpkg-*; any other one would be named in every apt run's output) and one systemd skips (not .conf). finish removes
# any left, without the hold list's lock: tvlink stage writes beside 52tvlink under a name of its own (.dpkg-tvstage),
# removed below under that lock.
apt_conf=/etc/apt/apt.conf.d/52tvlink
apt_new=$apt_conf.dpkg-tvlink
drop_ins=(/etc/systemd/system/apt-daily{,-upgrade}.service.d/tvlink.conf)
version() { /usr/local/bin/tvlink show 2>/dev/null | sed -n 's/^VERSION=//p'; }
result() { # line: when and how it went, for tvlink doctor
  printf '%s %s\n' "$(date '+%F %H:%M')" "$1" >"$RESULT.tmp" && sync "$RESULT.tmp" && mv -f "$RESULT.tmp" "$RESULT"
}
# An update takes effect now; a first install starts at the next boot, except the console, so it can be claimed now.
restart() {
  systemctl try-restart tvlink.service tvlink-power.service tvlink-net.service tvlink-tunnel.service \
    tvlink-content.service tvlink-hotspot.service
  systemctl restart tvlink-console.service
}
# On a failure once files are replaced, the ones kept in $PREV go back (and files new to this install go), so a unit is
# never left with half of each version; the services restart on the old one.
finish() {
  local rc=$?
  set +e
  trap - EXIT
  rm -f "${targets[@]/%/.tvlink-new}" "$apt_new" "${drop_ins[@]/%/.tvlink-new}"
  if [ "$rc" = 0 ]; then
    result "installed $(version)"
  elif [ "$placed" = 1 ] && [ -d "$PREV" ]; then
    echo "The install failed: putting back the version it replaced" >&2
    rm -f "${added[@]}"
    find "$PREV" -type f | while IFS= read -r f; do
      f=${f#"$PREV"} && cp -a "$PREV$f" "$f.tvlink-new" && mv -f "$f.tvlink-new" "$f"
    done
    sync
    TVLINK_CONF="$CONF" /usr/local/bin/tvlink boot
    systemctl daemon-reload
    restart
    result "failed, put back $(version)"
  elif [ "$placed" = 1 ]; then
    result "failed, with no earlier version to put back: run the install again"
  else
    result "failed before changing tvlink"
  fi
  exit "$rc"
}
install -d -m 755 /var/lib/tvlink
trap finish EXIT

# DPkg::Lock::Timeout doesn't cover the package lists' lock, which apt-daily holds at first boot: retry for 5 min.
# Every source but Cloudflare's (units with a tunnel), which is refreshed below and only warns: an outage or a new key
# there never stops an install. The lists of the sources left out are kept.
src=$(mktemp -d)
find /etc/apt/sources.list.d -maxdepth 1 -type f ! -name cloudflared.list -exec cp -t "$src" {} +
for i in {1..30}; do
  apt-get -o DPkg::Lock::Timeout=300 -o Dir::Etc::SourceParts="$src" -o APT::Get::List-Cleanup=0 update 9>&- &&
    break
  ((i < 30)) || { rm -rf "$src"; exit 1; }
  sleep 10
done
rm -rf "$src"
# --no-upgrade: installed packages update on the unattended-upgrades schedule, and a held one does not stop this. What
# Pi OS Lite has anyway too, which plain Debian may lack: NetworkManager (tvlink net, the hotspot), iw and the
# regulatory database (the hotspot's phones), and timesyncd (whether the clock is synced). dnsmasq: hotspot addresses.
apt-get install -o DPkg::Lock::Timeout=300 -y --no-upgrade cage wlr-randr chromium v4l-utils unattended-upgrades \
  curl python3-gpiozero python3-lgpio sudo dnsmasq-base iw network-manager wireless-regdb systemd-timesyncd 9>&-
# Units with a tunnel: Cloudflare's key (if it is still the one this tvlink pins), source and pin, written again.
[ ! -s /etc/tvlink/tunnel-token ] || ./tvlink tunnel repo 9>&- ||
  echo "Warning: Cloudflare's apt source not refreshed: cloudflared keeps the version it has" >&2

# Daily updates: Debian's security ones, all of the Raspberry Pi repo's (Chromium, the kernel, firmware, cage), and
# Cloudflare's cloudflared on units with a tunnel (tvlink set TUNNEL_TOKEN adds it, pinned to that package). Not the
# bootloader (rpi-eeprom): a flash at the nightly reboot is not needed for signage; update it by hand. Staged updates'
# hold list (tvlink stage, below) is a block at the end, kept here. Every install.sh before them writes the file
# whole, so going back to one holds nothing back. (53tvlink-stage: where the hold list was at first.) Under the hold
# list's own lock, which tvlink stage takes to write it (root's alone, as above), held only while it is written.
# Written whole, as tvlink stage does: beside it ($apt_new, above), flushed, renamed over it. One cut short by a power
# cut would stop every apt command, this script's apt-get update included, before it got here. Also
# removes 52tvlink.tmp, which an older tvlink stage could leave behind and apt names in every run's output, and the
# list a power cut left beside it as tvlink stage wrote it.
(umask 077 && : >>/run/tvlink-apt.lock) && chmod 600 /run/tvlink-apt.lock
{
  flock 6
  hold=$(sed -n '/^\/\/ tvlink stage:/,$p' "$apt_conf" 2>/dev/null) || hold=
  {
    cat <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Origins-Pattern { "origin=Raspberry Pi Foundation"; "origin=cloudflared"; };
Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };
EOF
    [ -z "$hold" ] || printf '%s\n' "$hold"
  } >"$apt_new"
  sync "$apt_new"
  mv -f "$apt_new" "$apt_conf"
  rm -f /etc/apt/apt.conf.d/53tvlink-stage "$apt_conf.tmp" "$apt_conf.dpkg-tvstage"
} 6>>/run/tvlink-apt.lock

# The browser runs as kiosk: never an admin account. Its seat (cage, via logind) needs only render, and it may not
# use polkit actions (power off, network settings) or cron.
! id -nG kiosk 2>/dev/null | grep -qwE 'sudo|adm' ||
  { echo "User kiosk is an admin: image the Pi with another user name" >&2; exit 1; }
id kiosk >/dev/null 2>&1 || useradd -M -d /home/kiosk -s /usr/sbin/nologin kiosk
# Its home is root's and empty, so it can plant nothing that runs later (user units, Python user site, autostart);
# the session's HOME is /run/tvlink (tvlink.service). An older kiosk-owned home goes (rm doesn't follow its links).
[ "$(stat -c %U /home/kiosk 2>/dev/null)" = root ] || rm -rf /home/kiosk
install -d -o root -g root -m 755 /home/kiosk
usermod -G render kiosk
# The last good screen shows the board: the kiosk's group only (older versions left it readable by all).
[ ! -e /var/lib/tvlink/last.jpg ] || { chgrp kiosk /var/lib/tvlink/last.jpg && chmod 640 /var/lib/tvlink/last.jpg; }
mkdir -p /etc/polkit-1/rules.d
printf 'polkit.addRule(function (a, s) { if (s.user == "kiosk") return polkit.Result.NO; });\n' \
  >/etc/polkit-1/rules.d/10-tvlink.rules
grep -qx kiosk /etc/cron.deny 2>/dev/null || echo kiosk >>/etc/cron.deny

# The unit console runs as its own user, with root only for the tvlink commands in its sudoers file.
id tvlink-console >/dev/null 2>&1 || useradd --system -M -d /nonexistent -s /usr/sbin/nologin tvlink-console
visudo -cqf tvlink-console.sudoers || { echo "tvlink-console.sudoers does not parse" >&2; exit 1; }

# The installed version first, whole, so a failure below can put it back (none on a first install).
rm -rf "$PREV.new"
if [ -e /usr/local/bin/tvlink ]; then
  install -d -m 700 "$PREV.new"
  for f in "${targets[@]}"; do [ ! -e "$f" ] || cp -a --parents "$f" "$PREV.new"; done
  sync
fi
rm -rf "$PREV"
[ ! -d "$PREV.new" ] || mv "$PREV.new" "$PREV"
# The new files beside their targets, then flushed, then renamed: the programs, the sudoers file, the units, the udev
# rule for USB sticks (tvlink-usb@, USB_CONTENT) and the splash. /var/lib/tvlink (above) holds synced content and the
# last good screen, which the kiosk reads.
for ((i = 0; i < ${#put[@]}; i += 3)); do
  mkdir -p "${put[i + 2]%/*}" && install -m "${put[i]}" "${put[i + 1]}" "${put[i + 2]}.tvlink-new"
done
# The commit, from get.sh or tvlink update, goes in the version (eg 0.1.0+66cd5b5); a copied folder keeps the plain one.
[[ ! ${TVLINK_COMMIT:-} =~ ^[0-9a-f]{40}$ ]] ||
  sed -i "s/^VERSION=\(.*\)/VERSION=\1+${TVLINK_COMMIT:0:7}/" /usr/local/bin/tvlink.tvlink-new
sync
placed=1
for f in "${targets[@]}"; do
  [ -e "$f" ] || added+=("$f")
  mv -f "$f.tvlink-new" "$f"
done
sync
udevadm control --reload
[ -e "$CONF" ] || install -m 644 tvlink.conf.example "$CONF"
install -d "$BOOT/tvlink" # local content, see SOURCE
settings=$(TVLINK_CONF="$CONF" ./tvlink show)

# Upgrades install at 02:30 so the 03:30 reboot loads them. Canary units (UPDATE_DAY blank) every day; the rest only
# on UPDATE_DAY, and only upgrades they have seen for 3 days (tvlink stage), so canaries run each first and there is
# time to hold a bad package (apt-mark hold). No mid-day catch-up after a cut.
UPDATE_DAY=$(sed -n 's/^UPDATE_DAY=//p' <<<"$settings")
mkdir -p /etc/systemd/system/apt-daily-upgrade.timer.d /etc/systemd/system.conf.d /etc/NetworkManager/conf.d \
  /etc/chromium/policies/managed /etc/systemd/journald.conf.d
printf '[Timer]\nOnCalendar=\nOnCalendar=%s*-*-* 02:30\nRandomizedDelaySec=15m\nPersistent=false\n' \
  "${UPDATE_DAY:+$UPDATE_DAY }" >/etc/systemd/system/apt-daily-upgrade.timer.d/tvlink.conf
# Under the read-only root (tvlink overlay) downloads and upgrades would land in RAM and be gone at the next boot: none.
# With UPDATE_DAY, tvlink stage notes the upgrades on offer after each list update, and holds the new ones back before
# each upgrade run; a failure there leaves the last hold list. tvlink stage tells a canary by this drop-in (without the
# stage line), not by the conf: written before the canary step below takes the hold list's lock, so a stage that waited
# for it sees the unit is a canary and writes no list back. Each written whole, beside it (a name systemd skips),
# flushed and renamed over it: a stage reading it at any hour, or the unit after a power cut, finds the old one or the
# new one, never one cut short without its stage line (which stage would read as a canary's, and clear the list).
for u in "${drop_ins[0]}:ExecStartPost" "${drop_ins[1]}:ExecStartPre"; do
  f=${u%:*}
  mkdir -p "${f%/*}"
  {
    printf '[Service]\nExecCondition=/bin/sh -c %s\n' "'! grep -q \" / overlay \" /proc/mounts'"
    [ -z "$UPDATE_DAY" ] || echo "${u#*:}=-/usr/local/bin/tvlink stage"
  } >"$f.tvlink-new"
  sync "$f.tvlink-new"
  mv -f "$f.tvlink-new" "$f"
done
if [ -z "$UPDATE_DAY" ]; then # a canary: nothing waits
  {
    flock 6
    sed '/^\/\/ tvlink stage:/,$d' "$apt_conf" >"$apt_new"
    sync "$apt_new"
    mv -f "$apt_new" "$apt_conf"
    rm -f /var/lib/tvlink/apt-seen
  } 6>>/run/tvlink-apt.lock
fi
# A hung kernel reboots the Pi (15 s is the most every Pi watchdog driver accepts). Applies from the next boot.
printf '[Manager]\nRuntimeWatchdogSec=15\nRebootWatchdogSec=10min\n' >/etc/systemd/system.conf.d/tvlink.conf
# The journal in RAM, as Pi OS keeps it (plain Debian keeps it on the card, a line at a time), 32 MB at most. Applies
# from the next boot.
printf '[Journal]\nStorage=volatile\nRuntimeMaxUse=32M\n' >/etc/systemd/journald.conf.d/tvlink.conf
# Wi-Fi power save causes most Pi signage drop-outs: off, in raspi-config's own file.
printf '[connection]\nwifi.powersave = 2\n' >/etc/NetworkManager/conf.d/default-wifi-powersave-off.conf
# A keyboard plugged into the Pi can't open DevTools, browser pages or file dialogs, and pages can't download;
# remote debugging (CDP) is unaffected.
printf '{"URLBlocklist": ["devtools://*", "view-source:*", "chrome://*"], "AllowFileSelectionDialogs": false,
 "DownloadRestrictions": 3}\n' >/etc/chromium/policies/managed/tvlink.json

# No rainbow screen from the firmware.
grep -q '^disable_splash=1' "$BOOT/config.txt" || printf '\n[all]\ndisable_splash=1\n' >>"$BOOT/config.txt"
# cmdline.txt (HDMI mode, hotplug, EDID, a quiet boot) and config.txt (IR overlays) from the settings: tvlink boot.
TVLINK_CONF="$CONF" ./tvlink boot
# Captured EDIDs (tvlink edid capture) go into the initramfs too, for a display driver loaded from it.
mkdir -p /etc/initramfs-tools/hooks
cat >/etc/initramfs-tools/hooks/tvlink-edid <<'EOF'
#!/bin/sh
[ "$1" = prereqs ] && exit 0
. /usr/share/initramfs-tools/hook-functions
for f in /lib/firmware/edid/tvlink-*.bin; do [ -f "$f" ] && copy_file firmware "$f"; done
exit 0
EOF
chmod 755 /etc/initramfs-tools/hooks/tvlink-edid

# systemd before 254 (eg Bookworm, with get.sh --force) sets NoNewPrivileges for the console's kernel and address
# family settings, and sudo then refuses every console action: off there. Trixie has 257. (tvlink's rerun for the
# console has no --expand-environment=no there either: it doubles each $ instead.)
d=/etc/systemd/system/tvlink-console.service.d
v=$(systemctl --version | awk 'NR == 1 {print $2 + 0}')
if [ "${v:-0}" -lt 254 ]; then
  mkdir -p "$d"
  {
    echo '[Service]'
    printf '%s=no\n' ProtectHostname ProtectKernelTunables ProtectKernelModules ProtectKernelLogs LockPersonality \
      RestrictRealtime RestrictNamespaces
    printf '%s=\n' SystemCallArchitectures RestrictAddressFamilies
  } >"$d/old-systemd.conf"
else
  rm -f "$d/old-systemd.conf"
fi

# Raspberry Pi Connect (preinstalled on Lite) runs as the admin user's service: keep it up without a login.
[ -z "${SUDO_USER:-}" ] || loginctl enable-linger "$SUDO_USER"

sync # all of it on the card before anything restarts
systemctl daemon-reload
systemctl enable tvlink.service tvlink-power.service tvlink-net.service tvlink-reboot.timer tvlink-console.service \
  tvlink-content.service tvlink-lastgood.timer tvlink-hotspot.service
restart
# The console is the way back in: it must come up and stay up (the same process 5 s on), else the old version goes back.
console_pid() { systemctl show -p MainPID --value tvlink-console.service; }
sleep 3
pid=$(console_pid)
sleep 5
[ "${pid:-0}" != 0 ] && [ "$(console_pid)" = "$pid" ] ||
  { echo "tvlink-console does not stay up: journalctl -u tvlink-console" >&2; exit 1; }

echo "Installed tvlink $(version). First install: set BOARD_URL if needed, then reboot."
