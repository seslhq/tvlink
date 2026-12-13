# Setup

## Hardware

- Raspberry Pi 5: 2 GB for a heavy live dashboard (eg Grafana, Power BI), 1 GB for light pages and local content.
  Check doctor's `Memory:` line after an hour on the real page: over 300 MB free.
- Official 27 W USB-C power supply in a wall socket, never a TV's USB port (undervoltage is the most common cause of
  a flaky Pi).
- Official Active Cooler: behind a TV the Pi throttles without it.
- High-endurance A2 microSD card, 32 GB.
- Micro-HDMI to HDMI cable, in HDMI0 (the port next to the USB-C power socket).
- The official rechargeable RTC battery, on any unit left alone with `schedule` or `motion` (it keeps the clock across
  power cuts: without it, a power cut while NTP can't be reached leaves the TV on day and night). Turn on charging
  for that rechargeable cell only: `dtparam=rtc_bbat_vchg=3000000` in `/boot/firmware/config.txt`. A third-party
  battery box with a CR2032 (not rechargeable) also works: leave that line out, as charging a CR2032 can damage it.
  Check after a power cut with `sudo hwclock -r` before the network is back.
- Optional: a motion sensor, an IR LED and receiver (below). PoE needs a third-party Pi 5 PoE+ HAT that clears the
  Active Cooler.
- A spare set (Pi, card, power supply, cable) for every handful of units.

## Provisioning a unit

Image every unit fresh; never clone a configured card (clones share SSH host keys and the remote access identity).

1. In Raspberry Pi Imager 2 or later pick Raspberry Pi 5, then Raspberry Pi OS Lite (64-bit), Trixie. In its
   settings set:
   - the hostname, which is also the label on the unit (eg `tv-lobby-01`): different on every unit;
   - a user (eg `ops`, any name but `kiosk`, which tvlink uses for the browser) with a strong password: the same
     user on every unit. The password is only for `sudo` and a keyboard on the Pi, never for SSH;
   - the time zone of the site (on-hours use Pi local time);
   - Wi-Fi if there is no Ethernet;
   - SSH with public-key authentication only, with your key: the same key on every unit.

   Imager keeps these settings, so the next card needs only its hostname changed ([credentials](#credentials)).
2. Boot the Pi with a TV attached and install tvlink from a shell on it (eg `ssh <user>@tv-lobby-01.local`, `<user>`
   being the Imager user):

   ```bash
   curl -fsSL https://raw.githubusercontent.com/seslhq/tvlink/main/get.sh | sudo bash
   ```

   It downloads `main` from GitHub over HTTPS into a temporary folder, unpacks it whole, runs its `install.sh` and
   cleans up. `... | sudo bash -s -- <commit>` installs a commit (or a branch or tag, eg `feature/x`) instead.
   Only Raspberry Pi OS Lite trixie 64-bit goes on without `--force`: it is told from plain Debian (which it also
   calls itself) by its Raspberry Pi repo, `archive.raspberrypi.com`, in the apt sources. Anything else, plain Debian
   trixie included, is refused unless given `--force`. Or install from a clone on your computer:

   ```bash
   git clone https://github.com/seslhq/tvlink
   scp -r tvlink <user>@tv-lobby-01.local:
   ssh -t <user>@tv-lobby-01.local sudo ./tvlink/install.sh
   ```

3. Claim the console: open `http://tv-lobby-01.local` on a phone or laptop on the same network (an SSH login prints
   the address too), enter the code the TV shows (or `sudo tvlink console claim` prints) and choose its password
   ([console](console.md)). The code works
   for an hour after the unit starts; later, restart the unit or run `sudo tvlink console claim` for a new one.
4. Set the page in the console's Settings, or `sudo tvlink set BOARD_URL=https://...`; leave it blank for local
   content only ([configuration](configuration.md)). It must show with no sign-in and refresh its own data
   ([the board link](configuration.md#the-board-link)).
5. Set up the TV's menus ([below](#tv-settings-and-hdmi-cec)): HDMI-CEC on, Auto Power Off and eco standby off. Then
   test it: `sudo tvlink off`, wait 10 s, `sudo tvlink on`, then `tvlink status` should say `on`. If not, see the CEC
   section below. On a CEC TV someone may switch to another input, set `INPUT_RETURN` (eg 10 minutes).
6. Alerts and updates, for a unit left alone ([configuration](configuration.md#alerts)): `ALERT_URL` on stdin, then
   `sudo tvlink alert test`; `HEARTBEAT_URL` (or a tunnel with Cloudflare's Tunnel Health Alert); `UPDATE_DAY` a
   weekday, and `AUTO_UPDATE` chosen on purpose: `1` with alerts on, or a written plan to update by hand.
7. Break-glass access: `rpi-connect on`, then `rpi-connect signin` with a shared fleet Raspberry Pi ID (2FA on),
   never a personal one.
8. `sudo reboot`. Check the page comes up and `rpi-connect status` shows signed in, then label the unit with its
   hostname, and go through [before you leave](#before-you-leave).

### Set up on a bench

For a site whose network you can't reach (no SSH or console there), do it all before the unit leaves, on Ethernet:

1. Steps 1 and 2 above. Put the site's Wi-Fi in on stdin (`printf 'WIFI1_SSID=...\nWIFI1_PSK=...\n' | sudo tvlink
   set --stdin`), and `HOTSPOT=1` if it may change.
2. The tunnel, its hostname and Access in front of it ([Cloudflare](cloudflare.md)), then the token on stdin.
   `tvlink doctor` says `Tunnel: connected`. In Cloudflare's Notifications, a Tunnel Health Alert for it.
3. Claim the console at `https://HOST`, with the code from `sudo tvlink console claim`; never ship one unclaimed.
4. The page, `NTP_SERVER` if the site blocks public time servers, step 6 above (alerts, heartbeat, updates), the
   unit on the fleet, and Raspberry Pi Connect.
5. The read-only root last, if wanted: it freezes the tunnel token and API tokens.
6. Reboot, and check from another network (eg a phone off Wi-Fi): Access, the login, and Status saying the tunnel is
   connected. Ask the site for outbound UDP or TCP 7844 to Cloudflare, HTTPS to the page, and NTP.

### Before you leave

A unit that will be left alone, on site with `sudo tvlink doctor` and the console:

- `Console:` not shown (claimed), and the console's Status screenshot shows the board, not a login, after a
  `sudo tvlink reboot`.
- `Clock synced: yes`, with the site's zone; the RTC battery fitted on `schedule` or `motion`.
- `Alerts:` a host, and `sudo tvlink alert test` arrived; a heartbeat host, or `Tunnel: connected` with Cloudflare's
  Tunnel Health Alert.
- On Wi-Fi only: `HOTSPOT=1`, and `WIFI2_SSID` set to a second network if the site has one.
- `Pi heat:` under 75 °C with `throttled=0x0`; `Memory:` over 300 MB free with the real page up an hour.
- `Rollback to:` an earlier version (or none on a unit installed once), and `Updates:` not paused, on a weekday.
- The TV's menus photographed (CEC on, Auto Power Off off), then the plug pulled once: the TV and the page come back
  by themselves.

## Credentials

Three are logins, for people; the rest are keys one machine gives another, and only exist with the tunnel or the
fleet. A unit on the local network without a fleet has only the first three.

| Credential | Guards | Set | If lost or leaked |
| --- | --- | --- | --- |
| SSH key | SSH to the Pi | In Imager, once for every unit | Add a new key to `~/.ssh/authorized_keys` over Raspberry Pi Connect (step 7), or reflash |
| Linux password | `sudo`, and a keyboard on the Pi | In Imager, once for every unit | Leaked: `passwd` on the Pi. Lost: reflash (copy `tvlink.conf` off the card's boot partition first to keep its settings) |
| Console password | The unit's console, which reaches root through a fixed list of commands | When claiming the console | `sudo tvlink console reset`, then claim it again; `--tokens` revokes its API tokens too |
| Tunnel token | cloudflared connecting the unit to Cloudflare; not a login | Pasted once in Settings | Refresh it on the tunnel in Cloudflare, then paste the new one ([Cloudflare](cloudflare.md)) |
| API token | The fleet console, or a script, driving the unit | The fleet makes its own when a unit is added with its console password; for a script, API Tokens (at the foot of Settings) | Revoke it on the unit's API Tokens page; for the fleet, Edit the unit with its console password ([fleet](fleet.md)) |
| Access service token | The fleet console getting past Cloudflare Access | Once for the whole fleet | Rotate it in Cloudflare, then set the new secret once on the fleet's Units page ([Cloudflare](cloudflare.md#a-service-token-for-the-fleet-console)) |

Keep the console password apart from the Linux password: the console is reached over the network (the local network,
the setup hotspot, the tunnel), so a console password taken there would also give SSH and `sudo`.

## TV settings and HDMI-CEC

tvlink drives the TV with `cec-ctl` over the Pi 5's built-in CEC. Test every TV model before buying more of it:
`sudo tvlink off`, `sudo tvlink on` (note how long the picture takes), and `tvlink status` answering `on` or
`standby`. A model that fails can use infrared (below) or the HDMI signal (`POWER_METHOD=signal`, for a TV that sleeps
without a signal and wakes with one), or `POWER_METHOD=none` with `POWER_MODE=always` or `manual`, relying on its own
settings ([power methods](configuration.md#power-methods)).

CEC is usually off by default and has a brand name in the TV menu: Samsung Anynet+, LG SimpLink, Sony BRAVIA Sync,
Panasonic VIERA Link, Philips EasyLink, Toshiba CE-Link or REGZA Link; Hisense and TCL usually HDMI-CEC or T-Link.

Set once in each TV's menu, and photograph the settings for the site record:

- CEC on (the brand name above).
- Auto standby off (often Auto Power Off, after 4 hours without the remote), except in `manual` mode. Left on, the
  screen goes dark each time until the Pi wakes it: about half a minute by CEC or IR when the TV drops its HDMI link,
  else up to 5 min (CEC), and never with `signal` (`tvlink logs power` says when).
- No-signal auto-off long or off; power-on input: last input or HDMI 1.
- Power state after a power cut: on, or last state.
- Picture size: Just Scan, Screen Fit or 1:1 (overscan off), so nothing at the edges is cut off.
- Energy saving on, backlight about 60%, store or demo mode off, on-screen notifications off.
- An air gap behind the TV, and the Pi out of the TV's exhaust. Buy LCD, not OLED (burn-in), where you can.
- On an OLED: keep the TV's own pixel shift, pixel refresh and logo (static area) dimming on, turn OLED light down
  for signage, and check the TV really goes to standby every day (`tvlink status` says `standby` off-hours): the
  panel runs its compensation in standby, and tvlink alerts when standby fails for 30 min. tvlink moves the page a
  few pixels too (`SCREEN_SHIFT`, [the screen](configuration.md#the-screen)).

Some TVs drop HDMI hotplug in standby. The Pi then has no CEC address, and only a wake can still get through:
`tvlink on` sends it from the unregistered address. If the picture comes back at the wrong mode after a wake, the
kiosk sets `RESOLUTION` again within 30 s.

A TV that drops hotplug in standby, sits on another input, or is off when the Pi boots can leave the Pi with no
screen or the wrong modes. Without a screen the kiosk waits (`No TV on HDMI` in its log) and starts the board once the
TV connects. With the TV on and showing the Pi, keep its EDID and ignore hotplug, then reboot:

```bash
sudo tvlink edid capture
sudo tvlink set HDMI_FORCE_HOTPLUG=1
sudo reboot
```

`sudo tvlink doctor` shows both on its `HDMI at boot` line; `sudo tvlink edid clear` and `HDMI_FORCE_HOTPLUG=0` undo
them. The EDID goes to `/lib/firmware/edid/` and into the initramfs, so a display driver loaded from it finds it too.

## Motion sensor

For `POWER_MODE=motion` or `manual+motion` ([power modes](configuration.md#power-modes)).

- An HC-SR501 PIR module: VCC to pin 2 (5 V), GND to pin 6, OUT to pin 11 (GPIO17). Set its delay pot to minimum
  (the Pi times `IDLE_MIN`) and its jumper to repeat trigger. Mount it near the entry, facing into the room, away from
  the TV, vents and windows.
- Where people sit still, an HLK-LD2410 mmWave sensor on the same pins (5 V, at least 200 mA): it holds its output
  high while anyone is present.
- A missing gpiozero or a bad pin is logged and `sudo tvlink doctor` shows it; an unwired sensor just reads no
  motion. Either way `motion` keeps its on-hours and `manual+motion` acts as `manual`. With `POWER_METHOD=ir` the
  sensor can't share a GPIO with the IR LED or receiver: `tvlink set` refuses it.

## IR transmitter and receiver

For `POWER_METHOD=ir` ([power methods](configuration.md#power-methods)). Turn off the Pi before wiring.

- Transmitter: a 940 nm IR LED, driven by an NPN transistor (eg 2N2222 or BC337), since a GPIO gives too little
  current. GPIO18 (pin 12) through 1 kΩ to the base; emitter to GND (pin 14); 5 V (pin 4) through 68 Ω to the LED's
  anode, its cathode to the collector (about 50 mA pulses). Put the LED a few centimetres from the TV's IR window, or
  on a lead taped beside it, pointing in.
- Receiver, only to learn codes: a 38 kHz IR receiver module such as a TSOP38238, run from 3.3 V so its output is
  safe for the Pi: VS to 3.3 V (pin 17), GND to pin 20, OUT to GPIO23 (pin 16).
- Other pins: `IR_TX_PIN` and `IR_RX_PIN` (BCM numbers); blank `IR_RX_PIN` for no receiver.

Then set it up and reboot (the overlays go in `config.txt`):

```bash
sudo tvlink set POWER_METHOD=ir IR_CODES=samsung   # or lg, sony, toshiba, or learned
sudo reboot
sudo tvlink ir test off; sudo tvlink ir test on      # the TV should follow each
```

To learn codes instead: `sudo tvlink ir learn on`, press the remote's power on button at the receiver, then the same
for `off`, then `sudo tvlink set IR_CODES=learned`. Learn discrete power on and power off buttons (a universal or
hotel remote often has them); a single power toggle can't work, since the Pi can't see which way the TV went. Learned
codes are in `/var/lib/tvlink/ir/` (root only, on the card's root partition). Keys of the console's Remote the brand
has no code for are learned the same way, eg `sudo tvlink ir learn home`.
