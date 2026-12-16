# 04. Content sync, USB content and manifest handling

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

tvlink-content: https manifest fetch (TLS verification, redirects to http, timeouts), checksum enforcement
(algorithm, checked before use or rename, partial files), path traversal in manifest or USB file names (../,
absolute, symlinks), size and count limits to avoid filling the SD card, cleanup of removed files, atomic swap of
the content directory, index.html content served to Chromium (file:// origin privileges), and USB stick handling
via 90-tvlink-usb.rules and tvlink-usb@.service (nosuid/nodev/noexec, untrusted filesystem names, symlinks).

## Summary

Confirmed: 0 critical, 0 high, 0 medium, 4 low. Rejected: 0.

- A local index.html (USB, synced or SD card) runs as an unsandboxed file:// page and can load
  /run/tvlink/status.js, which holds the full BOARD_URL (with any token), the console claim code and the hotspot
  password. Real risk mainly when CONTENT_URL is set and its host is hostile or compromised.
- The core sync path is sound: https-only including redirects, verified TLS, timeouts, SHA-256 checked before an
  atomic symlink swap, strict file names, cleanup of partial sets.
- Remaining issues are robustness: a USB mount race with no lock, an uncaught RecursionError on nested JSON, and
  no free-space check before downloading a second set.

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 04-01 | Low | Local index.html can read secrets in /run/tvlink/status.js | splash.html:108-162, tvlink:207-244, tvlink-content:64-68 |
| 04-02 | Low | Stacked FAT mounts at /run/tvlink-usb are never unmounted | tvlink:641-661, tvlink-usb@.service:9-13, 90-tvlink-usb.rules:5-6 |
| 04-03 | Low | Deeply nested manifest raises RecursionError and crash-loops tvlink-content | tvlink-content:71-76, 282-291 |
| 04-04 | Low | No free-space check before sync (up to ~2 GiB on root fs) | tvlink-content:38, 157-202 |

## 04-01. Local index.html can read secrets in /run/tvlink/status.js

Severity: Low (originally Medium)

**Location:** splash.html:114-162, splash.html:108, tvlink:207-218 (put_status), tvlink:224-244 (content),
tvlink-content:64-68 (ok_name allows index.html).

**Evidence:** splash.html frames a local .html file with no sandbox attribute (`el.src = fileUrl(f)`, lines
130-161), so it runs with a file:// origin. put_status writes JSONP to /run/tvlink/status.js containing the full
`BOARD_URL`, the `claim` code from /run/tvlink-console/claim and `hotspot.{ssid,password}`. The splash loads it via
`<script src>`, so any file:// page can too. Headless Chrome test: a framed file:// index.html defining
`window.tvlink` and including status.js logged `{"url":"https://board.example.com/?token=SECRET123",
"claim":"ABCD-1234","hotspot":{..."password":"pw-secret"}}`. Parent DOM access and fetch() were blocked; script
inclusion was not. index.html is accepted from USB, synced and card content (`-iname index.html`, ok_name).

**Impact:** A content controller (USB attacker with USB_CONTENT=1, the CONTENT_URL operator, or whoever
compromises that host or a linked file host) can exfiltrate the BOARD_URL token (never shown on screen), the hotspot
password and, while unclaimed, the claim code. The claim code lets anyone reaching the console set the admin
password; console Update runs a release install.sh as root (tvlink:819-837).

**Recommendation:** Keep secrets out of status.js; expose only the board host and a "claim pending" flag. Have
tvlink-agent navigate to the full BOARD_URL and push claim code and hotspot password via Runtime.evaluate over the
DevTools pipe. Frame index.html with `sandbox="allow-scripts"` (verified to block file:// loads, at the cost of
sibling assets unless served from a separate local origin). At minimum, document the exposure.

**Verification:** 2/2 upheld. Code matches; severity lowered to low because the SD path needs physical access that
already exposes tvlink.conf, USB gain is marginal, and only the opt-in CONTENT_URL path is a real escalation.

## 04-02. Stacked FAT mounts at /run/tvlink-usb are never unmounted

Severity: Low

**Location:** tvlink:641-661 (usb), tvlink-usb@.service:9-13, 90-tvlink-usb.rules:5-6.

**Evidence:** Each FAT/exFAT partition starts its own tvlink-usb@%k instance in parallel. `usb mount` checks
(lsblk MOUNTPOINTS, `mountpoint -q "$USB"`) then mounts, with no flock. Two partitions can both pass and stack on
/run/tvlink-usb. Unmount runs `[ "$(findmnt -no SOURCE "$USB")" != "$dev" ] || umount -l "$USB"`; with stacked
tmpfs mounts, findmnt printed `a1\na2`, so the comparison fails for both devices.

**Impact:** After removal, /run/tvlink-usb stays mounted on a gone device; content() keeps reading it, the screen
shows broken files instead of falling back, and every later stick is refused as "another stick is in use" until
reboot. Needs USB_CONTENT=1, a two-partition stick (or two sticks together) and tight timing.

**Recommendation:** Serialise `tvlink usb mount|unmount` with `flock /run/tvlink-usb.lock`, re-check under the
lock, and match the source with `findmnt -no SOURCE --mountpoint "$USB" | grep -qxF "$dev"` (or loop umount until
no longer a mountpoint).

**Verification:** 1/1 upheld. No lock anywhere; stacked-mount findmnt behaviour reproduced with tmpfs.

## 04-03. Deeply nested manifest raises RecursionError and crash-loops tvlink-content

Severity: Low

**Location:** tvlink-content:71-76 (parse), tvlink-content:282-291 (main loop).

**Evidence:** parse() catches only ValueError from json.loads; main catches `(OSError, ValueError,
http.client.HTTPException)`. `parse(b"["*200000, ...)` raised RecursionError, which escapes main(). The unit
restarts after 60 s (Restart=on-failure) and the RuntimeDirectory, including state.json, is removed on failure.

**Impact:** A broken or hostile manifest (under the 1 MiB cap) causes a restart loop with a re-download every 60 s.
Status, doctor and the console show "not synced yet" instead of the reason. Playback is unaffected.

**Recommendation:** Catch RecursionError in parse(), or catch Exception around sync() in main() and record it as a
failure. Optionally reject deeply nested JSON before parsing.

**Verification:** 1/1 upheld. Reproduced on Python 3.13; the exception path skips save_state.

## 04-04. No free-space check before sync (up to ~2 GiB on root fs)

Severity: Low

**Location:** tvlink-content:38, tvlink-content:157-202.

**Evidence:** MAX_TOTAL (1 GiB) caps one set. sync() keeps the live set while downloading a new set into
`tempfile.mkdtemp(prefix="set-", dir=root)`; files are hard-linked only on matching name and hash, so peak use is
about 2 GiB. No os.statvfs or shutil.disk_usage call exists. /var/lib/tvlink/content is on the root file system.

**Impact:** On a small or nearly full card a large manifest can fill the root fs mid-sync. rmtree frees space on
failure, but journald, NetworkManager, conf and state writes may hit ENOSPC meanwhile. Needs a large manifest from
the trusted server.

**Recommendation:** Before fetching, compare the bytes still to download against statvfs free space minus a reserve
(eg 10% or 500 MB), and refuse with a clear message if it does not fit.

**Verification:** 1/1 upheld. The line 38 comment shows a planned 2 GiB budget, but nothing checks free space.

## Rejected during verification

None.

## Coverage

Read in full: tvlink-content (454 lines including test mode), 90-tvlink-usb.rules, tvlink-usb@.service,
tvlink-content.service, tvlink.service, splash.html. Read relevant parts of tvlink (put_status, content(),
status_loop, browser() flags, usb(), usb_apply, content_cmd, update()), docs/configuration.md, docs/design.md, and
tvlink-agent and tvlink-console references to status.js, claim code and update.

Ran: `python3 tvlink-content test` (ok); stacked tmpfs mounts with findmnt; parse() on nested JSON; a bad-port URL
(plain URLError, not an issue); headless google-chrome tests of framed file:// pages with and without sandbox.

Checked and sound: https-only manifest and files, including redirects (HttpsOnly.redirect_request); default
certificate verification in Python 3.13 urllib; 30 s socket timeout plus 1 h per-sync deadline; size enforced while
downloading and SHA-256 checked before swap; partial files and new sets removed on failure; plain file names only
(no /, \, leading dot, control chars, max 255 bytes, play kinds only), so no traversal; O_EXCL creation in a fresh
mkdtemp; atomic symlink plus rename after os.sync; old sets pruned; service sandboxed with no capabilities and
ProtectSystem=strict. USB: mounted ro,nosuid,nodev,noexec with fmask/dmask; vfat/exfat only (no symlinks);
`find -maxdepth 1 -type f`; device-name regex; USB boot disk refused; names JSON-escaped and URL-encoded.

Not checked: real Pi hardware or a real udev/systemd hotplug sequence (the mount race is inferred from code), and
kernel FAT/exFAT drivers as attack surface. Manifest URLs can target internal https hosts (SSRF), but responses are
used only on checksum match; judged negligible and not reported.
