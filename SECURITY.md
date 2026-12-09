# Security

Report a vulnerability privately through GitHub: the Security tab of this repository, then Report a vulnerability.
Please do not open a public issue for it.

What a unit protects, from whom, and which risks are accepted (and so out of scope) is in the
[security model](docs/security.md).

## Supported versions

tvlink has no releases: only the latest `main` is supported, and fixes go there only. A unit keeps the tvlink it was
installed with until someone updates it ([operations](docs/operations.md#updates)); its apt packages (Debian,
Raspberry Pi, cloudflared) update by themselves.

## What to expect

- An acknowledgement within 7 days, and an assessment (accepted or not, and why) within 14.
- For an accepted report: a fix on `main` within 30 days for a high or critical issue, 90 for the rest, or a note
  saying why it takes longer. Credit in the advisory unless you would rather not.
- Each fixed vulnerability gets a GitHub Security Advisory naming the fixing commit and the versions (commits) it
  affects, published once the fix is on `main`.

## For operators

Fixes do not reach units by themselves. Watch this repository's security advisories (Watch, Custom, Security alerts on
GitHub), and when one is published update each unit to a commit that has the fix. `tvlink doctor` and the console show
the commit a unit runs (eg `0.1.0+66cd5b5`).

A page link's key is a secret: never paste one into a report. Redact page keys, IP addresses and Wi-Fi names.
