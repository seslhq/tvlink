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
REL=/var/lib/tvlink/release         # this release's files once it works, and release.prev the one before (rollback)
# One install, tvlink set or boot file writer at a time: tvlink's lock, held until exit (the nightly reboot and tvlink
# reboot wait for it), and already held for the tvlink commands below. apt and its daemons don't get it (9>&-).
# Root's alone (0600): flock works on a read-only fd, so any user who could open it could hold it.
(umask 077 && : >>/run/tvlink.lock) && chmod 600 /run/tvlink.lock
exec 9>>/run/tvlink.lock
flock -w 600 9 || { echo "Another install or tvlink set is running: try again" >&2; exit 1; }
export TVLINK_LOCKED=1

# Each file goes in beside its target (a name sudo, systemd and udev skip), is flushed, then renamed over it: a power
# cut leaves the old file or the new one, never an empty one. Mode, file here, target; three at a time.
put=(440 config/tvlink-console.sudoers /etc/sudoers.d/tvlink-console
  644 config/90-tvlink-usb.rules /etc/udev/rules.d/90-tvlink-usb.rules
  644 share/splash.html /usr/share/tvlink/splash.html
  644 CHANGELOG.md /usr/share/tvlink/CHANGELOG.md
  755 bin/tvlink-motd /etc/update-motd.d/50-tvlink)
for f in tvlink tvlink-power tvlink-agent tvlink-console tvlink-content tvlink-hotspot; do
  put+=(755 "bin/$f" "/usr/local/bin/$f")
done
for f in tvlink.service tvlink-power.service tvlink-net.service tvlink-reboot.service tvlink-reboot.timer \
  tvlink-console.service tvlink-tunnel.service tvlink-content.service tvlink-usb@.service tvlink-lastgood.service \
  tvlink-lastgood.timer tvlink-hotspot.service tvlink-boot.service tvlink-watch.service tvlink-watch.timer \
  tvlink-autoupdate.service tvlink-autoupdate.timer; do
  put+=(644 "systemd/$f" "/etc/systemd/system/$f")
done
targets=() added=() placed=0
for ((i = 2; i < ${#put[@]}; i += 3)); do targets+=("${put[i]}"); done
# apt's settings and the drop-ins of its units, each written beside it first: under a name apt skips without a notice
# (.dpkg-*; any other one would be named in every apt run's output) and one systemd skips (not .conf). finish removes
# any left.
apt_conf=/etc/apt/apt.conf.d/52tvlink
apt_new=$apt_conf.dpkg-tvlink
drop_ins=(/etc/systemd/system/apt-daily{,-upgrade}.service.d/tvlink.conf)
version() { /usr/local/bin/tvlink show 2>/dev/null | sed -n 's/^VERSION=//p'; }
result() { # line: when and how it went, for tvlink doctor
  printf '%s %s\n' "$(date '+%F %H:%M %Z')" "$1" >"$RESULT.tmp" && sync "$RESULT.tmp" && mv -f "$RESULT.tmp" "$RESULT"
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
    for f in "${added[@]}"; do [[ $f != *.timer ]] || systemctl disable --now "${f##*/}"; done # enabled above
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

# A power cut during an earlier apt run leaves dpkg half done, and every apt-get install fails until it is finished.
dpkg --configure -a 9>&- || echo "Warning: dpkg --configure -a failed: the install below may too" >&2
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
[ ! -s /etc/tvlink/tunnel-token ] || bin/tvlink tunnel repo 9>&- ||
  echo "Warning: Cloudflare's apt source not refreshed: cloudflared keeps the version it has" >&2

# Under the read-only root (tvlink overlay) downloads and upgrades would land in RAM and be gone at the next boot: none.
# Nor while they are paused (tvlink updates pause), eg while a canary shows a bad one.
# Daily updates: Debian's security ones, all of the Raspberry Pi repo's (Chromium, the kernel, firmware, cage), and
# Cloudflare's cloudflared on units with a tunnel (tvlink set TUNNEL_TOKEN adds it, pinned to that package). Not the
# bootloader (rpi-eeprom): a flash at the nightly reboot is not needed for signage; update it by hand. Each file written
# whole: beside it, flushed, renamed over it. 52tvlink cut short by a power cut would stop every apt command, this
# script's apt-get update included, before it got here.
for f in "${drop_ins[@]}"; do
  mkdir -p "${f%/*}"
  printf '[Service]\nExecCondition=/bin/sh -c %s\n' \
    "'! grep -q \" / overlay \" /proc/mounts && [ ! -e /var/lib/tvlink/updates-paused ]'" >"$f.tvlink-new"
  sync "$f.tvlink-new"
  mv -f "$f.tvlink-new" "$f"
done
# Some earlier builds held new upgrades back on units with UPDATE_DAY: tvlink stage, a hold list at the end of 52tvlink,
# and the files removed below. A stage of theirs that holds its lock is waited for. One that runs later, from the old
# tvlink and the units systemd still has loaded, may write a list back (some decided from UPDATE_DAY alone), so this
# runs again once the new tvlink, which has no stage, and its units are in place (below systemctl daemon-reload).
apt_settings() {
  [ ! -e /run/tvlink-apt.lock ] || flock /run/tvlink-apt.lock rm -f /run/tvlink-apt.lock
  cat >"$apt_new" <<'EOF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
Unattended-Upgrade::Origins-Pattern { "origin=Raspberry Pi Foundation"; "origin=cloudflared"; };
Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };
EOF
  sync "$apt_new"
  mv -f "$apt_new" "$apt_conf"
  rm -f /etc/apt/apt.conf.d/53tvlink-stage{,.tmp} "$apt_conf".{tmp,tvlink-new,dpkg-tvstage} \
    /var/lib/tvlink/apt-seen{,.tmp}
}
apt_settings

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
visudo -cqf config/tvlink-console.sudoers || { echo "tvlink-console.sudoers does not parse" >&2; exit 1; }

# The installed version first, whole, so a failure below can put it back (none on a first install).
rm -rf "$PREV.new"
first=1
if [ -e /usr/local/bin/tvlink ]; then
  first=
  install -d -m 700 "$PREV.new"
  for f in "${targets[@]}"; do [ ! -e "$f" ] || cp -a --parents "$f" "$PREV.new"; done
  sync
fi
rm -rf "$PREV"
[ ! -d "$PREV.new" ] || mv "$PREV.new" "$PREV"
# The new files beside their targets, then flushed, then renamed: the programs, the sudoers file, the units, the udev
# rule for USB sticks (tvlink-usb@, USB_CONTENT), the splash and the SSH login lines. /var/lib/tvlink (above) holds
# synced content and the last good screen, which the kiosk reads.
for ((i = 0; i < ${#put[@]}; i += 3)); do
  mkdir -p "${put[i + 2]%/*}" && install -m "${put[i]}" "${put[i + 1]}" "${put[i + 2]}.tvlink-new"
done
# The commit, from get.sh or tvlink update, is the version (eg 66cd5b5); a copied folder keeps dev.
[[ ! ${TVLINK_COMMIT:-} =~ ^[0-9a-f]{40}$ ]] ||
  sed -i "s/^VERSION=.*/VERSION=${TVLINK_COMMIT:0:7}/" /usr/local/bin/tvlink.tvlink-new
sync
placed=1
for f in "${targets[@]}"; do
  [ -e "$f" ] || added+=("$f")
  mv -f "$f.tvlink-new" "$f"
done
sync
udevadm control --reload
[ -e "$CONF" ] || install -m 644 config/tvlink.conf.example "$CONF"
install -d "$BOOT/tvlink" # local content, see SOURCE

TVLINK_CONF="$CONF" bin/tvlink updateday >/dev/null # UPDATE_DAY: when OS upgrades install
mkdir -p /etc/systemd/system.conf.d /etc/NetworkManager/conf.d /etc/chromium/policies/managed \
  /etc/systemd/journald.conf.d
# A hung kernel reboots the Pi (15 s is the most every Pi watchdog driver accepts). Applies from the next boot.
printf '[Manager]\nRuntimeWatchdogSec=15\nRebootWatchdogSec=10min\n' >/etc/systemd/system.conf.d/tvlink.conf
# The journal on the card, so the boot before (eg the night before the 03:30 reboot, or a crash) can still be read:
# 48 MB and 2 weeks at most. With the read-only root it lands in RAM, as before. journald restarts only on a change.
journal=$'[Journal]\nStorage=persistent\nSystemMaxUse=48M\nSystemMaxFileSize=8M\nMaxRetentionSec=2week\n'
journal+=$'RuntimeMaxUse=32M\n'
if [ "$(cat /etc/systemd/journald.conf.d/tvlink.conf 2>/dev/null)"$'\n' != "$journal" ]; then
  printf %s "$journal" >/etc/systemd/journald.conf.d/tvlink.conf
  if systemctl restart systemd-journald; then journalctl --flush || true; fi
fi
# Wi-Fi power save causes most Pi signage drop-outs: off, in raspi-config's own file.
printf '[connection]\nwifi.powersave = 2\n' >/etc/NetworkManager/conf.d/default-wifi-powersave-off.conf
# A keyboard plugged into the Pi can't open DevTools, browser pages or file dialogs, and pages can't download;
# remote debugging (CDP) is unaffected.
# A fresh profile each start: no page may ask for notifications or the location, as no one is there to answer.
printf '{"URLBlocklist": ["devtools://*", "view-source:*", "chrome://*"], "AllowFileSelectionDialogs": false,
 "DownloadRestrictions": 3, "DefaultNotificationsSetting": 2, "DefaultGeolocationSetting": 2}\n' \
  >/etc/chromium/policies/managed/tvlink.json

# No rainbow screen from the firmware.
grep -q '^disable_splash=1' "$BOOT/config.txt" || printf '\n[all]\ndisable_splash=1\n' >>"$BOOT/config.txt"
# cmdline.txt (HDMI mode, hotplug, EDID, a quiet boot) and config.txt (IR overlays) from the settings: tvlink boot.
TVLINK_CONF="$CONF" bin/tvlink boot
# NTP_SERVER, for timesyncd (also at each boot, by tvlink-boot, after a hand edit)
TVLINK_CONF="$CONF" bin/tvlink ntp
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
# An earlier build's tvlink stage that started before the new tvlink was in place may still write its hold list: waited
# for (5 min at most), then apt's settings written again. One started from now on runs the new tvlink: no stage.
for ((i = 0; i < 60; i++)); do
  pgrep -f '/usr/local/bin/tvlink stage( |$)' >/dev/null || break
  sleep 5
done
apt_settings
systemctl enable tvlink.service tvlink-power.service tvlink-net.service tvlink-reboot.timer tvlink-console.service \
  tvlink-content.service tvlink-lastgood.timer tvlink-hotspot.service tvlink-boot.service tvlink-watch.timer \
  tvlink-autoupdate.timer
# What ran before, so the checks below ask the new version only for that (a first install starts the kiosk at boot)
kiosk_was=$(systemctl is-active tvlink.service || true) tunnel_was=$(bin/tvlink tunnel)
restart
systemctl start tvlink-watch.timer tvlink-autoupdate.timer
# The console is the way back in, and the kiosk the point: each must come up and stay up (the same process 17 s on;
# Restart= hides a crash loop from is-active), and a tunnel that was connected must connect again within 60 s. Else
# the old version goes back.
pid() { systemctl show -p MainPID --value "$1"; }
sleep 3
console=$(pid tvlink-console.service) kiosk=$(pid tvlink.service)
sleep 17
if [ "${console:-0}" = 0 ] || [ "$(pid tvlink-console.service)" != "$console" ]; then
  echo "tvlink-console does not stay up: journalctl -u tvlink-console" >&2
  exit 1
fi
if [ "$kiosk_was" = active ] && { [ "${kiosk:-0}" = 0 ] || [ "$(pid tvlink.service)" != "$kiosk" ]; }; then
  echo "The kiosk (tvlink.service) does not stay up: journalctl -t tvlink" >&2
  exit 1
fi
for ((i = 0; i < 30; i++)); do
  if [ "$tunnel_was" != connected ] || [ "$(bin/tvlink tunnel)" = connected ]; then break; fi
  sleep 2
done
if [ "$tunnel_was" = connected ] && [ "$(bin/tvlink tunnel)" != connected ]; then
  echo "The tunnel does not connect again: journalctl -u tvlink-tunnel" >&2
  exit 1
fi

# This release, kept for tvlink rollback: the files install.sh installs from, its version and commit. The one it
# replaces becomes release.prev, unless it is the same commit (a rerun): the one before stays. A failure here only
# warns: the install itself worked.
same=0
[ -z "${TVLINK_COMMIT:-}" ] || [ "$(cat "$REL/commit" 2>/dev/null)" != "$TVLINK_COMMIT" ] || same=1
srcs=()
for ((i = 1; i < ${#put[@]}; i += 3)); do srcs+=("${put[i]}"); done
{
  rm -rf "$REL.new" && mkdir -p "$REL.new" &&
    cp -p --parents "${srcs[@]}" install.sh config/tvlink.conf.example "$REL.new/" &&
    version >"$REL.new/version" &&
    echo "${TVLINK_COMMIT:-}" >"$REL.new/commit" && sync &&
    if ((same)); then rm -rf "$REL"; else rm -rf "$REL.prev" && { [ ! -d "$REL" ] || mv "$REL" "$REL.prev"; }; fi &&
    mv "$REL.new" "$REL" && sync
} || echo "Warning: this release is not kept for tvlink rollback" >&2

echo "Installed tvlink $(version).${first:+ First install: set BOARD_URL if needed, then reboot.}"
