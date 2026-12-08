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
# systemctl is-active says $TL_ACTIVE; systemd-run and curl note their arguments, and curl "downloads" $TL_FILE.
# shellcheck disable=SC2016 # the stubs' own $
printf '#!/bin/sh\n[ "$1" != is-active ] || echo "$TL_ACTIVE"\n' >"$t/bin/systemctl"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/run.args"\n' "$t" >"$t/bin/systemd-run"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/curl.args"\n[ -n "$TL_FILE" ] || exit 22
while [ $# -gt 1 ]; do [ "$1" != -o ] || exec cp "$TL_FILE" "$2"; shift; done\n' "$t" >"$t/bin/curl"
chmod 755 "$t"/bin/*
export PATH=$t/bin:$PATH TVLINK_CONF=$t/tvlink.conf TVLINK_BOOT=$t TVLINK_EDID=$t/edid TVLINK_LOCK=$t/lock TL_ACTIVE=''
export TL_FILE=''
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
(umask 077 && tl set IDLE_MIN=8 >/dev/null)
check "... modes whatever the caller's umask" test "$(stat -c %a "$TVLINK_CONF" 2>/dev/null ||
  stat -f %Lp "$TVLINK_CONF")" = 644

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
out=$(TL_FILE=$t/a.tar.gz tl update "$c1" "$(printf %064d 0)"); check "... a wrong checksum installs nothing" \
  says 'Checksum does not match'
check "... https all the way" grep -qx -- --proto-redir "$t/curl.args"
out=$(TL_FILE=$t/a.tar.gz tl update "$c2" "$sum"); check "... another commit's archive refused" says 'not dddd'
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
fi
# The console's calls (sudo from tvlink-console): in a unit named for the call, stopped if the console gives up (sudo
# passes its TERM on), not left running as root
mkdir "$t/cbin"
# shellcheck disable=SC2016 # the stubs' own $
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/crun.args"\nexec sleep 3\n' "$t" >"$t/cbin/systemd-run"
# shellcheck disable=SC2016
printf '#!/bin/sh\nprintf "%%s\\n" "$@" >"%s/stop.args"\n' "$t" >"$t/cbin/systemctl"
chmod 755 "$t"/cbin/*
SUDO_USER=tvlink-console PATH=$t/cbin:$PATH "$PWD/tvlink" status >/dev/null 2>&1 &
pid=$!
sleep 1
kill -TERM "$pid"
wait "$pid"
rc=$?
check "console calls: in a unit of their own" grep -qx "tvlink-console-$pid" "$t/crun.args"
check "... with the command" test "$(tail -1 "$t/crun.args")" = status
check "... stopped when the console gives up" \
  test "$rc $(tr '\n' ' ' <"$t/stop.args")" = "143 stop tvlink-console-$pid "
get() { "$PWD/get.sh" "$@" 2>&1; }
out=$(get --force feature/x-1.2)
check "get.sh: a branch with a slash goes on" says "Download failed: $gh/feature/x-1.2.tar.gz"
check "... https all the way" grep -qx -- --proto-redir "$t/curl.args"
for r in 'a/../b' 'a//b' 'a/.b' 'a/' 'a/-b' 'a b'; do
  out=$(get --force "$r"); check "... $r refused" says 'Not a commit'
done
out=$(TL_FILE=$t/a.tar.gz get --force "$c1"); check "... a commit installs, with its commit" says "^installed $c1$"

if ((fails)); then echo "$fails failed"; exit 1; fi
echo "All passed"
