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
# Stand-ins: root as far as tvlink asks, no services to restart, and no flush (macOS sync takes no file).
mkdir "$t/bin" "$t/edid"
printf '#!/bin/sh\necho 0\n' >"$t/bin/id"
printf '#!/bin/sh\nexit 0\n' >"$t/bin/sync"
command -v flock >/dev/null || cp "$t/bin/sync" "$t/bin/flock" # macOS: no lock, so no lock checks below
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
export TL_FILE='' TL_FAIL=''
# The root as on a Pi: CI's container root is overlayfs, which tvlink would take for the read-only root
printf '/dev/mmcblk0p2 / ext4 rw,noatime 0 1\n' >"$t/ext4" && export TVLINK_MOUNTS=$t/ext4
tl() { "$PWD/tvlink" "$@" 2>&1; }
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
check "... modes whatever the caller's umask" test "$(stat -c %a "$TVLINK_CONF" 2>/dev/null ||
  stat -f %Lp "$TVLINK_CONF")" = 644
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
out=$(tl set BOARD_URL=http://e.example/); check "... plain http: a note" says '^Note: BOARD_URL is plain http'
tl set BOARD_URL= >/dev/null
out=$(TL_FAIL=1 tl set IDLE_MIN=5); check "a part that can't restart: says so" says "can't restart tvlink-power"
check "... and fails" no env TL_FAIL=1 "$PWD/tvlink" set IDLE_MIN=5 >/dev/null 2>&1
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
check "... H:MM kept" setting TV_OFF=7:30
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
out=$(printf 'WIFI1_PSK=%s\n' "$(printf 'g%.0s' {1..64})" | tl set --stdin); check "... 64 that aren't hex too" \
  says 'WIFI1_PSK is 8 to 63'
out=$(tl set IR_TX_PIN=23 IR_RX_PIN=23); check "IR_TX_PIN and IR_RX_PIN the same: refused" says "can't be the same"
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
out=$("$PWD/tvlink" keys --json 2>/dev/null) # stdout only, as the console reads it
# shellcheck disable=SC2016 # Python's own text
json() { python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); exec(sys.argv[2])' "$out" "$1"; }
check "parses" json 'assert d["version"] and d["keys"]'
check "lists every key tvlink show does" json "assert [k['key'] for k in d['keys']] == '$(tl show |
  sed -n 's/=.*//p' | grep -vxE 'VERSION|UPDATE_DAY' | paste -sd' ' -)'.split()"
check "a quote, backslash and dollar as given" json "assert {k['key']: k['value'] for k in d['keys']}['WIFI1_SSID'] \
== 'a #b\"c\\\\d\$x '"
check "a tab kept" json "assert {k['key']: k['value'] for k in d['keys']}['WIFI2_SSID'] == 'a\\tb'"

echo "== Local content, USB sticks and the read-only root"
mkdir "$t/tvlink" && touch "$t/tvlink/a,b.jpg" "$t/tvlink/c.png" "$t/tvlink/.d.png"
out=$(tl doctor); check "doctor: a file name with a comma counted once" says '^Local files: 2 (SD card)$'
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
usb() { TL_MNT=$t/mnt PATH=$t/ubin:$PATH TVLINK_USB=$t/usb TVLINK_CONF=$t/usb.conf "$PWD/tvlink" usb "$@" 2>&1; }
if [ ! -e "$t/bin/flock" ]; then
  usb mount sda1 >"$t/usb1.out" & usb mount sdb1 >"$t/usb2.out" & wait
  check "USB: two sticks at once, one mounted" test "$(grep -c . "$t/mnt")" = 1
  check "... the other is told one is in use" grep -q 'another stick is in use' "$t/usb1.out" "$t/usb2.out"
  check "... mount not given the lock (a FUSE daemon would keep it)" test ! -e "$t/mnt.fd7"
  d=$(cat "$t/mnt")
  out=$(usb unmount "${d#/dev/}"); check "... pulled out: unmounted" test ! -s "$t/mnt"
fi
printf '/dev/sda1\n/dev/sdb1\n' >"$t/mnt" # stacked, as an older version could leave them
out=$(usb unmount sda1); check "USB: a stick under another is unmounted" no grep -qx /dev/sda1 "$t/mnt"
check "... and says so" says '^/dev/sda1: unmounted$'
out=$(usb unmount sdc1); check "... one never mounted: nothing done" test -z "$out"
printf 'overlayroot / overlay rw,lowerdir=/media/root-ro 0 0\n' >"$t/mounts"
out=$(TVLINK_MOUNTS=$t/mounts tl edid clear); check "edid under the read-only root: refused" \
  says 'read-only root is on, so the EDID'
ro() { TVLINK_CONSOLE_STATE=$t/console PATH=$t/ubin:$PATH "$PWD/tvlink" overlay on 2>&1; }
out=$(ro); check "overlay on: refused while the console has no password" says 'claim it first'
mkdir "$t/console" && touch "$t/console/password"
out=$(ro); check "... claimed: goes on to raspi-config" says "raspi-config can't turn it on"

echo "== Apt: staged updates, update age, Cloudflare's source"
# Stand-in apt-get: notes its arguments, and simulates the upgrades in $t/offer (taking 2 s with $t/apt.slow). Its
# sync notes what it flushes, takes 3 s once with $t/sync.slow (on a path holding its text; empty: stage's first
# write, under its lock), and fails on a path holding the text in $t/sync.fail (a disk full, say).
mkdir -p "$t/abin" "$t/apt"
# shellcheck disable=SC2016 # the stub's own $
printf '#!/bin/sh\necho "$*" >>"%s/apt.args"\n[ ! -e "%s/apt.slow" ] || sleep 2\ncat "%s/offer" 2>/dev/null\n' \
  "$t" "$t" "$t" >"$t/abin/apt-get"
cat >"$t/abin/sync" <<EOF
#!/bin/sh
echo "\$*" >>"$t/sync.args"
s=\$(cat "$t/sync.slow" 2>/dev/null) && case "\$*" in *"\$s"*) rm "$t/sync.slow" && sleep 3 ;; esac
f=\$(cat "$t/sync.fail" 2>/dev/null) && case "\$*" in *"\$f"*) exit 1 ;; esac
exit 0
EOF
chmod 755 "$t/abin/apt-get" "$t/abin/sync"
# A unit install.sh set up with UPDATE_DAY: its upgrade run's drop-in runs tvlink stage (staged, as install.sh writes
# it; canary: without stage), and its own conf
unit=$t/apt-daily-upgrade.conf
staged() { printf '[Service]\nExecCondition=/bin/true\nExecStartPre=-/usr/local/bin/tvlink stage\n' >"$unit"; }
canary() { printf '[Service]\nExecCondition=/bin/true\n' >"$unit"; }
staged && echo UPDATE_DAY=Wed >"$t/apt.conf"
apt() {
  PATH=$t/abin:$PATH TVLINK_APT=$t/apt TVLINK_STAGE=$t/seen TVLINK_UPGRADED=$t/stamp TVLINK_APT_LOCK=$t/apt.lock \
    TVLINK_APT_UNIT=$unit TVLINK_CONF=$t/apt.conf "$PWD/tvlink" "$@" 2>&1
}
hold=$t/apt/apt.conf.d/52tvlink
# install.sh writes apt's settings as stage does, beside them then renamed: never in place, where a power cut would
# leave them cut short and stop every apt command (its own apt-get update too, before it could write them again)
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
  test "$(sed -n 's/^APT_NEW=//p' tvlink)" = "$apt_new"
# stage's hold list under a name of its own, as apt skips silently too: install.sh's exit removes its own without the
# hold list's lock (checked below), and removes stage's, one a power cut left, only under it
stage_new=$(sed -n 's/^APT_STAGE_NEW=//p' tvlink)
check "tvlink: stage's new hold list named as apt skips it silently, not as install.sh's" \
  test "$(grep -cE '^\.dpkg-[a-z]+$' <<<"$stage_new") $stage_new" = "1 ${stage_new/#"$apt_new"/same}"
# shellcheck disable=SC2016 # install.sh's own text
check "... one left removed by install.sh under the hold list's lock" \
  test "$(sed -n '/^  flock 6$/,/^} 6>>\/run\/tvlink-apt\.lock$/p' install.sh |
    grep -cF "\"\$apt_conf$stage_new\"")" = 1
# What tvlink wrote beside the files in apt's directories (not the keyrings one, which apt does not read): this one,
# and each one under the same name
beside() { # file written
  grep -qxF -- "$1" "$t/sync.args" &&
    ! grep -v '^-f ' "$t/sync.args" | grep "^$t/apt/" | grep -v "^$t/apt/keyrings/" | grep -vqF -- ".${1##*.}"
}
if command -v apt-config >/dev/null && [ -n "$apt_new" ] && [ -n "$stage_new" ]; then
  mkdir -p "$t/parts" && echo 'Tvlink::Test "1";' >"$t/parts/52tvlink"
  cp "$t/parts/52tvlink" "$t/parts/52tvlink$apt_new" && cp "$t/parts/52tvlink" "$t/parts/52tvlink$stage_new"
  printf 'Dir::Etc::Parts "%s";\n' "$t/parts" >"$t/apt-config"
  out=$(APT_CONFIG=$t/apt-config apt-config dump 2>&1)
  check "... apt reads 52tvlink beside one left" grep -q '^Tvlink::Test ' <<<"$out"
  check "... and names no ignored file" no says Ignoring
fi
mkdir -p "${hold%/*}" && printf '%s\n' 'Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };' >"$hold"
held() { grep -qxF "  \"$1\$\";" "$hold"; }
printf '%s\n' 'Inst chromium [1:140] (1:141 Raspberry Pi Foundation:stable [arm64]) []' \
  'Inst libstdc++6:arm64 [14.2] (14.3 Debian:13.1/stable [arm64])' \
  'Inst linux-image-new (1:6.12 Raspberry Pi Foundation:stable [arm64])' \
  'Conf chromium (1:141 Raspberry Pi Foundation:stable [arm64])' >"$t/offer"
: >"$t/sync.args"
out=$(apt stage); check "stage: a new upgrade waits" held chromium
check "... the list written beside it as apt skips silently" beside "$hold$stage_new"
check "... a package new to the unit too" held linux-image-new
check "... its name as a regex, escaped, without the architecture" held 'libstdc\+\+6'
check "... simulated, without apt's lock" grep -q -- '-s -o Debug::NoLocking=1 dist-upgrade' "$t/apt.args"
today=$(($(date +%s) / 86400))
printf '%s\n' "chromium 1:141 $((today - 3)) $((today - 3))" "libstdc++6 14.2.9 $((today - 1)) $((today - 20))" \
  "gone 1 $today $today" "linux-image-new 1:6.12 $((today - 2)) $((today - 2))" >"$t/seen"
out=$(apt stage); check "... seen 3 days ago: goes ahead" no held chromium
check "... seen 2 days ago: still waits" held linux-image-new
check "... a package with upgrades waiting 14 days goes ahead, whatever the version" no held 'libstdc\+\+6'
check "... the list a block at the end of install.sh's apt settings, written again, theirs kept" \
  test "$(head -1 "$hold") $(grep -c 'tvlink stage:' "$hold") $(tail -1 "$hold")" = \
  'Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; }; 1 };'
check "... its first day kept while a newer version came" grep -qx "libstdc++6 14.3 $today $((today - 20))" "$t/seen"
check "... one no longer on offer forgotten" no grep -q '^gone ' "$t/seen"
cp "$hold" "$t/hold.was" && cp "$t/seen" "$t/seen.was"
# Canary or not is what install.sh applied: a conf missing (boot partition not mounted), or a hand edit install.sh
# has not applied yet, holds on, the list and what the unit saw kept
echo 'UPDATE_DAY=' >"$t/apt.conf"
for conf in "$t/apt.conf.missing" "$t/apt.conf"; do
  out=$(TVLINK_CONF=$conf apt stage)
  check "stage, conf ${conf##*/}, unit still staged: the hold list kept" cmp -s "$hold" "$t/hold.was"
  check "... what it saw kept" cmp -s "$t/seen" "$t/seen.was"
done
rm "$unit" && out=$(apt stage); check "... no drop-in at all: still holds" cmp -s "$hold" "$t/hold.was"
# A drop-in cut short (empty after a power cut, or its header alone) is not a canary's: the list and the days kept
for cut in '' '[Service]\n'; do
  printf '%b' "$cut" >"$unit" && out=$(apt stage)
  check "... a drop-in cut short ($(wc -c <"$unit") bytes): still holds" cmp -s "$hold" "$t/hold.was"
  check "... what it saw kept" cmp -s "$t/seen" "$t/seen.was"
done
canary && out=$(apt stage); check "stage on a canary (install.sh's drop-in without it): its hold list cleared" \
  test "$(cat "$hold")" = 'Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };'
check "... what it saw forgotten" no test -e "$t/seen"
check "... and said" says 'a canary (UPDATE_DAY blank): nothing waits'
check "... written beside it as apt skips silently" beside "$hold$stage_new"
staged && echo UPDATE_DAY=Wed >"$t/apt.conf" && mv "$t/hold.was" "$hold" && mv "$t/seen.was" "$t/seen"
# A write that fails (a disk full) leaves the list as it was, and nothing beside it, on a staged unit and a canary
cp "$hold" "$t/hold.was" && cp "$t/seen" "$t/seen.was" && echo "$hold" >"$t/sync.fail"
for kind in staged canary; do
  "$kind" && out=$(apt stage); check "stage, $kind, a write that fails: says so" says "^Can't write $hold$"
  check "... the list as it was" cmp -s "$hold" "$t/hold.was"
  check "... nothing left beside it" test "$(ls -A "${hold%/*}")" = 52tvlink
  cp "$t/seen.was" "$t/seen"
done
staged && rm "$t/sync.fail" "$t/hold.was" "$t/seen.was"
python3 -c 'import os, sys, time; open(sys.argv[1], "w").close(); t = time.time() - 20 * 86400; os.utime(sys.argv[1],
  (t, t))' "$t/stamp"
out=$(apt doctor); check "doctor: when updates last ran, and what waits" \
  says '^Updates: last run 20 days ago, 1 waiting for staging: security fixes are not reaching this unit$'
out=$(TVLINK_MOUNTS=$t/mounts apt doctor); check "... the read-only root named as the cause" \
  says 'not reaching this unit (the read-only root is on'
touch "$t/stamp" && out=$(apt doctor); check "... a recent run: no warning" says '^Updates: last run today, 1 waiting'
if [ ! -e "$t/bin/flock" ]; then
  # Its own lock, waited for without a limit (giving up would let the upgrade run install a new upgrade); not the
  # install lock, which the nightly reboot, tvlink update and reboot would read as an install (checked there).
  echo 'Inst newpkg [1] (2 Debian:13.1/stable [arm64])' >>"$t/offer"
  flock "$TVLINK_LOCK" sleep 3 &
  install=$!
  flock "$t/apt.lock" sleep 1.5 &
  sleep 0.5
  out=$(apt stage); check "stage: waits for the hold list's lock, then holds a new upgrade" held newpkg
  check "... not for the install lock" kill -0 "$install"
  check "... its lock root's alone" test "$(stat -c %a "$t/apt.lock")" = 600
  wait
  # An install that makes the unit a canary while stage lists the offer: install.sh's canary step, under the lock
  touch "$t/apt.slow"
  apt stage >/dev/null &
  sleep 0.5
  : >"$t/apt.conf" && canary
  { flock 6 && sed '/^\/\/ tvlink stage:/,$d' "$hold" >"$hold$apt_new" && mv -f "$hold$apt_new" "$hold" &&
    rm -f "$t/seen"; } 6>>"$t/apt.lock"
  wait
  rm "$t/apt.slow"
  check "stage: a unit made a canary while it ran writes no hold list back" \
    test "$(cat "$hold")" = 'Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };'
  check "... nor what it saw" no test -e "$t/seen"
  staged && echo UPDATE_DAY=Wed >"$t/apt.conf"
  # An install (or tvlink update) exiting while stage writes its list, under its lock: install.sh's exit removes its
  # new apt settings without that lock, and stage's list is not among them
  # shellcheck disable=SC2016 # install.sh's own text
  finish_rm=$(sed -n '/^finish() {$/,/^}$/{/^  rm -f .*"\$apt_new"/p;}' install.sh)
  echo "$hold." >"$t/sync.slow"
  apt stage >"$t/stage.out" &
  sleep 1
  # shellcheck disable=SC2016 # the script's own $
  bash -c 'targets=() drop_ins=() apt_new=$1 && eval "$2"' - "$hold$apt_new" "$finish_rm"
  wait $!
  out="$? $(cat "$t/stage.out")" && rm -f "$t/sync.slow"
  check "stage: an install exiting as it writes its list: still written" test -n "$finish_rm" -a "$out" = '0 '
  check "... the new upgrade held" held chromium
  check "... nothing left beside it" test "$(ls -A "${hold%/*}")" = 52tvlink
fi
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

if [ ! -e "$t/bin/flock" ]; then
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
fi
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
gate() { TL_ACTIVE=${1:-} TVLINK_UPTIME=$t/uptime "$PWD/tvlink" check >/dev/null 2>&1; } # [is-active says]
check "nightly reboot: due" gate
check "... not while tvlink-update runs" no gate activating
mv "$TVLINK_LOCK" "$t/lock.was" && gate
check "... checking makes no lock (it would be readable by all)" test ! -e "$TVLINK_LOCK"
mv "$t/lock.was" "$TVLINK_LOCK"
rm -f "$t/run.args"
out=$(TL_ACTIVE=active tl reboot); check "tvlink reboot: not while tvlink-update runs" says 'install or settings'
check "... no reboot" test ! -e "$t/run.args"
if [ ! -e "$t/bin/flock" ]; then
  flock "$TVLINK_LOCK" sleep 3 &
  sleep 1
  check "nightly reboot: not while install.sh holds the lock" no gate
  out=$(tl reboot); check "tvlink reboot: not while it does" says 'install or settings change'
  out=$(tl update "$c1" "$sum"); check "tvlink update: not while it does" says 'install or settings change'
  tl set IDLE_MIN=9 >/dev/null
  check "tvlink set waits for it, then saves" setting IDLE_MIN=9
  wait
  # tvlink stage, from apt-daily at any hour, is not an install: its lock is the hold list's own. Checked while it
  # holds that lock, writing its list.
  touch "$t/sync.slow"
  apt stage >/dev/null &
  sleep 1
  check "tvlink stage: holds its lock as it writes" no flock -n "$t/apt.lock" true
  check "nightly reboot: due while it does" gate
  out=$(tl update "$c1" "$sum"); check "tvlink update: not refused while it does" says 'Download failed'
  wait
fi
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
  PATH=$t/probe:$PATH TL_HEAD=$1 TL_GET=${2:-000} TL_ROUTE=${3-1} TVLINK_UPTIME=$t/uptime "$PWD/tvlink" check \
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
TL_SYSTEMD=257 TL_SLEEP=3 SUDO_USER=tvlink-console PATH=$t/cbin:$PATH "$PWD/tvlink" status >/dev/null 2>&1 &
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
TL_SYSTEMD=252 TL_SLEEP=0 SUDO_USER=tvlink-console PATH=$t/cbin:$PATH "$PWD/tvlink" update 'https://x/$$x${X}' \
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
    "$PWD/tvlink" "$@" 2>&1
}
out=$(cec status); check "tvlink status over CEC as root: the TV's answer" says '^on$'
check "... under a lock only root can open" test "$(stat -c %a "$t/cec.lock" 2>/dev/null ||
  stat -f %Lp "$t/cec.lock")" = 600
lock=$t/nowhere/lock
out=$(cec status); check "... root with no lock: unknown, nothing asked" says '^unknown$'
out=$(PATH=$t/user:$PATH cec status); check "... not root: asked without the lock, which it can't open" says '^on$'
out=$(PATH=$t/user:$PATH cec on)
check "... and tvlink on the same, not CEC busy" says 'cec0: TV already on'
# tvlink net: profiles in a folder here; nmcli and nm-online note their calls.
mkdir -p "$t/run/NetworkManager/system-connections" "$t/nbin"
for c in nmcli nm-online iw; do
  # shellcheck disable=SC2016 # the stubs' own $
  printf '#!/bin/sh\necho "%s $*" >>"%s/net.log"\n' "$c" "$t" >"$t/nbin/$c"
done
chmod 755 "$t"/nbin/*
printf 'WIFI1_SSID=Cafe\nWIFI1_PSK=a secret\n' >"$t/net.conf"
net() { PATH=$t/nbin:$PATH TVLINK_RUN=$t/run TVLINK_CONF=$t/net.conf "$PWD/tvlink" net 2>&1; }
out=$(net); check "net: a conf network loaded" says '^Wi-Fi 1: Cafe$'
check "... from a profile with the password" grep -qx 'psk=a\\ssecret' \
  "$t/run/NetworkManager/system-connections/tvlink-wifi1.nmconnection"
check "... never on a command line" no grep -q secret "$t/net.log"
check "... then waits for a connection, so network-online means one" grep -qx 'nm-online -q -t 15' "$t/net.log"
: >"$t/net.log"
out=$(net); check "... unchanged: left alone, no wait" no grep -qE 'load|nm-online' "$t/net.log"
get() { "$PWD/get.sh" "$@" 2>&1; }
out=$(get --force feature/x-1.2)
check "get.sh: a branch with a slash goes on" says "Download failed: $gh/feature/x-1.2.tar.gz"
check "... https all the way" grep -qx -- --proto-redir "$t/curl.args"
for r in 'a/../b' 'a//b' 'a/.b' 'a/' 'a/-b' 'a b'; do
  out=$(get --force "$r"); check "... $r refused" says 'Not a commit'
done
out=$(TL_FILE=$t/a.tar.gz get --force "$c1"); check "... a commit installs, with its commit" says "^installed $c1$"

echo "== Units and sudoers"
if command -v systemd-analyze >/dev/null && command -v visudo >/dev/null; then
  check "the sudoers file parses" visudo -cqf tvlink-console.sudoers
  # The units as installed, their programs here (cloudflared stood in): any warning fails, as a unit would on a Pi
  mkdir -p "$t/units/bin"
  cp tvlink tvlink-console tvlink-content tvlink-hotspot tvlink-power "$t/units/bin/"
  ln -s /bin/true "$t/units/bin/cloudflared"
  for u in *.service *.timer; do
    sed "s#/usr/local/bin/#$t/units/bin/#g; s#/usr/bin/cloudflared#$t/units/bin/cloudflared#g" "$u" >"$t/units/$u"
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
