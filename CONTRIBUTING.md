# Contributing

Issues and pull requests are welcome: bug and hardware reports (the Bug Report template asks for what helps), and
fixes. Before proposing a feature, check the goals and non-goals in [docs/design.md](docs/design.md).

Before a pull request, run the checks in [docs/testing.md](docs/testing.md#checks), and `tests/vm.sh` for the
changes listed there (Apple silicon only: if you can't, say so in the pull request and the maintainer will).

`main` is what new units install (get.sh), so it is protected: a branch ruleset requires a pull request and the
`checks` job of the [Test Suite](.github/workflows/test-suite.yml) (its gate: every layer passed) before a merge,
with no direct or force pushes and no deletion, for maintainers too. Keep it so when changing the repository's
settings, and check it after moving or forking the repository.

A change people would notice (the screen, a console page, a setting, a command, an alert, installing or updating)
gets a line in [CHANGELOG.md](CHANGELOG.md): its header says how, and what earns a line.

Style: bash and Python 3, no new dependencies; lines up to 120 columns (Markdown tables aside); short comments; tests
are each program's assert-based `test` command and tests/cli-test.sh.

Contributions are under the repo's licence (Apache-2.0, section 5); there is no CLA. Redact page keys, IP addresses
and Wi-Fi names in anything you post.
