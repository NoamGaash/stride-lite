# Contributing

[עברית](CONTRIBUTING.he.md)

## Getting started

Open the repository in its dev container (`.devcontainer/`). It brings the tools at CI's
versions. `./up.sh` starts ClickHouse and the API on a small slice of real data.
[docs/LOCAL-DB.md](docs/LOCAL-DB.md) covers the full history.

## Before you open a pull request

- **Run the tests your change touches.** Every test is a step in
  [`.github/workflows/ci.yml`](.github/workflows/ci.yml), and the step's name says what it
  proves. Run the same command locally.
- **Show that a test for a fix fails without the fix.** Revert the fix, run the test, put the
  failure in the PR, and restore the fix. A test that passes either way is not coverage.
- **Lint.** CI runs `shellcheck -S warning` on every `.sh` file, and `actionlint` on the
  workflows.
- **Write documents in both languages.** Each `.md` in `docs/` and at the top level has a
  `.he.md` twin with the same headings. `grep -c '^#'` on the two should agree.
- **Give every number its scope:** the date, the parameters, the row count, and the machine
  when it matters.
- **Match production byte for byte.** A difference is a bug here, unless it fixes a bug in
  production. If it does, record it in [docs/FINDINGS.md](docs/FINDINGS.md) with the
  measurement, and add a row to [docs/DECISIONS.md](docs/DECISIONS.md).
- **Keep the documents about the present.** What changed and why goes in
  [docs/DECISIONS.md](docs/DECISIONS.md) and in git history.

## Where to start

The open work is listed in the [README](README.md#open-work) and the [roadmap](ROADMAP.md).
