# 03. Config file parsing and value injection

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

How tvlink.conf is written (`tvlink set`, `set --stdin`, console settings, editing on the SD card boot partition) and
read by bash (source, eval or parsing) and by each Python program. Covers newline, quote, `$()` and backtick injection
that could become code execution when bash reads the config, key validation, unknown and duplicate keys, atomic
writes, file permissions for secrets (Wi-Fi PSK, tunnel token), and differences between the bash and Python parsers.

## Summary

Confirmed: 0 critical, 0 high, 1 medium, 5 low. Rejected: 0.

- No code execution path: bash never sources or evals the conf. read_conf parses known keys with `printf -v`, and
  values containing `$()`, backticks, quotes and backslashes round-trip exactly.
- The most serious defect is functional: a BOARD_URL with `[0]`-style indexes or `{a,b}` braces passes validation,
  but curl globs it, so the board is never shown and nightly reboots are skipped (03-01).
- Secret handling is weaker for Wi-Fi PSKs than for the tunnel token (world-readable vfat file, docs that put
  secrets on the command line), and Python readers split `tvlink show` output differently from bash (03-03).

## Findings

| ID    | Severity | Title                                                              | Location                              |
|-------|----------|--------------------------------------------------------------------|---------------------------------------|
| 03-01 | Medium   | BOARD_URL with `[ ]` or `{ }` is accepted but curl globs it        | tvlink:171, 129-130, 908-909          |
| 03-02 | Low      | Values containing `'` are always refused (SSIDs, passphrases)      | tvlink:913, 960; tvlink-console:252   |
| 03-03 | Low      | Python `splitlines()` lets a value inject keys bash never sees     | tvlink:160; tvlink-power:52-55 et al. |
| 03-04 | Low      | Wi-Fi PSKs in a world-readable file on the FAT boot partition      | tvlink:12, 105-123; splash.html       |
| 03-05 | Low      | Documented CLI puts tunnel token or PSK on sudo's logged cmdline   | docs/cloudflare.md:35, operations.md  |
| 03-06 | Low      | WIFI?_PSK length checked in characters, not bytes                  | tvlink:941-942, 504-512               |

## 03-01. BOARD_URL with `[ ]` or `{ }` passes validation but curl globs it (Medium)

**Location:** tvlink:171, tvlink:129-130, tvlink:908-909, tvlink:250, tvlink:995

**Evidence:** check_conf and set_conf validate with `^https?://[^[:space:][:cntrl:]]+$`, which accepts brackets and
braces. board_up runs `curl -sS -o /dev/null -I -m 10 -w '%{http_code}' "$BOARD_URL"` without `-g`. Against a local
http.server: `?f[0]=1` gives `curl: (3) bad range` (rc=3); `?a={x,y}` gives code `200200` (two requests), so
`-lt 500` fails. `?ids[]=1` and braces without a comma still work.

**Impact:** Dashboard links with indexed or ranged array parameters, or comma braces, are accepted, but the probe
never succeeds. With SOURCE=auto the status loop never hands over to the board (splash stays on waiting or local
content). board_switch is gated on the same probe, and `tvlink check` treats the board as down, so nightly reboots
are skipped for up to a week. Save shows only a misleading "gives no answer" message.

**Recommendation:** Add `-g` (`--globoff`) to curl in board_up and any other curl call taking a config-derived URL.

**Verification:** 2/2 upheld. Both reproduced with curl 8.5.0; real outage of the main function for some URL shapes.

## 03-02. Values containing `'` are always refused (Low)

**Location:** tvlink:913, tvlink:960, tvlink-console:252, docs/operations.md:38-39

**Evidence:** set_conf has `case $value in *"'"* | *$'\n'*) die "Value for $key can't contain ' or a newline"`,
because the writer always emits `KEY='value'`. read_conf already accepts double-quoted values. `printf
"WIFI1_PSK=it's a secret\n" | tvlink set --stdin` fails with rc=1. Console, API and hotspot all go through set.

**Impact:** SSIDs like "Joe's Cafe" or passphrases with an ASCII apostrophe cannot be set remotely, including from
the setup hotspot. Recovery needs a hand edit (SSH, or the SD card when offline). Docs cover only the PSK case.

**Recommendation:** Choose the quote character per value in the awk writer (single quotes unless the value has
`'`, else double quotes); refuse only values containing both, and newlines. Add a round-trip test in
tests/cli-test.sh.

**Verification:** 2/2 upheld (one lowered medium to low). Real defect, narrow trigger, workaround exists.

## 03-03. Python `splitlines()` lets a value inject keys bash never sees (Low)

**Location:** tvlink:160, tvlink-power:52-55, tvlink-agent:125-127, tvlink-content:264-266, tvlink-hotspot:41-44,
tvlink:937, tvlink:917-918

**Evidence:** show prints `printf '%s=%s\n'`; the four Python readers build a dict from `out.splitlines()`, which
also splits on `\x1c`-`\x1e`, `\x0b`, `\x0c`, U+0085, U+2028 and U+2029. set_conf refuses only `'` and `\n`; SSIDs
have only a 32-byte limit; CONTENT_URL rejects only `[:space:]`. With `WIFI1_SSID='x\x1cPOWER_METHOD=none\x1c
POWER_MODE=always'`, bash shows POWER_METHOD=cec while tvlink-power reads POWER_METHOD=none, POWER_MODE=always.

**Impact:** Bash and Python disagree on effective settings (e.g. tvlink-power stops controlling the TV). Only keys
printed before the injecting key can be overridden. Setters are already privileged, so no escalation, but it is
reachable via the JSON API (`\u001c`) without a hand edit.

**Recommendation:** Use `out.split('\n')` in all four programs. Reject `[[:cntrl:]]` (and U+2028/U+2029) in every
value in set_conf and check_conf; change CONTENT_URL's regex to `[^[:space:][:cntrl:]]`.

**Verification:** 1/1 upheld. Reproduced with tvlink-power's read_conf; real parser mismatch, low impact.

## 03-04. Wi-Fi PSKs in a world-readable file on the FAT boot partition (Low)

**Location:** tvlink:12, tvlink:105-123, tvlink:253-254, tvlink:224-241, splash.html:105-162, install.sh:61

**Evidence:** CONF=/boot/firmware/tvlink.conf is on vfat with default mount options (files 0755); `install -m 644`
has no effect. status_loop (User=kiosk) and the console (`tvlink keys --json`, root=False) read the whole file.
The splash frames a local content index.html from file://, and the Chromium URLBlocklist omits file://. The tunnel
token, by contrast, is root-only in /etc/tvlink/tunnel-token.

**Impact:** Any local account, including the browser account, can read site Wi-Fi passwords. Content from
CONTENT_URL or a USB stick can frame `file:///boot/firmware/tvlink.conf` and display PSKs on screen and in
screenshots (visual only; not tested in a real Chromium).

**Recommendation:** Store PSKs root-only like TUNNEL_TOKEN (e.g. under /etc/tvlink, moved off the card at boot);
keep non-root read paths independent of them. Block `file:///boot/*` in the URLBlocklist policy.

**Verification:** 1/1 upheld. PSKs are held to a weaker standard than the tunnel token; leak is mostly visual.

## 03-05. Documented CLI puts tunnel token or PSK on sudo's logged command line (Low)

**Location:** docs/cloudflare.md:35, docs/operations.md:38, tvlink.conf.example (TUNNEL_TOKEN note),
tvlink-console.sudoers:7

**Evidence:** Docs recommend `read -rs t && sudo tvlink set TUNNEL_TOKEN="$t"` and `sudo tvlink set WIFI2_SSID=...
WIFI2_PSK=...`. sudo logs the full COMMAND line by default; `!log_allowed` applies only to tvlink-console. During
tunnel_set (first-run apt install) the argument is in /proc/<pid>/cmdline, readable by other users. `set --stdin`
avoids both but the relevant docs do not use it.

**Impact:** The tunnel token (a key to the console) and Wi-Fi passwords persist in auth.log or the journal, and
are briefly visible to the kiosk user.

**Recommendation:** Document `read -rs t && printf 'TUNNEL_TOKEN=%s\n' "$t" | sudo tvlink set --stdin`. Optionally
warn or refuse when TUNNEL_TOKEN or *_PSK is passed as an argument.

**Verification:** 1/1 upheld. Contradicts the project's own no-secrets-on-cmdline rule; needs log or local access.

## 03-06. WIFI?_PSK length checked in characters, not bytes (Low)

**Location:** tvlink:941-942, tvlink:504-512

**Evidence:** `[[ -z $value || ${#value} -ge 8 && ${#value} -le 63 ]]` counts characters under a UTF-8 locale; the
SSID check uses `LC_ALL=C` to count bytes. With LC_ALL=C.UTF-8, 40 `€` (120 bytes) is accepted. NetworkManager
requires 8-63 bytes, so `nmcli connection load` fails and only "Wi-Fi N: can't add" is logged.

**Impact:** Console and CLI report Saved, but the unit never joins; a Wi-Fi-only unit loses connectivity when the
old network goes away. Requires an unusual non-ASCII passphrase.

**Recommendation:** Validate in bytes: `(LC_ALL=C && [ ${#value} -ge 8 ] && [ ${#value} -le 63 ])`. Optionally
require printable ASCII and allow a 64-hex-digit raw PSK.

**Verification:** 1/1 upheld. Reproduced the acceptance; locale is passed through sudo's env_keep.

## Rejected during verification

None.

## Coverage

Read in full: tvlink (KEYS/SPEC/defaults, die/atomic, sudo/systemd-run re-exec, read_conf, check_conf, show,
js/keys, put_status, content/status_loop, net, tunnel_set, boot/boot_write, write_lock, set_conf, dispatch);
tvlink-power (read_conf, settings, override, main); tvlink-hotspot (read_conf, run); tvlink-agent (settings,
overlay/corner); tvlink-content (settings, main); tvlink-console (tvlink(), schema(), save(), form_changes,
settings page, /api/settings); install.sh, tvlink.conf.example, tvlink-console.sudoers, the systemd units,
relevant parts of splash.html, and docs/operations.md, cloudflare.md, console.md.

Confirmed safe: no source or eval of the conf anywhere. `set --stdin` with `$()`, backticks, double quotes,
backslashes, ` #`, leading tab and leading/trailing spaces round-tripped exactly and ran nothing (canary not
created). Key validation (`^[A-Z0-9_]+$` plus KEYS whitelist), awk duplicate collapse, ENVIRON value passing,
atomic tmp+sync+rename and ignoring TUNNEL_TOKEN in the conf work as intended. sudo env_reset blocks TVLINK_CONF
overrides. The NetworkManager keyfile writer is not injectable. Values reaching cmdline.txt, config.txt and the
timer drop-in are regex-validated.

Commands run: tvlink show and set --stdin against scratch confs; curl against a local http.server; a Python import
of tvlink-power's read_conf; built-in `python3 -B <prog> test` for all five Python programs (all rc=0). No repo
files were modified.

Not checked: real Chromium file:// iframe behaviour, real NetworkManager rejection of a >63-byte PSK, actual vfat
mount options on a Pi, journal persistence on the target image.
