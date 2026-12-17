# Changelog

What changed for the people who use tvlink, newest first. Each entry names the commit it shipped in; the console
shows this file on its Changelog page.

<!--
WRITING AN ENTRY (tvlink-console's self-test and CI check the shape)
 1. ## Title     Title Case, no full stop. Names what sets the entry apart from its neighbours, not its biggest item.
 2. `commit`, date  The last commit of the group (7 characters) and its day (git log --date=short). Newest first.
 3. Summary      One sentence, two at most, 40 words at most: what someone running a TV gets, not what was built.
 4. Changes      "- New: ", "- Improved: ", "- Fixed: ", in that order; 36 words at most; wrapped lines indented two.

WHAT EARNS A LINE
 - Something a person sees or uses: the TV's screen, a console page, tab or button, a tvlink.conf setting, a tvlink
   command, an alert, how a unit installs or updates. Out: audits, refactors, tests, CI, docs only, and hardening
   nobody would notice, unless it fixes something a person did see.
 - One line per thing: merge lines that say the same thing; never repeat an earlier entry.
 - True today: a line about something since changed or removed is corrected in place.
 - Plain words, the console's own labels. **bold** the feature a line is about, once; *italic* an exact on-screen
   label; `code` a setting, command or value. No links.
-->

## Back to the Board After a Power Cut

`39eb44e`, 2026-12-17

A TV left on another input is switched back even when the unit restarts without network time.

- Fixed: **Input return** no longer waits for the clock to be set after a power cut; it works all day
  until then, unless an override is on file.

## The Mark in the Tab

`b55fe9f`, 2026-12-16

Console tabs now carry tvlink's mark, so they are easy to find among others.

- Improved: the browser tab shows the header's screen mark, dark or light to match the browser.

## A Fresh Start Without the Imager

`345bf05`, 2026-12-16

A unit can go back to a fresh install's settings from the console, staying on its network and reachable.

- New: **Factory Reset** on *Actions*, with the password again: every setting back to its default and the unit's
  saved state cleared, keeping Wi-Fi, NTP, the tunnel and the console's password, unless ticked.
- New: `sudo tvlink factory-reset`, with `--console` and `--network` to clear those too.

## An Update You Can Watch

`b2b4446`, 2026-12-16

Starting an update from the console now shows that it is installing, then how it went.

- Improved: **Update** waits with *Installing* until the install is done, then shows *Last install* (installed, or
  failed and put back); where the restart logged you out, it goes to the login page.

## The Connection on Show

`6b63356`, 2026-12-16

The console now says whether a unit is on Ethernet or Wi-Fi, and which network.

- New: **Network** on *Status*, and *Connected now* on the *Network* page: eg `Wired (eth0)` or `Wi-Fi Office
  (wlan0)`, from the unit itself and through the fleet console.

## Ready to Be Left Alone

`4dc1106`, 2026-12-13

A unit left on its own now says when the board is off screen, the TV won't turn on, or updates stall, and a
heartbeat tells you when it is off altogether.

- New: **Alerts** when the board has been off screen for 10 min (saying what the TV shows), the TV won't turn on, the
  clock hasn't synced, or OS updates have stalled for 14 days.
- New: **Heartbeat URL** (`HEARTBEAT_URL`): fetched every 5 min, so a check such as healthchecks.io alerts when a unit
  is off or offline.
- New: `tvlink doctor` shows the time zone, the heartbeat, and a console not yet claimed.
- Improved: a new page too heavy to load beside the old one goes through the splash instead of waiting for the
  nightly reboot.
- Improved: pages can't ask for notifications or the location, and **Rollback** keeps the earlier version when the
  same version is installed again.
- Improved: **Run Hours** are saved hourly on the root and daily on the boot partition, which a power cut can't
  damage as easily.

## A Report for Bug Reports

`56e894c`, 2026-12-12

One file with a unit's health, settings and logs, ready to send to whoever looks after tvlink, passwords and keys
hidden.

- New: **Download Report** on *Logs* (and `sudo tvlink report`): health, settings, every log, this boot's warnings and
  the end of the boot before, with Wi-Fi passwords, tokens and links' keys hidden.

## Input Switches Left Alone

`6b63e10`, 2026-12-12

Switching the TV to another input no longer counts as the TV turning off.

- Fixed: **TV power** no longer wakes the TV, or logs that it went off, when someone switches inputs and the
  board's HDMI link drops for a moment (seen on a Samsung).

## A Remote on Actions

`82349cb`, 2026-12-12

The TV can be switched to the board, or worked like its own remote, from the console's Actions page.

- New: **Show This Unit** on *Actions* (CEC) switches the TV to the board at once, from any other input.
- New: a **Remote** on *Actions* with infrared: arrows, *OK*, *Back*, *Home*, *Menu*, volume, *Mute* and *Input*,
  built in for Samsung, LG, Sony and Toshiba, or learned from the TV's remote (`tvlink ir learn KEY`).

## Hour Meters

`65fcde4`, 2026-12-11

Each unit counts its hours like an engine's hour meter, and knows which TV it is plugged into.

- New: **Run Hours** and **TV On Hours** on *Status*, the fleet's cards and `/api/status`, kept on the SD card
  through reboots and the read-only root.
- New: **TV Model** and *Earlier TVs* on *Status*, from the TV's EDID (maker, model, serial), with an alert when
  another TV is plugged in.

## Back to the Board

`7a2ef5b`, 2026-12-11

A TV left on another device's input in on-hours goes back to the board by itself after a while.

- New: **Input Return** (`INPUT_RETURN`, Settings, *TV Power*, CEC only) takes the TV back after that many minutes
  on another input; an override, or the end of on-hours, starts the wait over.

## Updates Itself Overnight

`869b63d`, 2026-12-11

A unit can install tvlink's newest version by itself, on its update day, once every check on it has passed.

- New: **Auto-update** (`AUTO_UPDATE`, Settings, *Maintenance*) installs `main` at 02:00 on `UPDATE_DAY`, alerting
  as it starts; a version that failed or was rolled back is skipped until a newer one comes.

## Managed From Anywhere

`d1e0377`, 2026-12-11

Units behind a Cloudflare Tunnel can be set up, changed and kept safe from afar, with fewer ways to lose one.

- New: **Edit** on the fleet's Units changes a unit in place, and *New Access client secret* sets a rotated Cloudflare
  Access secret for every unit using it.
- New: **Status** and the fleet's Overview flag a unit reached through its tunnel without Cloudflare Access.
- New: a **bench checklist** in the setup guide, and claiming a console through its tunnel.
- Improved: a change that takes over 80 s answers that it is still applying, rather than a Cloudflare error; how it
  ended shows in Logs.
- Improved: a Wi-Fi or tunnel change answers before the connection restarts, and a bad value is refused at once.
- Improved: the way back after a Wi-Fi or tunnel change needs a steady link, survives a cut SSH session, and frees
  the radio from the setup hotspot.
- Fixed: with the read-only root on, a unit refuses new API tokens, so a fleet can't add it and lose it at the
  next reboot.
- Fixed: `tvlink doctor` says when a `TUNNEL_TOKEN` line in tvlink.conf is ignored and readable from the card.

## Badges in Title Case

`215e349`, 2026-12-11

The badge on the TV reads like every other label.

- Fixed: the **badge** says *Clock Not Set*, *Board Not Found*, *Offline, Showing* and *Offline, From*, in Title Case
  like *Live* and *Cached*.

## Problems First in the Fleet

`fe2a761`, 2026-12-11

The fleet's Overview counts units by state, puts the ones needing a look first, and can stay open on a screen.

- New: *Wall View* (`/?wall=1`) loads the Overview again every minute; screenshots are kept by the browser meanwhile.
- Improved: **Overview** opens with a count by state, lists Unreachable and warnings first, and shows what each unit
  is showing: its board's host or its local content.
- Improved: **Units** shows when each unit last answered, and a slow unit is no longer shown as Unreachable.

## Tokens Out of the Way

`1d94eae`, 2026-12-11

API tokens move off the menu to the foot of Settings, and say which fleet uses each.

- Improved: **API Tokens** opens from Settings; each token shows who uses it, a fleet's own named *The fleet on* its
  server, and Revoke warns that a fleet using it needs the unit added again.
- Improved: the fleet's *New Unit* asks for the console password; *Use an API token instead* holds the token field.

## Saved Networks at a Glance

`919af6d`, 2026-12-11

The Network page lists the networks the unit joins, in order, with the one it is on marked, and removes one safely.

- New: **Network** lists *Saved Networks*: Network 1, Network 2, then any set in Imager, the one in use marked
  *Connected*; *Remove* asks first, warning when it is the one in use.
- Improved: a new network name needs its own password, or *Clear* for an open one; Wi-Fi Country sits under *More*.

## A Clearer Settings Page

`f1863a3`, 2026-12-11

Settings says what the TV shows now and in what order it picks, and keeps rarely used and unused settings out of
the way.

- Improved: **Settings** opens Board with *On screen*, spells out the board, local content and last good screen order,
  and offers Resolution as a list with 1920x1080 recommended.
- Improved: links run the width of their section; switches line up with the fields beside them, saying On or Off.
- Improved: a setting that does nothing with the others is dimmed, saying what it needs; rarely changed ones sit
  under *More*, with a *Reboot to apply* tag.

## Back On Within Seconds

`14fd292`, 2026-12-11

A TV that turns itself off during on-hours comes back within a minute instead of five.

- Improved: **TV power** wakes a TV that drops its HDMI link in on-hours within 40 s, by CEC or IR; twice in a day,
  `tvlink logs power` says to turn off its Auto Power Off.

## Stronger Console Passwords

`ed60dd5`, 2026-12-11

A new console password follows NIST's current advice: longer, any characters you like, and nothing easy to guess.

- Improved: **Claiming** a unit or fleet console asks for a password of 15 to 256 characters and refuses a common
  one, a run or repeat, or the unit's name. A password set before still logs in.

## Settings Save Themselves

`f0780eb`, 2026-12-11

Each setting saves as it changes, so there is no Save button to press.

- Improved: **Settings** save as they change: a switch at once, a list or time a moment later, text when you leave
  it. A note says it saved, or why not; *Clear* on a secret asks first.

## A Tidier Settings Page

`64cebce`, 2026-12-11

Settings come in sections, on and off settings are switches, and the day a unit takes OS updates can be set there.

- New: **Update Day** in Settings: blank takes OS updates every night, a day takes them weekly, days after the
  canaries.
- Improved: **Settings** come in sections (Board, Local Content, Screen, TV Power, Remote Access and Alerts,
  Maintenance), with a switch for each on and off setting, a time picker for times and *Save* always in view.
- Improved: The **Logs** page leaves out Chromium's start-up noise.

## Zone Codes and Fewer Tokens to Copy

`f874fc3`, 2026-12-11

Every time says which zone it is in, and adding a unit to the fleet takes its console password instead of a token.

- New: The fleet's **New Unit** takes the unit's *Console Password*: the fleet makes its own API token on the unit
  and keeps no password. Pasting a token still works.
- Improved: **Times** on the TV, the console, `tvlink doctor` and alerts carry the zone's code, eg *Taken 14:17:29
  AEDT*.

## A Changelog Page

`0c748e1`, 2026-12-11

The console says what changed in each update, and the Wi-Fi page is now called Network.

- New: A **Changelog** page in the console lists what changed, newest first, and marks the commit this unit runs.
- Improved: The console's *Wi-Fi* page is now **Network**, as it holds the setup hotspot too.

## OLED Burn-In Care

`9741d82`, 2026-12-11

For OLED TVs that show one page all day: the page drifts a few pixels, a steady badge dims, and an alert says when the
TV stops going to standby.

- New: **Screen shift**: the page and the splash move up to 3 px every 3 min, so no pixel holds one image all day. On by
  default; set *Screen Shift* to `0` if edge pixels matter.
- New: With *Screen Shift* on, a **steady badge dims**: a live badge unchanged for a minute fades to 45% and comes back
  at once when it changes.
- New: A **standby alert** when the TV has not answered a standby command for 30 min, since OLED panels run their
  compensation in standby.

## How Far Behind, and Logs That Outlast a Reboot

`65e2860`, 2026-12-11

See how far behind `main` a unit is before you update, and read last night's logs after the reboot.

- Improved: The **version** is now the commit alone, eg `66cd5b5`, shown as *Commit* on the *Status* page; a unit
  installed from a copied folder shows `dev`.
- Improved: The *Update* page's **update check** names the latest commit on main with its subject and local time, and
  says how many commits behind the unit is.
- Improved: **Logs survive a reboot** (2 weeks, 48 MB at most), so `tvlink logs` and the console's *Logs* page show the
  night before the 03:30 reboot or a crash. Not while the read-only root is on.

## Pi Heat and Alerts

`bad8f2e`, 2026-12-11

See how hot each Pi runs, and get a message in Slack, Discord or ntfy when a unit needs a look.

- New: **Pi heat** on the *Status* page, the fleet's *Overview* and `tvlink doctor`: temperature and fan speed, amber
  when hot, red when throttling or underpowered.
- New: **Alerts**: set *Alert URL* (`ALERT_URL`) to a webhook for heat, undervoltage, a kiosk crashing in a loop, a
  tunnel down or a failed install; repeated daily while it lasts, and once when back to normal.
- New: A **test alert**: *Send Test Alert* beside *Alert URL* in *Settings*, or `sudo tvlink alert test`, says whether
  it got through and, if not, why.

## Setup Hints and a Cleaner Screen

`e737566`, 2026-12-11

An SSH login points to the console, times can be typed the short way, the cursor is gone, and a TV that is off at start
no longer upsets the browser.

- New: An **SSH login** shows the console's address (by name and IP), the version, whether it is claimed yet, and the
  commands for health and logs.
- Improved: **Times** for *TV On*, *TV Off* and *Browser Restart* can be typed `2200`, `600` or `6:00`, and are saved as
  `22:00` and `06:00`.
- Improved: **No mouse cursor** on the TV on any page, even with a mouse plugged in.
- Fixed: With the TV off or in standby when the Pi starts, the kiosk now **waits for a TV on HDMI** and starts the page
  once it connects, instead of restarting the browser every 35 s.

## Update and Roll Back From the Console

`87f8b9c`, 2026-12-10

The *Update* page finds the latest tvlink and installs it, rolls back, and pauses or holds OS updates; risky buttons ask
first in a dialog, and the *Logs* page covers much more.

- New: **Check for Updates** on the *Update* page asks GitHub where `main` is and, if the unit is behind, installs it
  once you confirm with the console password; `sudo tvlink update main` from a shell.
- New: **Roll Back** on the *Update* page puts back the release kept on the unit, with no download; rolling back again
  returns to the newer one.
- New: **OS Updates** on the *Update* page: *Pause Updates* or *Resume Updates*, and *Hold* or *Release* a package at
  its version.
- New: **More logs**: the *Logs* page adds *Tunnel*, *Console*, *Installs and OS Updates* and *Recovery (Watch, Nightly
  Reboot, Boot Files)*, and the network log names the connection in use.
- Improved: *Reboot*, *Revoke*, the read-only root's *Turn On* or *Turn Off*, *Update*, *Roll Back* and the fleet's
  *Remove* **ask first in a dialog** over the page.
- Improved: The **splash footer** says whether the unit is on *Wired* or *Wi-Fi*.
- Improved: The **kiosk log** leaves out the display server's start-up chatter, a screenful at each start.

## Units That Mend Themselves

`0c8e94c`, 2026-12-10

A unit that loses its tunnel, console or kiosk works its way back on its own, and a change that would cut it off is
undone.

- New: **Self-repair** every 5 min: a console or tunnel that runs but stops answering is restarted, and a kiosk that
  keeps failing to start reboots the unit, once a day at most.
- New: `NTP_SERVER` (*NTP Server* in *Settings*) sets the **time servers** where a network blocks public ones, applied
  at once and at each boot.
- New: **Rollback**: `sudo tvlink rollback` puts back the release installed before, and `sudo tvlink updates pause` or
  `sudo tvlink hold PACKAGE` pauses or holds OS updates.
- Improved: A **Wi-Fi or tunnel token change** that leaves a reachable unit unreachable for 2 min is put back by itself.
- Improved: The **nightly reboot** also runs while the tunnel is not connected, as the fault may be the unit's.
- Improved: An **install** also puts the old version back when the kiosk, or a tunnel that was connected, does not come
  back.
- Improved: HDMI and IR settings edited in tvlink.conf on another computer reach the **boot files** at the next start.

## Steadier Screenshots and Splash Footer

`c93cb01`, 2026-12-10

Small fixes to screenshots, the splash and what installs and `tvlink doctor` print.

- Fixed: **Screenshots**: *Take Screenshot* while a page is still loading keeps trying for 20 s instead of coming back
  with none.
- Fixed: The **splash footer** stays on one line: the version sits beside the project link, and a long name is cut
  short.
- Fixed: install.sh says *First install: set BOARD_URL if needed, then reboot* only on a **first install**, not on every
  update.
- Fixed: The **checksum message** in `tvlink update` is only *Checksum does not match* for a wrong SHA-256, and
  `tvlink doctor`'s Wi-Fi line no longer lists a bogus `lo` connection.

## Local Pages and a Waiting Splash

`a66c18c`, 2026-12-09

Local pages play and recover as they should, and a splash waiting on a failing page moves on as soon as the link is
fixed.

- Improved: `tvlink doctor` and the *Status* page list the **packages held back**.
- Fixed: Videos in a **local index.html** can seek, a file copied over with an older date shows at once, and text files
  are sent as UTF-8 without a `<meta charset>`.
- Fixed: A **local page** that crashes or freezes is recovered as the board is, and no longer delays the board's next
  try.
- Fixed: A new `BOARD_URL`, *Reload Page* or `tvlink reload` ends the **splash's wait** on *Can't Show the Board* at
  once.
- Fixed: The **fleet** says when a unit refuses the name it is reached by, and how to fix it: its IP, `NAME.local`, or
  `TVLINK_CONSOLE_HOSTS` on the unit.
- Fixed: **Override** leaves out *Until TV On or TV Off* where the power mode has no on-hours.
- Fixed: In `manual+motion`, a TV that fails to **wake** when someone arrives is tried again soon, and a forced-on TV
  stops being retried once its override ends.

## Retries for TV Power and Content Sync

`433d996`, 2026-12-09

The TV's on and off keep trying until they land, content syncs survive a failed try, and the fleet and *Status* pages
show the badge as the TV does.

- Improved: **TV power**: an on or off that does not get through is sent again after 30 s, 2, 5 and 15 min, then hourly;
  a TV that stops answering is woken but keeps its input.
- Improved: `tvlink set` refuses a `MOTION_PIN` that is an IR pin, and `tvlink doctor` shows the **motion sensor**.
- Improved: **Content sync** keeps files a failed try already fetched, and won't start when the card would drop below
  512 MB free.
- Improved: `tvlink doctor` and the *Status* page say when **OS updates** last ran, and warn after 14 days without them.
- Improved: The fleet's **Overview** and the *Status* page show the badge as the TV does, eg *Board Not Found* or *Clock
  not set*.
- Improved: The nightly OS updates never flash the **bootloader**; update it by hand if you need to.
- Fixed: The **read-only root** can't be turned on before the console is claimed, which would bring claim mode back at
  every boot.

## A Page That Backs Off

`beffcbd`, 2026-12-08

The screen stops flipping between a broken page and the splash, a unit with no network of its own reboots at night, and
settings and the setup hotspot are harder to get wrong.

- New: When a page answers but keeps failing in the browser, the splash says *Can't Show the Board* and **backs off**,
  trying again at the time shown, up to 30 min apart.
- Improved: A page that answers with a **server error** (5xx) goes back to the splash and returns by itself.
- Improved: The **nightly reboot** now runs while the unit's own network is down, as a reboot may bring it back.
- Improved: **tvlink.conf**: any bad value, not only `SOURCE` or `FIT`, a deleted key or a stray control character falls
  back to the default; Wi-Fi names and passwords are checked for length.
- Improved: `tvlink set` warns when a **secret** comes on the command line, which sudo logs, and about a plain http
  `BOARD_URL`.
- Improved: The **setup hotspot** tries the known networks every 30 min even with a phone joined, with a new password
  each time it comes back.

## A Safer Console Sign-In

`d7b6607`, 2026-12-08

Claiming and signing in to the console are harder to abuse and easier on the owner.

- Improved: The **claim code** works for an hour after the unit starts; restart it or run `sudo tvlink console claim`
  for a new one.
- Improved: *Update* and *New Token* ask for the **console password** again, and `sudo tvlink console reset --tokens`
  revokes every API token too.
- Improved: A browser you have logged in with is never **locked out** by others' wrong guesses, and the login and claim
  pages warn when the password crosses the network unencrypted.
- Improved: The console answers only to the unit's **own names** and addresses (add others with `TVLINK_CONSOLE_HOSTS`),
  and the fleet takes an `http://` unit only with *Plain HTTP* ticked.

## Installs That Put Themselves Back

`a4b1bd2`, 2026-12-08

An install cut short or gone wrong leaves the unit on the version it had, and the *Status* page says how the last one
went.

- New: `tvlink doctor` and the *Status* page show the **last install**: when, which version, and whether it worked or
  was put back.
- Improved: An **install** that fails, or whose console does not stay up, puts the previous version back; a power cut
  mid-install leaves whole files.
- Improved: The *Update* page and `tvlink update` take the **commit** alone, not only its archive URL.
- Improved: While an install runs, that night's **nightly reboot** is skipped, *Reboot* is refused, and a settings
  change waits for it.
- Improved: A **local index.html** is served by the unit, not from `file://`, so it can't read the unit's files: link to
  files beside it with relative links.

## Commit-Stamped Versions

`8c93928`, 2026-12-04

Each unit says which commit it runs, the console is quicker, and a first install copes with a busy package manager.

- New: The **version** in `tvlink doctor`, the console, the fleet and the splash names the commit the unit was installed
  from.
- New: *New Token* on the *API Tokens* page opens its own page, where the **token** is shown once.
- Improved: The console's *Status* and *Logs* pages **load faster**.
- Improved: A **first install** waits up to 5 min for apt, which is busy at first boot, instead of failing.
- Fixed: **Settings** saved from two places at once take turns, so neither is lost.
- Fixed: A bad `SOURCE` or `FIT` in tvlink.conf falls back to its default.

## Setup Hotspot and One-Line Install

`7f2c9c4`, 2026-11-09

A unit that loses its network can be put back on Wi-Fi from a phone on site, and one command installs or updates tvlink.

- New: **Setup hotspot** with `HOTSPOT=1`: after `HOTSPOT_MIN` minutes with no network the unit opens its own Wi-Fi and
  shows its name, password and the console's address on the TV, so a phone can set the site's network.
- New: The console's *Network* page shows the **hotspot** while it is up, and the hotspot stops once the unit is online
  again.
- New: **One-line installer**: `get.sh`, piped from GitHub to `sudo bash`, installs or updates a unit from `main` or a
  given commit, and refuses other systems without `--force`.
- New: **Secrets from stdin**: `sudo tvlink set --stdin` takes `KEY=value` lines on stdin, keeping secrets such as Wi-Fi
  passwords off the command line.

## Overrides and a Read-Only Root

`a2811f8`, 2026-11-09

Force the TV on or off for an event or a closure, and protect cards at sites where power cuts keep corrupting them.

- New: **Overrides** force the TV on or off over the power mode for a length, until a time, or until the next `TV_ON` or
  `TV_OFF`, then end by themselves, even across reboots and power cuts.
- New: *Force On*, *Force Off* and *Clear Override* on the console's *Actions* page, with the override in force on
  *Status*; from a shell, eg `sudo tvlink override on 4h` or `sudo tvlink override off until 07:00`.
- New: **Read-only root**, turned on or off from *Actions* or with `sudo tvlink overlay on` or `off`: the system resets
  at each reboot, while settings and local content still work.

## USB, Synced Content and the Last Good Screen

`24aa729`, 2026-11-09

Local content can come from a USB stick or a web server, a unit with no network can show its last good screen, and a new
page link swaps in without a blank.

- New: **USB content** with `USB_CONTENT=1`: a stick with a `tvlink` folder plays while it is plugged in, mounted
  read-only.
- New: **Synced content** from `CONTENT_URL`, an https manifest of files fetched every `CONTENT_SYNC_MIN` minutes, each
  file's size and SHA-256 checked and the set swapped in whole; *Status* shows the last sync.
- New: `tvlink content manifest DIR` makes the **manifest** for a folder, and `sudo tvlink content sync` syncs now.
- New: **Last good screen** with `LAST_GOOD=1`: a start with no network and no local content shows the last live page,
  marked *Offline, From* when it was taken.
- New: A **daily browser restart** at `BROWSER_RESTART`, for pages that leak memory.
- Improved: A **new page link** loads in the background and swaps in once loaded, with no splash; a link that fails to
  load keeps the old page.

## Infrared and HDMI Signal Power

`96d92a6`, 2026-11-09

TVs with poor or no HDMI-CEC can be turned on and off by infrared or by the HDMI signal, and TVs that are off at boot
still get the right picture.

- New: **Power method**: `POWER_METHOD` sets how the Pi turns the TV on and off: `cec`, `ir`, `signal` (the HDMI signal
  off and on, for TVs that sleep without one) or `none`.
- New: **Infrared** from an IR LED on `IR_TX_PIN`: built-in codes for `lg`, `samsung`, `sony` or `toshiba`, or codes
  learned on `IR_RX_PIN` with `sudo tvlink ir learn on` and `off`; `ir test` tries them.
- New: `HDMI_FORCE_HOTPLUG=1` and `sudo tvlink edid capture` (`edid clear` undoes it) keep the picture and its modes for
  a TV that is off or on another input when the Pi boots.

## The Console, Tunnel and Fleet

`c065487`, 2026-11-09

Every unit gets its own web console, from a phone on site or from anywhere through a tunnel, and a fleet console puts
many units on one page.

- New: A **console** on every unit at `<name>.local`, claimed with the one-time code on the splash;
  `sudo tvlink console reset` goes back to claim mode after a lost password.
- New: Console pages *Status* (screenshot, TV power, health), *Settings*, *Actions*, *Logs*, *Network*, *Update*
  (install a commit of `main`) and *API Tokens*, plus a JSON API for scripts.
- New: A **planned reboot**, `sudo tvlink reboot`, after which `manual` mode does not wake the TV.
- New: **Cloudflare Tunnel**: a `TUNNEL_TOKEN` set in the console puts it behind HTTPS and Cloudflare Access, with no
  open ports.
- New: **Fleet console** on any Linux server: every unit's screenshot, badge, TV state, last seen and version on one
  *Overview*, each unit's pages through its API, and units added on *Units*.
- Fixed: When **clocks go back**, a `TV_ON` or `TV_OFF` in the repeated hour acts only once.

## TV Power, Wi-Fi and the Installer

`0ef178a`, 2026-11-07

The Pi turns the TV on and off to suit the room, joins the site's Wi-Fi from the settings file, and installs in one
script.

- New: **TV power** over HDMI-CEC by `POWER_MODE`: `always`, `schedule` (`TV_ON` to `TV_OFF`), `motion` (a sensor wakes
  it outside on-hours, standby after `IDLE_MIN` quiet minutes), `manual` (the TV remote) or `manual+motion`.
- New: In on-hours a TV put in standby is woken again within 5 min, and after a power cut `manual` modes wake it;
  `sudo tvlink on`, `sudo tvlink off` and `tvlink status` by hand.
- New: A **nightly reboot** at 03:30, skipped while the page is down so the TV keeps its last screen, unless the unit
  has been up a week.
- New: Two **Wi-Fi networks** in tvlink.conf (`WIFI1_SSID`, `WIFI2_SSID`, and `WIFI_COUNTRY`), added at each boot, so a
  site's next network can be set before it changes.
- New: **install.sh** sets up a unit on Raspberry Pi OS Lite and updates it when rerun, with a hardware watchdog, Wi-Fi
  power save off and OS updates nightly, or weekly on `UPDATE_DAY` after the nightly units.

## The Kiosk

`c3f77f2`, 2026-11-07

A Raspberry Pi 5 shows one web page, or a folder of images and videos, full screen on a TV, and says plainly how fresh
it is.

- New: Any `BOARD_URL` **full screen** in Chromium; a crashed, frozen or error page goes back to the splash and returns
  by itself, so the TV never shows a browser error.
- New: A **splash** that says what it is waiting for, eg *Ready to Set Up*, *No Network* or *Can't Reach the Board*,
  with the unit's name and IP.
- New: A **status badge** in the corner: live, or *Cached* or *Offline, Showing* with the time of what is on screen;
  `OVERLAY_CORNER` moves or hides it.
- New: `RESOLUTION` sets the **HDMI mode** (`auto`: the TV's own), and `SLIDE_SECONDS` and `FIT` set how long each image
  shows and whether it fills the screen.
- New: **Local content**: images, videos or an `index.html` in the SD card's `tvlink` folder play with no network, as a
  fallback (`SOURCE=auto`) or alone (`SOURCE=folder`).
- New: All settings in one **tvlink.conf** on the SD card, editable on any PC or with `sudo tvlink set KEY=value`;
  `tvlink show` prints what tvlink reads.
- New: **Health and identify**: `sudo tvlink doctor` shows health on one screen, `identify` puts the name and IP on the
  TV, `screenshot` saves what it shows and `reload` reloads the page.
