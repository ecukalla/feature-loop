# Contributing to feature-loop

Thanks for helping improve feature-loop. It is a small, focused tool — bash plus a
Claude plugin — so the bar is simple: keep it simple, tested, and lint-clean.

## Development setup

Requirements: `bash`, `git`, `jq`, [`pre-commit`](https://pre-commit.com),
[`bats`](https://github.com/bats-core/bats-core), and (for end-to-end runs) `docker`.

```bash
make install   # install the pre-commit git hooks
make lint      # run every pre-commit hook across the repo
make test      # run the bats suite
```

`make install` wires `pre-commit` so each commit is automatically
shellcheck/shfmt/markdownlint/gitleaks-clean.

## Conventions

- **Commits:** [Conventional Commits](https://www.conventionalcommits.org)
  (`feat:`, `fix:`, `docs:`, `ci:`, `chore:`, …).
- **Shell:** `bash` with `set -euo pipefail`, formatted by `shfmt -i 2 -ci -sr`, and
  shellcheck-clean at `--severity=warning`.
- **Scope:** prefer the boring, obvious change. New behavior needs a `bats` test.
- **Real-container tests:** `make test` stubs `docker`. `tests/e2e-docker.bats` builds the
  overlay image and runs it — the read-only mount, a repo owned by another user, the
  import after a `SIGTERM`. It skips unless you opt in, because it needs Docker and
  network access and takes minutes: `FL_E2E_DOCKER=1 bats tests/e2e-docker.bats`. CI runs
  it as the `e2e-docker` job. Run it when you touch the mount, the clone or the import.
- **Docs:** `scripts/lint-docs.sh` (a pre-commit hook) fails when a doc names a repo
  path that does not exist, cites a `path:<line>` line number, or when the `FL_*` table
  in [`docs/featureloop-config.md`](docs/featureloop-config.md) disagrees with the
  scripts. Cite function names, not line numbers; a new `FL_*` variable needs a table
  row. Deliberate exceptions go in `scripts/lint-docs.allow`.
- **Issues:** for a plan-shaped work item meant to drive `/auto-feature`, follow
  [`docs/creating-an-issue.md`](docs/creating-an-issue.md). Thin bug/feature reports use
  the issue forms as-is.

## Pull requests

1. Branch from `main`.
2. `make lint test` must pass (CI enforces both).
3. Add an entry under `[Unreleased]` in `CHANGELOG.md`.
4. Keep each PR to one logical change.

## Releasing

To release, open a release PR and merge it. The PR does two things:

1. **Bumps the three version strings** to the new `X.Y.Z`: `FL_VERSION` in
   `bin/feature-loop` and in `bin/feature-loop-docker`, and `version` in
   `.claude-plugin/plugin.json`.
2. **Rolls the CHANGELOG.** Rename `## [Unreleased]` to `## [X.Y.Z] — YYYY-MM-DD` (the
   separator is an em dash), add a new empty `## [Unreleased]` above it, and update the
   link references at the bottom of the file.

`scripts/lint-plugin-manifests.sh` runs in pre-commit and CI. It fails the PR when the
three version strings differ, or when `CHANGELOG.md` has no heading for the version.
Run `scripts/release-notes.sh X.Y.Z` to preview the release notes.

When the PR merges, the `release` workflow (`.github/workflows/release.yml`) tags the
merge commit `vX.Y.Z` and publishes the GitHub release. The release notes are that
version's CHANGELOG section with the wrapped lines joined, plus a link that compares it
with the previous version. A version with a `-` in it, such as `1.2.0-rc.1`, is
published as a pre-release. Don't create the tag yourself.

The workflow only runs when a push changes `plugin.json`. If that version is already
released, it does nothing. If a run fails after it pushed the tag, re-run it: it
publishes the release from that tag. A manual run is a dry run unless you set
`dry_run=false`. It prints the tag, the commit and the notes, and creates nothing:

```bash
gh workflow run release.yml --ref main -f dry_run=true
```

To add a "Known issues" section, edit the release on GitHub after the workflow has
published it.
