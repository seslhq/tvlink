#!/bin/bash
# Fast checks of the tvlink CLI, no root, Pi or VM: set, show, boot and keys --json against temp files. CI runs it.
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 cpwillis (https://github.com/seslhq/tvlink)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
check() { # name command...
  local name=$1
  shift
  if "$@"; then echo "ok    $name"; else echo "FAIL  $name" && fails=$((fails + 1)); fi
}
says() { grep -q "$1" <<<"$out"; }
no() { ! "$@"; }
t=$(mktemp -d) || exit 1
trap 'command rm -rf "$t"' EXIT
# Stand-ins: root as far as tvlink asks, no services to restart, and no flush.
mkdir "$t/bin" "$t/edid"
printf '#!/bin/sh\necho 0\n' >"$t/bin/id"
printf '#!/bin/sh\nexit 0\n' >"$t/bin/sync"
# systemctl is-active says $TL_ACTIVE, restart fails with $TL_FAIL set; systemd-run and curl note their arguments,
# and curl "downloads" $TL_FILE.
# shellcheck disable=SC2016 # the stubs' own $
printf '#!/bin/sh\n[ "$1" != is-active ] || echo "$TL_ACTIVE"\n[ "$1" != restart ] || [ -z "$TL_FAIL" ]\n' \
  >"$t/bin/systemctl"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/run.args"\n' "$t" >"$t/bin/systemd-run"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/curl.args"\n[ -n "$TL_FILE" ] || exit 22
while [ $# -gt 1 ]; do [ "$1" != -o ] || exec cp "$TL_FILE" "$2"; shift; done\n' "$t" >"$t/bin/curl"
chmod 755 "$t"/bin/*
export PATH=$t/bin:$PATH TVLINK_CONF=$t/tvlink.conf TVLINK_BOOT=$t TVLINK_EDID=$t/edid TVLINK_LOCK=$t/lock TL_ACTIVE=''
export TL_FILE='' TL_FAIL='' TVLINK_TUNNEL=$t/none # no tunnel, whatever this host has
export TVLINK_AUTOUPDATE=$t/autoupdate.conf # AUTO_UPDATE's timer, as tvlink updateday writes it
export TVLINK_HOURS=$t/hours.json TVLINK_HOURS_LIVE=$t/hours-live.json TVLINK_DRM="$t/drm/card*-HDMI-A-*" # meters
export TVLINK_HOURS_KEPT=$t/hours-kept.json
# The root as on a Pi: CI's container root is overlayfs, which tvlink would take for the read-only root
printf '/dev/mmcblk0p2 / ext4 rw,noatime 0 1\n' >"$t/ext4" && export TVLINK_MOUNTS=$t/ext4
tl() { "$PWD/bin/tvlink" "$@" 2>&1; }
setting() { grep -qxF "$1" <<<"$(tl show)"; }

echo "== Settings"
printf ' IDLE_MIN = 3\r\nIDLE_MIN=4\nSOURCE=Folder\nFIT=stretch\nWIFI2_SSID=a\tb # note\n' >"$TVLINK_CONF"
check "a bad hand-edited SOURCE falls back to auto" setting SOURCE=auto
check "... and FIT to contain" setting FIT=contain
check "a later line wins" setting IDLE_MIN=4
# shellcheck disable=SC2016 # a literal $
v='a #b"c\d$x '
out=$(tl set "WIFI1_SSID=$v" IDLE_MIN=7); check "set: says what it saved" says '^IDLE_MIN=7$'
check "... read back as given" setting "WIFI1_SSID=$v"
check "... every line for a key becomes one" test "$(grep -c IDLE_MIN "$TVLINK_CONF")" = 1
check "... IDLE_MIN saved" setting IDLE_MIN=7
out=$(tl set IDLE_MIN=abc); check "a bad value refused, naming its key" says 'IDLE_MIN is a whole number'
check "... nothing written" setting IDLE_MIN=7
out=$(tl set NOPE=1); check "an unknown key refused" says 'Unknown setting'
check "no temp file left" no test -e "$TVLINK_CONF.tmp"
(umask 077 && tl set IDLE_MIN=8 >/dev/null)
check "... modes whatever the caller's umask" test "$(stat -c %a "$TVLINK_CONF")" = 644
cp "$TVLINK_CONF" "$t/conf.was"
out=$(tl set "WIFI1_SSID=Joe's Cafe"); check "a ' in a value saved" setting "WIFI1_SSID=Joe's Cafe"
out=$(printf "WIFI1_PSK=it's a secret\n" | tl set --stdin); check "... in a password too" \
  grep -qxF "WIFI1_PSK='it's a secret'" "$TVLINK_CONF"
check "... on stdin: no warning" no says 'sudo logs'
out=$(printf 'WIFI1_SSID=a\034POWER_MODE=always\n' | tl set --stdin)
check "a control character refused" says "can't contain a newline, tab or other control"
out=$(tl set WIFI1_PSK=12345678); check "a password as an argument: warned (sudo logs it)" says 'sudo logs'
out=$(tl set "WIFI1_PSK=$(printf '\342\202\254%.0s' {1..40})"); check "... counted in bytes: 120 refused" \
  says 'WIFI1_PSK is 8 to 63'
out=$(printf 'WIFI1_PSK=%s\n' "$(printf 'ab%.0s' {1..32})" | tl set --stdin); check "... or 64 hex digits" \
  says '^WIFI1_PSK=(set)$'
out=$(tl set 'BOARD_URL=https://e.example/d?f[0]=1&a={x,y}'); check "BOARD_URL with [ ] and { } saved" \
  setting 'BOARD_URL=https://e.example/d?f[0]=1&a={x,y}'
check "... probed as it is, not as curl ranges" grep -qx -- -gsS "$t/curl.args"
check "... as tvlink and its version" grep -qx "tvlink/[^ ]* (+https://github.com/seslhq/tvlink)" "$t/curl.args"
out=$(tl set BOARD_URL=http://e.example/); check "... plain http: a note" says '^Note: BOARD_URL is plain http'
tl set BOARD_URL= >/dev/null
out=$(TL_FAIL=1 tl set IDLE_MIN=5); check "a part that can't restart: says so" says "can't restart tvlink-power"
check "... and fails" no env TL_FAIL=1 "$PWD/bin/tvlink" set IDLE_MIN=5 >/dev/null 2>&1
check "... saved all the same" setting IDLE_MIN=5
out=$(tl set MOTION_PIN=1); check "MOTION_PIN not a header GPIO: refused" says 'MOTION_PIN is a GPIO from 2 to 27'
out=$(tl set POWER_METHOD=ir POWER_MODE=motion MOTION_PIN=18)
check "... nor the IR transmitter's, with ir and a motion mode" says "MOTION_PIN can't be IR_TX_PIN"
check "... nothing written" setting POWER_METHOD=cec
out=$(tl set MOTION_PIN=18 POWER_MODE=motion); check "... with cec it is free" setting MOTION_PIN=18
out=$(tl set POWER_METHOD=ir); check "... then ir: refused" says "MOTION_PIN can't be IR_TX_PIN"
out=$(tl set POWER_METHOD=ir IR_TX_PIN=12); check "... unless the transmitter moves" setting IR_TX_PIN=12
tl set POWER_METHOD=cec POWER_MODE=schedule MOTION_PIN=17 IR_TX_PIN=18 >/dev/null
printf 'MOTION_PIN=40\n' >>"$TVLINK_CONF"
check "a hand-edited MOTION_PIN off the header: the default" setting MOTION_PIN=17
tl set MOTION_PIN=17 >/dev/null
printf 'POWER_MODE=Schedul\nTV_ON=7am\nTV_OFF=7:30\nWIFI_COUNTRY=au\n' >"$TVLINK_CONF"
check "a bad hand-edited POWER_MODE: its default" setting POWER_MODE=schedule
check "... TV_ON too" setting TV_ON=06:00
check "... H:MM as HH:MM" setting TV_OFF=07:30
printf 'BROWSER_RESTART=2200\n' >>"$TVLINK_CONF"
check "... HHMM as HH:MM" setting BROWSER_RESTART=22:00
check "... a lower-case country code kept" setting WIFI_COUNTRY=AU
printf 'POWER_MODE=Motion\nWIFI_COUNTRY=australia\n' >"$TVLINK_CONF"
check "... any case of a mode kept" setting POWER_MODE=motion
check "... a country that is not a code: blank" setting WIFI_COUNTRY=
printf "WIFI1_SSID='x\rPOWER_METHOD=none'\r\nTV_ON='07:00\034'\nIDLE_MIN=9\n" >"$TVLINK_CONF"
check "a control character mid value: the value dropped" setting WIFI1_SSID=
check "... a default kept" setting TV_ON=06:00
check "... no key added" setting POWER_METHOD=cec
check "... the rest read" setting IDLE_MIN=9
cp "$t/conf.was" "$TVLINK_CONF"
# set --stdin, the console's way: one KEY=value a line, all checked before any is written
out=$(printf '\nIDLE_MIN=6\n\nWIFI2_SSID=a=b' | tl set --stdin); check "stdin: blank lines skipped, no last newline" \
  setting IDLE_MIN=6
check "... a value with = kept" setting WIFI2_SSID=a=b
cp "$TVLINK_CONF" "$t/conf.stdin"
same() { cmp -s "$TVLINK_CONF" "$t/conf.stdin"; }
out=$(printf 'IDLE_MIN=11\nIDLE_MIN=x\n' | tl set --stdin); check "... a bad second line: refused" \
  says 'IDLE_MIN is a whole number'
check "... the first not written either" same
out=$(tl set --stdin IDLE_MIN=1 </dev/null); check "... with an argument too: usage" says 'Usage: tvlink set --stdin'
out=$(tl set $'WIFI1_SSID=a\nTUNNEL_TOKEN=x'); check "a newline then a key, as an argument: refused" \
  says "can't contain a newline"
out=$(printf 'WIFI1_SSID=a\nTUNNEL_TOKEN=x\n' | tl set --stdin); check "... on stdin, a bad token: refused" \
  says "TUNNEL_TOKEN is the tunnel's token"
check "... the conf byte for byte as it was" same
out=$(tl set "WIFI1_SSID=$(printf 'x%.0s' {1..33})"); check "an SSID of 33 bytes refused" says 'at most 32 bytes'
out=$(tl set "WIFI1_SSID=$(printf '\342\202\254%.0s' {1..12})"); check "... of 12 characters, 36 bytes" \
  says 'at most 32 bytes'
out=$(tl set "WIFI1_SSID=$(printf 'x%.0s' {1..32})"); check "... of 32 taken" says '^WIFI1_SSID=x'
out=$(printf 'WIFI1_PSK=1234567\n' | tl set --stdin); check "a password of 7 refused" says 'WIFI1_PSK is 8 to 63'
flock "$TVLINK_LOCK" sleep 4 & sleep 0.5 # another change under way
start=$(date +%s) && out=$(printf 'WIFI1_PSK=1234567\n' | tl set --stdin)
check "... at once, not after another change" test $(($(date +%s) - start)) -le 2
wait
out=$(printf 'WIFI1_PSK=%s\n' "$(printf 'g%.0s' {1..64})" | tl set --stdin); check "... 64 that aren't hex too" \
  says 'WIFI1_PSK is 8 to 63'
out=$(tl set IR_TX_PIN=23 IR_RX_PIN=23); check "IR_TX_PIN and IR_RX_PIN the same: refused" says "can't be the same"
cp "$t/conf.was" "$TVLINK_CONF"
check "SCREEN_SHIFT: on by default" setting SCREEN_SHIFT=1
out=$(tl set SCREEN_SHIFT=2); check "... 2 refused" says '^SCREEN_SHIFT is 0 or 1$'
out=$(TL_FAIL=1 tl set SCREEN_SHIFT=0); check "... 0 saved, restarting the kiosk" says "can't restart tvlink:"
check "... read back" setting SCREEN_SHIFT=0
printf 'SCREEN_SHIFT=yes\n' >>"$TVLINK_CONF"
out=$(tl show); check "... a bad hand edit: on" setting SCREEN_SHIFT=1
check "... with a note" says '^SCREEN_SHIFT ignored'
# status.js, from the kiosk's status loop: cage stood in, it stops the loop once the file is there
mkdir "$t/kbin"
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh
i=0
while [ ! -s "$TVLINK_STATUS" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
pkill -P $$
' >"$t/kbin/cage"
chmod 755 "$t/kbin/cage"
shift_js() { # conf line: the status.js the kiosk writes with it
  printf '%s\n' "$1" >"$t/shift.conf" && rm -f "$t/status.js"
  PATH=$t/kbin:$PATH TVLINK_CONF=$t/shift.conf TVLINK_STATUS=$t/status.js "$PWD/bin/tvlink" kiosk >/dev/null 2>&1
  cat "$t/status.js" 2>/dev/null
}
check "status.js: shift true by default" grep -q '"shift":true,' <(shift_js '')
check "... false with SCREEN_SHIFT=0" grep -q '"shift":false,' <(shift_js SCREEN_SHIFT=0)
check "... the zone code for the splash's times" grep -q '"tz":"AEDT"})$' <(TZ=Australia/Sydney shift_js '')
cp "$t/conf.was" "$TVLINK_CONF"

echo "== Boot files"
printf 'console=tty1 root=PARTUUID=0 rootwait quiet\n' >"$t/cmdline.txt"
printf '[all]\ndtparam=audio=on\n' >"$t/config.txt"
out=$(tl boot); check "boot: rewrites cmdline.txt" says 'cmdline.txt changed'
check "... keeps the original" grep -qx 'console=tty1 root=PARTUUID=0 rootwait quiet' "$t/cmdline.txt.orig"
check "... keeps the rest, quiet once" test "$(grep -o quiet "$t/cmdline.txt" | wc -l)" -eq 1
cp "$t/config.txt" "$t/config.before"
out=$(tl boot); check "a second boot changes nothing" no says 'Reboot to apply'
tl set HDMI_FORCE_HOTPLUG=1 >/dev/null
check "HDMI_FORCE_HOTPLUG=1 adds force_hotplug" grep -q ' vc4.force_hotplug=1' "$t/cmdline.txt"
out=$(tl set HDMI_FORCE_HOTPLUG=1); check "... again: no change" no says 'Reboot to apply'
tl set HDMI_FORCE_HOTPLUG=0 >/dev/null
check "... 0 removes it" no grep -q force_hotplug "$t/cmdline.txt"
tl set POWER_METHOD=ir >/dev/null
check "POWER_METHOD=ir adds the IR overlays" grep -qx 'dtoverlay=gpio-ir-tx,gpio_pin=18' "$t/config.txt"
out=$(tl boot); check "... a second boot changes nothing" no says 'Reboot to apply'
tl set POWER_METHOD=cec >/dev/null
check "... cec restores config.txt byte for byte" cmp -s "$t/config.txt" "$t/config.before"

echo "== keys --json"
out=$("$PWD/bin/tvlink" keys --json 2>/dev/null) # stdout only, as the console reads it
# shellcheck disable=SC2016 # Python's own text
json() { python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); exec(sys.argv[2])' "$out" "$1"; }
check "parses" json 'assert d["version"] and d["keys"]'
check "lists every key tvlink show does" json "assert [k['key'] for k in d['keys']] == '$(tl show |
  sed -n 's/=.*//p' | grep -vx VERSION | paste -sd' ' -)'.split()"
check "a quote, backslash and dollar as given" json "assert {k['key']: k['value'] for k in d['keys']}['WIFI1_SSID'] \
== 'a #b\"c\\\\d\$x '"
check "- in a list of choices: blank" json "assert {k['key']: k for k in d['keys']}['UPDATE_DAY']['choices'][:2] \
== ['', 'Mon']"
check "a tab kept" json "assert {k['key']: k['value'] for k in d['keys']}['WIFI2_SSID'] == 'a\\tb'"

echo "== Local content, USB sticks and the read-only root"
mkdir "$t/tvlink" && touch "$t/tvlink/a,b.jpg" "$t/tvlink/c.png" "$t/tvlink/.d.png"
out=$(tl doctor); check "doctor: a file name with a comma counted once" says '^Local files: 2 (SD card)$'
check "... no token warning without one in the conf" no says '^TUNNEL_TOKEN in tvlink.conf'
cp "$TVLINK_CONF" "$t/conf.keep" && printf ' TUNNEL_TOKEN = "eyJh" # pasted\r\n' >>"$TVLINK_CONF"
out=$(tl doctor); check "... a token in the conf: ignored, and said so" says '^TUNNEL_TOKEN in tvlink.conf: ignored'
out=$(tl keys --json); check "... never shown as set from it" \
  json "assert {k['key']: k for k in d['keys']}['TUNNEL_TOKEN']['value'] == ''"
mv "$t/conf.keep" "$TVLINK_CONF"
command rm -r "$t/tvlink"
# Stand-ins: a FAT partition on a USB disk; mount and umount keep a stack of sources in $TL_MNT, as findmnt lists them
mkdir -p "$t/ubin" "$t/usb/tvlink"
# shellcheck disable=SC2016 # the stubs' own $
{ printf '#!/bin/sh\ncase "$*" in *PKNAME*) echo sda ;; *FSTYPE*) echo vfat ;; esac\n' >"$t/ubin/lsblk"
  printf '#!/bin/sh\n[ -s "$TL_MNT" ]\n' >"$t/ubin/mountpoint"
  printf '#!/bin/sh\nsleep 0.5\nfor a; do d=$p; p=$a; done\necho "$d" >>"$TL_MNT"\n' >"$t/ubin/mount"
  printf '[ ! -e /proc/self/fd/7 ] || echo "$d" >>"$TL_MNT.fd7"\n' >>"$t/ubin/mount" # given the USB lock
  printf '#!/bin/sh\nawk '"'"'NR > 1 {print p} {p = $0}'"'"' "$TL_MNT" >"$TL_MNT.n" && mv "$TL_MNT.n" "$TL_MNT"\n' \
    >"$t/ubin/umount"
  printf '#!/bin/sh\ncat "$TL_MNT" 2>/dev/null\n' >"$t/ubin/findmnt"
  printf '#!/bin/sh\nexit 1\n' >"$t/ubin/raspi-config"; }
chmod 755 "$t"/ubin/*
printf 'USB_CONTENT=1\n' >"$t/usb.conf"
usb() { TL_MNT=$t/mnt PATH=$t/ubin:$PATH TVLINK_USB=$t/usb TVLINK_CONF=$t/usb.conf "$PWD/bin/tvlink" usb "$@" 2>&1; }
usb mount sda1 >"$t/usb1.out" & usb mount sdb1 >"$t/usb2.out" & wait
check "USB: two sticks at once, one mounted" test "$(grep -c . "$t/mnt")" = 1
check "... the other is told one is in use" grep -q 'another stick is in use' "$t/usb1.out" "$t/usb2.out"
check "... mount not given the lock (a FUSE daemon would keep it)" test ! -e "$t/mnt.fd7"
d=$(cat "$t/mnt")
out=$(usb unmount "${d#/dev/}"); check "... pulled out: unmounted" test ! -s "$t/mnt"
printf '/dev/sda1\n/dev/sdb1\n' >"$t/mnt" # stacked, as an older version could leave them
out=$(usb unmount sda1); check "USB: a stick under another is unmounted" no grep -qx /dev/sda1 "$t/mnt"
check "... and says so" says '^/dev/sda1: unmounted$'
out=$(usb unmount sdc1); check "... one never mounted: nothing done" test -z "$out"
printf 'overlayroot / overlay rw,lowerdir=/media/root-ro 0 0\n' >"$t/mounts"
out=$(TVLINK_MOUNTS=$t/mounts tl edid clear); check "edid under the read-only root: refused" \
  says 'read-only root is on, so the EDID'
ro() { TVLINK_CONSOLE_STATE=$t/console PATH=$t/ubin:$PATH "$PWD/bin/tvlink" overlay on 2>&1; }
out=$(ro); check "overlay on: refused while the console has no password" says 'claim it first'
mkdir "$t/console" && touch "$t/console/password"
out=$(ro); check "... claimed: goes on to raspi-config" says "raspi-config can't turn it on"

echo "== Apt: install.sh's settings, update age, Cloudflare's source"
# Stand-in apt-get: notes its arguments. Its sync notes what it flushes, and fails on a path holding the text in
# $t/sync.fail (a disk full, say).
mkdir -p "$t/abin" "$t/apt"
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\necho "$*" >>"%s/apt.args"\n' "$t" >"$t/abin/apt-get"
cat >"$t/abin/sync" <<EOF
#!/bin/sh
echo "\$*" >>"$t/sync.args"
f=\$(cat "$t/sync.fail" 2>/dev/null) && case "\$*" in *"\$f"*) exit 1 ;; esac
exit 0
EOF
chmod 755 "$t/abin/apt-get" "$t/abin/sync"
apt() { PATH=$t/abin:$PATH TVLINK_APT=$t/apt TVLINK_UPGRADED=$t/stamp TVLINK_UPDATED=$t/stamp "$PWD/bin/tvlink" "$@" \
  2>&1; }
# install.sh writes apt's settings beside them, then renamed: never in place, where a power cut would leave them cut
# short and stop every apt command (its own apt-get update too, before it could write them again)
# shellcheck disable=SC2016 # the variable's name, as install.sh spells it
check "install.sh: apt's settings never written in place" \
  no grep -nE '(>|sed -i.*)("?\$apt_conf"?|/etc/apt/apt\.conf\.d/[^ ]*)( |$)' install.sh
# Beside them under a name apt skips without a notice (any other one, left by a failed install or a power cut, would
# be named in every apt run's output), which install.sh removes when it fails
# shellcheck disable=SC2016 # install.sh's own text
apt_new=$(sed -n 's/^apt_new=\$apt_conf//p' install.sh)
check "install.sh: apt's new settings named as apt skips them silently" grep -qE '^\.dpkg-[a-z]+$' <<<"$apt_new"
# shellcheck disable=SC2016 # install.sh's own text
check "... removed when the install fails" \
  grep -qE '^  rm -f .*"\$apt_new".*"\$\{drop_ins\[@\]/%/\.tvlink-new\}"' install.sh
# tvlink (Cloudflare's source and pin) the same, checked as it writes them below
check "tvlink: apt's new files named as install.sh names them" \
  test "$(sed -n 's/^APT_NEW=//p' bin/tvlink)" = "$apt_new"
# What install.sh writes: upgrades held back by nothing but the bootloader (no hold list, as tvlink stage once kept),
# and apt's units with nothing but the read-only root's condition. Read from install.sh, as apt reads them.
# shellcheck disable=SC2016 # install.sh's own text
sed -n '/^  cat >"\$apt_new" <<.EOF.$/,/^EOF$/{/EOF/!p;}' install.sh >"$t/52tvlink.sh"
check "install.sh: apt's settings found" grep -q '^APT::Periodic::Unattended-Upgrade "1";$' "$t/52tvlink.sh"
check "... no hold list" test "$(grep -c Blacklist "$t/52tvlink.sh")" = 1
if command -v apt-config >/dev/null; then
  mkdir -p "$t/parts" && cp "$t/52tvlink.sh" "$t/parts/52tvlink"
  printf 'Dir::Etc::Parts "%s";\n' "$t/parts" >"$t/apt-config"
  out=$(APT_CONFIG=$t/apt-config apt-config dump 2>&1 | grep -A1 '^Unattended-Upgrade::Package-Blacklist ')
  check "... apt holds back the bootloader alone" test "$(tail -1 <<<"$out")" = \
    'Unattended-Upgrade::Package-Blacklist:: "rpi-eeprom$";'
  # Beside one left (a power cut, or a failed install that could not remove it), apt reads it silently
  echo 'Tvlink::Test "1";' >"$t/parts/52tvlink$apt_new"
  out=$(APT_CONFIG=$t/apt-config apt-config dump 2>&1)
  check "... apt reads 52tvlink beside one left" grep -q '^APT::Periodic::Update-Package-Lists ' <<<"$out"
  check "... and skips it, naming no ignored file" no says 'Ignoring\|Tvlink::Test'
fi
# shellcheck disable=SC2016 # install.sh's own text
check "... its units' drop-ins: the condition alone" test "$(sed -n '/^for f in "\${drop_ins\[@\]}"; do$/,/^done$/p' \
  install.sh | grep -oE 'Exec[A-Za-z]+' | sort -u)" = ExecCondition
# A unit an earlier build set up with a hold list (tvlink stage): its files removed
rm_old=$(grep -A1 '^  rm -f /etc/apt/apt\.conf\.d/53tvlink-stage{,\.tmp} ' install.sh)
check "install.sh: an earlier build's hold list and its files removed" \
  test "$(grep -oE 'dpkg-tvstage|tvlink-new|apt-seen\{,\.tmp\}' <<<"$rm_old" | wc -l)" = 3
# ... and again once the new tvlink (no stage) and its units are in place, after any earlier build's stage still
# running: one from the old tvlink could write its hold list back after the first time
# shellcheck disable=SC2016 # install.sh's own text
check "... and again after the new tvlink and its units, and any stage running" test "$(awk '
  /^apt_settings$/ {print "settings"} /^for f in "\$\{targets\[@\]\}"; do$/ {print "placed"}
  /^systemctl daemon-reload$/ {print "reload"} /pgrep -f .\/usr\/local\/bin\/tvlink stage/ {print "wait"}' install.sh |
  paste -sd ' ')" = 'settings placed reload wait settings'
# What tvlink wrote beside the files in apt's directories (not the keyrings one, which apt does not read): this one,
# and each one under the same name
beside() { # file written
  grep -qxF -- "$1" "$t/sync.args" &&
    ! grep -v '^-f ' "$t/sync.args" | grep "^$t/apt/" | grep -v "^$t/apt/keyrings/" | grep -vqF -- ".${1##*.}"
}
python3 -c 'import os, sys, time; open(sys.argv[1], "w").close(); t = time.time() - 20 * 86400; os.utime(sys.argv[1],
  (t, t))' "$t/stamp"
out=$(apt doctor); check "doctor: when updates last ran" \
  says '^Updates: last run 20 days ago: security fixes are not reaching this unit$'
out=$(TVLINK_MOUNTS=$t/mounts apt doctor); check "... the read-only root named as the cause" \
  says 'not reaching this unit (the read-only root is on'
touch "$t/stamp" && out=$(apt doctor); check "... a recent run: no warning" says '^Updates: last run today$'
# Packages held by hand (apt-mark hold, to stop a bad upgrade): listed, so a hold can be checked once the read-only
# root is off; while it is on, a hold made since goes at the next reboot. Stand-in apt-mark: the holds in $t/held.
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\n[ "$1" = showhold ] && cat "%s/held" 2>/dev/null\nexit 0\n' "$t" >"$t/abin/apt-mark"
chmod 755 "$t/abin/apt-mark"
out=$(apt doctor); check "doctor: no package held, no held line" no says '^Held back'
printf 'chromium\ncage\n' >"$t/held"
out=$(apt doctor); check "... held packages listed" says '^Held back: chromium cage$'
out=$(TVLINK_MOUNTS=$t/mounts apt doctor); check "... under the read-only root, a new hold said to go at the reboot" \
  says '^Held back: chromium cage (one held since the read-only root went on goes at the next reboot)$'
# A key file: two keys (old format, each with a user ID); the first one pinned, by its v4 fingerprint
python3 -c 'import sys
k = lambda b: b"\x99" + len(b).to_bytes(2, "big") + b
u = lambda s: b"\xb4" + bytes([len(s)]) + s
open(sys.argv[1], "wb").write(k(b"\x04key one") + u(b"one") + k(b"\x04key two") + u(b"two"))' "$t/cf.gpg"
fp=$(python3 -c 'import hashlib, sys; print(hashlib.sha1(open(sys.argv[1], "rb").read()[:11]).hexdigest())' "$t/cf.gpg")
key=$t/apt/keyrings/tvlink-cloudflare.gpg
: >"$t/apt.args" && : >"$t/sync.args"
mkdir -p "$t/apt/sources.list.d" "$t/apt/preferences.d"
touch "$t/apt/sources.list.d/cloudflared.list.tmp" "$t/apt/preferences.d/tvlink-cloudflared.tmp"
out=$(TL_FILE=$t/cf.gpg TVLINK_CF_KEYS=$fp apt tunnel repo)
check "tunnel repo: only the pinned key kept" cmp -s "$key" <(head -c 16 "$t/cf.gpg")
check "... the source signed by it" grep -qxF "deb [signed-by=$key] https://pkg.cloudflare.com/cloudflared any main" \
  "$t/apt/sources.list.d/cloudflared.list"
check "... the repo pinned to cloudflared" test "$(grep -c Pin-Priority "$t/apt/preferences.d/tvlink-cloudflared") \
$(grep -A2 'Package: \*' "$t/apt/preferences.d/tvlink-cloudflared" | tail -1)" = '2 Pin-Priority: -1'
check "... its lists alone, the others kept" grep -q "SourceList=$t/apt/sources.list.d/cloudflared.list -o \
Dir::Etc::SourceParts=- -o APT::Get::List-Cleanup=0 update" "$t/apt.args"
check "... the source and pin written beside them as apt skips silently" \
  beside "$t/apt/sources.list.d/cloudflared.list$apt_new"
check "... none left where an older tvlink wrote them" \
  no test -e "$t/apt/sources.list.d/cloudflared.list.tmp" -o -e "$t/apt/preferences.d/tvlink-cloudflared.tmp"
echo "$t/apt/sources.list.d/" >"$t/sync.fail"
out=$(TL_FILE=$t/cf.gpg TVLINK_CF_KEYS=$fp apt tunnel repo)
check "... a write that fails: says so" says "^Can't write Cloudflare's apt source$"
check "... nothing left beside them" test -z "$(find "$t/apt/sources.list.d" "$t/apt/preferences.d" -name "*$apt_new")"
rm "$t/sync.fail"
python3 -c 'import base64, sys
d = open(sys.argv[1], "rb").read()
b = lambda x: b"-----BEGIN PGP PUBLIC KEY BLOCK-----\n\n%s\n=AAAA\n-----END PGP PUBLIC KEY BLOCK-----\n" % (
    base64.b64encode(x))
open(sys.argv[2], "wb").write(b(d[16:]) + b(d[:16]))' "$t/cf.gpg" "$t/cf.asc"
out=$(TL_FILE=$t/cf.asc TVLINK_CF_KEYS=$fp apt tunnel repo)
check "... armored, the pinned key in the second block: the same" cmp -s "$key" <(head -c 16 "$t/cf.gpg")
cp "$key" "$t/key.was"
out=$(TL_FILE=$t/cf.gpg TVLINK_CF_KEYS=0123 apt tunnel repo)
check "... a key that isn't pinned: refused" says "key is not the one tvlink trusts (0123)"
check "... the trusted one stays" cmp -s "$key" "$t/key.was"
check "... nothing left beside it" no test -e "$key.dl" -o -e "$key.tmp"
out=$(TL_FILE=$t/a-file-that-is-not-there apt tunnel repo); check "... no download: fails" no test $? = 0

out=$(tl set TV_ON=600 TV_OFF=2200 BROWSER_RESTART=4:05); check "set: times as typed, as HH:MM" setting TV_ON=06:00
check "... HHMM" setting TV_OFF=22:00
check "... H:MM" setting BROWSER_RESTART=04:05
out=$(tl set TV_ON=2400); check "... not a time: refused" says 'TV_ON is HH:MM'
out=$(tl set TV_ON=06:00 TV_OFF=22:00 BROWSER_RESTART=); check "... back" setting TV_OFF=22:00

echo "== Lock"
for i in 1 2 3; do tl set SLIDE_SECONDS=$((i + 20)) >/dev/null & tl set TV_ON=0$i:00 >/dev/null & wait; done
check "two sets at once both saved" setting SLIDE_SECONDS=23
check "... the other too" setting TV_ON=03:00
# A set reads the settings again once it holds the lock: the pins as they are then, defaults for keys gone since
lockset() { # hand edit (a function), then set args...
  local edit=$1
  shift
  flock "$TVLINK_LOCK" sleep 1.5 &
  sleep 0.5
  tl set "$@" >"$t/set.out" &
  sleep 0.3
  "$edit"
  wait
  out=$(cat "$t/set.out")
}
tl set IR_TX_PIN=18 IR_RX_PIN=23 >/dev/null
add_rx() { printf 'IR_RX_PIN=5\n' >>"$TVLINK_CONF"; }
drop_tx() { sed -i 's/^IR_TX_PIN=/#&/' "$TVLINK_CONF"; }
lockset add_rx IR_TX_PIN=5
check "set: the IR pins as they are under the lock" says "can't be the same GPIO"
tl set IR_TX_PIN=6 IR_RX_PIN=23 >/dev/null
lockset drop_tx IR_RX_PIN=18
check "... a key commented out is its default again (18)" says "can't be the same GPIO"
tl set IR_TX_PIN=18 IR_RX_PIN=23 >/dev/null
check "the lock is root's alone (any reader could hold it)" test "$(stat -c %a "$TVLINK_LOCK")" = 600
chmod 644 "$TVLINK_LOCK" && tl set IDLE_MIN=8 >/dev/null
check "... one made readable by all is mended" test "$(stat -c %a "$TVLINK_LOCK")" = 600

echo "== Update and get.sh"
# A GitHub-style archive: one top folder, the commit in the pax comment, files owned by someone else
c1=$(printf 'c%.0s' {1..40}) c2=$(printf 'd%.0s' {1..40})
mkdir "$t/src"
# shellcheck disable=SC2016 # the install's own $
printf '#!/bin/sh\necho "installed $TVLINK_COMMIT"\n' >"$t/src/install.sh" && chmod 755 "$t/src/install.sh"
python3 -I -c 'import sys, tarfile
t = tarfile.open(sys.argv[1], "w:gz", format=tarfile.PAX_FORMAT, pax_headers={"comment": sys.argv[3]})
t.add(sys.argv[2], "tvlink-x", filter=lambda i: setattr(i, "uid", 4321) or i); t.close()' "$t/a.tar.gz" "$t/src" "$c1"
sum=$(sha256sum "$t/a.tar.gz" | cut -d' ' -f1)
gh=https://github.com/seslhq/tvlink/archive
out=$(tl update https://example.com/x.tar.gz "$sum"); check "update: another source refused" says 'Not a commit of'
out=$(tl update "$gh/main.tar.gz" "$sum"); check "... a branch refused" says 'Not a commit of tvlink'
out=$(tl update "$gh/$c1.tar.gz?x" "$sum"); check "... anything after the commit refused" says 'Not a commit of tvlink'
out=$(tl update "$c1" nope); check "... a bad checksum refused" says 'Usage'
rm -f "$t/curl.args"
out=$(tl update "$c1" "${sum^^}"); check "... upper case too (the console lowers it)" says 'Usage'
out=$(tl update "${gh/https/http}/$c1.tar.gz" "$sum"); check "... http refused" says 'Not a commit of'
out=$(tl update "$c1" "${sum:1}"); check "... 63 digits refused" says 'Usage'
check "... none of them downloads" test ! -e "$t/curl.args"
left() { find /var/tmp -maxdepth 1 -name 'tvlink-update.*' 2>/dev/null | sort; }
before=$(left)
out=$(tl update "$c1" "$sum"); check "... a failed download says so" says 'Download failed'
out=$(TL_FILE=$t/a.tar.gz tl update "$c1" "$(printf %064d 0)"); check "... a wrong checksum installs nothing" \
  says 'Checksum does not match'
check "... saying only that (the console shows stdout first)" no says FAILED
check "... https all the way" grep -qx -- --proto-redir "$t/curl.args"
out=$(TL_FILE=$t/a.tar.gz tl update "$c2" "$sum"); check "... another commit's archive refused" says 'not dddd'
command rm "$t/src/install.sh" && touch "$t/src/readme"
python3 -I -c 'import sys, tarfile
t = tarfile.open(sys.argv[1], "w:gz", format=tarfile.PAX_FORMAT, pax_headers={"comment": sys.argv[3]})
t.add(sys.argv[2], "tvlink-x"); t.close()' "$t/none.tar.gz" "$t/src" "$c1"
out=$(TL_FILE=$t/none.tar.gz tl update "$c1" "$(sha256sum "$t/none.tar.gz" | cut -d' ' -f1)")
check "... an archive without install.sh refused" says 'No install.sh'
check "... a failure leaves no working folder" test "$(left)" = "$before"
rm -f "$t/run.args"
out=$(TL_FILE=$t/a.tar.gz tl update "$gh/$c1.tar.gz" "$sum"); check "... a commit installs" says "Installing $c1"
check "... from the archive's own URL" grep -qx "$gh/$c1.tar.gz" "$t/curl.args"
inst=$(grep -x '/var/tmp/tvlink-update\..*/src/install.sh' "$t/run.args")
check "... its install.sh, unpacked whole" test -x "$inst"
check "... owned by us, not the archive's owner" test "$(stat -c %u "$inst")" = "$(/usr/bin/id -u)"
check "... with the commit" grep -qx "TVLINK_COMMIT=$c1" "$t/run.args"
check "... noninteractive" grep -qx DEBIAN_FRONTEND=noninteractive "$t/run.args"
[ -z "$inst" ] || command rm -rf "${inst%/src/install.sh}"
out=$(TL_ACTIVE=active tl update "$c1" "$sum"); check "... not while tvlink-update runs" says 'install or settings'
printf '7200 0\n' >"$t/uptime"
gate() { TL_ACTIVE=${1:-} TVLINK_UPTIME=$t/uptime "$PWD/bin/tvlink" check >/dev/null 2>&1; } # [is-active says]
check "nightly reboot: due" gate
check "... not while tvlink-update runs" no gate activating
mv "$TVLINK_LOCK" "$t/lock.was" && gate ''
check "... checking makes no lock (it would be readable by all)" test ! -e "$TVLINK_LOCK"
mv "$t/lock.was" "$TVLINK_LOCK"
rm -f "$t/run.args"
out=$(TL_ACTIVE=active tl reboot); check "tvlink reboot: not while tvlink-update runs" says 'install or settings'
check "... no reboot" test ! -e "$t/run.args"
flock "$TVLINK_LOCK" sleep 3 &
sleep 1
check "nightly reboot: not while install.sh holds the lock" no gate
out=$(tl reboot); check "tvlink reboot: not while it does" says 'install or settings change'
out=$(tl update "$c1" "$sum"); check "tvlink update: not while it does" says 'install or settings change'
tl set IDLE_MIN=9 >/dev/null
check "tvlink set waits for it, then saves" setting IDLE_MIN=9
wait
# The probe and the gate with a board: curl answers $TL_HEAD to HEAD and $TL_GET to GET (000: no answer), and ip
# gives a default route unless TL_ROUTE is blank.
mkdir "$t/probe"
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase " $* " in *" -I "*) c=$TL_HEAD ;; *) c=$TL_GET ;; esac\necho "$c"\n[ "$c" != 000 ]\n' \
  >"$t/probe/curl"
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ -z "$TL_ROUTE" ] || echo "default via 192.0.2.1 dev eth0"\n' >"$t/probe/ip"
chmod 755 "$t"/probe/*
printf 'BOARD_URL=https://e.example/\n' >>"$TVLINK_CONF"
board() { # head [get [route]]
  PATH=$t/probe:$PATH TL_HEAD=$1 TL_GET=${2:-000} TL_ROUTE=${3-1} TVLINK_UPTIME=$t/uptime "$PWD/bin/tvlink" check \
    >/dev/null 2>&1
}
check "nightly reboot: due while the board answers" board 200
check "... skipped while it gives 5xx with the network up" no board 503 503
check "... and while it does not answer" no board 000
check "... due with no route: the fault may be ours" board 000 000 ''
check "... HEAD refused with 501, GET answers: the board is up" board 501 200
printf '100 0\n' >"$t/uptime"
check "... never in the first hour after boot" no board 200
printf '700000 0\n' >"$t/uptime"
check "... a week up: due whatever the board" board 000
printf '7200 0\n' >"$t/uptime"
printf 'token\n' >"$t/token"
export TVLINK_TUNNEL=$t/token
check "... a tunnel not connected: due, the fault may be ours" board 000
check "... a tunnel connected: skipped, the board is down" no board 503 503
export TVLINK_TUNNEL=$t/none
tl set SOURCE=folder >/dev/null
check "... SOURCE=folder: due, the board not asked" board 000
tl set SOURCE=auto >/dev/null
tl set BOARD_URL= >/dev/null
# The console's calls (sudo from tvlink-console): in a unit named for the call, stopped if the console gives up (sudo
# passes its TERM on), not left running as root
mkdir "$t/cbin"
# shellcheck disable=SC2016 # the stubs' own $
printf '#!/bin/sh\n[ "$1" != --version ] || exec echo "systemd $TL_SYSTEMD (x)"
printf "%%s\\n" "$@" >"%s/crun.args"\nexec sleep "$TL_SLEEP"\n' "$t" >"$t/cbin/systemd-run"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/stop.args"\n' "$t" >"$t/cbin/systemctl"
chmod 755 "$t"/cbin/*
TL_SYSTEMD=257 TL_SLEEP=3 SUDO_USER=tvlink-console PATH=$t/cbin:$PATH "$PWD/bin/tvlink" status >/dev/null 2>&1 &
pid=$!
sleep 1
kill -TERM "$pid"
wait "$pid"
rc=$?
check "console calls: in a unit of their own" grep -qx "tvlink-console-$pid" "$t/crun.args"
check "... with the command" test "$(tail -1 "$t/crun.args")" = status
check "... stopped when the console gives up" \
  test "$rc $(tr '\n' ' ' <"$t/stop.args")" = "143 stop tvlink-console-$pid "
check "... arguments as given: systemd expands no \$" grep -qx -- --expand-environment=no "$t/crun.args"
# shellcheck disable=SC2016 # literally
TL_SYSTEMD=252 TL_SLEEP=0 SUDO_USER=tvlink-console PATH=$t/cbin:$PATH "$PWD/bin/tvlink" update 'https://x/$$x${X}' \
  >/dev/null 2>&1
# shellcheck disable=SC2016 # literally
check "... before 254, which has no switch for it, each \$ goes as \$\$" \
  test "$(grep -c expand-environment "$t/crun.args") $(tail -1 "$t/crun.args")" = '0 https://x/$$$$x$${X}'
# CEC: root takes the lock; the admin user (in the video group, not root) asks the TV without it
mkdir "$t/dev" "$t/user"
: >"$t/dev/cec0"
printf '#!/bin/sh\necho 1000\n' >"$t/user/id"
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\ncase "$*" in *power-status*) printf "\\tpwr-state: on (0x00)\\n" ;; esac\n' >"$t/cbin/cec-ctl"
chmod 755 "$t/user/id" "$t/cbin/cec-ctl"
printf 'POWER_METHOD=cec\n' >"$t/cec.conf"
# The lock as given, $t/cec.lock by default; one in a folder that isn't there fails, as /run does for a user
cec() {
  PATH=$t/cbin:$PATH TVLINK_CONF=$t/cec.conf TVLINK_DEV=$t/dev TVLINK_CEC_LOCK=${lock:-$t/cec.lock} \
    "$PWD/bin/tvlink" "$@" 2>&1
}
out=$(cec status); check "tvlink status over CEC as root: the TV's answer" says '^on$'
check "... under a lock only root can open" test "$(stat -c %a "$t/cec.lock")" = 600
lock=$t/nowhere/lock
out=$(cec status); check "... root with no lock: unknown, nothing asked" says '^unknown$'
out=$(PATH=$t/user:$PATH cec status); check "... not root: asked without the lock, which it can't open" says '^on$'
out=$(PATH=$t/user:$PATH cec on)
check "... and tvlink on the same, not CEC busy" says 'cec0: TV already on'
# tvlink source: the device answering Request Active Source, against this unit's address (TL_SRC: the answer)
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\ncase "$*" in *request-active*) [ -z "$TL_SRC" ] || printf "\\tphys-addr: %%s\\n" "$TL_SRC" ;;
  *active-source*) printf "\\tSequence: 1\\n" ;; *) echo "Physical Address : 1.0.0.0" ;; esac\n' >"$t/cbin/cec-ctl"
unset lock
out=$(TL_SRC=2.0.0.0 cec source); check "tvlink source: another device" says '^other 2.0.0.0$'
out=$(TL_SRC=1.0.0.0 cec source); check "... this unit" says '^pi$'
out=$(TL_SRC='' cec source); check "... no answer: none" says '^none$'
out=$(cec input); check "tvlink input: this unit's input claimed" says 'cec0: input claimed'
# tvlink net: profiles in a folder here; nmcli and nm-online note their calls.
mkdir -p "$t/run/NetworkManager/system-connections" "$t/nbin"
for c in nmcli nm-online iw; do
  # shellcheck disable=SC2016 # the stubs' own $
  printf '#!/bin/sh\necho "%s $*" >>"%s/net.log"\n' "$c" "$t" >"$t/nbin/$c"
done
chmod 755 "$t"/nbin/*
printf 'WIFI1_SSID=Cafe\nWIFI1_PSK=a secret\n' >"$t/net.conf"
net() { PATH=$t/nbin:$PATH TVLINK_RUN=$t/run TVLINK_CONF=$t/net.conf "$PWD/bin/tvlink" net 2>&1; }
out=$(net); check "net: a conf network loaded" says '^Wi-Fi 1: Cafe$'
check "... from a profile with the password" grep -qx 'psk=a\\ssecret' \
  "$t/run/NetworkManager/system-connections/tvlink-wifi1.nmconnection"
check "... never on a command line" no grep -q secret "$t/net.log"
check "... then waits for a connection, so network-online means one" grep -qx 'nm-online -q -t 15' "$t/net.log"
: >"$t/net.log"
out=$(net); check "... unchanged: left alone, no wait" no grep -qE 'load|nm-online' "$t/net.log"
# A change that cuts the way in goes back. ip gives a route, and curl says the tunnel is connected (cloudflared's
# ready check), only while $t/up is there: each removes it unless TL_KEEP is set. Anything else curl fails.
mkdir "$t/flap"
# shellcheck disable=SC2016 # the stubs' own $
# With a count in $t/looks instead, ip gives a route that many times. systemctl notes its arguments.
printf '#!/bin/sh
if [ ! -e "%s/up" ]; then n=$(cat "%s/looks" 2>/dev/null) && [ "$n" -gt 0 ] && echo $((n - 1)) >"%s/looks" || exit 0
elif [ -z "$TL_KEEP" ]; then rm -f "%s/up"; fi
echo "default via 192.0.2.1 dev wlan0"
' \
  "$t" "$t" "$t" "$t" >"$t/flap/ip"
printf '#!/bin/sh\necho "$*" >>"%s/sys.log"\n' "$t" >"$t/flap/systemctl"
# shellcheck disable=SC2016
printf '#!/bin/sh
case "$*" in *20241/ready*) ;; *) exit 22 ;; esac
[ -e "%s/up" ] || exit 7
[ -n "$TL_KEEP" ] || rm -f "%s/up"
' "$t" "$t" >"$t/flap/curl"
: >"$t/flap/cloudflared"
chmod 755 "$t"/flap/*
flap() { PATH=$t/flap:$PATH TVLINK_WAIT=${TVLINK_WAIT:-2} TVLINK_GRACE=0 TVLINK_APT=$t/apt "$PWD/bin/tvlink" "$@" \
  2>&1; }
tl set WIFI1_SSID=Office >/dev/null
touch "$t/up"
out=$(flap set WIFI1_SSID=Typo); check "Wi-Fi changed, the unit unreachable after: the old network back" \
  setting WIFI1_SSID=Office
check "... says so" says 'old Wi-Fi settings are back'
touch "$t/up"
out=$(TL_KEEP=1 flap set WIFI1_SSID=New); check "... reachable after: kept" setting WIFI1_SSID=New
rm -f "$t/up"
out=$(flap set WIFI1_SSID=Other); check "... unreachable before (eg the setup hotspot): kept" setting WIFI1_SSID=Other
: >"$t/sys.log"
echo 3 >"$t/looks" && out=$(TVLINK_WAIT=10 flap set WIFI1_SSID=Flaky)
check "... up for a moment, then gone: the old network back" setting WIFI1_SSID=Other
check "... and the setup hotspot let go of the radio" \
  test "$(grep -E 'tvlink-(net|hotspot)' "$t/sys.log" | tail -n 2 | paste -sd' ' -)" = \
  "restart tvlink-net try-restart tvlink-hotspot"
touch "$t/up"
PATH=$t/flap:$PATH TVLINK_WAIT=4 "$PWD/bin/tvlink" set WIFI1_SSID=Cut >/dev/null 2>&1 &
sleep 1 && kill -HUP $! && wait $!
check "... the shell that set it cut off (a hangup): the old network back still" setting WIFI1_SSID=Other
token=$(printf '{"a":"%032d","t":"00000000-0000-4000-8000-000000000000","s":"%s"}' 0 "$(printf '%032d' 0)" |
  base64 | tr -d '\n')
mkdir "$t/tunnel" && printf 'old\n' >"$t/tunnel/token"
touch "$t/up"
out=$(printf 'TUNNEL_TOKEN=%s\n' "$token" | TVLINK_TUNNEL=$t/tunnel/token flap set --stdin)
check "a new tunnel token that doesn't connect: the old one back" test "$(cat "$t/tunnel/token")" = old
check "... says so" says 'old token is back'
touch "$t/up"
out=$(printf 'TUNNEL_TOKEN=%s\n' "$token" | TL_KEEP=1 TVLINK_TUNNEL=$t/tunnel/token flap set --stdin)
check "... one that connects: kept" test "$(cat "$t/tunnel/token")" = "$token"
rm -f "$t/up"
printf 'old\n' >"$t/tunnel/token"
out=$(printf 'TUNNEL_TOKEN=%s\n' "$token" | TVLINK_TUNNEL=$t/tunnel/token flap set --stdin)
check "... the old one not connected either: the new one kept" test "$(cat "$t/tunnel/token")" = "$token"
mkdir "$t/ntp"
out=$(TVLINK_NTP=$t/ntp/tvlink.conf tl set 'NTP_SERVER=ntp.example.com 192.0.2.123')
check "NTP_SERVER: timesyncd's drop-in" test "$(cat "$t/ntp/tvlink.conf")" = $'[Time]\nNTP=ntp.example.com 192.0.2.123'
out=$(TVLINK_NTP=$t/ntp/tvlink.conf tl set NTP_SERVER=); check "... blank removes it" test ! -e "$t/ntp/tvlink.conf"
out=$(tl set 'NTP_SERVER=a;b'); check "... not a name: refused" says 'NTP_SERVER is time servers'
out=$(TVLINK_UPGRADES=$t/ntp/up.conf tl set UPDATE_DAY=Wed)
check "UPDATE_DAY: weekly on that day at 02:30" grep -qx 'OnCalendar=Wed \*-\*-\* 02:30' "$t/ntp/up.conf"
out=$(TVLINK_UPGRADES=$t/ntp/up.conf tl set UPDATE_DAY=wed); check "... not a day as written: refused" \
  says 'UPDATE_DAY is Mon to Sun'
out=$(TVLINK_UPGRADES=$t/ntp/up.conf tl set UPDATE_DAY=)
check "... blank: every night" grep -qx 'OnCalendar=\*-\*-\* 02:30' "$t/ntp/up.conf"
out=$(TVLINK_UPGRADES=$t/ntp/up.conf tl set UPDATE_DAY=Thu)
check "... and the auto-update the same day, at 02:00" grep -qx 'OnCalendar=Thu \*-\*-\* 02:00' "$TVLINK_AUTOUPDATE"
TVLINK_UPGRADES=$t/ntp/up.conf tl set UPDATE_DAY= >/dev/null
# Auto-update: GitHub's answers from a stand-in curl (main, then its checks); the archive download fails
mkdir "$t/au"
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\ncase "$*" in *check-runs*) echo "$TL_RUNS" ;; *commits/main*) echo one call >>%s; echo %s ;;
  *) exit 22 ;; esac\n' "$t/au/calls" \
  "$(printf %040d 0 | tr 0 c)" >"$t/au/curl"
chmod 755 "$t/au/curl"
au() { PATH=$t/au:$PATH TL_RUNS=$1 TVLINK_RELEASE=$t/au/release TVLINK_LAST_INSTALL=$t/au/last tl autoupdate; }
run='{"status": "completed", "conclusion": "success"}'
out=$(au "{\"check_runs\": [$run]}"); check "autoupdate: off unless AUTO_UPDATE=1" says '^Auto-update is off'
tl set AUTO_UPDATE=1 >/dev/null
out=$(au "{\"check_runs\": [$run]}")
check "... checks passed: main installed" says "Download failed: .*/cccccc*.tar.gz"
check "... one GitHub call for where main is, not two" test "$(grep -c 'one call' "$t/au/calls")" = 1
check "... and an install that did not start: said" says 'Auto-update: cccccc. did not start'
echo '2026-01-02 02:30 failed, put back 66cd5b5' >"$t/au/last"
out=$(au "{\"check_runs\": [$run]}"); check "... a main that failed to install: waits for main to move" \
  says 'failed to install: waiting'
rm "$t/au/last" && mkdir -p "$t/au/release.prev" && printf %040d 0 | tr 0 c >"$t/au/release.prev/commit"
out=$(au "{\"check_runs\": [$run]}"); check "... a main this unit went back from: waits" says 'went back from'
rm -r "$t/au/release.prev"
out=$(au '{"check_runs": []}'); check "... no checks run yet: waits" says 'has not passed its checks yet'
out=$(au "{\"check_runs\": [$run, {\"status\": \"completed\", \"conclusion\": \"failure\"}]}")
check "... one failed: not installed" says 'has not passed its checks yet'
out=$(au "{\"check_runs\": [{\"status\": \"in_progress\", \"conclusion\": null}]}")
check "... one still running: not yet" says 'has not passed its checks yet'
out=$(au 'not json'); check "... an answer it can't read: not installed" says 'has not passed its checks yet'
out=$(TVLINK_MOUNTS=$t/mounts au "{\"check_runs\": [$run]}"); check "... under the read-only root: skipped" \
  says 'read-only root is on'
tl set AUTO_UPDATE=0 >/dev/null
get() { "$PWD/get.sh" "$@" 2>&1; }
out=$(get --force feature/x-1.2)
check "get.sh: a branch with a slash goes on" says "Download failed: $gh/feature/x-1.2.tar.gz"
check "... https all the way" grep -qx -- --proto-redir "$t/curl.args"
for r in 'a/../b' 'a//b' 'a/.b' 'a/' 'a/-b' 'a b'; do
  out=$(get --force "$r"); check "... $r refused" says 'Not a commit'
done
out=$(TL_FILE=$t/a.tar.gz get --force "$c1"); check "... a commit installs, with its commit" says "^installed $c1$"

echo "== Heat and alerts"
# Stand-ins: the Pi's sysfs files here; curl notes its arguments and stdin (its config) and fails with $TL_CURL set;
# vcgencmd says $TL_THR; systemctl gives $TL_RESTARTS kiosk restarts and an active tunnel with $TL_TUN set;
# timedatectl says $TL_NTP. Alert state in $t/al/alerts, tvlink-power's standby and wake markers $t/al/standby and
# $t/al/wake, the agent's badge $t/al/run/badge.json, apt's stamps $t/al/upgraded and $t/al/updated.
mkdir -p "$t/al/bin" "$t/al/hwmon/hwmon0" "$t/al/hwmon/hwmon1" "$t/al/watch"
echo pwmfan >"$t/al/hwmon/hwmon0/name" && echo 3200 >"$t/al/hwmon/hwmon0/fan1_input"
echo rpi_volt >"$t/al/hwmon/hwmon1/name" && echo 0 >"$t/al/hwmon/hwmon1/in0_lcrit_alarm"
# shellcheck disable=SC2016 # the stubs' own $
{ printf '#!/bin/sh\ncase "$*" in *20241/ready*) [ -n "$TL_READY" ]; exit ;; esac\n' # cloudflared up with $TL_READY
  printf 'printf "%%s\\n" "$@" >>"%s/al/curl.args"\n' "$t"
  printf 'cat >>"%s/al/curl.in"\n[ -z "$TL_CURL" ] || { echo "curl: (22) error: 500" >&2; exit 22; }\n' "$t"
} >"$t/al/bin/curl"
# shellcheck disable=SC2016
printf '#!/bin/sh\n[ -n "$TL_THR" ] && echo "throttled=$TL_THR"\n' >"$t/al/bin/vcgencmd"
# shellcheck disable=SC2016
printf '#!/bin/sh\ncase "$*" in *"is-active tvlink-tunnel") [ -n "$TL_TUN" ] ;; *is-active*) exit 3 ;;
  *NRestarts*) echo "$TL_RESTARTS" ;; esac\n' >"$t/al/bin/systemctl"
printf '#!/bin/sh\necho unit-01\n' >"$t/al/bin/hostname"
# shellcheck disable=SC2016
printf '#!/bin/sh\necho "$TL_NTP"\n' >"$t/al/bin/timedatectl"
chmod 755 "$t"/al/bin/*
url=https://hooks.example.com/services/T0/B0/s3cr3t
printf 'ALERT_URL=%s\n' "$url" >"$t/al/conf"
export TVLINK_THERMAL=$t/al/temp TVLINK_HWMON=$t/al/hwmon TVLINK_LAST_INSTALL=$t/al/last-install TL_CURL='' TL_THR=''
export TL_RESTARTS=0 TL_TUN='' TVLINK_ALERTS=$t/al/alerts TVLINK_STANDBY=$t/al/standby TVLINK_WAKE=$t/al/wake TL_NTP=''
export TVLINK_STATUS=$t/al/run/status.js TVLINK_UPTIME=$t/al/uptime TVLINK_UPGRADED=$t/al/upgraded
export TVLINK_UPDATED=$t/al/updated TVLINK_PAUSED=$t/al/paused
mkdir -p "$t/al/run" && touch "$TVLINK_UPGRADED" "$TVLINK_UPDATED" && echo 60.5 >"$TVLINK_UPTIME"
al() { PATH=$t/al/bin:$PATH TVLINK_CONF=$t/al/conf TVLINK_WATCH=$t/al/watch "$PWD/bin/tvlink" "$@" 2>&1; }
sent() { cat "$t/al/curl.in" 2>/dev/null; : >"$t/al/curl.in"; } # what curl was given since the last look
# The last JSON body curl was given: its fields, as Python reads them
body() { python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); exec(sys.argv[2])' "$(grep -A1 -x -- \
  --data-binary "$t/al/curl.args" | tail -n 1)" "$1"; }
temp() { echo "$1" >"$TVLINK_THERMAL"; }
out=$(TVLINK_HWMON=$t/none tl doctor); check "doctor: no thermal zone or fan (a VM): heat unknown" \
  says '^Pi heat: Unknown; '
check "... no ALERT_URL: none" says '^Alerts: none, heartbeat none$'
temp 79040
out=$(al doctor); check "doctor: heat as the console words it" says '^Pi heat: 79.0 °C, hot, fan 3200 rpm; '
check "... alerts to the host alone" says '^Alerts: hooks.example.com, heartbeat none$'
temp 50700 && echo 1 >"$t/al/hwmon/hwmon1/in0_lcrit_alarm"
out=$(al doctor); check "... undervoltage" says '^Pi heat: 50.7 °C, fan 3200 rpm, undervoltage; '
echo 0 >"$t/al/hwmon/hwmon1/in0_lcrit_alarm"
out=$(TVLINK_CONF=$t/none tl alert test); check "alert test: no ALERT_URL" says '^No ALERT_URL set$'
check "... fails" no env TVLINK_CONF="$t/none" "$PWD/bin/tvlink" alert test 2>/dev/null
out=$(al alert test); check "alert test: sent" says '^Alert sent$'
check "... the URL never on curl's command line" no grep -q s3cr3t "$t/al/curl.args"
check "... in its config on stdin" grep -qxF "url = \"$url\"" <(sent)
check "... as JSON: text, content, unit, event, severity, state" body 'assert d["text"] == d["content"] == "unit-01: \
test alert from tvlink" and (d["unit"], d["event"], d["severity"], d["state"]) == ("unit-01", "test", "info", "test")'
check "... version and time with its offset" \
  body 'import re; assert d["version"] and re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d", d["time"])'
check "... curl fails on HTTP errors" grep -qx -- -f "$t/al/curl.args"
check "... in 15 s" grep -qx -- 15 "$t/al/curl.args"
check "... http(s) only" grep -qx -- =http,https "$t/al/curl.args"
ua="tvlink/$(tl show | sed -n 's/^VERSION=//p') (+https://github.com/seslhq/tvlink)"
check "... as tvlink and its version" grep -qxF "$ua" "$t/al/curl.args"
out=$(TL_CURL=22 al alert test); check "... a failed send says why" says '^Alert failed: (22) error: 500$'
check "... and fails" no env TL_CURL=22 PATH="$t/al/bin:$PATH" TVLINK_CONF="$t/al/conf" "$PWD/bin/tvlink" alert test \
  2>/dev/null
# ALERT_URL: a secret like the Wi-Fi passwords, on stdin only
out=$(tl set "ALERT_URL=$url"); check "ALERT_URL as an argument: warned (sudo logs it)" says 'ALERT_URL was on the'
check "... never echoed" no says s3cr3t
check "... nor shown" setting 'ALERT_URL=(set)'
out=$(printf 'ALERT_URL=%s\n' "$url" | tl set --stdin); check "... on stdin: no warning" no says 'sudo logs'
out=$("$PWD/bin/tvlink" keys --json 2>/dev/null)
check "... keys --json: a secret, set, no value" json "assert [(k['type'], k['value'], k['set']) for k in d['keys'] \
if k['key'] == 'ALERT_URL'] == [('secret', '', True)]"
for v in ftp://example.com/x 'https://example.com/a b' 'https://example.com/"' "https://example.com/'" \
  'https://example.com/\x' example.com; do
  out=$(printf 'ALERT_URL=%s\n' "$v" | tl set --stdin); check "... $v refused" says '^ALERT_URL is an http(s) link'
done
printf 'ALERT_URL="https://example.com/a b"\n' >>"$TVLINK_CONF"
out=$(tl show); check "... a bad hand edit: blank" setting ALERT_URL=
check "... with a note" says '^ALERT_URL ignored'
tl set ALERT_URL= >/dev/null
out=$(tl set "HEARTBEAT_URL=https://hc.example.com/ping/u-7f3a"); check "HEARTBEAT_URL: a secret too" \
  says 'HEARTBEAT_URL was on the'
check "... never echoed" no says u-7f3a
check "... nor shown" setting 'HEARTBEAT_URL=(set)'
out=$(printf 'HEARTBEAT_URL=ftp://example.com/x\n' | tl set --stdin); check "... a bad one refused" \
  says '^HEARTBEAT_URL is an http(s) link'
tl set HEARTBEAT_URL= >/dev/null
# tvlink watch: each event on, not again, risen, cleared; a failed send tried again
watch() { al watch >"$t/al/watch.out"; out=$(cat "$t/al/watch.out"); }
temp 50000 && sent >/dev/null && watch
check "watch: all well, nothing sent" test -z "$(sent)"
temp 76000 && TL_CURL=22 watch; check "... hot, the send fails: logged" says '^Alert failed (Pi at 76.0'
check "... no state" test ! -e "$t/al/alerts/alert-heat"
watch; check "... tried again: sent" says '^Alert sent: Pi at 76.0 °C, hot$'
check "... as a warning that is on" body 'assert (d["event"], d["severity"], d["state"]) == ("heat", "warning", "on")'
sent >/dev/null && watch; check "... still hot: not again" test -z "$(sent)"
temp 81200 && watch; check "... hotter: sent again" says '^Alert sent: Pi at 81.2 °C, throttling$'
temp 85000 && watch; check "... critical" body 'assert (d["severity"], d["text"]) == ("critical", "unit-01: Pi at \
85.0 °C, critical")'
temp 77000 && sent >/dev/null && watch; check "... cooler but still on: nothing" test -z "$(sent)"
temp 72000 && watch; check "... just below hot: no clear yet (no flapping)" test -z "$(sent)"
echo "1 0" >"$t/al/alerts/alert-heat" && temp 76000 && watch; check "... a day on: sent again" says '^Alert sent: Pi at'
temp 61000 && sent >/dev/null && watch && watch; check "... cool for 10 min: no clear yet" test -z "$(sent)"
TL_CURL=22 watch; check "... 15 min: a clear that fails: logged" says '^Alert failed (back to normal: Pi at 61.0'
check "... the state kept" test -s "$t/al/alerts/alert-heat"
watch; check "... tried again: back to normal" says '^Alert sent: back to normal: Pi at 61.0 °C$'
check "... as off" body 'assert (d["state"], d["severity"]) == ("off", "info")'
check "... the state gone" test ! -e "$t/al/alerts/alert-heat" -a ! -e "$t/al/alerts/alert-heat.off"
TL_THR=0x20002 watch; check "... the firmware capping, cool: throttling" says '^Alert sent: Pi at 61.0 °C, throttling$'
TL_THR=0x0 watch && TL_THR=0x0 watch && TL_THR=0x0 watch && sent >/dev/null
TL_THR=0x50001 watch; check "power: undervoltage now" says '^Alert sent: undervoltage'
sent >/dev/null && TL_THR=0x50000 watch && TL_THR=0x1 watch && TL_THR=0x0 watch
check "... on and off (load spikes): no flapping" test -z "$(sent)"
TL_THR=0x0 watch && TL_THR=0x50000 watch; check "... 15 min off: back to normal" \
  says '^Alert sent: back to normal: no undervoltage$'
TL_RESTARTS=4 watch; check "kiosk: 4 restarts since the last run: a loop" says 'kiosk restarted 4 times'
TL_RESTARTS=5 watch && TL_RESTARTS=5 watch && TL_RESTARTS=5 watch
check "... 15 min quiet: back to normal" says 'back to normal: the kiosk is running'
printf 'x\n' >"$t/al/token"
TL_TUN=1 TVLINK_TUNNEL=$t/al/token watch; check "tunnel: one miss, no alert" no says tunnel
TL_TUN=1 TVLINK_TUNNEL=$t/al/token watch; check "... two in a row: sent" says 'tunnel has not connected'
TL_TUN=1 TVLINK_TUNNEL=$t/al/token watch; check "... a miss after the restart: still on, quiet" no says tunnel
for i in 1 2 3; do TL_READY=1 TVLINK_TUNNEL=$t/al/token watch; done
check "... up for 15 min: back to normal" says 'back to normal: the tunnel is connected'
TVLINK_TUNNEL=$t/al/token watch && TVLINK_TUNNEL=$t/al/token watch
check "... cloudflared not running (auto-restart, failed): sent" says 'tunnel has not connected'
for i in 1 2 3; do TVLINK_TUNNEL=$t/none watch; done; check "... token gone: back to normal" says 'the tunnel is off'
echo '2026-01-02 02:30 failed, put back 66cd5b5' >"$TVLINK_LAST_INSTALL" && watch
check "update: a failed install sent" says '^Alert sent: install at 2026-01-02 02:30 failed, put back 66cd5b5$'
watch; check "... once" no says Alert
echo '2026-01-03 02:30 failed before changing tvlink' >"$TVLINK_LAST_INSTALL" && watch
check "... another failure: sent" says '^Alert sent: install at 2026-01-03'
echo '2026-01-03 03:30 failed, put back ' >"$TVLINK_LAST_INSTALL" && watch
check "... a trailing space (no version): sent" says '^Alert sent: install at 2026-01-03 03:30 failed, put back$'
watch; check "... once" no says Alert
echo '2026-01-04 02:30 AEDT installed abc1234' >"$TVLINK_LAST_INSTALL" && watch && watch && watch
check "... installed (a line with its zone): back to normal" \
  says '^Alert sent: back to normal: install at 2026-01-04 02:30 AEDT installed abc1234$'
# Hour meters: each watch counts; a new TV on HDMI (its EDID: maker TST, the serial given) is said and alerted
mkdir -p "$t/drm/card1-HDMI-A-1" && echo connected >"$t/drm/card1-HDMI-A-1/status"
edid() {
  python3 -I -c 'import sys; e = bytearray(128); e[:8] = b"\0\xff\xff\xff\xff\xff\xff\0"
e[8:10] = (20 << 10 | 19 << 5 | 20).to_bytes(2, "big"); e[12:16] = int(sys.argv[1]).to_bytes(4, "little")
sys.stdout.buffer.write(e)' "$1" >"$t/drm/card1-HDMI-A-1/edid"
}
edid 42 && sent >/dev/null && watch; check "meters: counted by watch, the TV recorded" python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1])); assert d["run"] > 0 and d["tv"] == "TST-0000-42", d' "$TVLINK_HOURS_LIVE"
check "... the first TV: no alert" no says 'TV changed'
edid 43 && watch; check "... another TV: said" says '^TV changed: TST 0000 to TST 0000 (serial 43)$'
check "... and alerted" body 'assert (d["event"], d["state"]) == ("tv", "on") and "serial 43" in d["text"]'
check "... the card written at once" grep -q TST-0000-43 "$TVLINK_HOURS"
edid 44 && TL_CURL=22 watch; check "... an alert that fails: logged" says 'Alert failed'
watch; check "... sent at the next run" body 'assert "serial 44" in d["text"]'
check "... once" test ! -e "$TVLINK_ALERTS/tv-pending"
# standby: tvlink-power marks when a standby first failed; an alert at 30 min, once, cleared as the others
echo $(($(date +%s) - 600)) >"$TVLINK_STANDBY" && sent >/dev/null && watch
check "standby: failing 10 min: nothing" no says standby
echo $(($(date +%s) - 2400)) >"$TVLINK_STANDBY" && watch
check "... 40 min: sent" says '^Alert sent: the TV did not go to standby: cec got no answer for 40 min. Turn it off'
check "... as a warning" body 'assert (d["event"], d["severity"], d["state"]) == ("standby", "warning", "on")'
watch; check "... once" no says Alert
rm "$TVLINK_STANDBY" && watch && watch; check "... gone: no clear for 10 min" no says Alert
watch; check "... 15 min: back to normal" says '^Alert sent: back to normal: the TV answers power commands again$'
# wake: the same for a wake in on-time
echo $(($(date +%s) - 2400)) >"$TVLINK_WAKE" && sent >/dev/null && watch
check "wake: failing 40 min: sent" says '^Alert sent: the TV did not turn on: cec got no answer for 40 min. Check'
rm "$TVLINK_WAKE" && watch && watch && watch
check "... gone 15 min: back to normal" says '^Alert sent: back to normal: the TV turns on again$'
# board: the agent's badge live, or 10 min (3 checks) off it from the first miss: an alert with what the TV shows
printf 'BOARD_URL=https://board.example.com/\n' >>"$t/al/conf" && echo 1000.5 >"$TVLINK_UPTIME"
badge() { printf '%s' "$1" >"$t/al/run/badge.json"; }
badge '{"level": "live", "text": "Wired 14:02"}' && sent >/dev/null && watch
check "board: live: nothing" test -z "$(sent)"
badge '{"level": "bad", "text": "Offline, Showing 14:02"}' && watch && watch
check "... off 5 min: nothing" no says board
echo 290 >"$t/al/watch/board" && watch
check "... 11 min: sent, with what the TV shows" says \
  '^Alert sent: the board has not been on screen for 11 min, the TV shows "Offline, Showing 14:02": tvlink logs kiosk$'
touch -t 202001010000 "$t/al/run/badge.json" && watch; check "... the badge stale (no browser): on, quiet" no says Alert
badge '{}' && out=$(al watch); check "... the splash: on, quiet" no says Alert
badge '{"level": "live", "text": "Wired 14:30"}' && watch && watch && watch
check "... live 15 min: back to normal" says '^Alert sent: back to normal: the board is on screen$'
check "... the first miss gone" test ! -e "$t/al/watch/board"
printf 'ALERT_URL=%s\n' "$url" >"$t/al/conf" && echo 60.5 >"$TVLINK_UPTIME"
# clock: not synced an hour after boot
TL_NTP=no watch; check "clock: not synced a minute after boot: nothing" no says clock
echo 7200.5 >"$TVLINK_UPTIME" && TL_NTP=no watch
check "... 2 h: sent" says '^Alert sent: the clock has not synced since boot: on-hours may be wrong'
TL_NTP=yes watch && TL_NTP=yes watch && TL_NTP=yes watch; check "... synced: back to normal" says 'the clock is synced$'
# OS updates: none on fresh package lists for 14 days, or paused for 7
touch -d '20 days ago' "$TVLINK_UPGRADED" && watch
check "updates: none for 20 days: sent" says '^Alert sent: no security updates for 20 days: tvlink doctor$'
touch "$TVLINK_UPGRADED" && touch -d '20 days ago' "$TVLINK_UPDATED" && watch
check "... run since, on lists 20 days old: still on, quiet" no says Alert
out=$(al doctor); check "... doctor: the older stamp" says '^Updates: last run 20 days ago: security fixes are not'
touch "$TVLINK_UPDATED" && watch && watch && watch; check "... fresh: back to normal" says 'OS updates are installing$'
touch -d '8 days ago' "$TVLINK_PAUSED" && watch
check "... paused 8 days: sent" says '^Alert sent: updates paused since'
rm "$TVLINK_PAUSED" "$TVLINK_UPGRADED" && touch -d '30 days ago' "$TVLINK_LAST_INSTALL" && watch
check "... none run since an install 30 days ago: sent" says '^Alert sent: no security updates for 30 days'
touch "$TVLINK_UPGRADED" "$TVLINK_LAST_INSTALL" && watch && watch && watch && sent >/dev/null
# heartbeat: fetched each run, with or without ALERT_URL; its URL a secret like ALERT_URL's
hb=https://hc.example.com/ping/u-7f3a
printf 'HEARTBEAT_URL=%s\n' "$hb" >>"$t/al/conf"
watch; check "heartbeat: fetched" grep -qxF "url = \"$hb\"" <(sent)
check "... never on curl's command line" no grep -q u-7f3a "$t/al/curl.args"
TL_CURL=22 watch; check "... a failure logged, the host alone" says '^Heartbeat failed: hc.example.com$'
check "... never the URL" no says u-7f3a
out=$(al doctor); check "doctor: the heartbeat's host" says '^Alerts: hooks.example.com, heartbeat hc.example.com$'
printf 'HEARTBEAT_URL=%s\n' "$hb" >"$t/al/hb.conf" && sent >/dev/null
PATH=$t/al/bin:$PATH TVLINK_CONF=$t/al/hb.conf TVLINK_WATCH=$t/al/watch "$PWD/bin/tvlink" watch >/dev/null
check "... without ALERT_URL: fetched" grep -qxF "url = \"$hb\"" <(sent)
printf 'ALERT_URL=%s\n' "$url" >"$t/al/conf"
check "watch: the URL never in its log" no grep -rq s3cr3t "$t/al/watch.out" "$t/al/curl.args"
sent >/dev/null && temp 90000
PATH=$t/al/bin:$PATH TVLINK_CONF=$t/none TVLINK_WATCH=$t/al/watch "$PWD/bin/tvlink" watch >/dev/null
check "... no ALERT_URL: nothing sent" test -z "$(sent)"
unset TVLINK_THERMAL TVLINK_HWMON TVLINK_ALERTS TVLINK_STANDBY TVLINK_WAKE TVLINK_STATUS TVLINK_UPTIME TVLINK_UPGRADED
unset TVLINK_UPDATED TVLINK_PAUSED TL_NTP

echo "== Units and sudoers"
if command -v systemd-analyze >/dev/null && command -v visudo >/dev/null; then
  check "the sudoers file parses" visudo -cqf config/tvlink-console.sudoers
  # The units as installed, their programs here (cloudflared stood in): any warning fails, as a unit would on a Pi
  mkdir -p "$t/units/bin"
  cp bin/tvlink bin/tvlink-console bin/tvlink-content bin/tvlink-hotspot bin/tvlink-power "$t/units/bin/"
  ln -s /bin/true "$t/units/bin/cloudflared"
  for u in systemd/*; do
    sed "s#/usr/local/bin/#$t/units/bin/#g; s#/usr/bin/cloudflared#$t/units/bin/cloudflared#g" "$u" \
      >"$t/units/${u#systemd/}"
  done
  out=$(systemd-analyze verify --man=no "$t"/units/*.service "$t"/units/*.timer 2>&1)
  check "the units verify with no warnings" test -z "$out"
  [ -z "$out" ] || echo "$out"
elif [ -n "${CI:-}" ]; then
  check "systemd-analyze and visudo installed, as CI needs" false
else
  echo "skipped: no systemd-analyze or visudo here"
fi

if ((fails)); then echo "$fails failed"; exit 1; fi
echo "All passed"
