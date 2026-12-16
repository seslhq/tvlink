#!/bin/bash
# tvlink's checks in the tests/vm.sh VM, as root: reinstall from this checkout, bring up the stand-ins (TV, Wi-Fi,
# board), then drive the real services. One line per check; exits 1 if any fail.
# Usage: tests/vm-test.sh [section...], eg kiosk wifi (each a t_<section> below, each setting up what it needs)
# SPDX-License-Identifier: Apache-2.0
# Copyright 2026 cpwillis (https://github.com/seslhq/tvlink)
# shellcheck disable=SC2317,SC2329 # section helpers run through check and within (0.10 and 0.11 codes)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# The values the checks share
PASSWORD=password # the console's for logins: set as root (weak_password), as the claim page refuses it
CLAIM_PASSWORD=vm-claim-pass-phrase # one the claim page takes: NIST's 15 characters at least, nothing common
CONF=/boot/firmware/tvlink.conf CONFIG_TXT=/boot/firmware/config.txt CMDLINE=/boot/firmware/cmdline.txt
STATUS=/run/tvlink/status.js SCREEN=/run/tvlink/screen.jpg LAST=/var/lib/tvlink/last.jpg # the splash's, screenshots
UPGRADES=/etc/systemd/system/apt-daily-upgrade.timer.d/tvlink.conf # UPDATE_DAY's timer
UNITS=/var/lib/private/tvlink-fleet/units.json # the fleet's
TEST_BOARD=http://127.0.0.1:8080/ TVSIDE=/dev/tvside # the stand-ins: the board's server, the TV's CEC node
failed=() logs=() # logs: journalctl matches for the section's units, shown on a FAIL
check() { # name command...
  local name=$1
  shift
  if "$@"; then echo "ok    $name" && return; fi
  echo "FAIL  $name"
  echo "      ran: $*"
  [[ " $* " != *" says "* ]] || tail -5 <<<"${out:-}" | sed 's/^/      out: /'
  [ ${#logs[@]} = 0 ] || journalctl -q -n 10 --no-pager "${logs[@]}" | sed 's/^/      log: /'
  failed+=("$name")
}
within() { # seconds command...: retry until it passes
  local n=$1
  shift
  until "$@"; do ((n-- > 0)) || return 1; sleep 1; done
}
says() { grep -q "$1" <<<"$out"; }
no() { ! "$@"; }
quiet() { "$@" >/dev/null 2>&1; }
hush() { "$@" >/dev/null; } # errors still shown
http_code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
tv_is() { [ "$(tvlink status)" = "$1" ]; }
on_wifi() { nmcli -t -f DEVICE,STATE,CONNECTION device | grep -qx "wlan0:connected:$1"; }
logged() { journalctl -q -t tvlink --since "$since" | grep "$1" >/dev/null; } # kiosk lines come from its login session
power_said() { journalctl -q -u tvlink-power --since "$since" | grep -q "$1"; }
hm() { date -d "$1" +%H:%M; } # eg hm '+1 hour'
cmdlines() { # file: every distinct command line on the system, one a line, until killed (a fast loop over /proc)
  exec python3 -c 'import glob, sys, time
seen = set()
with open(sys.argv[1], "wb", buffering=0) as out:
    while True:
        for p in glob.glob("/proc/[0-9]*/cmdline"):
            try:
                with open(p, "rb") as f:
                    c = f.read().replace(b"\0", b" ").strip()
            except OSError:
                continue
            if c and c not in seen:
                seen.add(c)
                out.write(c + b"\n")
        time.sleep(0.002)' "$1"
}

# vivid's HDMI input is the TV and its HDMI output the Pi, cabled together; cec-follower answers as the TV. The TV
# side's node moves out of /dev/cec*, so tvlink only sees the Pi's.
tv_up() { # the TV stand-in; cap is vivid's capture node
  local d
  if [ ! -e "$TVSIDE" ]; then
    modprobe vivid n_devs=1 node_types=0x101 num_inputs=1 input_types=3 num_outputs=1 output_types=1
    mv "$(cec-ctl -D vivid -a vivid-000-vid-cap0 -A)" "$TVSIDE"
  fi
  for d in /sys/class/video4linux/video*; do [ "$(cat "$d/name")" = vivid-000-vid-cap ] && cap=/dev/${d##*/}; done
  v4l2-ctl -d "$cap" --set-ctrl=hdmi_000_0_is_connected_to=2
  [ -e /run/tv-edid.hex ] || v4l2-ctl -d "$cap" --get-edid pad=0,file=/run/tv-edid.hex
  pgrep -x cec-follower >/dev/null || tv --show-state
}
tv() { # cec-follower options for the TV, or "unplugged" (nothing on the bus answers)
  pkill -x cec-follower && sleep 0.5
  cec-ctl -d "$TVSIDE" --clear >/dev/null
  [ "$1" = unplugged ] && return
  cec-ctl -d "$TVSIDE" --tv >/dev/null
  cec-follower -d "$TVSIDE" "$@" >>/run/tv.log 2>&1 &
  sleep 1
}
# Three hwsim radios: wlan0 is the Pi's; wlan1 and wlan2 move to their own namespace as the site's access points.
wifi_up() { # the site's access points
  if ! ip netns list | grep -qw ap; then
    modprobe mac80211_hwsim radios=3
    ip netns add ap
    for i in 1 2; do iw phy "$(cat /sys/class/net/wlan$i/phy80211/name)" set netns name ap; done
    printf 'interface=wlan1\ndriver=nl80211\nssid=tvlink-open\nhw_mode=g\nchannel=1\n' >/run/ap1.conf
    printf 'interface=wlan2\ndriver=nl80211\nssid=tvlink-hidden\nhw_mode=g\nchannel=6\nignore_broadcast_ssid=1
wpa=2\nwpa_key_mgmt=WPA-PSK\nrsn_pairwise=CCMP\nwpa_passphrase=correct-horse-2\n' >/run/ap2.conf
    ip netns exec ap ip addr add 192.0.2.1/24 dev wlan1
    ip netns exec ap ip addr add 198.51.100.1/24 dev wlan2
    ip netns exec ap hostapd -B -P /run/ap1.pid /run/ap1.conf >/dev/null
    ip netns exec ap hostapd -B -P /run/ap2.pid /run/ap2.conf >/dev/null
    ip netns exec ap dnsmasq --conf-file=/dev/null --pid-file=/run/ap-dnsmasq.pid --bind-interfaces \
      --interface=wlan1 --interface=wlan2 --dhcp-range=192.0.2.50,192.0.2.99 --dhcp-range=198.51.100.50,198.51.100.99
  fi
}
# The board's own script (or a third party's on it) tries to reach the badge and identify: tvlink's global, and the
# shadow roots they make. It reports what it sees, when that changes, as a request to the board's server.
board_up() { # the test board on 127.0.0.1:8080, and BOARD_URL at it
  mkdir -p /run/board
  cat >/run/board/index.html <<'EOF'
<!doctype html><title>Board</title><body style="background:#123;color:#fff;font:80px sans-serif">BOARD<script>
const roots = [], attach = Element.prototype.attachShadow;
Element.prototype.attachShadow = function (o) { const r = attach.call(this, o); roots.push(r); return r; };
let said = "";
setInterval(() => {
  const seen = `fn=${typeof window.__tvlinkOverlay}&badge=${+!!document.querySelector("tvlink-overlay")}` +
    `&identify=${+!!document.querySelector("tvlink-identify")}&roots=${roots.length}` +
    `&cursor=${getComputedStyle(document.body).cursor}&shift=${document.documentElement.style.translate ? 1 : 0}`;
  if (seen !== said) fetch("/probe?" + (said = seen)).catch(() => {});
}, 1000);
</script>
EOF
  systemctl -q is-active tvlink-test-board ||
    systemd-run -q --unit tvlink-test-board python3 -m http.server 8080 --bind 127.0.0.1 --directory /run/board
  grep -qx "BOARD_URL=$TEST_BOARD" <(tvlink show) || tvlink set "BOARD_URL=$TEST_BOARD" >/dev/null
}
c=/run/tvlink-test-console
mkdir -p "$c"
web() { # [curl options...] path: the HTTP code; body in $c/body, cookies in $c/jar
  curl -s -o "$c/body" -w '%{http_code}' -b "$c/jar" -c "$c/jar" "${@:1:$#-1}" "http://127.0.0.1${!#}"
}
csrf() { sed -n 's/.*name="csrf" value="\([^"]*\)".*/\1/p' "$c/body" | head -n 1; }
settled() { within "$1" no pgrep -f 'tvlink set' >/dev/null; } # seconds: a change answered early is done
field() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$c/body" "$1"; }
# The test's special case: the console password set as root, as anyone with root on a unit could, to one the claim
# page refuses (the customer standard: NIST SP 800-63B-4), so the checks log in with the plain word
weak_password() {
  python3 -B -c 'import importlib.machinery as m, importlib.util as u, sys
loader = m.SourceFileLoader("console", "/usr/local/bin/tvlink-console")
c = u.module_from_spec(u.spec_from_loader("console", loader))
loader.exec_module(c)
print(c.hash_password(sys.argv[1], 1000))' "$PASSWORD" >"$c/password" &&
    install -o tvlink-console -g tvlink-console -m 600 "$c/password" /var/lib/tvlink-console/password
}
login() { # a console session, claiming it first on a new unit; t is its CSRF token
  if [ ! -e /var/lib/tvlink-console/password ]; then
    web /claim >/dev/null
    web -d "csrf=$(csrf)" -d "code=$(tvlink console claim | sed -n 's/.*Code: //p')" \
      -d password="$CLAIM_PASSWORD" -d repeat="$CLAIM_PASSWORD" /claim >/dev/null
    weak_password
  fi
  command rm -f "$c/jar"
  web /login >/dev/null && web -d "csrf=$(csrf)" -d password="$PASSWORD" /login >/dev/null
  web / >/dev/null && t=$(csrf)
}
session() { [ -n "${t:-}" ] || login; } # once a run: the console's own checks log in, and get.sh's again
# Well formed (account, tunnel and secret), but no such tunnel: cloudflared reaches Cloudflare and is refused.
fake=$(printf '{"a":"%032d","t":"00000000-0000-4000-8000-000000000000","s":"%s"}' 0 "$(head -c 32 /dev/zero |
  base64)" | base64 -w0)
arg() { tr ' ' '\n' <"$CMDLINE" | grep -cx "$1"; } # times a kernel argument is there
png() { # RRGGBB: a small PNG of that colour, on stdout
  python3 -c 'import struct, sys, zlib
w, h, rgb = 64, 36, bytes.fromhex(sys.argv[1])
chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
raw = b"".join(b"\0" + rgb * w for _ in range(h))
sys.stdout.buffer.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
                       + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))' "$1"
}
# A JPEG's colour at x y (negative: from the right or bottom), as RRGGBB; with a colour, whether the box from there to
# the corner is all near it. near: two colours within JPEG's error. shows: a new screenshot has the colour mid-screen.
img() {
  python3 -c 'import sys
from PIL import Image
im, x, y = Image.open(sys.argv[1]).convert("RGB"), int(sys.argv[2]), int(sys.argv[3])
box = im.crop((x % im.width, y % im.height, im.width, im.height)).getdata()
if len(sys.argv) == 4:
    print("%02x%02x%02x" % box[0])
else:
    sys.exit(max(abs(a - b) for p in box for a, b in zip(p, bytes.fromhex(sys.argv[4]))) > 24)' "$@"
}
near() { python3 -c 'import sys; a, b = (bytes.fromhex(x) for x in sys.argv[1:]); sys.exit(max(abs(i - j) for i, j in
  zip(a, b)) > 24)' "$1" "$2"; }
shows() { tvlink screenshot >/dev/null 2>&1 && near "$(img "$SCREEN" 960 540)" "$1"; }
from() { grep -q "\"source\":\"$1\"" "$STATUS"; }
pids() { echo "$(pgrep -u kiosk -o -x cage) $(pgrep -u kiosk -o -x chromium)"; }
board=112233 # the test board's background
d=/run/tvlink-test-content
content_up() { # the https content server on 127.0.0.1:8443, its CA in $d, trusted by tvlink-content
  mkdir -p "$d/src" && command rm -f "$d"/src/*
  [ -e "$d/ca.pem" ] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 30 \
    -subj /CN=127.0.0.1 -addext subjectAltName=IP:127.0.0.1 -keyout "$d/key.pem" -out "$d/ca.pem" 2>/dev/null
  systemctl -q is-active tvlink-test-content-server || systemd-run -q --unit tvlink-test-content-server python3 -c '
import http.server, ssl, sys
s = http.server.ThreadingHTTPServer(("127.0.0.1", 8443),
    lambda *a: http.server.SimpleHTTPRequestHandler(*a, directory=sys.argv[1] + "/src"))
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
c.load_cert_chain(sys.argv[1] + "/ca.pem", sys.argv[1] + "/key.pem")
s.socket = c.wrap_socket(s.socket, server_side=True)
s.serve_forever()' "$d"
  # Python checks certificates against SSL_CERT_FILE when it is set: the test's CA, for this service only
  mkdir -p /etc/systemd/system/tvlink-content.service.d
  printf '[Service]\nEnvironment=SSL_CERT_FILE=%s/ca.pem\n' "$d" >/etc/systemd/system/tvlink-content.service.d/vm.conf
  systemctl daemon-reload
}

all="cec motion override ir wifi kiosk console tunnel fleet signal hdmi content get ro hotspot reset" # in order
for s in "$@"; do [[ " $all " == *" $s "* ]] || { echo "No section $s. Sections: $all" >&2; exit 2; }; done
echo "== Install"
command rm -f /etc/systemd/system/tvlink.service.d/test-uptime.conf # left by an earlier run
./install.sh >/var/log/tvlink-test-install.log 2>&1 || { tail -20 /var/log/tvlink-test-install.log; exit 1; }
# Updates on the timer alone: no hold list in apt's settings, no tvlink stage in its units (or left by an earlier build)
check "journal on the card, for the boot before" test -d "/var/log/journal/$(cat /etc/machine-id)"
check "apt: the bootloader the only package held back" test "$(grep Blacklist /etc/apt/apt.conf.d/52tvlink)" = \
  'Unattended-Upgrade::Package-Blacklist { "rpi-eeprom$"; };'
check "... apt's units without tvlink stage" \
  no grep -q stage /etc/systemd/system/apt-daily{,-upgrade}.service.d/tvlink.conf
check "... nothing left of an earlier build's hold list" no test -e /etc/apt/apt.conf.d/53tvlink-stage -o \
  -e /etc/apt/apt.conf.d/53tvlink-stage.tmp -o \
  -e /var/lib/tvlink/apt-seen -o -e /run/tvlink-apt.lock
python3 -c 'import PIL' 2>/dev/null || # reads the screenshots
  DEBIAN_FRONTEND=noninteractive apt-get install -y -q python3-pil >/dev/null 2>&1
# Settings the checks change, as an earlier run that stopped midway may have left them
modprobe -r g_mass_storage 2>/dev/null
networkctl reconfigure eth0 >/dev/null 2>&1 # Ethernet's route, if the Wi-Fi or hotspot checks stopped with it gone
tvlink set POWER_METHOD=cec POWER_MODE=schedule IR_CODES=learned HDMI_FORCE_HOTPLUG=0 SOURCE=auto USB_CONTENT=0 \
  CONTENT_URL= LAST_GOOD=0 BROWSER_RESTART= BOARD_URL= HOTSPOT=0 HOTSPOT_MIN=5 UPDATE_DAY= >/dev/null
for u in tvlink tvlink-power tvlink-net tvlink-console; do
  check "$u running" within 10 systemctl -q is-active "$u"
done

t_cec() {
echo "== TV over HDMI-CEC"
logs=(-u tvlink-power)
tv_up
systemctl stop tvlink-power # it would wake the TV mid-check
tv --show-state
check "status: on" within 10 tv_is on
out=$(tvlink off); check "off: standby sent" says 'standby sent'
check "status: standby" within 15 tv_is standby
out=$(tvlink on); check "on: TV woken" says 'TV woken'
check "status: on again" within 15 tv_is on
tv unplugged
check "TV unplugged: status unknown" tv_is unknown
out=$(tvlink on); check "TV unplugged: on says no answer" says 'no answer'
out=$(tvlink off); check "TV unplugged: off says no answer" says 'no answer'
tv --show-state --standby
v4l2-ctl -d "$cap" --clear-edid pad=0 # a TV that drops hotplug in standby
out=$(tvlink on); check "hotplug low: on still wakes the TV" says 'TV woken'
v4l2-ctl -d "$cap" --set-edid pad=0,file=/run/tv-edid.hex
check "hotplug back: status on" within 15 tv_is on
}

t_motion() {
echo "== Motion sensor (manual+motion, mock GPIO17)"
logs=(-u tvlink-power)
tv_up
tvlink off >/dev/null
tvlink set POWER_MODE=manual+motion IDLE_MIN=1 >/dev/null
sleep 62
check "a quiet minute: TV left in standby" tv_is standby
echo 1 >/run/pir17
check "motion after the quiet minute wakes the TV" within 15 tv_is on
echo 0 >/run/pir17
tvlink set POWER_MODE=schedule IDLE_MIN=15 >/dev/null
}

t_override() {
echo "== Overrides (schedule, CEC)"
logs=(-u tvlink-power)
tv_up
tvlink override clear >/dev/null # left by an earlier run
tvlink set TV_ON="$(hm '+1 hour')" TV_OFF="$(hm '-1 hour')" >/dev/null # off-hours now
check "off-hours: standby" within 20 tv_is standby
out=$(tvlink override on 1m); check "override on for 1 min: says until when" says '^Override: TV on until '
check "... wakes the TV in off-hours" within 15 tv_is on
check "... tvlink override shows it" grep -q '^on until ' <(tvlink override)
check "... stored root only" test "$(stat -c '%U %a' /var/lib/tvlink/override)" = "root 600"
since=$(date '+%F %T')
systemctl restart tvlink-power
check "... survives a tvlink-power restart" within 10 power_said 'Override: TV on until'
check "... the TV still on" tv_is on
check "... expires back to standby" within 90 power_said 'Override over: back to POWER_MODE=schedule'
check "... standby" within 15 tv_is standby
check "... and tvlink override says none" test "$(tvlink override)" = none
tvlink override on 30m >/dev/null
check "override on again" within 15 tv_is on
out=$(tvlink override clear); check "clear" says 'Override cleared'
check "... back to standby" within 15 tv_is standby
tvlink set TV_ON="$(hm '-1 hour')" TV_OFF="$(hm '+1 hour')" >/dev/null # on-hours now
check "on-hours: on" within 20 tv_is on
tvlink override off until "$(hm '+30 min')" >/dev/null
check "override off until a time in on-hours: standby" within 15 tv_is standby
tvlink override clear >/dev/null
check "... cleared: on again" within 15 tv_is on
tvlink set POWER_MODE=schedule TV_ON=06:00 TV_OFF=22:00 >/dev/null
}

t_ir() {
echo "== TV power by infrared (rc-loopback for the IR LED, the receiver and the TV)"
logs=(-u tvlink-power)
# What is sent on rc-loopback's /dev/lirc0 comes back on it, and the kernel decodes it to scancodes on its input
# device: heard lists those, so a check sees what reached the TV, as a TV would decode it.
modprobe rc-loopback
for r in /sys/class/rc/rc*; do grep -qx DRV_NAME=rc-loopback "$r/uevent" && lirc=$r; done
echo "+nec +sony" >"$lirc/protocols"
scan='import glob, os, select, struct, sys, time
fd = os.open("/dev/input/" + glob.glob(sys.argv[1] + "/input*/event*")[0].rsplit("/")[-1], os.O_RDONLY | os.O_NONBLOCK)
end, seen = time.time() + 6, []
while time.time() < end:
    if select.select([fd], [], [], 0.2)[0]:
        data = os.read(fd, 24 * 64)
        for i in range(0, len(data), 24):
            kind, code, value = struct.unpack("llHHi", data[i:i + 24])[2:]
            if (kind, code) == (4, 4) and hex(value & 0xffffffff) not in seen:  # EV_MSC, MSC_SCAN
                seen.append(hex(value & 0xffffffff))
print(" ".join(seen))'
heard() { # command...: the scancodes decoded while it runs, and up to 6 s from its start
  python3 -c "$scan" "$lirc" >/run/ir-heard &
  sleep 0.5
  "$@" >/dev/null 2>&1
  wait $!
  cat /run/ir-heard
}
# manual: a restart that is not after a power cut sends nothing, so only the checks send
tvlink set POWER_MODE=manual POWER_METHOD=ir IR_CODES=samsung >/dev/null
check "IR transmitter overlay in config.txt" grep -qx 'dtoverlay=gpio-ir-tx,gpio_pin=18' "$CONFIG_TXT"
check "... and the receiver's, mapping no keys" \
  grep -qx 'dtoverlay=gpio-ir,gpio_pin=23,rc-map-name=rc-empty' "$CONFIG_TXT"
check "IR: status unknown" tv_is unknown
for b in "samsung 0x70799 0x70798" "lg 0x4c4 0x4c5" "sony 0x1002e 0x1002f" "toshiba 0x407e 0x407f"; do
  read -r brand on off <<<"$b"
  tvlink set IR_CODES="$brand" >/dev/null
  check "IR $brand: on" test "$(heard tvlink on)" = "$on"
  check "IR $brand: off" test "$(heard tvlink off)" = "$off"
done
rm -rf /var/lib/tvlink/ir # learned codes from an earlier run
# The remote's keys, as the TV decodes them: Samsung's necx 0x0707 and the IRDB function, Sony's Back 15 bits
for b in "samsung volume-up 0x70707" "samsung ok 0x70768" "samsung home 0x70779" "lg back 0x428" "lg ok 0x444" \
  "sony volume-down 0x10013" "sony back 0x970023" "toshiba mute 0x4010"; do
  read -r brand key code <<<"$b"
  tvlink set IR_CODES="$brand" >/dev/null
  sleep 2 # the set restarts tvlink-power, which may send power on: not heard as the key
  check "IR $brand: key $key" test "$(heard tvlink key "$key")" = "$code"
done
out=$(tvlink key up 2>&1); check "IR toshiba: a key it has no code for, learn it" says 'No built-in up code for toshiba'
out=$(tvlink key sideways 2>&1); check "tvlink key: only the remote's keys" says '^Usage: sudo tvlink key KEY'
out=$(tvlink set IR_CODES=panasonic 2>&1); check "IR: a brand without built-in codes refused" says 'IR_CODES is'
learn() { # on|off|KEY scancode: learn from a stand-in remote sending the scancode
  tvlink ir learn "$1" >/run/ir-learn 2>&1 &
  sleep 1.5
  ir-ctl -d /dev/lirc0 -S "nec:$2"
  wait $!
}
learn on 0x1234; check "IR learn on" grep -q '^Learned power on' /run/ir-learn
learn off 0x1235; check "IR learn off" grep -q '^Learned power off' /run/ir-learn
check "... kept root only" test "$(stat -c '%U %a' /var/lib/tvlink/ir)" = "root 700"
learn up 0x1236; check "IR learn a key" grep -q '^Learned up: .*sent where IR Codes has no up of its own' /run/ir-learn
check "... sent where the brand has no code (toshiba: no Up)" test "$(heard tvlink key up)" = 0x1236
tvlink set IR_CODES=learned >/dev/null
check "IR learned: on" test "$(heard tvlink ir test on)" = 0x1234
check "IR learned: off" test "$(heard tvlink ir test off)" = 0x1235
check "tvlink-power with IR: always sends on at start" test "$(heard tvlink set POWER_MODE=always)" = 0x1234
tvlink set POWER_METHOD=cec POWER_MODE=schedule >/dev/null
check "back to CEC: the IR overlays go" quiet test "$(grep -c gpio-ir "$CONFIG_TXT")" = 0
}

t_wifi() {
echo "== Wi-Fi"
logs=(-u tvlink-net -u NetworkManager)
wifi_up
tvlink set WIFI_COUNTRY=AU WIFI1_SSID=tvlink-open WIFI1_PSK= WIFI2_SSID=tvlink-hidden WIFI2_PSK=correct-horse-2 \
  >/dev/null
check "joins WIFI1 (open)" within 60 on_wifi tvlink-wifi1
check "country AU" grep -q 'country AU' <(iw reg get)
# The console's Network page, as its own user: what it is on, and a profile not tvlink's (Imager's) as tried last
cw() { runuser -u tvlink-console -- python3 -c 'import json, runpy, sys
print(json.dumps(runpy.run_path(sys.argv[1])["wifi"]()))' /usr/local/bin/tvlink-console; }
nmcli connection add save no type wifi con-name preconfigured ifname wlan0 ssid tvlink:imager >/dev/null # not in range
nmcli connection add save no type wifi con-name preconfigured ifname wlan0 ssid tvlink-off autoconnect no \
  >/dev/null 2>&1 # the same name: told apart by UUID
check "the console sees the network it is on" grep -qF '{"ssid": "tvlink-open", "signal": ' <(cw)
check "... marked as joined" grep -qE '"tvlink-open", [^}]*"active": true' <(cw)
check "... and Imager's network, by name, not one never joined by itself" grep -qF '"saved": ["tvlink:imager"]' <(cw)
# eth0 is systemd-networkd's here, not NetworkManager's as on a Pi: the self-test covers the wired line
check "... and the connection now" grep -qF '"connected": ["Wi-Fi tvlink-open (wlan0)"]' <(cw)
nmcli connection delete preconfigured preconfigured >/dev/null
uuid=$(nmcli -g connection.uuid connection show tvlink-wifi1)
systemctl restart tvlink-net
check "a rerun leaves the open network up" test "$(nmcli -g connection.uuid connection show tvlink-wifi1)" = "$uuid"
check "power save off" grep -q off <(iw dev wlan0 get power_save)
nic=$(ip -4 route show default | awk '$5 !~ /^wl/ {print $5; exit}')
ip route del default dev "$nic" # Ethernet out (not carrier off: the route stays)
check "Ethernet out: badge network is Wi-Fi" test "$(python3 -c 'import runpy, sys
print(runpy.run_path(sys.argv[1])["network"]())' bin/tvlink-agent)" = Wi-Fi
networkctl reconfigure "$nic"
kill "$(cat /run/ap1.pid)"
check "WIFI1 gone: falls back to WIFI2 (hidden, WPA)" within 90 on_wifi tvlink-wifi2
ip netns exec ap hostapd -B -P /run/ap1.pid /run/ap1.conf >/dev/null
nmcli -w 60 connection up tvlink-wifi1 >/dev/null # back as it was, for a rerun
}

t_kiosk() {
echo "== Kiosk"
logs=(-t tvlink)
since=$(date '+%F %T')
board_up
check "splash hands over to the board" within 60 logged 'Splash: ready'
check "badge shows live" within 60 logged 'Badge: live'
check "... and told to the console and fleet" within 30 grep -q '"level": "live"' /run/tvlink/badge.json
probe() { journalctl -q -u tvlink-test-board --since "$since" | grep -qF "GET /probe?$1"; }
check "... on the page, out of its scripts' reach" within 30 probe 'fn=undefined&badge=1&identify=0&roots=0&'
live='fn=undefined&badge=1&identify=0&roots=0&cursor=none' # the badge live, no cursor; then &shift=
check "... and no mouse cursor on it, the page shifted" within 5 probe "$live&shift=1 "
tvlink identify >/dev/null
check "identify: on the page, out of its scripts' reach" within 15 probe 'fn=undefined&badge=1&identify=1&roots=0&'
tvlink reload >/dev/null # identify off again
out=$(tvlink screenshot); check "screenshot" says Saved
cage=$(pgrep -u kiosk -o -x cage)
check "kiosk runs with only the render group" grep -qE '^Groups:\s+[0-9]+ [0-9]+ ?$' "/proc/$cage/status"
check "kiosk can't power off the Pi (polkit)" quiet test "$(pkcheck --action-id org.freedesktop.login1.power-off \
  --process "$cage" >/dev/null 2>&1; echo $?)" != 0
check "kiosk can't plant a user unit in its home" quiet test "$(runuser -u kiosk -- \
  mkdir -p /home/kiosk/.config/systemd/user >/dev/null 2>&1; echo $?)" != 0
check "the session wrote nothing to the kiosk's home" test -z "$(ls -A /home/kiosk)"
check "/run/tvlink stays under 40 MB" test "$(du -sm /run/tvlink | cut -f1)" -lt 40
since=$(date '+%F %T')
tvlink set SCREEN_SHIFT=0 >/dev/null # restarts the kiosk
check "SCREEN_SHIFT=0: the page stays put" within 60 probe "$live&shift=0 "
since=$(date '+%F %T')
tvlink set SCREEN_SHIFT=1 >/dev/null
check "... back to 1: shifted again" within 60 probe "$live&shift=1 "
# A page that scrolls stays put: a shifted root would scroll its fixed parts (and the badge) away with it
cat >/run/board/tall.html <<'EOF'
<!doctype html><title>Tall</title><body style="margin:0;height:5000px;background:#123"><script>
setInterval(() => fetch("/probe-tall?" + (document.documentElement.style.translate ? 1 : 0)).catch(() => {}), 3000);
</script>
EOF
since=$(date '+%F %T')
out=$(tvlink set "BOARD_URL=${TEST_BOARD}tall.html")
tall() { journalctl -q -u tvlink-test-board --since "$since" | grep -qF "GET /probe-tall?$1 "; }
check "a page that scrolls: not shifted" within 60 tall 0
check "... ever" no tall 1
out=$(tvlink set "BOARD_URL=$TEST_BOARD"); command rm -f /run/board/tall.html
}

t_console() {
echo "== Unit console"
logs=(-u tvlink-console)
board_up
rm -f "$c"/*
splash_claim() { grep -q "\"claim\":\"$1\"" "$STATUS"; }
tvlink console reset >/dev/null # back to claim mode, as on a new unit
code=$(tvlink console claim | sed -n 's/.*Code: //p')
check "claim code from tvlink console claim" grep -qE '^[A-Z0-9]{3}-[A-Z0-9]{3}$' <<<"$code"
out=$(run-parts --lsbsysinit /etc/update-motd.d)
check "an SSH login says where the console is" says "Console: http://$(hostname).local/"
check "... and that it is not claimed yet" says 'Not claimed yet'
check "claim code on the splash" within 70 splash_claim "$code"
check "... the code's file: the kiosk's group only" test "$(stat -c '%U %G %a' /run/tvlink-console/claim)" = \
  "tvlink-console kiosk 640"
check "... status.js too, in a folder others can't open" test "$(stat -c '%U %G %a' "$STATUS" \
  /run/tvlink | paste -sd' ' -)" = "kiosk kiosk 640 kiosk kiosk 750"
check "... and the link, for the splash footer" grep -q '"link":"Wired"' "$STATUS"
check "claim mode: pages lead to the claim page" test "$(web /settings)" = 303
web /claim >/dev/null
check "claim refuses a wrong code" test "$(web -d "csrf=$(csrf)" -d code=ZZZ-ZZ -d password="$CLAIM_PASSWORD" \
  -d repeat="$CLAIM_PASSWORD" /claim)" = 400
check "... and a short password: NIST's 15 characters at least" test "$(web -d "csrf=$(csrf)" -d "code=$code" \
  -d password="$PASSWORD" -d repeat="$PASSWORD" /claim)/$(grep -c 'Use at least 15 characters' "$c/body")" = 400/1
check "... and a common one" test "$(web -d "csrf=$(csrf)" -d "code=$code" -d password=password1234567 \
  -d repeat=password1234567 /claim)/$(grep -c 'Too easy to guess' "$c/body")" = 400/1
check "claiming sets a password" test "$(web -d "csrf=$(csrf)" -d "code=$code" -d password="$CLAIM_PASSWORD" \
  -d repeat="$CLAIM_PASSWORD" /claim)" = 303
check "password stored as a PBKDF2 hash" grep -q '^pbkdf2_sha256[$]600000[$]' /var/lib/tvlink-console/password
weak_password
check "claimed: no claim code to print" quiet test "$(tvlink console claim >/dev/null 2>&1; echo $?)" = 1
rm -f "$c/jar"
web /login >/dev/null
check "login refuses a wrong password" test "$(web -d "csrf=$(csrf)" -d password=wrong-password /login)" = 401
check "login works" test "$(web -d "csrf=$(csrf)" -d password="$PASSWORD" /login)" = 303
check "logged in: Status page" test "$(web /)" = 200
check "... shows the power method" grep -q '<dd>[A-Za-z]* (HDMI-CEC)</dd>' "$c/body"
t=$(csrf)
web /changelog >/dev/null
check "Changelog page, from the installed copy" grep -q '<ul class="changes">' "$c/body"
check "a form without its CSRF token is refused" test "$(web -d action=identify /actions)" = 403
check "API with a session but no CSRF header is refused" test "$(web -d '{"action":"identify"}' /api/action)" = 403
check "API with neither session nor token is refused" \
  test "$(http_code http://127.0.0.1/api/status)" = 401
check "the console user can't run other commands as root" \
  quiet test "$(runuser -u tvlink-console -- sudo -n /usr/local/bin/tvlink show >/dev/null 2>&1; echo $?)" != 0
check "... nor tvlink set with settings as arguments (stdin only)" quiet test "$(runuser -u tvlink-console -- \
  sudo -n /usr/local/bin/tvlink set OVERLAY_CORNER=top-left >/dev/null 2>&1; echo $?)" != 0
web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-test >/dev/null # left by an earlier run
check "a new token with a session needs the password again" \
  test "$(web -H "X-CSRF-Token: $t" -d '{"name": "vm-test"}' /api/tokens)" = 403
web -H "X-CSRF-Token: $t" -d "{\"name\": \"vm-test\", \"password\": \"$PASSWORD\"}" /api/tokens >/dev/null
token=$(field token)
bearer() { curl -s -o "$c/body" -w '%{http_code}' -H "Authorization: Bearer $token" "$@"; }
check "API token stored hashed only" quiet test -n "$token" -a \
  "$(grep -c "$token" /var/lib/tvlink-console/tokens.json)" = 0
tvlink screenshot >/dev/null # the last one, for the API below: a kiosk restart above clears /run/tvlink
since=$(date '+%F %T')
check "API token: reload" test "$(bearer -d '{"action": "reload"}' http://127.0.0.1/api/action)" = 200
check "... the page reloads" within 10 logged 'Request: reload'
check "API token: last screenshot" test "$(bearer http://127.0.0.1/api/screenshot)" = 200
check "API token revoked" test "$(web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-test)" = 200
check "... and refused after" test "$(bearer http://127.0.0.1/api/status)" = 401
since=$(date '+%F %T')
check "API sets OVERLAY_CORNER" test "$(web -H "X-CSRF-Token: $t" -d '{"OVERLAY_CORNER": "top-left"}' \
  /api/settings)" = 200
check "... tvlink reads it" grep -qx OVERLAY_CORNER=top-left <(tvlink show)
web /api/settings >/dev/null
check "... the API reads it back" grep -qx top-left <(python3 -c 'import json, sys
print(next(k["value"] for k in json.load(open(sys.argv[1]))["keys"] if k["key"] == "OVERLAY_CORNER"))' "$c/body")
check "... and sudo did not log the command" quiet test "$(journalctl -q --since "$since" | grep -c OVERLAY_CORNER)" = 0
# shellcheck disable=SC2016 # literally: what systemd-run expands unless told not to
dollars='$$x${X}'
out=$(runuser -u tvlink-console -- sudo -n /usr/local/bin/tvlink update "https://127.0.0.1:9/$dollars" \
  "$(printf %064d 0)" 2>&1)
check "console's tvlink: arguments as given, \$ and all, and only tvlink's archives" \
  grep -qF "Not a commit of tvlink: https://127.0.0.1:9/$dollars" <<<"$out"
printf 'WIFI2_PSK=pa%s\n' "$dollars" | runuser -u tvlink-console -- sudo -n /usr/local/bin/tvlink set --stdin >/dev/null
check "... and settings on stdin saved as given" grep -qxF "WIFI2_PSK='pa$dollars'" "$CONF"
vpsk=" vm \\psk\$\$ $RANDOM" # spaces, a backslash, dollars
python3 -c 'import json, sys; print(json.dumps({"WIFI2_PSK": sys.argv[1]}))' "$vpsk" >"$c/psk.json" # on no line
cmdlines "$c/cmdlines" &
sampler=$!
sleep 1
check "API sets a Wi-Fi password" test "$(web -H "X-CSRF-Token: $t" --data-binary @"$c/psk.json" /api/settings)" = 200
check "... answered before the network restarts, still applying" grep -q 'Still applying' "$c/body"
check "... then done" settled 120
kill "$sampler" && wait "$sampler" 2>/dev/null
check "... through tvlink set --stdin" grep -q 'tvlink set --stdin' "$c/cmdlines"
check "... the password on no command line meanwhile (sudo, systemd-run, tvlink, nmcli)" \
  quiet test "$(grep -cF -- "$vpsk" "$c/cmdlines")" = 0
check "... NetworkManager has it as given" test "$(nmcli -s -g 802-11-wireless-security.psk connection show \
  tvlink-wifi2)" = "${vpsk//\\/\\\\}"
tvlink set WIFI2_PSK=correct-horse-2 >/dev/null
command rm -f "$c/cmdlines" "$c/psk.json"
check "API refuses a bad value, naming the key" test "$(web -H "X-CSRF-Token: $t" -d '{"OVERLAY_CORNER": "middle"}' \
  /api/settings)/$(field key)" = 400/OVERLAY_CORNER
check "claimed: the code is gone from the splash" within 60 splash_claim ''
check "API override on for 30 min" test "$(web -H "X-CSRF-Token: $t" -d '{"override": "on", "for": "30m"}' \
  /api/override)" = 200
web /api/status >/dev/null
check "... the console's Status says until when" grep -q '^on until ' <(field override)
web /actions >/dev/null
check "... the Actions page offers Clear Override" grep -q 'value="clear">Clear Override<' "$c/body"
check "API override clear" test "$(web -H "X-CSRF-Token: $t" -d '{"override": "clear"}' /api/override)" = 200
check "... cleared" test "$(tvlink override)" = none
tvlink set OVERLAY_CORNER=bottom-right >/dev/null
hdr=(-H 'Cf-Access-Authenticated-User-Email: someone@example.com' -H 'Cf-Access-Jwt-Assertion: x.y.z'
  -H 'X-Forwarded-For: 192.0.2.9' -H 'X-Forwarded-User: admin')
check "Access and proxy headers alone don't authenticate (API)" \
  test "$(http_code "${hdr[@]}" http://127.0.0.1/api/status)" = 401
check "... nor pages" test "$(http_code "${hdr[@]}" http://127.0.0.1/settings)" = 303
cookie() { curl -s -D - -o /dev/null "$@" http://127.0.0.1/login | grep -i '^set-cookie:'; }
check "cookie Secure behind a tunnel (Cf-Visitor)" grep -q '; Secure' <(cookie -H 'Cf-Visitor: {"scheme":"https"}')
check "cookie Secure behind a proxy (X-Forwarded-Proto)" grep -q '; Secure' <(cookie -H 'X-Forwarded-Proto: https')
check "cookie not Secure on plain HTTP" quiet test -z "$(cookie | grep '; Secure')"
check "another site's name refused (DNS rebinding)" \
  test "$(http_code -H 'Host: rebind.example' http://127.0.0.1/login)" = 421
check "... its own name answers" test "$(http_code -H "Host: $(hostname).local" http://127.0.0.1/login)" = 200
# Pi heat: the VM has no thermal zone, fan or voltage monitor, so the real paths say Unknown
web '/api/status?brief=1' >/dev/null
check "Pi heat: Unknown in /api/status (no thermal zone)" python3 -c 'import json, sys
h = json.load(open(sys.argv[1]))["heat"]
sys.exit(not (h["text"] == "Unknown" and h["level"] == "unknown" and h["temp"] is None))' "$c/body"
web / >/dev/null
check "... a Pi Heat row on the Status page" grep -q '<dt>Pi Heat</dt>' "$c/body"
# Hour meters: tvlink watch's run counts in its sandbox; a stop of tvlink-power writes the card
systemctl start tvlink-watch.service
check "hour meters: counted by tvlink-watch.service" python3 -c 'import json, sys
sys.exit(not json.load(open("/run/tvlink-hours.json"))["run"] > 0)'
check "... tvlink-watch.service ran clean" test "$(systemctl show -p Result --value tvlink-watch.service)" = success
command rm -f /boot/firmware/tvlink-hours.json && systemctl restart tvlink-power
check "... to the card at a tvlink-power stop" test -s /boot/firmware/tvlink-hours.json
web '/api/status?brief=1' >/dev/null
check "... in /api/status" python3 -c 'import json, sys
d = json.load(open(sys.argv[1])); sys.exit(not (type(d["run_hours"]) is int and d["hours_since"]))' "$c/body"
web / >/dev/null
check "... Run Hours on the Status page" grep -q '<dt>Run Hours</dt>' "$c/body"
# Alerts: a webhook stand-in on 127.0.0.1:8082 keeps each POST's JSON, one a line
a=/run/tvlink-test-alert
mkdir -p "$a" && : >"$a/got"
systemctl -q is-active tvlink-test-alert || systemd-run -q --unit tvlink-test-alert python3 -c '
import http.server, json, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        time.sleep(0.3)  # keeps curl alive for the /proc sampler
        with open(sys.argv[1] + "/got", "a") as f:
            f.write(json.dumps(json.loads(body)) + "\n")
        self.send_response(200)
        self.end_headers()
    def log_message(self, *a):  # request lines name the path: kept out of the journal
        pass
http.server.HTTPServer(("127.0.0.1", 8082), H).serve_forever()' "$a"
within 10 quiet http_code http://127.0.0.1:8082/
alerted() { # key=value...: a POST the stand-in got has them all
  python3 -c 'import json, sys
want = dict(a.split("=", 1) for a in sys.argv[2:])
sys.exit(not any(all(str(j.get(k)) == v for k, v in want.items()) for j in map(json.loads, open(sys.argv[1]))))' \
    "$a/got" "$@"
}
hook="http://127.0.0.1:8082/vm-$RANDOM$RANDOM" # its path a secret, as a webhook's is
key=${hook##*/}
out=$(printf 'ALERT_URL=%s\n' "$hook" | tvlink set --stdin 2>&1)
check "ALERT_URL set on stdin, kept in tvlink.conf" grep -qF "$key" "$CONF"
check "... not shown back" no says "$key"
web /api/settings >/dev/null
check "... nor by the console API" no grep -qF "$key" "$c/body"
check "... nor by tvlink show" test "$(grep -c '^ALERT_URL=(set)$' <(tvlink show))/$(grep -cF "$key" \
  <(tvlink show))" = 1/0
web /settings >/dev/null
check "... Settings offers Send Test Alert" grep -q 'Send Test Alert' "$c/body"
check "Settings: in sections, Maintenance last" test "$(grep -o '<legend>[^<]*' "$c/body" | tail -n 1)" = \
  '<legend>Maintenance'
check "... a switch for 0 or 1, off sent as 0" grep -qE \
  '<label for="LAST_GOOD">Last Good Screen</label><div class="switch"><input type="checkbox" role="switch" '\
'name="LAST_GOOD"[^>]*value="1">.*<input type="hidden" name="LAST_GOOD" value="0">' "$c/body"
check "... what the TV shows, at the top" grep -q '<p class="now">On screen: <span class="pill' "$c/body"
check "... Resolution as a list" grep -q '<option value="1920x1080@60" selected>1920x1080, 60 Hz (recommended)' \
  "$c/body"
check "... Update Day saved from the form, the first of a name winning (as a switch needs)" test "$(web \
  -d "csrf=$(csrf)&UPDATE_DAY=Wed&UPDATE_DAY=Fri" /settings)" = 303
check "... OS updates weekly on it" grep -qx 'OnCalendar=Wed \*-\*-\* 02:30' "$UPGRADES"
check "... and systemd has it" grep -q 'OnCalendar=Wed' <(systemctl show -p TimersCalendar apt-daily-upgrade.timer)
check "... and the auto-update at 02:00 that day" grep -q 'OnCalendar=Wed \*-\*-\* 02:00' \
  <(systemctl show -p TimersCalendar tvlink-autoupdate.timer)
check "auto-update: its timer on" test "$(systemctl is-enabled tvlink-autoupdate.timer)" = enabled
out=$(systemctl start tvlink-autoupdate.service && journalctl -q -u tvlink-autoupdate -n 5)
check "... and off unless AUTO_UPDATE=1" says 'Auto-update is off'
web /settings >/dev/null
web -d "csrf=$(csrf)&UPDATE_DAY=" /settings >/dev/null
check "... blank: every night again" grep -qx 'OnCalendar=\*-\*-\* 02:30' "$UPGRADES"
web /settings >/dev/null
t=$(csrf)
check "Autosave: one field, answered in JSON" test "$(web -d "csrf=$t&autosave=1&UPDATE_DAY=Tue" /settings)/$(field \
  ok)" = 200/True
check "... saved" grep -qx 'OnCalendar=Tue \*-\*-\* 02:30' "$UPGRADES"
check "... a wrong value: its key and why" test "$(web -d "csrf=$t&autosave=1&UPDATE_DAY=x" /settings)/$(field \
  key)" = 400/UPDATE_DAY
web -d "csrf=$t&autosave=1&UPDATE_DAY=" /settings >/dev/null
check "... its script, allowed by the page's policy" test "$(web -D "$c/hdr" /console.js)/$(grep -ci \
  "^content-security-policy:.*script-src 'self'" "$c/hdr")" = 200/1
out=$(tvlink doctor)
check "... tvlink doctor names its host alone" test "$(grep -c '^Alerts: 127\.0\.0\.1' <<<"$out")/$(grep -cF "$key" \
  <<<"$out")" = 1/0
cmdlines "$c/cmdlines" &
sampler=$!
sleep 1
out=$(tvlink alert test 2>&1)
check "tvlink alert test: sent" says '^Alert sent'
check "... JSON with event test and the unit's name" alerted event=test state=test "unit=$(hostname)"
w=$(mktemp -d) && mkdir "$w/hwmon" && echo 81200 >"$w/temp"
hot() { TVLINK_WATCH=$w TVLINK_ALERTS=$w/alerts TVLINK_THERMAL=$w/temp TVLINK_HWMON=$w/hwmon tvlink "$@" 2>&1; }
check "doctor: Pi heat from the thermal zone" grep -q '^Pi heat: 81\.2 °C, throttling' <(hot doctor)
heats() { grep -c '"event": "heat"' "$a/got"; }
: >"$a/got"
out=$(hot watch)
check "tvlink watch at 81.2 °C: a heat alert" alerted event=heat state=on
check "... once while it stays" test "$(hot watch >/dev/null; heats)" = 1
echo 86000 >"$w/temp"
check "... again as it gets worse" test "$(hot watch >/dev/null; heats)/$(alerted event=heat severity=critical &&
  echo critical)" = 2/critical
echo 50000 >"$w/temp"
check "... not cleared by one cool check" test "$(hot watch >/dev/null; heats)" = 2
check "... back to normal after three" test "$(hot watch >/dev/null; hot watch >/dev/null; heats)/$(alerted \
  event=heat state=off && echo off)" = 3/off
kill "$sampler" && wait "$sampler" 2>/dev/null
check "... its output not naming the URL" no says "$key" # the first watch's
check "... curl seen by the sampler" grep -q '^curl .*-K -' "$c/cmdlines"
check "... the URL on no command line (curl's included)" quiet test "$(grep -cF -- "$key" "$c/cmdlines")" = 0
check "... nor in the journal" quiet test "$(journalctl -q -b | grep -cF -- "$key")" = 0
echo 81200 >"$w/temp"
systemctl stop tvlink-test-alert
out=$(hot watch)
check "a failed send says so" says '^Alert failed'
check "... without the URL" no says "$key"
check "... and keeps no state, to retry" test ! -e "$w/alerts/alert-heat"
command rm -rf "$w" "$c/cmdlines"
tvlink set ALERT_URL= >/dev/null
out=$(tvlink alert test 2>&1)
check "ALERT_URL cleared: tvlink alert test refuses" test "$?/$out" = "1/No ALERT_URL set"
check "... tvlink doctor says none" grep -qx 'Alerts: none, heartbeat none' <(tvlink doctor)
}

t_tunnel() {
echo "== Tunnel (cloudflared with a made-up token)"
logs=(-u tvlink-tunnel -u tvlink-console)
session
tvlink set TUNNEL_TOKEN= >/dev/null # left by an earlier run; and cloudflared goes, so the install is checked each run
apt-get purge -y -q cloudflared >/dev/null 2>&1
rm -f /etc/apt/sources.list.d/cloudflared.list /etc/apt/preferences.d/tvlink-cloudflared \
  /etc/apt/keyrings/tvlink-cloudflare.gpg
since=$(date '+%F %T')
check "a malformed token is refused" test "$(web -H "X-CSRF-Token: $t" -d '{"TUNNEL_TOKEN": "not-a-token"}' \
  /api/settings)/$(field key)" = 400/TUNNEL_TOKEN
check "set through the console API (as Settings does)" test "$(web -H "X-CSRF-Token: $t" \
  -d "{\"TUNNEL_TOKEN\": \"$fake\"}" --max-time 720 /api/settings)" = 200
check "... answered in 3 s, before the tunnel restarts: still applying" grep -q 'Still applying' "$c/body"
check "... then done, cloudflared installed first" settled 700
check "... cloudflared installed from Cloudflare's repo" grep -q pkg.cloudflare.com <(apt-cache policy cloudflared)
check "... (so signed by the key tvlink pins), the repo pinned to it alone" \
  grep -q -- '-1 https://pkg.cloudflare.com/' <(apt-cache policy)
check "... token file root only" test "$(stat -c '%U %a' /etc/tvlink/tunnel-token)" = "root 600"
check "... not in tvlink.conf (its comments name it)" no grep -q -e '^TUNNEL_TOKEN=' -e "$fake" \
  "$CONF"
check "... tvlink show says (set)" grep -qx 'TUNNEL_TOKEN=(set)' <(tvlink show)
web /api/settings >/dev/null
check "... the API says set, never the token" grep -qx 'True ' <(python3 -c 'import json, sys
k = next(k for k in json.load(open(sys.argv[1]))["keys"] if k["key"] == "TUNNEL_TOKEN"); print(k["set"], k["value"])' \
  "$c/body")
check "tvlink-tunnel running" within 30 systemctl -q is-active tvlink-tunnel
check "... the token is not on its command line" quiet test "$(pgrep -a cloudflared | grep -c -e "${fake:0:40}" \
  -e '--token ')/$(pgrep -a cloudflared | grep -c -- '--token-file')" = 0/1
check "... as its own unprivileged user" test -z "$(pgrep -u root -x cloudflared)"
refused() { journalctl -q -u tvlink-tunnel --since "$since" | grep -q 'Register tunnel error'; }
check "... cloudflared reaches Cloudflare and is refused" within 60 refused
check "... state: not connected" test "$(tvlink tunnel)" = "not connected"
check "... in tvlink doctor" grep -qx 'Tunnel: not connected' <(tvlink doctor)
web /api/status >/dev/null
check "... on the console's Status" test "$(field tunnel)" = "not connected"
check "... the token is in no log" quiet test "$(journalctl -q --since "$since" | grep -c -F "${fake:0:40}")" = 0
w=$(mktemp -d)
pid=$(systemctl show -p MainPID --value tvlink-tunnel)
out=$(TVLINK_WATCH=$w tvlink watch); check "tvlink watch: a first miss waits" no says restarting
out=$(TVLINK_WATCH=$w tvlink watch); check "... a second restarts the tunnel" says 'tunnel has not connected'
check "... a new cloudflared" test "$(systemctl show -p MainPID --value tvlink-tunnel)" != "$pid"
check "... the console answers: left alone" no says 'console has not answered'
command rm -rf "$w"
check "tvlink-watch.timer on" systemctl -q is-active tvlink-watch.timer
check "Logs: the tunnel's" grep -q 'Register tunnel error' <(tvlink logs tunnel)
logger -p user.warning "vm report check https://ann:pw-9f2@example.com/feed?key=k-7c41 done"
logger -p user.warning "vm report check COMMAND=/usr/local/bin/tvlink set WIFI1_PSK=old-pw-55 done"
out=$(tvlink report)
check "tvlink report: health, settings, every log, warnings, boots" test "$(grep -c '^== ' <<<"$out")" = 13
check "... the tunnel token hidden" no says "${fake:0:40}"
check "... a link's login and query hidden" says 'https://(hidden)@example.com/feed?(hidden) done'
check "... a secret setting on a command line (sudo logs it) hidden" says 'set WIFI1_PSK=(hidden) done'
check "... nor elsewhere" no grep -qe pw-9f2 -e k-7c41 -e old-pw-55 <<<"$out"
check "... (set) still says set" grep -qx 'WIFI2_PSK=(set)' <<<"$out"
out=$(sudo -u nobody "$(command -v tvlink)" report 2>&1); check "... root only" says '^Run as root: sudo tvlink report'
out=$(tvlink set TUNNEL_TOKEN=); check "clearing it says so" says '^TUNNEL_TOKEN=$'
check "... stops the tunnel" quiet test "$(systemctl is-active tvlink-tunnel)/$(systemctl is-enabled tvlink-tunnel \
  2>/dev/null)" = inactive/disabled
check "... removes the token file" test ! -e /etc/tvlink/tunnel-token
check "... state: off" test "$(tvlink tunnel)" = off
}

t_fleet() {
echo "== Fleet console (port 8081, pointed at this unit's console)"
logs=(-u tvlink-fleet)
board_up
session
install -m 644 systemd/tvlink-fleet.service /etc/systemd/system/
mkdir -p /etc/systemd/system/tvlink-fleet.service.d
printf '[Service]\nEnvironment=TVLINK_CONSOLE_PORT=8081\n' >/etc/systemd/system/tvlink-fleet.service.d/vm.conf
systemctl daemon-reload
systemctl stop tvlink-fleet
rm -rf /var/lib/private/tvlink-fleet # a new fleet console each run
systemctl start tvlink-fleet
fweb() { curl -s -o "$c/body" -w '%{http_code}' -b "$c/fjar" -c "$c/fjar" "${@:1:$#-1}" "http://127.0.0.1:8081${!#}"; }
check "fleet: running" within 10 quiet fweb /login
check "fleet: on loopback only" quiet test "$(ss -Htln 'sport = :8081' | awk '{print $4}')" = 127.0.0.1:8081
check "fleet: claim code readable by root only" test "$(stat -c %a /run/tvlink-fleet/claim)" = 600
fweb /claim >/dev/null
check "fleet: claimed with its code" test "$(fweb -d "csrf=$(csrf)" -d "code=$(cat /run/tvlink-fleet/claim)" \
  -d password="$CLAIM_PASSWORD" -d repeat="$CLAIM_PASSWORD" /claim)" = 303
web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-fleet >/dev/null
web -H "X-CSRF-Token: $t" -d "{\"name\": \"vm-fleet\", \"password\": \"$PASSWORD\"}" /api/tokens >/dev/null
token=$(field token)
fweb /units/new >/dev/null
check "fleet: New Unit asks for the console password, a token only on request" grep -q \
  '<summary>Use an API token instead</summary><div class="field"><label for="token">' "$c/body"
f=$(csrf)
check "fleet: an http unit only when Plain HTTP is ticked" test "$(fweb -d "csrf=$f" -d name=vm-unit \
  -d url=http://127.0.0.1 -d "token=$token" /units/new)" = 400
check "fleet: adds the unit" test "$(fweb -d "csrf=$f" -d name=vm-unit -d url=http://127.0.0.1 -d "token=$token" \
  -d plain=on /units/new)" = 303
check "... stored for the fleet user only" test "$(stat -c %a "$UNITS")" = 600
fname="fleet $(hostname | tr -c 'A-Za-z0-9._\n-' -)" && fname=${fname:0:40} # the token the fleet makes
web -H "X-CSRF-Token: $t" -X DELETE "/api/tokens/${fname// /%20}" >/dev/null # left by an earlier run
check "fleet: a wrong console password is refused" test "$(fweb -d "csrf=$f" -d name=vm-unit2 \
  -d url=http://127.0.0.1 -d password=wrong-password -d plain=on /units/new)" = 400
check "... and adds nothing" no grep -q vm-unit2 "$UNITS"
check "fleet: adds the unit with its console password" test "$(fweb -d "csrf=$f" -d name=vm-unit2 \
  -d url=http://127.0.0.1 -d password="$PASSWORD" -d plain=on /units/new)" = 303
check "... the unit's Status page through it" test "$(fweb /u/vm-unit2/)" = 200
web /api/tokens >/dev/null
check "... with the token it made on the unit" grep -qF "\"name\": \"$fname\"" "$c/body"
web /tokens >/dev/null
check "... named on its API Tokens page as the fleet's" grep -qF "<td>$fname</td><td>The fleet on " "$c/body"
check "... but not the password" no grep -qF ": \"$PASSWORD\"" "$UNITS"
fweb '/units/edit?name=vm-unit2' >/dev/null
check "fleet: Edit shows the unit" grep -q 'name="url" [^>]*value="http://127.0.0.1"' "$c/body"
check "... its name fixed" grep -q 'value="vm-unit2" readonly' "$c/body"
check "... its secrets not" no grep -qF "$(sed -n 's/.*"token": "\(tvl_[^"]*\)".*/\1/p' "$UNITS" | head -n 1)" "$c/body"
check "... saved, the token left blank kept" test "$(fweb -d "csrf=$f" -d name=vm-unit2 -d url=http://127.0.0.1 \
  -d plain=on -d access_id=id.access -d access_secret=s1 /units/edit)" = 303
check "... still reaching the unit" test "$(fweb /u/vm-unit2/)" = 200
old=$(grep -o '"token": "tvl_[^"]*"' "$UNITS" | tail -n 1) # vm-unit2's, added last
check "... with the password: saved" test "$(fweb -d "csrf=$f" -d name=vm-unit2 -d url=http://127.0.0.1 -d plain=on \
  -d access_id=id.access -d password="$PASSWORD" /units/edit)" = 303
check "... its stored token replaced" no grep -qF "$old" "$UNITS"
web /api/tokens >/dev/null
check "... with the password: its token made again, one only" \
  test "$(grep -oF "\"name\": \"$fname\"" "$c/body" | wc -l)" = 1
check "... the Access secret kept" grep -q '"access_secret": "s1"' "$UNITS"
fweb -d "csrf=$f" -d rotate=1 -d access_id=id.access -d access_secret=s2 /units >/dev/null
check "fleet: a new Access secret for every unit with its client ID" grep -q '"access_secret": "s2"' "$UNITS"
fweb -d "csrf=$f" -d remove=vm-unit2 /units >/dev/null
web -H "X-CSRF-Token: $t" -X DELETE "/api/tokens/${fname// /%20}" >/dev/null
fweb -d "csrf=$f" -d name=vm-down -d url=http://192.0.2.1 -d "token=tvl_$(printf %032d 0)" -d plain=on \
  /units/new >/dev/null
start=$(date +%s)
check "fleet: overview" test "$(fweb /)" = 200
check "... the unit is live" grep -q 'class="pill live">Live<' "$c/body"
check "... a unit that is down shows as unreachable" grep -q '>Unreachable<' "$c/body"
check "... and doesn't hold up the page" test $(($(date +%s) - start)) -le 6
check "... counted at the top, problems first" grep -q '<p>2 units: 1 Unreachable, 1 Live. Problems first' "$c/body"
check "... the one that is down before the live one" test "$(grep -o '<strong>vm-[a-z]*' "$c/body" | paste -sd' ')" = \
  "<strong>vm-down <strong>vm-unit"
check "... what the live one shows" grep -q '<dt>Showing</dt><dd>127.0.0.1:8080</dd>' "$c/body"
check "... not loading again by itself" no grep -q 'http-equiv="refresh"' "$c/body"
fweb '/?wall=1' >/dev/null
check "... but every minute in Wall View" grep -q '<meta http-equiv="refresh" content="60">' "$c/body"
fweb /units >/dev/null
check "fleet: Units says when each was last seen" grep -q '<td>Just now</td>' "$c/body"
check "fleet: Take Screenshot through it" test "$(fweb -d "csrf=$f" -d action=screenshot -d back=/u/vm-unit/ \
  /u/vm-unit/actions)" = 303
check "fleet: the unit's Status page" test "$(fweb /u/vm-unit/)" = 200
check "... with its health" grep -q 'Tunnel: off' "$c/body"
shot=$(fweb /u/vm-unit/ >/dev/null && grep -o 'screenshot[.]jpg?[0-9]*' "$c/body" | head -n 1)
check "... and its screenshot" test "$(fweb "/u/vm-unit/$shot")" = 200
check "... kept by the browser, as its URL names it" grep -qi '^cache-control: private, max-age=86400' \
  <(curl -s -D - -o /dev/null -b "$c/fjar" "http://127.0.0.1:8081/u/vm-unit/$shot")
check "... not so without the time" grep -qi '^cache-control: no-store' \
  <(curl -s -D - -o /dev/null -b "$c/fjar" http://127.0.0.1:8081/u/vm-unit/screenshot.jpg)
since=$(date '+%F %T')
check "fleet: an action through it" test "$(fweb -d "csrf=$f" -d action=reload /u/vm-unit/actions)" = 303
check "... the page reloads" within 10 logged 'Request: reload'
check "fleet: the unit's Settings page" test "$(fweb /u/vm-unit/settings)" = 200
check "... a bad value comes back with its error" test "$(fweb -d "csrf=$f" -d OVERLAY_CORNER=middle \
  /u/vm-unit/settings)" = 400
check "fleet: the unit's Logs page" test "$(fweb /u/vm-unit/logs)" = 200
check "... its Download Report" test "$(fweb /u/vm-unit/report.txt)/$(grep -c '^== Logs: ' "$c/body")" = 200/7
check "... but no Changelog: the fleet's own copy is not the unit's" test "$(fweb /u/vm-unit/changelog)" = 404
check "fleet: an override through it" test "$(fweb -d "csrf=$f" -d override=off -d for=30m /u/vm-unit/actions)" = 303
check "... set on the unit" grep -q '^off until ' <(tvlink override)
fweb -d "csrf=$f" -d override=clear /u/vm-unit/actions >/dev/null
check "... and cleared" test "$(tvlink override)" = none
rm -f "$c/fjar"
check "fleet: refused without a login" test "$(fweb /u/vm-unit/)" = 303
web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-fleet >/dev/null
systemctl stop tvlink-fleet
}

t_signal() {
echo "== TV power by HDMI signal (cage's output off and on)"
logs=(-u tvlink-power)
board_up
session
enabled() { # outputs cage has on
  runuser -u kiosk -- env XDG_RUNTIME_DIR="/run/user/$(id -u kiosk)" WAYLAND_DISPLAY=wayland-0 wlr-randr |
    grep -c 'Enabled: yes'
}
signal_is() { [ "$(enabled)" = "$1" ]; }
since=$(date '+%F %T')
tvlink set POWER_METHOD=signal POWER_MODE=always >/dev/null
check "signal: tvlink-power turns it on at start (always)" within 20 power_said 'HDMI signal on'
systemctl stop tvlink-power # its 5-minute check would turn it back on mid-check
check "signal: status on" tv_is on
cage=$(pgrep -u kiosk -o -x cage)
since=$(date '+%F %T')
out=$(tvlink off); check "signal off" says 'HDMI signal off'
check "... the output is off" within 10 signal_is 0
check "... status off" tv_is off
web /api/status >/dev/null
check "... the console says Off (HDMI Signal)" test "$(field tv)/$(field method)" = off/signal
web /actions >/dev/null
check "... and what TV On does with it" grep -q 'Turns the HDMI signal on' "$c/body"
sleep 65 # two health checks and two mode passes
check "... still off after a minute" signal_is 0
check "... the kiosk kept running" test "$(pgrep -u kiosk -o -x cage)" = "$cage"
check "... a dark screen is no fault" quiet test "$(journalctl -q -t tvlink --since "$since" | grep -c Recover)" = 0
since=$(date '+%F %T')
systemctl restart tvlink
check "a kiosk restart keeps it off" within 60 logged 'HDMI signal off'
check "... the page loads first" logged 'Badge: live'
check "... output off" within 5 signal_is 0
since=$(date '+%F %T')
out=$(tvlink on); check "signal on" says 'HDMI signal on'
check "... the output is on" within 10 signal_is 1
check "... status on" tv_is on
out=$(tvlink screenshot); check "... and the page shows" says Saved
tvlink set POWER_METHOD=cec POWER_MODE=schedule >/dev/null
}

t_hdmi() {
echo "== HDMI: forced hotplug and a captured EDID"
logs=()
tv_up
out=$(tvlink set HDMI_FORCE_HOTPLUG=1); check "force hotplug: reboot to apply" says 'Reboot to apply: cmdline.txt'
check "... vc4.force_hotplug=1, once" test "$(arg vc4.force_hotplug=1)" = 1
check "... the rest of cmdline.txt kept" test "$(arg root=/dev/vda1)$(arg quiet)" = 11
check "... in tvlink doctor" grep -q '^HDMI at boot: force hotplug on, EDID from the TV' <(tvlink doctor)
tvlink set HDMI_FORCE_HOTPLUG=0 >/dev/null
check "... off: gone" test "$(arg vc4.force_hotplug=1)" = 0
out=$(tvlink edid capture 2>&1); check "EDID: no HDMI connector in the VM, nothing saved" says 'No EDID captured'
out=$(TVLINK_DRM='/sys/class/drm/card*-*' tvlink edid capture 2>&1)
check "... Virtual-1 has none (vz gives no EDID)" says 'Virtual-1: no valid EDID'
# A connector with vivid's TV EDID stands in for a Pi's HDMI-A-1
drm=/run/tvlink-test-drm/card1-HDMI-A-1
mkdir -p "$drm" && echo connected >"$drm/status"
python3 -c 'import sys; open(sys.argv[2], "wb").write(bytes.fromhex(open(sys.argv[1]).read()))' /run/tv-edid.hex \
  "$drm/edid"
cap() { TVLINK_DRM='/run/tvlink-test-drm/card*-HDMI-A-*' tvlink edid capture 2>&1; }
out=$(cap); check "EDID captured" says 'HDMI-A-1: EDID saved'
check "... byte for byte" cmp -s "$drm/edid" /lib/firmware/edid/tvlink-HDMI-A-1.bin
check "... cmdline.txt loads it, once" test "$(arg drm.edid_firmware=HDMI-A-1:edid/tvlink-HDMI-A-1.bin)" = 1
initrd() { lsinitramfs "/boot/initrd.img-$(uname -r)" 2>/dev/null; }
check "... in the initramfs" grep -q 'edid/tvlink-HDMI-A-1.bin$' <(initrd)
out=$(cap); check "... captured again: cmdline.txt unchanged" no says 'Reboot to apply'
check "... in tvlink doctor" grep -q '^HDMI at boot: force hotplug off, EDID tvlink-HDMI-A-1.bin' <(tvlink doctor)
echo disconnected >"$drm/status" # a TV in standby: no browser start (it would fail) until it connects
out=$(TVLINK_DRM='/run/tvlink-test-drm/card*-HDMI-A-*' timeout 8 tvlink browser 2>&1)
check "no TV on HDMI: the browser waits for one" says 'waiting for one before starting the browser'
echo connected >"$drm/status"
printf '\x01' | dd of="$drm/edid" bs=1 seek=20 conv=notrunc 2>/dev/null # a bad checksum
out=$(cap); check "... a corrupt EDID refused" says 'no valid EDID'
check "... the saved one kept" test -s /lib/firmware/edid/tvlink-HDMI-A-1.bin
out=$(tvlink edid clear); check "EDID clear" says 'EDID cleared'
check "... file gone" test ! -e /lib/firmware/edid/tvlink-HDMI-A-1.bin
check "... cmdline.txt without it" quiet test "$(grep -c edid_firmware "$CMDLINE")" = 0
check "... initramfs without it" quiet test "$(initrd | grep -c tvlink-HDMI)" = 0
# A conf edited on another computer: tvlink-boot applies it at the next boot
conf=$(cat "$CONF")
printf '\nHDMI_FORCE_HOTPLUG=1\nNTP_SERVER=ntp.example.com\nUPDATE_DAY=Thu\n' >>"$CONF"
systemctl restart tvlink-boot
check "tvlink-boot: a hand-edited HDMI_FORCE_HOTPLUG reaches cmdline.txt" test "$(arg vc4.force_hotplug=1)" = 1
check "... and NTP_SERVER timesyncd" grep -qx 'NTP=ntp.example.com' /etc/systemd/timesyncd.conf.d/tvlink.conf
check "... and UPDATE_DAY the upgrade timer" grep -qx 'OnCalendar=Thu \*-\*-\* 02:30' "$UPGRADES"
printf '%s\n' "$conf" >"$CONF"
systemctl restart tvlink-boot
check "... edited back: all gone" test "$(arg vc4.force_hotplug=1)" = 0 -a \
  ! -e /etc/systemd/timesyncd.conf.d/tvlink.conf
check "... the upgrade timer every night again" grep -qx 'OnCalendar=\*-\*-\* 02:30' "$UPGRADES"
}

t_content() {
echo "== Content and screen"
logs=(-u tvlink-content)
board_up
session
echo "-- Link switch without a restart"
echo '<!doctype html><title>B</title><body style="background:#a13;color:#fff;font:80px sans-serif">B' \
  >/run/board/b.html
check "the board is up" within 60 shows "$board"
was=$(pids)
out=$(tvlink set "BOARD_URL=${TEST_BOARD}b.html"); check "a new BOARD_URL loads in the background" \
  says 'Page switch: the new page is showing'
check "... the kiosk and Chromium kept running" test "$(pids)" = "$was"
check "... the new page on screen" within 10 shows aa1133
check "... full screen, in the kiosk window: no tab strip" near "$(img "$SCREEN" 960 8)" aa1133
out=$(tvlink set "BOARD_URL=${TEST_BOARD}missing.html")
check "a page that fails to load (404) is refused" says 'Page switch failed (HTTP 404): keeping the old page'
check "... the old page stays" shows aa1133
out=$(tvlink set "BOARD_URL=$TEST_BOARD"); check "back to the first" says 'Page switch: the new page'
check "... without a restart" test "$(pids)" = "$was"
check "... on screen" within 10 shows "$board"

echo "-- Synced content (an https server with its own CA)"
content_up
png 3311aa >"$d/src/01-synced.png"
tvlink content manifest "$d/src" >"$d/manifest.json" && mv "$d/manifest.json" "$d/src/"
check "tvlink content manifest lists the folder" grep -q '"name": "01-synced.png"' "$d/src/manifest.json"
out=$(tvlink set CONTENT_URL=http://127.0.0.1:8443/manifest.json 2>&1); check "CONTENT_URL: http refused" says https
tvlink set CONTENT_URL=https://127.0.0.1:8443/manifest.json SOURCE=folder >/dev/null
out=$(tvlink content sync); check "content sync" says '^OK .*: 1 file, under 1 MB'
check "... root's files, readable by all" test "$(stat -c '%U %a' /var/lib/tvlink/content/current/01-synced.png)" = \
  "root 644"
check "... played as local content" within 10 from synced
check "... on screen" within 30 shows 3311aa
set=$(readlink /var/lib/tvlink/content/current)
png 3311aa >"$d/src/02-bad.png"
tvlink content manifest "$d/src" >"$d/manifest.json" && mv "$d/manifest.json" "$d/src/"
printf x | dd of="$d/src/02-bad.png" bs=1 seek=60 conv=notrunc 2>/dev/null # changed, same size: checksum wrong
out=$(tvlink content sync); check "a bad checksum is refused" says '^Failed .*02-bad.png: checksum does not match'
check "... the set before kept" test "$(readlink /var/lib/tvlink/content/current)" = "$set"
check "... and still on screen" shows 3311aa
web /api/status >/dev/null
check "console Status: content and sync" test "$(field content)/$(field sync)" = "Synced, 1 file/$out"

echo "-- USB stick (dummy_hcd and g_mass_storage: a real USB mass storage device)"
stick=/run/tvlink-test-stick.img
if [ ! -e "$stick" ]; then
  truncate -s 64M "$stick"
  echo 'start=2048, type=c' | sfdisk -q "$stick"
  loop=$(losetup -fP --show "$stick")
  mkfs.vfat -n STICK "${loop}p1" >/dev/null
  mkdir -p /run/tvlink-test-mnt && mount "${loop}p1" /run/tvlink-test-mnt
  mkdir /run/tvlink-test-mnt/tvlink && png 33aa11 >/run/tvlink-test-mnt/tvlink/stick.png
  umount /run/tvlink-test-mnt && losetup -d "$loop"
fi
usb_part() { lsblk -nro NAME,TRAN | awk '$2 == "usb" {print $1 "1"}' | grep -q .; }
tvlink set USB_CONTENT=0 >/dev/null
modprobe dummy_hcd && modprobe g_mass_storage file="$stick" removable=1 ro=1
check "a stick plugged in" within 15 usb_part
sleep 2
check "USB_CONTENT=0: not mounted" no mountpoint -q /run/tvlink-usb
tvlink set USB_CONTENT=1 >/dev/null
check "USB_CONTENT=1: mounted" within 10 mountpoint -q /run/tvlink-usb
check "... read-only, no devices, setuid or programs" grep -q '^ro,nosuid,nodev,noexec' <(findmnt -no OPTIONS \
  /run/tvlink-usb)
check "... the kiosk can't write to it" quiet test "$(runuser -u kiosk -- touch /run/tvlink-usb/tvlink/x \
  >/dev/null 2>&1; echo $?)" != 0
check "... played ahead of synced content" within 20 from usb
check "... on screen" within 30 shows 33aa11
modprobe -r g_mass_storage
check "pulled out: unmounted" within 10 no mountpoint -q /run/tvlink-usb
check "... back to synced content" within 10 from synced
check "... on screen" within 30 shows 3311aa
tvlink set CONTENT_URL= USB_CONTENT=0 SOURCE=auto >/dev/null
empty() { [ -z "$(ls -A "$1")" ]; }
check "CONTENT_URL cleared: synced content removed" within 10 empty /var/lib/tvlink/content

echo "-- A local page: from the agent's server on loopback, never file://"
since=$(date '+%F %T')
cat >/boot/firmware/tvlink/index.html <<'EOF'
<!doctype html><title>Local</title><body style="background:#a1a133"><script>
const say = what => fetch("http://127.0.0.1:8080/probe?" + what).catch(() => {});
window.tvlink = s => say("read=" + Object.keys(s).length);
const t = document.createElement("script");
t.src = "file:///run/tvlink/status.js";
t.onerror = () => say(`refused&at=${location.protocol}`);
document.head.append(t);
</script>
EOF
tvlink set SOURCE=folder >/dev/null
check "a local index.html on screen" within 30 shows a1a133
heard() { journalctl -q -u tvlink-test-board --since "$since" | grep -qF "GET /probe?$1"; }
check "... over http, with status.js out of its reach" within 30 heard 'refused&at=http: '
check "... never read" no heard read=
at=$(pgrep -u kiosk -a -x chromium | grep -o 'content=http://127\.0\.0\.1:[0-9]*' | head -n 1 | cut -d= -f2)
check "... its server gives no file outside the content folders" test "$(curl -s -o /dev/null -w '%{http_code}' \
  "$at/etc/passwd")" = 404
rm -f /boot/firmware/tvlink/index.html
tvlink set SOURCE=auto >/dev/null

echo "-- Last good screen"
tvlink set LAST_GOOD=1 >/dev/null
check "the agent keeps the live page" within 120 test -s /run/tvlink/last.jpg
systemctl start tvlink-lastgood
check "... root copies it to the card, for the kiosk's group only" test \
  "$(stat -c '%U %G %a' "$LAST")" = "root kiosk 640"
check "... the page, without the badge" img "$LAST" -400 -100 "$board"
sum=$(md5sum <"$LAST")
runuser -u kiosk -- ln -sf /etc/shadow /run/tvlink/last.jpg
systemctl start tvlink-lastgood
check "... a link planted there is not followed" test "$(md5sum <"$LAST")" = "$sum"
runuser -u kiosk -- rm -f /run/tvlink/last.jpg
systemctl stop tvlink-test-board
systemctl restart tvlink
check "board down, kiosk restarted: the splash has it" within 60 grep -qs '"state":"waiting".*"last":[1-9]' \
  "$STATUS"
check "... full screen" within 30 shows "$board"
check "... marked Offline" near "$(img "$SCREEN" -30 -40)" f04438
systemd-run -q --unit tvlink-test-board python3 -m http.server 8080 --bind 127.0.0.1 --directory /run/board
tvlink set LAST_GOOD=0 >/dev/null
check "LAST_GOOD=0 removes it" test ! -e "$LAST"

echo "-- Daily browser restart"
echo '99999 0' >/run/tvlink-test-uptime # past the first hour after boot, whenever the VM started
printf '[Service]\nEnvironment=TVLINK_UPTIME=/run/tvlink-test-uptime\n' \
  >/etc/systemd/system/tvlink.service.d/test-uptime.conf
systemctl daemon-reload
since=$(date '+%F %T')
tvlink set BROWSER_RESTART="$(date -d '+2 min' +%H:%M)" >/dev/null
check "the page is up" within 60 logged 'Badge: live'
was=$(pids)
check "Chromium restarts at BROWSER_RESTART" within 150 logged 'Daily browser restart'
new_chromium() { [ -n "$(pgrep -u kiosk -o -x chromium)" ] && [ "$(pids)" != "$was" ]; }
check "... a new Chromium" within 30 new_chromium
check "... the same cage" test "$(pids | cut -d' ' -f1)" = "${was%% *}"
check "... the page comes back" within 60 shows "$board"
command rm -f /etc/systemd/system/tvlink.service.d/test-uptime.conf
systemctl daemon-reload
tvlink set BROWSER_RESTART= >/dev/null
}

t_get() {
echo "== One-line installer (get.sh, its archives from the content server's https stand-in)"
logs=()
content_up
session
# GitHub-style archives of this checkout (one top folder) at https://127.0.0.1:8443/archive/<ref>.tar.gz; the commit's
# says its version is -get, so the check sees which one installed. curl trusts the test's CA through CURL_CA_BUNDLE.
a=$d/src/archive
command rm -rf "$a" && mkdir -p "$a/stage" "$a/bare/tvlink-bare"
tar -C "$PWD/.." -cf - --exclude=.git --exclude=__pycache__ "${PWD##*/}" | tar -C "$a/stage" -xf -
tar -C "$a/stage" -czf "$a/main.tar.gz" --transform "s,^${PWD##*/},tvlink-main," "${PWD##*/}"
# With the pax comment GitHub's archives carry, so the installed version is the commit
python3 -I -c 'import sys, tarfile; t = tarfile.open(sys.argv[1], "w:gz", format=tarfile.PAX_FORMAT,
  pax_headers={"comment": "abc1234" + "0" * 33}); t.add(sys.argv[2], "tvlink-abc1234"); t.close()' \
  "$a/abc1234.tar.gz" "$a/stage/${PWD##*/}"
echo '# not tvlink' >"$a/bare/tvlink-bare/README.md" && tar -C "$a/bare" -czf "$a/bare.tar.gz" tvlink-bare
cp get.sh "$a/"
version=$(sed -n 's/^VERSION=//p' bin/tvlink)
get() { # args...: curl ... | bash -s -- args, as root, against the stand-in; output and errors
  curl -fsS --cacert "$d/ca.pem" https://127.0.0.1:8443/archive/get.sh |
    TVLINK_ARCHIVE=${archive:-https://127.0.0.1:8443/archive} CURL_CA_BUNDLE="$d/ca.pem" bash -s -- "$@" 2>&1
}
leftover() { compgen -G '/var/tmp/tvlink-get.*' >/dev/null; }
out=$(curl -fsS --cacert "$d/ca.pem" https://127.0.0.1:8443/archive/get.sh | runuser -u nobody -- bash 2>&1)
check "not root: refused" says 'Run as root'
out=$(archive=http://127.0.0.1:8443/archive get); check "a plain http archive link refused" says 'https link'
out=$(get 'main;id'); check "a bad commit refused" says 'Not a commit'
printf 'ID=debian\nVERSION_CODENAME=bookworm\n' >"$a/os-release"
other_os() { # args...: get.sh with another release in /etc/os-release
  # shellcheck disable=SC2016 # expanded by sh
  TVLINK_ARCHIVE=https://127.0.0.1:8443/archive CURL_CA_BUNDLE="$d/ca.pem" unshare -m sh -c \
    'mount --bind "$1" /etc/os-release && shift && exec bash "$@"' _ "$a/os-release" get.sh "$@" 2>&1
}
out=$(other_os); check "Debian bookworm refused" says 'not debian bookworm arm64'
out=$(other_os --force 0000000); check "... --force goes on" says 'Download failed'
out=$(get 0000000); check "a missing commit: download failed" says 'Download failed'
check "... nothing left behind" no leftover
out=$(get bare); check "an archive without install.sh refused" says 'No install.sh in the archive'
out=$(get abc1234); check "a commit installs" says "^Installed tvlink abc1234"
check "... that commit's tvlink, stamped" grep -qx "VERSION=abc1234" <(tvlink show)
check "... its temp folder gone" no leftover
out=$(get); check "rerun with main: an update, not a first install" says "^Installed tvlink ${version}[.]$"
check "... main's tvlink" grep -qx "VERSION=$version" <(tvlink show)
check "... the commit's kept for a rollback" test "$(tvlink rollback show)" = "abc1234"
check "... in tvlink doctor" grep -qx "Rollback to: abc1234" <(tvlink doctor)
done_update() { [ "$(systemctl is-active tvlink-update)" != active ]; }
out=$(tvlink rollback); check "rollback: starts" says "Putting back tvlink abc1234"
check "... done" within 180 done_update
check "... the commit's tvlink back, stamped" grep -qx "VERSION=abc1234" <(tvlink show)
check "... and it went well" grep -q 'installed' <(head -1 /var/lib/tvlink/last-install)
check "... main's kept now" test "$(tvlink rollback show)" = "$version"
out=$(tvlink rollback); check "... again: main back" within 180 done_update
check "... main's tvlink" grep -qx "VERSION=$version" <(tvlink show)
out=$(tvlink updates pause); check "updates pause" test "$(tvlink updates)" = paused
check "... apt's units skip upgrades while paused" grep -q updates-paused \
  /etc/systemd/system/apt-daily-upgrade.service.d/tvlink.conf
check "... in tvlink doctor" grep -q '^Updates paused since' <(tvlink doctor)
out=$(tvlink updates resume); check "... resume" test "$(tvlink updates)" = on
out=$(tvlink hold v4l-utils); check "hold a package" grep -qx v4l-utils <(apt-mark showhold)
out=$(tvlink unhold v4l-utils); check "... release it" no grep -qx v4l-utils <(apt-mark showhold)
out=$(tvlink hold 'x;y' 2>&1); check "... not a name: refused" says 'Not a package name'
for p in update recovery console; do check "Logs: $p" hush tvlink logs "$p"; done
# eth0 is systemd-networkd's in the VM: NetworkManager has only the simulated Wi-Fi
check "Logs: net, with the connection now" grep -qx 'Now: Wi-Fi .* (wlan0)' <(tvlink logs net)
check "Logs: kiosk, less cage's start-up lines" no grep -q ' \[INFO\] ' <(tvlink logs kiosk)
for u in tvlink tvlink-power tvlink-net tvlink-console; do
  check "... $u running" within 10 systemctl -q is-active "$u"
done
command rm -rf "$a"
# The install restarted the console, which keeps sessions in memory: log in again
command rm -f "$c/jar"
login_page() { [ "$(web /login)" = 200 ]; }
check "... the console back" within 20 login_page
check "... log in again" test "$(web -d "csrf=$(csrf)" -d password="$PASSWORD" /login)" = 303
web / >/dev/null && t=$(csrf)
}

t_ro() {
echo "== Read-only root (raspi-config; the overlay boot simulated in a chroot)"
logs=()
session
# As on Pi OS: the real raspi-config, from the Raspberry Pi repo (the script alone: its nonint calls need nothing else)
command -v raspi-config >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -q raspi-config-core \
  >/dev/null 2>&1
check "raspi-config installed" command -v raspi-config
tvlink overlay off >/dev/null # left by an earlier run
check "off" test "$(tvlink overlay status)" = off
out=$(tvlink overlay on); check "on: from the next boot" says 'on after a reboot'
check "... status says so" test "$(tvlink overlay status)" = "off, on after a reboot"
check "... overlayroot installed" quiet dpkg -s overlayroot
check "... overlayroot=tmpfs in cmdline.txt, once" test "$(arg overlayroot=tmpfs)" = 1
tvlink set HDMI_FORCE_HOTPLUG=1 >/dev/null
check "... kept when tvlink rewrites cmdline.txt" test "$(arg overlayroot=tmpfs)$(arg vc4.force_hotplug=1)" = 11
tvlink set HDMI_FORCE_HOTPLUG=0 >/dev/null
check "... in tvlink doctor" grep -q 'read-only root off, on after a reboot$' <(tvlink doctor)
web /api/status >/dev/null
check "... on the console's Status" test "$(field overlay)" = "off, on after a reboot"
web /actions >/dev/null
check "... Actions offers Turn Off, asking first" grep -q 'name="overlay" value="off">Turn Off<' "$c/body"
check "API overlay off" test "$(web -H "X-CSRF-Token: $t" -d '{"overlay": "off"}' /api/overlay)" = 200
check "... off" test "$(tvlink overlay status)" = off
check "... cmdline.txt without it" test "$(arg overlayroot=tmpfs)" = 0
# The boot itself: a chroot whose root is an overlay over the VM's, as overlayroot=tmpfs mounts it, with the boot
# partition and this checkout; its mount namespace (and the overlay) goes when the command ends.
o=/run/tvlink-test-ro
command rm -rf "$o" && mkdir -p "$o/upper" "$o/work" "$o/root"
ro() { # command...: run under the read-only root
  # shellcheck disable=SC2016 # expanded by the inner bash
  unshare -m bash -c 'o=/run/tvlink-test-ro
    mount -t overlay overlay -o "lowerdir=/,upperdir=$o/upper,workdir=$o/work" "$o/root" &&
      mount -t proc proc "$o/root/proc" && mount --rbind /dev "$o/root/dev" &&
      mount --bind /boot/firmware "$o/root/boot/firmware" && mount --bind "$PWD" "$o/root$PWD" || exit 99
    exec chroot "$o/root" bash -c "cd \"\$1\" && shift && exec \"\$@\"" _ "$PWD" "$@"' _ "$@"
}
check "under it: / is an overlay" quiet ro grep -q ' / overlay ' /proc/mounts
tvlink overlay on >/dev/null
out=$(ro tvlink overlay status); check "... status: on" test "$out" = on
tvlink overlay off >/dev/null
out=$(ro tvlink overlay status); check "... turned off: on, off after a reboot" test "$out" = "on, off after a reboot"
out=$(ro tvlink update https://example.com/tvlink.tar.gz "$(printf %064d 0)" 2>&1)
check "... tvlink update refused" says 'read-only root is on, so an update would be gone'
out=$(ro ./install.sh 2>&1); check "... install.sh refused" says 'read-only root is on: turn it off'
out=$(ro tvlink set TUNNEL_TOKEN="$fake" 2>&1); check "... TUNNEL_TOKEN refused" says 'TUNNEL_TOKEN is kept on the root'
out=$(ro tvlink edid clear 2>&1); check "... tvlink edid refused" says 'read-only root is on, so the EDID'
cond=$(sed -n 's/^ExecCondition=//p' /etc/systemd/system/apt-daily-upgrade.service.d/tvlink.conf)
check "... nightly upgrades skipped" quiet test "$(ro sh -c "$cond"; echo $?)/$(sh -c "$cond"; echo $?)" = 1/0
out=$(ro tvlink override on 30m); check "... an override says it won't last" says 'lasts until the next reboot'
check "... and is gone with the overlay" test "$(tvlink override)" = none
command rm -rf "$o"
}

t_hotspot() {
echo "== Setup hotspot (hwsim: the unit's Wi-Fi loses its network; wlan2 in the ap namespace is a phone)"
logs=(-u tvlink-hotspot -u NetworkManager)
wifi_up
board_up
session
client_off() { # the phone leaves; wlan2 is the hidden network's access point again
  local pid
  pid=$(cat /run/tvlink-test-phone.pid 2>/dev/null) && kill "$pid" 2>/dev/null
  [ -z "$pid" ] || within 10 no kill -0 "$pid" 2>/dev/null # wlan2 free again before hostapd takes it
  command rm -f /run/tvlink-test-phone.pid
  ip netns exec ap ip addr flush dev wlan2
  ip netns exec ap ip addr add 198.51.100.1/24 dev wlan2
  kill -0 "$(cat /run/ap2.pid 2>/dev/null)" 2>/dev/null ||
    ip netns exec ap hostapd -B -P /run/ap2.pid /run/ap2.conf >/dev/null
}
client_off # left by an earlier run
hotspot_up() { nmcli -t -f NAME connection show --active | grep -qx tvlink-hotspot; }
hs() { python3 -c 'import json, sys
t = open("/run/tvlink/status.js").read()
print((json.loads(t[t.index("(") + 1:t.rindex(")")])["hotspot"] or {}).get(sys.argv[1], ""))' "$1"; }
web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-hotspot >/dev/null
web -H "X-CSRF-Token: $t" -d "{\"name\": \"vm-hotspot\", \"password\": \"$PASSWORD\"}" /api/tokens >/dev/null
token=$(field token)
since=$(date '+%F %T')
nic=$(ip -4 route show default | awk '$5 !~ /^wl/ {print $5; exit}')
cmdlines "$c/cmdlines" &
sampler=$!
tvlink set HOTSPOT=1 HOTSPOT_MIN=1 WIFI1_SSID=tvlink-gone WIFI2_SSID= WIFI2_PSK= >/dev/null
ip route del default dev "$nic" # and Ethernet out
check "no network: the hotspot starts after HOTSPOT_MIN" within 150 hotspot_up
kill "$sampler" && wait "$sampler" 2>/dev/null
ssid() { [ "$(iw dev wlan0 info | sed -n 's/^[[:space:]]*ssid //p')" = "tvlink-$(hostname)" ]; }
check "... named after the host" within 10 ssid
check "... WPA2" test "$(nmcli -g 802-11-wireless-security.key-mgmt connection show tvlink-hotspot)" = wpa-psk
hs_is() { [ "$(hs ssid)" = "$1" ]; }
check "... in status.js for the splash" within 70 hs_is "tvlink-$(hostname)"
ssid=$(hs ssid) psk=$(hs password)
check "... a new password, 12 characters" grep -qE '^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$' <<<"$psk"
check "... given to nmcli in a file" grep -q 'nmcli -w 30 connection up tvlink-hotspot passwd-file ' "$c/cmdlines"
check "... on no command line" quiet test "$(grep -cF -- "$psk" "$c/cmdlines")" = 0
command rm -f "$c/cmdlines"
check "... and the console's address" test "$(hs url)" = http://10.42.0.1
check "... root's, for the kiosk's group only" test "$(stat -c '%U %G %a' /run/tvlink-hotspot/state)" = "root kiosk 640"
web /wifi >/dev/null
check "... the console's Network page shows them" grep -q "$psk" "$c/body"
systemctl stop tvlink-test-board
systemctl restart tvlink
bar() { tvlink screenshot >/dev/null 2>&1 && near "$(img "$SCREEN" 960 62)" f4f6f8; }
check "... across the top of the splash" within 60 bar
systemd-run -q --unit tvlink-test-board python3 -m http.server 8080 --bind 127.0.0.1 --directory /run/board
kill "$(cat /run/ap2.pid)" && sleep 1
printf 'ctrl_interface=/run/tvlink-test-wpa\nnetwork={\n ssid="%s"\n psk="%s"\n key_mgmt=WPA-PSK\n proto=RSN\n}\n' \
  "$ssid" "$psk" >/run/tvlink-test-phone.conf
ip netns exec ap ip addr flush dev wlan2
ip netns exec ap wpa_supplicant -B -i wlan2 -c /run/tvlink-test-phone.conf -P /run/tvlink-test-phone.pid >/dev/null
phone_joined() { ip netns exec ap iw dev wlan2 link | grep -q "SSID: $ssid"; }
check "a phone joins with the password from status.js" within 30 phone_joined
# Once, in the foreground, keeping the address, with no hooks (they would rewrite the VM's own resolv.conf)
ip netns exec ap dhcpcd -1 -4 -p -B -f /dev/null -c /bin/true -t 30 wlan2 >/dev/null 2>&1
phone_addr() { ip netns exec ap ip -4 addr show wlan2 | grep -q 'inet 10[.]42[.]0[.]'; }
check "... gets an address from it" phone_addr
check "... and reaches the console's login page" test "$(ip netns exec ap curl -s -m 10 -o /dev/null -w '%{http_code}' \
  http://10.42.0.1/login)" = 200
# The working network through the console, over the hotspot: the hotspot makes way, so the answer may not arrive
ip netns exec ap curl -s -m 20 -o /dev/null -H "Authorization: Bearer $token" -d '{"WIFI1_SSID": "tvlink-open"}' \
  http://10.42.0.1/api/settings
check "a working network set through it: the hotspot stops" within 30 no hotspot_up
check "... the unit joins it" within 90 on_wifi tvlink-wifi1
check "... the splash forgets it" within 70 hs_is ""
check "the password is in no log" quiet test "$(journalctl -q --since "$since" | grep -c -F "$psk")" = 0
check "tvlink's logs don't name the network" quiet test "$(journalctl -q --since "$since" -u tvlink-hotspot -t tvlink \
  | grep -c -F "$ssid")" = 0
client_off
command rm -f /run/tvlink-test-phone.conf
web -H "X-CSRF-Token: $t" -X DELETE /api/tokens/vm-hotspot >/dev/null
tvlink set HOTSPOT=0 HOTSPOT_MIN=5 WIFI2_SSID=tvlink-hidden WIFI2_PSK=correct-horse-2 >/dev/null
networkctl reconfigure "$nic"
}

t_reset() {
echo "== Factory reset"
logs=(-u tvlink-console)
session
net=$(tvlink show | grep -E '^(WIFI|HOTSPOT|NTP_SERVER)')
printf "SLIDE_SECONDS=20\nALERT_URL=https://example.com/hook\n" | hush tvlink set --stdin
mkdir -p /var/lib/tvlink/ir && touch /var/lib/tvlink/ir/on
tvlink override on 1h >/dev/null
tvlink updates pause >/dev/null
printf '/dev/root / overlay rw 0 0\n' >"$c/mounts"
out=$(TVLINK_MOUNTS=$c/mounts tvlink factory-reset 2>&1)
check "refused under the read-only root" says 'read-only root is on'
check "... nothing changed" grep -qx SLIDE_SECONDS=20 <(tvlink show)
web /actions >/dev/null && t=$(csrf)
check "Actions: refused without the password again" test "$(web -d "csrf=$t" -d reset=1 -d password=x /actions)" = 303
check "... nothing changed" grep -qx SLIDE_SECONDS=20 <(tvlink show)
check "Actions: reset with the password again" test "$(web -d "csrf=$t" -d reset=1 -d password="$PASSWORD" \
  /actions)" = 303
check "... settings back to the defaults" grep -qx SLIDE_SECONDS=10 <(tvlink show)
check "... ALERT_URL cleared" grep -qx ALERT_URL= <(tvlink show)
check "... Wi-Fi, hotspot and NTP kept" test "$(tvlink show | grep -E '^(WIFI|HOTSPOT|NTP_SERVER)')" = "$net"
check "... learned IR codes, override and paused updates gone" no test -e /var/lib/tvlink/ir -o \
  -e /var/lib/tvlink/override -o -e /var/lib/tvlink/updates-paused
check "... the console password kept" test -e /var/lib/tvlink-console/password
check "... the session still works" test "$(web /actions)" = 200
out=$(tvlink factory-reset --console)
check "--console: the password goes" no test -e /var/lib/tvlink-console/password
check "... the claim code on the splash" within 70 grep -q '"claim":"[A-Z0-9]' "$STATUS"
login
check "... claimed again: logs in" test "$(web /actions)" = 200
board_up
}

[ $# -gt 0 ] || { read -ra sections <<<"$all" && set -- "${sections[@]}"; }
for s in "$@"; do "t_$s"; done

echo "== ${#failed[@]} failed"
[ ${#failed[@]} = 0 ] || printf '  %s\n' "${failed[@]}"
[ ${#failed[@]} = 0 ]
