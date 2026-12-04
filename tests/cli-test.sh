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
printf '#!/bin/sh\nexit 0\n' >"$t/bin/systemctl"
cp "$t/bin/systemctl" "$t/bin/sync"
command -v flock >/dev/null || cp "$t/bin/systemctl" "$t/bin/flock" # macOS: no lock, so no race check below
chmod 755 "$t"/bin/*
export PATH=$t/bin:$PATH TVLINK_CONF=$t/tvlink.conf TVLINK_BOOT=$t TVLINK_EDID=$t/edid
tl() { "$PWD/tvlink" "$@" 2>&1; }
setting() { grep -qxF "$1" <<<"$(tl show)"; }

echo "== Settings"
printf ' IDLE_MIN = 3\r\nIDLE_MIN=4\nSOURCE=Folder\nFIT=stretch\nWIFI2_SSID=a\tb\001c # note\n' >"$TVLINK_CONF"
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
out=$(tl keys --json)
# shellcheck disable=SC2016 # Python's own text
json() { python3 -I -c 'import json, sys; d = json.loads(sys.argv[1]); exec(sys.argv[2])' "$out" "$1"; }
check "parses" json 'assert d["version"] and d["keys"]'
check "lists every key tvlink show does" json "assert [k['key'] for k in d['keys']] == '$(tl show |
  sed -n 's/=.*//p' | grep -vxE 'VERSION|UPDATE_DAY' | paste -sd' ' -)'.split()"
check "a quote, backslash and dollar as given" json "assert {k['key']: k['value'] for k in d['keys']}['WIFI1_SSID'] \
== 'a #b\"c\\\\d\$x '"
check "a tab kept, a control character dropped" json \
  "assert {k['key']: k['value'] for k in d['keys']}['WIFI2_SSID'] == 'a\\tbc'"

if [ ! -e "$t/bin/flock" ]; then
  echo "== Lock"
  for i in 1 2 3; do tl set SLIDE_SECONDS=$((i + 20)) >/dev/null & tl set TV_ON=0$i:00 >/dev/null & wait; done
  check "two sets at once both saved" setting SLIDE_SECONDS=23
  check "... the other too" setting TV_ON=03:00
fi

if ((fails)); then echo "$fails failed"; exit 1; fi
echo "All passed"
