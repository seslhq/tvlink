# 16. CI configuration and supply chain

Audit date: 2026-12-08, branch claude/kind-cerf-q7d7v7

## Scope

.github/workflows/checks.yml and any other workflow: action pinning completeness, permissions scope, container image
pinning (debian:trixie tag vs digest), triggers (pull_request from forks, pull_request_target), apt install without
pinning, timeout, missing checks worth adding (systemd-analyze verify, python -m py_compile, ruff, visudo -c on
sudoers, json/yaml lint). Also .github/ISSUE_TEMPLATE, SECURITY.md reporting channel, branch protection assumptions
in CONTRIBUTING.md.

## Summary

Confirmed: 0 critical, 0 high, 0 medium, 2 low, 6 info. Rejected: 1.

- The sudoers file and systemd units are never validated in CI; a broken edit can reach `main`, the default install
  target, with CI green.
- The CI container is a floating `debian:trixie` tag; pin by digest and let Dependabot bump it and the checkout SHA.
- Trigger and token posture is sound (no `pull_request_target`, read-only token, no secrets, timeout set).

## Findings

| ID | Severity | Title | Location |
|----|----------|-------|----------|
| 16-01 | low | CI container image pinned by mutable tag, not digest | .github/workflows/checks.yml:11 |
| 16-02 | low | The sudoers file and systemd units are never validated in CI | checks.yml:14-31; install.sh:45-46 |
| 16-03 | info | apt packages in CI are unpinned | .github/workflows/checks.yml:16 |
| 16-04 | info | The 120-column check misses tvlink.service, tvlink.conf.example, Markdown | checks.yml:19-22 |
| 16-05 | info | No automated updates for the SHA-pinned action | checks.yml:17; .github/ |
| 16-06 | info | Fork PR trigger and token scope are safe | .github/workflows/checks.yml:2-7,17-19 |
| 16-07 | info | No stated requirement that main is protected, yet main is the default install target | get.sh:12 |
| 16-08 | info | VM test harness downloads unpinned image and keyring without checksums | tests/vm.yaml:12 |

## 16-01 CI container image pinned by mutable tag, not digest (low)

- Location: .github/workflows/checks.yml:11
- Evidence: `container: debian:trixie # the units' Python 3.13 and shellcheck`. The checkout action is SHA-pinned
  (line 17), but the image that runs every step is a floating tag republished on point releases and security updates.
- Impact: CI is not reproducible; image content can change between runs with no repo commit. With
  `contents: read` and `persist-credentials: false`, a poisoned image is limited to the run itself. Main cost is
  unexplained breakage and weaker provenance.
- Recommendation: pin `debian:trixie@sha256:<digest>` with the tag in a comment; let Dependabot (docker) or
  Renovate bump the digest.
- Verification: 1/1 upheld. Floating tag confirmed; checkout pin is on line 17, not 16.

## 16-02 The sudoers file and systemd units are never validated in CI (low)

- Location: .github/workflows/checks.yml:14-31; install.sh:45-46
- Evidence: no CI step runs `visudo -c` on tvlink-console.sudoers or `systemd-analyze verify` on the units. The only
  sudoers check is install.sh:45 (`visudo -cqf ...`), after apt installs and user/polkit setup. Unit errors appear
  only on a device or in the Apple-silicon-only Lima VM. Today `visudo -cf` parses OK and `systemd-analyze verify`
  reports only missing ExecStart binaries.
- Impact: a broken sudoers or unit edit can merge to main with CI green. get.sh installs `main` by default, so new
  installs hit an aborted, half-applied install.sh (sudoers) or a failed service (units). The broken sudoers is
  never copied into /etc/sudoers.d, so root sudo is not bricked.
- Recommendation: install `sudo systemd` in CI; run `visudo -cf tvlink-console.sudoers` and
  `systemd-analyze verify --man=no` on the units, after installing or stubbing the ExecStart binaries
  (`install -m755 tvlink tvlink-* /usr/local/bin/`, stub /usr/bin/cloudflared).
- Verification: 1/1 upheld. No visudo or systemd-analyze anywhere in CI or tests/; harm is a partial install.

## 16-03 apt packages in CI are unpinned (info)

- Location: .github/workflows/checks.yml:16
- Evidence: `apt-get update && apt-get install -y --no-install-recommends python3 shellcheck`, no version pins or
  snapshot.debian.org source.
- Impact: minor reproducibility gap. Debian stable keeps versions fixed, so new shellcheck warnings are unlikely;
  tracking trixie is intentional to match the units. Signed archive, so no integrity risk.
- Recommendation: optionally pin versions or use a dated snapshot.debian.org mirror alongside the image digest.
- Verification: 1/1 upheld, downgraded low to info. Stable release limits drift; line is 16, not 15.

## 16-04 The 120-column check misses tvlink.service, tvlink.conf.example and Markdown (info)

- Location: .github/workflows/checks.yml:19-22; CONTRIBUTING.md:9
- Evidence: glob `tvlink tvlink-* install.sh get.sh splash.html *.rules tests/* .github/*/*` excludes
  tvlink.service, tvlink.conf.example and all *.md. CONTRIBUTING.md:9 and docs/testing.md:7 state a 120-column rule.
- Impact: check is narrower than documented. The two missed files have no long lines today (latent gap). Markdown
  overruns are mostly tables, so their exclusion looks deliberate. Style only.
- Recommendation: add `tvlink.service tvlink.conf.example` (or `*.service *.timer`); document that Markdown is exempt,
  or check it while skipping table rows (`grep -vE '^\|'`).
- Verification: 1/1 upheld, downgraded low to info. Facts correct; hygiene gap with no functional effect.

## 16-05 No automated updates for the SHA-pinned action (info)

- Location: .github/workflows/checks.yml:17; .github/ (no dependabot.yml)
- Evidence: `actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5.1.0`, matching v5.1.0 and v5 per
  `git ls-remote`. It is the only `uses:` in the repo. No dependabot.yml or renovate config.
- Impact: the pin is correct but will stay on v5.1.0 forever; checkout security fixes are missed.
- Recommendation: add .github/dependabot.yml with `github-actions` (and `docker` once the image is pinned), weekly.
- Verification: 1/1 upheld. Only `uses:` confirmed; no update bot present.

## 16-06 Fork PR trigger and token scope are safe (info)

- Location: .github/workflows/checks.yml:2-7,17-19
- Evidence: triggers are `push` to main and `pull_request` only; no `pull_request_target` or `workflow_run`.
  `permissions: contents: read`, `persist-credentials: false`, no secrets, `timeout-minutes: 5`, no `${{ }}`
  expressions, so no script injection.
- Impact: correct posture for untrusted fork code. Recorded so later changes keep it.
- Recommendation: keep it. Any secret-using job must avoid `pull_request_target` or never check out the PR head.
- Verification: 1/1 upheld. Every claim matches; checks.yml is the only workflow.

## 16-07 No stated requirement that main is protected, yet main is the default install target (info)

- Location: get.sh:3,12; CONTRIBUTING.md:6-7; .github/workflows/checks.yml:2-5
- Evidence: get.sh defaults to `ref=main` and fetches `$archive/$ref.tar.gz` with no checksum or signature (TLS
  only) before running install.sh as root. CONTRIBUTING.md only asks to run docs/testing.md checks. docs/operations.md:58
  claims CI checks every change to main, but nothing enforces required checks; CI on push runs after the fact.
- Impact: a direct push or unreviewed merge to main is installed as root by new units via `curl ... | sudo bash`.
  `tvlink update` pins an archive and SHA-256, so existing units do not track main on their own. Branch protection
  settings could not be verified.
- Recommendation: protect main with a ruleset requiring a PR and the `checks` job; document it in CONTRIBUTING.md.
  Consider pointing production installs at release tags with published checksums or signed tags.
- Verification: 1/1 upheld. Facts confirmed; "updates that track main" overstated, only get.sh re-runs pull main.

## 16-08 VM test harness downloads unpinned image and keyring without checksums (info)

- Location: tests/vm.yaml:12; tests/vm-setup.sh:13-21
- Evidence: vm.yaml uses `https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-arm64.qcow2` with no
  `digest:`. vm-setup.sh curls `raspberrypi-archive-keyring_2025.1+rpt1_all.deb`, extracts it and installs it as the
  apt `Signed-By` key with no checksum; the Pi repo itself is fetched over http.
- Impact: developer-only (Lima on a Mac, not CI or units). VM results are not reproducible and the test VM's Pi
  trust root rests on HTTPS alone.
- Recommendation: add `digest: sha512:...` to the Lima image or pin a dated image directory; verify the keyring .deb
  against a hard-coded sha256 before extracting.
- Verification: 1/1 upheld. No digest or checksum anywhere in tests/vm*.

## Rejected during verification

- SECURITY.md relies on GitHub private vulnerability reporting, with no fallback contact: private vulnerability
  reporting is enabled (`gh api .../private-vulnerability-reporting` returned `{"enabled":true}`), so a private
  channel exists; a backup email is preference, not a defect.

## Coverage

Read in full: .github/workflows/checks.yml (the only workflow), .github/ISSUE_TEMPLATE/bug.md, SECURITY.md,
CONTRIBUTING.md, get.sh, tests/vm.sh, tests/vm.yaml, the Checks section of docs/testing.md, and the relevant parts of
install.sh (apt and visudo, lines 14-46) and tests/vm-setup.sh. Reviewed .github git history (commit 22580e1).

Commands run:

- `git ls-remote https://github.com/actions/checkout`: pinned SHA fbc6f399... matches v5.1.0 and v5.
- Expanded the 120-column glob and scanned excluded files: README.md and docs/configuration.md tables exceed it.
- `visudo -cf tvlink-console.sudoers`: parsed OK.
- `systemd-analyze verify` on all units: only missing-binary errors.
- All five `python3 tvlink-* test` and tests/cli-test.sh as root, as CI does: all pass.

Not checked: shellcheck (not installed). Branch protection could not be checked from the finder session. There is
no .github/dependabot.yml, CODEOWNERS or ISSUE_TEMPLATE/config.yml. No files were modified.
