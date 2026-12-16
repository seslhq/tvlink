# 10. TV power control correctness (tvlink-power)

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

Mode precedence (always on, on-hours, motion, remote, remote+motion); overrides (on for 4 h, off until 07:00) and
their expiry across reboot, DST and clock jumps (NTP sync after boot with no RTC); timezone handling; schedule edge
cases (midnight-spanning hours, empty schedule); CEC/IR command failures and timeouts; retry storms; state
persistence; GPIO handling; parsing of learned IR codes. Ran `python3 tvlink-power test` and checked what it covers.

## Summary

| Severity | Count |
|----------|-------|
| Critical | 0 |
| High     | 0 |
| Medium   | 0 |
| Low      | 6 |
| Info     | 2 |

Key takeaways:

1. Failed TV commands are never noticed: tv() ignores exit status and output. With IR, or with a CEC TV that has not
   answered since the service started, a failed wake at the start of on-time leaves the TV dark until the next
   boundary.
2. Boot and clock state tracking has gaps. The post-power-cut wake is lost after a single tvlink timeout. The
   power-cut markers go wrong while POWER_METHOD=none. Overrides set before the clock is trusted take their end
   time from the wrong clock.
3. The built-in test copies the main loop instead of running main(), so most of these paths are not tested.

## Findings

| ID    | Severity | Title | Location |
|-------|----------|-------|----------|
| 10-01 | Low  | A CEC TV that stops answering status queries while on gets its input taken every 5 minutes | tvlink-power:150-157, 315-322; tvlink:342-359 |
| 10-02 | Low  | A failed wake at the start of on-time is never retried for IR or silent TVs; tv() ignores failures | tvlink-power:242-248, 150-157, 286; tvlink:438-459 |
| 10-03 | Low  | An override set before the clock is trusted takes its end time from the wrong clock | tvlink-power:183-196, 199-207, 214-239 |
| 10-04 | Low  | The post-power-cut wake in manual modes is dropped after a single tvlink timeout | tvlink-power:139-147, 165-173, 242-245; tvlink-power.service:10-11 |
| 10-05 | Low  | PLANNED/STARTED power-cut markers go wrong while POWER_METHOD=none or after a method change | tvlink-power:139-147, 251-258; tvlink:974, 981 |
| 10-06 | Low  | MOTION_PIN is not checked against IR pins or the GPIO range; a conflict silently disables motion wake | tvlink:917, 951; tvlink-power:125, 260-265 |
| 10-07 | Info | Manual modes: after a power cut with an untrusted clock, an 'off' override is ignored and the loop blocks up to 10 min | tvlink-power:165-173, 270-277 |
| 10-08 | Info | The built-in test does not exercise main(); it re-implements the loop | tvlink-power:329-534 |

## 10-01 (Low): A CEC TV that stops answering status queries while on gets its input taken every 5 minutes

**Location:** tvlink-power:150-157, tvlink-power:315-322, tvlink:342-359

**Evidence:** `answered = answered or seen == "on"` (line 317) is set once and never reset during the service's life.
follow_up() returns "on" for `action == "check" and (... or (seen == "unknown" and answered))` (line 155). tv_cec
"on" asks for power status again; if that gets no reply either, it sends `--image-view-on` and then
`--active-source phys-addr=$pa` (tvlink:352-354), which switches the TV to the Pi's input.

**Impact:** A TV that sometimes misses power status replies (busy bus, hotplug blip), and has answered "on" once
this session, gets its input taken by the Pi whenever a 5-minute check during on-time goes unanswered. A user on
another HDMI source (for example a meeting-room laptop) is pulled back to signage.

**Recommendation:** Only treat "unknown after answering" as standby when other evidence agrees: require two silent
checks in a row, or check that `/sys/class/drm/*HDMI*/status` reads disconnected. Or send Image View On without
Active Source on this path, so a TV that is already on keeps its input.

**Verification:** 1/1 upheld. The code is as described, but two queries a few seconds apart must both go
unanswered while Image View On is acknowledged, so it happens occasionally rather than every 5 min. The silent-after-
answering behaviour is a documented trade-off (docs/configuration.md:68-71).

## 10-02 (Low): A failed wake at the start of on-time is never retried for IR or silent TVs; tv() ignores failures

**Location:** tvlink-power:242-248, tvlink-power:150-157, tvlink-power:286, tvlink:438-459

**Evidence:** tv() discards the exit status:
`out = subprocess.run([CLI, action], stdout=subprocess.PIPE, text=True, timeout=60).stdout.strip()`. "on" is sent
once when `want != prev` (step, line 101). After that, follow_up("check", "unknown", answered=False) returns None,
so with IR (status is always unknown) or a CEC TV that has not answered yet, nothing is resent. `answered` starts
False at every service start (line 286), including after the 03:30 nightly reboot. ir_send's
"IR: can't send on $dev" goes to stderr, which is not captured; tv_cec's "$dev: no answer" exits 0.

**Impact:** One transient failure at TV_ON (ir-ctl busy because of a console `tvlink ir test`, or Image View On not
acknowledged while the TV settles) leaves the TV dark for the whole on-hours period. The same applies at an override
start or a motion wake. The failure is only in the journal.

**Recommendation:** Return the result from tv() (returncode, and the CEC "no answer" output). Retry a failed on/off
with capped backoff (for example 30 s, 2 min, 5 min) so it cannot become a storm. For IR, discrete codes make a few
repeats at the boundary safe.

**Verification:** 1/1 upheld. Confirmed that tv() ignores status, "on" is sent once, and follow_up only resends for
standby/off or unknown-after-answered. CEC TVs that report standby are retried. Needs a transient failure, so low.

## 10-03 (Low): An override set before the clock is trusted takes its end time from the wrong clock

**Location:** tvlink-power:214-239, tvlink-power:183-196, tvlink-power:199-207

**Evidence:** override() computes `end = until(args[1:], datetime.now(), mode, on, off)` and stores `int(end)`
without calling clock_ok(). read_override() later compares it with `time.time()` once main() trusts the clock
(line 296: `o = read_override() if trusted else None`). Neither the CLI wrapper nor the console adds a clock guard.

**Impact:** After a power cut on a Pi without an RTC battery, before NTP syncs, the clock reads 1970 or timesyncd's
last saved time. Staff set "off 4h" or "until 07:00": the confirmation shows a wrong time, and when NTP steps the
clock forward the override has already expired or ends at a different real time, with no report.
docs/design.md:76-77 claims an absolute end survives NTP jumps, which does not hold here.

**Recommendation:** In override(), refuse (or warn) while clock_ok() is False: "the clock is not set yet, try again
once it has synced". A monotonic duration plus boot ID would also work, but refusing is simpler.

**Verification:** 1/1 upheld. No clock guard on the set path; the stored end is computed from the untrusted `now`.
Narrow window (no RTC, no sync, override set then), nothing damaged, so low.

## 10-04 (Low): The post-power-cut wake in manual modes is dropped after a single tvlink timeout

**Location:** tvlink-power:139-147, tvlink-power:165-173, tvlink-power:242-245, tvlink-power.service:10-11

**Evidence:** after_power_cut() creates STARTED in /run before any wake is attempted. tv() uses `timeout=60`; the
docstring says "A hung cec-ctl raises after 60 s and systemd restarts the service". TimeoutExpired is not caught, so
the service exits and is restarted (Restart=on-failure, RestartSec=10). On restart `os.path.exists(STARTED)` is
True, so power_cut is False: manual modes send nothing, and other modes lose the 10-minute settle window.

**Impact:** cec-ctl is most likely to stall while the TV is itself booting after the same power cut (flock -w 30 plus
slow cec-ctl calls can exceed 60 s). The wake is then abandoned and the TV stays off until someone runs `tvlink on`.

**Recommendation:** Record that the wake (or settle) finished, not that the service started: write STARTED after
wake_after_cut returns, or store the remaining wake/settle deadline in /run so a restart resumes it.

**Verification:** 1/1 upheld. Uncaught TimeoutExpired, restart, and STARTED surviving in /run all confirmed. Trigger
is narrow but plausible, so low.

## 10-05 (Low): PLANNED/STARTED power-cut markers go wrong while POWER_METHOD=none or after a method change

**Location:** tvlink-power:251-258, tvlink-power:139-147, tvlink:974, tvlink:981

**Evidence:** main() returns at `if method == "none": ... return` before calling after_power_cut(). So
/boot/firmware/.tvlink-planned-reboot is never consumed and /run/tvlink-power is never created.
`tvlink set POWER_METHOD=cec` then runs `systemctl restart tvlink-power` (power=1).

**Impact:** (a) On a unit that took nightly reboots while set to none, the marker stays on the boot partition. After
a hand edit to cec/ir, a later real power cut counts as planned, so manual modes do not wake the TV. (b) Switching
away from none on a boot with no marker makes the restart count as a power cut: manual modes wake a TV someone left
off.

**Recommendation:** Call after_power_cut() (consume the marker, create STARTED) before the POWER_METHOD=none early
return.

**Verification:** 1/1 upheld. after_power_cut() is the only code that creates STARTED and deletes PLANNED, and it is
skipped for none. Both effects need narrow conditions (and `tvlink set` consumes a stale marker harmlessly), so low.

## 10-06 (Low): MOTION_PIN is not checked against IR pins or the GPIO range; a conflict silently disables motion wake

**Location:** tvlink:917, tvlink:951, tvlink-power:260-265, tvlink-power:125

**Evidence:** set_conf only checks `IDLE_MIN | MOTION_PIN) [[ $value =~ ^[0-9]+$ ]]` and `[ "$tx" != "$rx" ]`.
Nothing compares MOTION_PIN with IR_TX_PIN or IR_RX_PIN, and check_conf does not validate MOTION_PIN. In
tvlink-power, MotionSensor(pin) failing on a pin held by the gpio-ir-tx or gpio-ir overlay falls into
`except Exception` and prints "Motion sensor on GPIO{pin} unavailable ... no motion wake".

**Impact:** MOTION_PIN=18 with POWER_METHOD=ir (default IR_TX_PIN=18), or MOTION_PIN=23 with the default IR_RX_PIN:
motion and manual+motion quietly behave as schedule and manual. The error is only in the journal.

**Recommendation:** In set_conf, reject a MOTION_PIN outside 2-27, or equal to IR_TX_PIN/IR_RX_PIN when
POWER_METHOD=ir, as already done for tx/rx. Have `tvlink doctor` report a motion mode whose sensor is unavailable.

**Verification:** 1/1 upheld. No cross-pin or range check exists; the failure is caught and logged only. Fails safe
and needs a misconfiguration, so low.

## 10-07 (Info): Manual modes: after a power cut with an untrusted clock, an 'off' override is ignored and the loop blocks up to 10 min

**Location:** tvlink-power:270-277, tvlink-power:165-173

**Evidence:** `forced = trusted and read_override()`, then `if power_cut and not forced: wake_after_cut(tv)`. After a
power cut on a Pi without an RTC battery, `trusted` is almost always False here, so an 'off' override is ignored.
wake_after_cut loops up to 20 x (status + on + sleep(30)) before the main loop runs, so override changes,
clock-trust changes and manual+motion presence are not handled meanwhile.

**Impact:** Waking the TV while the clock is untrusted is documented (docs/configuration.md:103). The real defect is
that the blocking loop can delay the standby for up to about 10 min after the clock syncs, for a TV whose wake never
reports "woken" (a silent CEC TV, or IR, whose output never contains "woken").

**Recommendation:** Run the post-cut wake as a state inside the main loop rather than a blocking loop, or delay it
until clock_ok() or a short timeout. Optionally read the override file without the trust gate before waking.

**Verification:** 1/1 upheld, downgraded from low to info. The trust gate on overrides is documented design; only
the extra delay from the synchronous loop remains, and it is narrow.

## 10-08 (Info): The built-in test does not exercise main(); it re-implements the loop

**Location:** tvlink-power:329-534

**Evidence:** `python3 tvlink-power test` prints ok. It covers in_hours and want_on across both Sydney DST
transitions, step and follow_up, a simulated day per method with the loop body copied into the test (lines
373-399), wake_after_cut with a fake whose "on" output always contains "woken", presence, settings fallbacks,
after_power_cut and clock_ok markers, the override file and CLI, and conf parsing through tvlink. It does not run
main(). Not covered: the trusted False to True transition, override plus power cut before trust, tv() timeout and
restart, exit statuses, gpiozero failure paths, manual+motion presence under an override, `answered` across
restarts, and wake_after_cut with real IR output ("IR: power on sent", so IR always uses all 20 tries).

**Impact:** If main() and the copied loop drift apart, the test will not catch it. Findings 10-01 to 10-05 and 10-07
sit in paths only main() runs.

**Recommendation:** Factor the loop body into a pure `tick(state, inputs) -> (state, actions)` function and test it
with injected clock trust, override, status and failure inputs. Wire tests/vm-test.sh into CI where practical.

**Verification:** 1/1 upheld. test() never calls main(). tests/vm-setup.sh and tests/vm-test.sh do run the real
main() with mocked gpiozero, but they are not referenced in .github/workflows/checks.yml.

## Rejected during verification

None. All eight candidate findings were upheld (10-07 was downgraded from low to info).

## Coverage

- Read tvlink-power (546 lines) in full.
- Read the tvlink CLI parts it depends on: read_conf/check_conf/show, cec_devs/cec_lock/cec_send/tv_cec, tv, status,
  signal, ir_table/ir_samsung/ir_dev/ir_send, ir learn, set_conf validation and restart rules, check/reboot/override
  dispatch, and the overlay function.
- Read tvlink-power.service, tvlink-reboot.service/.timer, the override parts of tvlink-console (override_args,
  override, override_form, LENGTHS), power sections of docs/configuration.md and docs/operations.md, the IR section of
  setup.md, and how the VM tests cover tvlink-power.
- Ran `python3 tvlink-power test`: passes (prints ok, plus three expected fallback log lines).
- Checked and found correct: DST handling of on-hours and override instants, midnight-spanning hours, empty or equal
  schedule falling back to always (logged and documented), parsing of override durations and `until HH:MM`
  including invalid input, atomic 0600 override writes, built-in IR scancodes (LG, Sony, Toshiba, Samsung) against
  cited sources, filtering of learned codes (must start and end with a pulse), and subprocess.run timeout behaviour
  (kill plus wait; systemd cleans up the cgroup).
- Considered and not reported: a contrived DST tie in in_hours when TV_ON falls in the skipped hour and TV_OFF is
  exactly one hour later; signal-method HDMI output during the nightly reboot (inherent to booting); and documented
  behaviour (TV kept on while the clock is untrusted, restart needed after a timezone change, IR manual wakes retried
  for 10 minutes).
- Not checked: behaviour on real hardware (cec-ctl, ir-ctl, gpiozero/lgpio on a Pi 5, RTC without battery) and the
  VM test suite, which needs a VM.
