# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project adheres to
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **Merging the release PR now releases.** A new `release` workflow runs when a push to
  `main` changes `.claude-plugin/plugin.json`. It checks the version, tags the commit
  `vX.Y.Z` and publishes the GitHub release, with that version's CHANGELOG section as
  the notes. If the version is already released, the run does nothing. If an earlier
  run pushed the tag and then failed, the next run publishes the release from that tag.
  A version with a `-` is published as a pre-release, and a manual run is a dry run by
  default. CONTRIBUTING's "Releasing" describes the new process. (#175)
- `scripts/release-notes.sh X.Y.Z` prints a version's release notes. It takes that
  version's CHANGELOG section, joins the hard-wrapped lines and adds a link that
  compares the version with the previous one. (#175)

### Fixed

- Nothing checked that the three version strings agree, so a partial version bump
  passed every gate. `scripts/lint-plugin-manifests.sh` now fails when `FL_VERSION` in
  `bin/feature-loop` or `bin/feature-loop-docker` differs from `version` in
  `.claude-plugin/plugin.json`, or when either literal is missing or unreadable. It
  also fails when `CHANGELOG.md` has no `## [X.Y.Z] — YYYY-MM-DD` heading for the
  version. Its pre-commit hook now also runs when only those files change. (#69, #175)

## [0.6.0] — 2026-12-08

### Security

- **`feature-loop-docker` no longer gives the container a writable view of your repo.**
  The repo was bind-mounted read-write while every phase ran with
  `--dangerously-skip-permissions`, so a run could leave something behind that the host
  executes later — `.featureloop` (sourced by the runner), a git hook, a line of git
  config. The repo is now mounted **read-only**; the engine works in a private clone
  inside the container and hands the feature branch back as a git bundle, which the
  runner fetches on the host. The `safe.directory "*"` wrapper is gone: git is told the
  mounted repo is safe for the engine's own fetches only. (#133, #74)
- **`feature-loop-docker --auth oauth` on macOS deletes the OAuth token it copies out
  of the Keychain.** Each run left a plaintext copy of the token in `$TMPDIR`. The
  runner now deletes it when the run ends, whether the container finished or failed, the
  run stopped early, or it was interrupted. A credentials file you point it at is never
  touched. (#60)

### Added

- Isolated mode in the engine: with `FL_SRC_DIR` set it treats that repo as read-only
  input, works in a private clone, and writes the branch to `branch.bundle` in the run's
  archive directory after every build phase and on exit. `FL_RUN_ID` names the run.
  Both are environment-only. (#133)
- `tests/e2e-docker.bats` and an `e2e-docker` CI job: the first tests that run the real
  container rather than a stubbed `docker`. Opt-in locally with `FL_E2E_DOCKER=1`. (#133)

- `scripts/lint-docs.sh`, a zero-token docs-drift check wired in as a pre-commit hook (and
  so into CI's `lint` job). It fails when a doc names a repo path that is not tracked,
  cites a `path:<line>` line number, or when the `FL_*` table in
  `docs/featureloop-config.md` disagrees with what the `bin/` scripts read — a variable
  missing from either side, or a documented default that differs from the code's literal
  default. Deliberate exceptions go in `scripts/lint-docs.allow`. (#153)
- `docs/featureloop-config.md` now documents `FL_DEFAULT_BASE`, `FL_DRY_RUN`, `FL_CLAUDE`
  and `FL_OAUTH_CREDS`, which the scripts read but the table omitted. (#153)

### Changed

- **A `/code-simplify` pass that breaks a gate no longer fails the run** — the
  `broke-simplify` outcome is gone. Simplify is best-effort polish after the run is
  already green: when the re-check fails, the engine puts the worktree back to the green
  commit (simplify's edits, new files and any commit it made are dropped), keeps the
  gates' failure files in `tasks/simplify-failures/` (archived as `simplify-failures/`),
  and finishes **green**. Anything that read `broke-simplify` should read the new
  `simplify` field instead. Minor-version change. (#139, supersedes #66)
- `summary.json` has a `"simplify"` field: `done`, `reverted`, or `skipped` (timed out,
  or the run never went green). `summary.md` shows it too. (#139)
- The loop's gates now see untracked files. The project gate runs against a copy of the
  worktree that includes new files that are not ignored, not only changes to tracked
  files; `tasks/` and the engine's `SPEC.md` are still left out. A new file the build
  created but did not commit can therefore make `FL_GATES` pass or fail where it was
  invisible before. (#139)
- `feature-loop-docker` runs differently around the container now that the repo is
  mounted read-only (see Security) — **behaviour you may notice** (#133):
  - The worktree at `FL_WT_DIR` and the branch appear on the host **when the run ends**,
    not while it runs. Watch a run through its archive directory instead: the runner
    prints a `live status:` line, and `STATUS.md` and `logs/` there update as it goes.
  - Run artefacts (`STATUS.md`, `logs/`, `failures/`, `retrospective.md`) are in
    `$FL_ARCHIVE_DIR/runs/<RUN_ID>/` only; they are no longer copied under the
    worktree's `tasks/`.
  - The runner fetches `origin/<FL_BASE_BRANCH>` on the host before starting, so private
    remotes work and the container needs no git credentials.
  - Importing is fast-forward only. If the branch has commits of yours the run did not
    start from, or the worktree has files in the way, the runner changes nothing, exits
    non-zero and prints how to take the bundle's commits by hand.
  - A second run for the same ticket continues from the existing branch.
  - Edits a phase had not committed when the run ended are saved as `uncommitted.patch`
    in the run's archive directory.
  - `FL_WT_DIR` now means a host path under Docker. The runner must be started from the
    repo's main checkout, not from a linked worktree, and it stays alive after the
    container exits (it no longer `exec`s docker) to do the import.
  - Running `bin/feature-loop` directly is unchanged.
- CI: every job now runs on every pull request. The workflow-level `paths-ignore` skipped
  `lint`, `test` and `validate-plugin` alike on docs-only PRs, so secret scanning,
  markdownlint and the new docs check never ran on the changes they exist for. (#82)
- CI: the `test` job is pinned to the `ubuntu-24.04` runner with `bats=1.10.0-1`, and logs
  `bats --version`. When `ubuntu-latest` moved to 26.04 (bats 1.13.0) the "interrupted run
  (SIGINT) skips the billable retrospective" test began failing on every PR; this restores
  the last known-good environment until the cause is fixed in #157. (#83)
- `ROADMAP.md` is now a pointer to the GitHub issues that carry the planned work, instead
  of a checklist that had gone stale (it still listed publishing the repo as open). (#152)
- **One pin for the Claude CLI.** The overlay hard-coded its own version (2.1.156) while
  CI pinned another in `tools/package.json`, and the two had drifted. `feature-loop-docker`
  now reads the exact version from `tools/package.json` and passes it to the overlay
  build, so dependabot's bump moves both; a test fails if a second literal pin appears.
  `CLAUDE_CODE_VERSION`, in the environment or `.featureloop`, overrides it for a run —
  before, the host had no way to pass it to the overlay build. (#140, #90)
- The Claude CLI pin moves to **2.1.332**, npm's `stable` release. The first
  `feature-loop-docker` run after updating rebuilds the overlay. (#140)
- agent-skills moves from an April 2026 commit to its **0.6.19** release (`57d90c8`). The
  skills the default prompts use now find the repo's own test and build commands instead
  of assuming `npm test`, and stop re-running a check on unchanged code. The plugin no
  longer injects its meta-skill at session start and registers no hooks; the default
  prompts already name each skill they use. (#140)

### Removed

- The billing notice `feature-loop-docker` printed on every `--auth oauth` run. It warned
  that headless runs bill from a separate monthly Agent SDK credit as of 2026-06-15;
  Anthropic paused that change, so the warning was wrong. `FL_NO_BILLING_NOTICE`, which
  silenced it, is now ignored. (#151)

### Fixed

- New files created by `/code-simplify` were dropped: the post-simplify gate and commit
  took only changes to tracked files. They are now gated and committed, and `STATUS.md`
  lists every new file the engine commits. (#139, supersedes #98)
- Edits the build left uncommitted were committed under the
  `refactor(<TICKET>): apply /code-simplify cleanup` message, or thrown away when
  simplify timed out. The engine now commits them on their own before simplify runs
  (`chore(<TICKET>): commit build changes left uncommitted`). (#139)
- A `/code-simplify` timeout left the new files it had created in the worktree. (#139)
- `docs/billing-and-auth.md`, the README billing callout and the runner's `--help` text
  stated the paused 2026-06-15 billing change as fact. They now describe current
  behaviour — `--auth oauth` runs draw from the plan's usage limits — carry a
  "last verified" date, and cite `fl_claude()` instead of stale engine line numbers. (#151)
- `docs/featureloop-config.md` listed `.devcontainer/Dockerfile` as the default for
  `FL_DOCKERFILE`. The default is unset, falling back to `node:22-bookworm-slim`. (#70)
- `docs/working-an-issue.md` pointed at a `docker/featureloop-base.Dockerfile` that does
  not exist, so its setup snippet and manual gate build could not be run as written; it
  now uses `.devcontainer/Dockerfile`. (#71)
- `docs/working-an-issue.md` quoted a `STOP:` failure line the engine never prints; it
  now quotes the real `Error: gates still failing after N iterations. …` message. (#89)
- `commands/auto-feature.md` listed `ANTHROPIC_API_KEY` as a hard prerequisite. It now
  documents both auth modes and accepts `--auth oauth` in its argument hint. (#91)

## [0.5.4] — 2026-05-31

### Fixed

- The post-`/code-simplify` re-verification now runs the **full** gate suite (test ·
  project · security) instead of only the project gate (`FL_GATES`). Once a run went
  green, `/code-simplify` ran and the engine re-checked the simplified tree before
  shipping — but that re-check invoked only `gates_in_clean_tree`, so a simplify edit
  that broke `/test` or introduced a security finding (both run through `claude -p`, not
  `FL_GATES`) sailed through and shipped as green. The re-check now calls `run_gates`,
  the loop's own green signal, and fails the run with `broke-simplify` if any gate
  regresses. The new `run_gates parent` mode runs the project gate in the parent shell so
  a mid-run abort during the in-place `FL_GATES` fallback still propagates rather than
  being swallowed and mis-read as green (the ISSUE-45 masked-green class). (ISSUE-59)

## [0.5.3] — 2026-05-31

### Fixed

- Interrupting a `bin/feature-loop` run with Ctrl-C (or a `SIGTERM`) no longer fires the
  post-run retrospective, which is a billable `claude -p` call. Both signals route through
  the `EXIT` trap so the run still restores the cursor and archives its artefacts, but a
  user who aborts a run is stopping it to stop spending — charging them for a reflection on
  the way out was a surprise cost. The trap now records the interrupt and the EXIT path
  skips the retrospective (logging why), while a normal finish still writes it. (ISSUE-58)

## [0.5.2] — 2026-05-31

### Fixed

- A `test` / `security` gate whose `claude -p` call exited non-zero for any reason other
  than a timeout (auth/API error, OOM, a killed process, a rejected `--settings`, a bad
  `FL_CLAUDE` binary) wrote no failure file, so the gate mis-read as a pass and the run
  could ship `green` on a gate that never actually ran — the same fail-open hole
  `gate_pipeline` already guarded against. The guard (`fl_gate_timeout` → `fl_gate_crash`)
  now synthesizes the failure file on **any** non-zero gate exit, keeping the distinct
  "timed out" wording and adding a "crashed (exit N)" message for other failures, so the
  loop treats the unfinished gate as failed and retries instead of shipping green. (#104)

## [0.5.1] — 2026-05-31

### Added

- `--dry-run` / `FL_DRY_RUN=1` and `--hermetic` for `bin/feature-loop`: exercise the full
  orchestration (worktree, STATUS.md, gates, archive) with zero `claude` calls and zero
  token spend. `--hermetic` also stubs `FL_GATES`. Dry-run runs are tagged in the archive
  (`summary.json` `dry_run` flag and `(dry-run)` markers in STATUS.md / summary.md /
  INDEX.md). (#55)
- `FL_COMMIT_ATTRIBUTION` knob (`.featureloop` / environment, default `0`). Set it to `1`
  to restore Claude Code's `Co-Authored-By: Claude` / "Generated with Claude Code"
  attribution trailer on the loop's commits and PRs. (#50)

### Fixed

- Commits the in-container agent authors no longer carry a `Co-Authored-By: Claude` /
  "Generated with Claude Code" trailer by default, which violated the no-AI-attribution
  convention. The host `~/.claude` is never mounted, so the engine now passes the
  suppression on every `claude` call via the `--settings` flag (which outranks every
  `settings.json` scope but managed), holding regardless of the base image. (#50)

## [0.5.0] — 2026-05-30

### Added

- Per-phase wall-clock timeout for `bin/feature-loop`: every token-spending `claude -p`
  call (build, the test/security gates, simplify, retrospective) is wrapped in GNU
  `timeout`, configurable via `FL_PHASE_TIMEOUT` (default `1200`s). A throttled or wedged
  call is killed at the limit instead of hanging the run indefinitely. A timed-out gate
  has its failure file synthesized so the loop treats it as failed and retries (rather
  than mis-reading "no failure file written" as a pass); a timed-out post-green
  `/code-simplify` discards its partial edits and ships the already-green tip. Where
  `timeout` is unavailable the calls run unbounded rather than failing. (#48)
- Optional `FL_MAX_BUDGET_USD` config for `bin/feature-loop`: when set, it is passed as
  `--max-budget-usd` to each `claude -p` phase call, bounding a runaway agentic loop by
  cost as a complement to the wall-clock `FL_PHASE_TIMEOUT`. Opt-in (unset = no cap) so a
  guessed default can't silently truncate a legitimate multi-step phase. (The originating
  plan proposed `--max-turns`, but the pinned Claude CLI exposes only `--max-budget-usd`;
  this implements the bound with the flag the CLI actually offers.) (#48)
- Progress heartbeat for headless `bin/feature-loop` runs: off-TTY (piped/CI/Docker),
  where the spinner is a no-op, long phases now emit a plain `… still running (Nm)` tick
  every `FL_HEARTBEAT_SECS` (default 60), and STATUS.md stamps each running phase with
  its start time. A slow-but-progressing phase is no longer indistinguishable from a
  hung one — the ambiguity that prompted the original report. This also surfaces upstream
  throttling: the elapsed-time tick makes a throttled phase visibly slow, and a timed-out
  phase's log tail (captured in its failure file) shows whatever the CLI emitted. No 429
  parsing is added because the CLI logs no structured rate-limit signal to key on. (#48)

### Fixed

- `bin/feature-loop` now exits non-zero when a run aborts mid-flight instead of reporting
  success. On macOS's stock Bash 3.2 a `set -u` fatal expansion (unbound scalar or empty
  array) enters the `EXIT` trap with `$?==0`, so a crashed run used to exit `0` and read as
  green to the docker wrapper, CI, and humans. `on_exit` now derives the exit code from the
  explicit `OUTCOME` signal — a propagated failure keeps its code, and only a run that
  reached green may exit `0`. (#45)

## [0.4.2] — 2026-05-30

### Added

- `docs/creating-an-issue.md` documents how to write a plan-shaped work item — the kind
  of issue whose body is piped verbatim into `tasks/plan.md` and executed by
  `/auto-feature`. It covers the report-vs-plan-issue split, the
  `gh issue view … > tasks/plan.md` contract, the plan skeleton (Problem, Decision,
  Architecture, Task list, Out of scope, Checkpoints, Risks), and the repo-specific
  judgment calls: verification must map to `FL_GATES`, new behavior needs a `bats` test,
  generic surface vs. this repo's own config, and semver intent. Cross-linked from
  `CONTRIBUTING.md` and `docs/working-an-issue.md`. (#21)

### Fixed

- The live status spinner no longer floods the output with one line per frame when
  `feature-loop` runs under a PTY that doesn't collapse carriage returns (a capture/relay,
  an IDE/agent terminal, `docker logs`). The animation now also stands down when `TERM`
  is empty or `dumb` or when `CI` is set, alongside the existing TTY and `FL_NO_SPINNER`
  checks. `feature-loop-docker` forwards `FL_NO_SPINNER` / `NO_COLOR` / `FL_ASCII` / `CI`
  into the container when set, and `TERM` only when a terminal is attached — so the
  documented `FL_NO_SPINNER` kill switch now actually reaches the engine on Docker runs,
  while genuinely-attached runs keep their live status. Closes #43.

## [0.4.1] — 2026-05-30

### Fixed

- A green `feature-loop` run no longer leaves the post-green `/code-simplify` cleanup as
  uncommitted changes in the run's worktree. The engine now commits the simplify diff
  after the final gate passes, so the branch tip you push is the simplified tree.
  Previously the run reported green on changes that lived only in the working tree, and
  pushing the tip silently dropped them. (#41)

## [0.4.0] — 2026-05-29

### Added

- Live terminal status for `bin/feature-loop` runs: colored `==>` section headers per
  phase, a spinner during the long build/simplify calls, and a live in-place display of
  the three concurrent gates (test / project / security) that resolves to `✓`/`✗` as
  each finishes. Status is never color-only — a glyph and a word carry the meaning, so
  it stays legible under `NO_COLOR`, in piped logs, and for red-green color vision
  deficiency. Off-TTY (piped/headless/CI) the output is plain `==>` headers and result
  lines with zero escape codes. New opt-outs: `NO_COLOR` (standard) drops color,
  `FL_NO_SPINNER=1` drops the animation, `FL_ASCII=1` uses ASCII marks/frames. (#35)

### Changed

- The plain `=== … ===` stdout recap line from `feature-loop` is replaced by the `==>`
  headers and a final summary; `tasks/STATUS.md` is unchanged. (#35)

## [0.3.0] — 2026-05-29

### Added

- `docs/billing-and-auth.md` documents how feature-loop runs are billed and flags
  Anthropic's **2026-06-15** change: *programmatic* Claude usage — the Agent SDK and
  `claude -p`, which is every feature-loop phase — moves off Pro/Max subscription limits
  onto a separate monthly credit billed at full API rates once spent. This affects the
  `--auth oauth` path; the `ANTHROPIC_API_KEY` path is unchanged. The README `--auth
  oauth` example now links the doc. (#36)
- `feature-loop-docker --auth oauth` now prints a one-line billing reminder to stderr
  about that change; silence it with `FL_NO_BILLING_NOTICE=1`. (#36)

## [0.2.0] — 2026-05-29

### Changed

- The plugin marketplace was renamed from `feature-loop` to `ecukalla-plugins` to
  disambiguate it from the plugin it contains, which is also named `feature-loop`.
  The old `feature-loop@feature-loop` install command read as a typo; it is now the
  self-explanatory `feature-loop@ecukalla-plugins`, and the owner-prefixed name leaves
  room for sibling plugins later. The plugin name is unchanged. A bats regression
  guards the duplication from returning. Existing 0.1.x installs keep working; to pick
  up the new name, re-add the marketplace:

  ```bash
  claude plugin uninstall feature-loop
  claude plugin marketplace remove feature-loop
  claude plugin marketplace add ecukalla/feature-loop
  claude plugin install feature-loop@ecukalla-plugins
  ```

  Closes #11.

## [0.1.5] — 2026-05-29

### Fixed

- The overlay now pins the Claude CLI to `2.1.156` instead of installing whatever
  `latest` resolves to. `latest` became `2.1.154` (the Opus 4.8 launch) on 2026-05-28,
  which wedges headless `claude -p` runs with a `400 "thinking … blocks cannot be
  modified"` — the autonomous writer crashed every iteration and produced no commits.
  Pinned to the verified-good `2.1.156`, overridable via `CLAUDE_CODE_VERSION` (still
  presence-guarded, so a base that already ships `claude` keeps it). Closes #27.
- `.devcontainer/Dockerfile` (this repo's gate-toolchain base) builds again: it installs
  `xz-utils` before unpacking the Node tarball. A prior change dropped it and ran the apt
  step after the download, so `tar -xJf` failed with `xz: Cannot exec`. (#29)

### Security

- CI's `validate-plugin` job installs the Claude CLI from a tracked, version-pinned
  lockfile (`tools/package.json` → `2.1.156`, via `npm --prefix tools ci`) instead of
  `npm install -g @anthropic-ai/claude-code`, which pulled `latest` on every run.
  Dependabot tracks the pin weekly; a bats regression guards the unpinned form from
  returning. Closes #10.

### Added

- This repo's own dogfooding config — a tracked root `.featureloop` and
  `.devcontainer/Dockerfile` (Go 1.25 + Node 22.20 + pre-commit + bats + jq) — so
  `/auto-feature` can run feature-loop on itself durably. Kept off the generic plugin
  surface; consumers still bring their own base. Closes #18.

## [0.1.4] — 2026-05-29

### Fixed

- Engine `build`/`test`/`simplify` phases now invoke their agent-skills skills by
  name (`incremental-implementation`, `test-driven-development`,
  `code-simplification`) instead of the `/build`, `/test`, `/code-simplify` slash
  commands. Those are agent-skills *project* commands that don't load in the headless
  plugin container, so the writer ran as `Unknown command`, made no edits, and the
  loop could never converge or commit. The `security` phase already used the working
  skill-by-name form. Closes #19.
- The autonomous gate phase now runs `FL_GATES` against a clean, git-materialized
  checkout instead of in place on the worktree. On macOS, Docker Desktop's bind mount
  reports spurious executable bits, so `check-executables-have-shebangs` failed ~20
  tracked-but-non-executable files (`README.md`, `Makefile`, …) and a local run never
  went green even though CI (clean Linux checkout) passed. The materialized tree carries
  git's recorded modes and replays uncommitted changes (e.g. the simplify phase's) on
  top. Closes #23.

## [0.1.3] — 2026-05-28

### Changed

- Bump `docker/overlay-bootstrap.sh` default `NODE_VERSION` from `22.15.0` to `22.20.0` so npm-based pre-commit hooks (e.g. `markdownlint-cli`, which pulls `ava@7` requiring node ≥22.20) install cleanly in the overlay without users having to override `NODE_VERSION`. Closes #12.

### Added

- `scripts/lint-plugin-manifests.sh` catches manifest defects that
  `claude plugin validate --strict` misses: non-semver `version` in
  `plugin.json` or `marketplace.json:.plugins[]`, and marketplace
  `source` paths that don't resolve on disk. Wired into both
  `pre-commit` (runs when `.claude-plugin/*.json` changes) and the
  `validate-plugin` CI job. Closes #8. Requires `jq`.

## [0.1.2] — 2026-05-28

### Fixed

- `--auth oauth` on macOS now extracts the Keychain credential blob to an
  `mktemp`-named file with `0600` perms, instead of a predictable path under
  `$TMPDIR`. Closes a symlink-attack window where a hostile local user on a
  shared `TMPDIR` could redirect the credential write.
- `FL_ARCHIVE_DIR` set in `.featureloop` is now honored end-to-end. The host
  runner reads it as the host-side path, bind-mounts it into the container at
  `/home/fluser/.feature-loop`, and forces the engine's in-container
  `FL_ARCHIVE_DIR` to that target via `-e`. Previously, a custom
  `FL_ARCHIVE_DIR` in `.featureloop` was silently lost on container teardown
  because the engine wrote to an unmounted path. Inside the engine, env now
  wins over `.featureloop` for this variable so the runner's pin is
  authoritative. The undocumented `FL_HOST_ARCHIVE_DIR` knob is removed.

## [0.1.1] — 2026-05-28

### Added

- `--auth oauth` on `feature-loop-docker` — use your Claude.ai / Max subscription
  inside the container instead of API-key billing. Mounts the credentials Claude
  Code already stores on the host (or extracts them from the macOS Keychain entry
  `Claude Code-credentials` on the fly).
- Per-run archive at `$FL_ARCHIVE_DIR` (default `$HOME/.feature-loop`) — after
  every run, the engine writes a date-stamped directory containing
  `summary.json`, `summary.md`, `STATUS.md`, `retrospective.md`, `diff.stat`,
  `logs/`, and `failures/`, plus a row appended to a cross-run `INDEX.md`.
  The docker runner bind-mounts the host's `~/.feature-loop` into the container
  so artefacts survive worktree teardown.
- Optional retrospective phase: one final Claude call writes a "what went well /
  what needed fixing / what to improve" markdown to `tasks/retrospective.md`.
  Skip with `FL_RETROSPECTIVE=0`.

## [0.1.0] — 2026-05-27

Initial release.

### Added — engine and runner

- `bin/feature-loop`: config-driven build → verify → fix loop. Worktree off
  `origin/<base>`, `/build` as the only writer, parallel read-only gates (`/test`,
  project `FL_GATES`, security audit), failure → fix loop capped at `FL_MAX_ITERS`,
  `/code-simplify` and re-verify, live `tasks/STATUS.md` board.
- `bin/feature-loop-docker`: bring-your-own-Docker host runner. Resolves the base from
  `--image`, `FL_IMAGE`, `FL_DOCKERFILE`, or a neutral public default; wraps it with a
  cached overlay (`docker/overlay-bootstrap.sh`) that injects only the Claude CLI, the
  agent-skills plugin (pinned), and the engine onto any apt base; runs as a non-root
  user inside the container.
- `/auto-feature` Claude plugin command + marketplace manifest.
- `--help` / `--version` on both CLIs; `--no-config` skips sourcing `.featureloop`.

### Added — input validation and threat model

- `TICKET` / `SLUG` validated against `^[A-Za-z0-9._-]{1,64}$`. They are passed to the
  in-container shell as positional arguments, not via string interpolation, so safety
  doesn't depend on the regex alone.
- Image references (`--image` / `FL_IMAGE` / resolved base) validated against an OCI
  regex that supports private registries with a port (e.g. `localhost:5000/foo:tag`).
- `FL_DOCKERFILE` constrained to a relative path with no `..` component.
- `SECURITY.md` documents the `.featureloop` trust model, the read-write bind mount,
  gate-log redaction guidance, and the `ANTHROPIC_API_KEY` exposure model.

### Added — quality gates and CI

- `pre-commit` stack: shellcheck, shfmt, markdownlint, actionlint, gitleaks, plus
  standard whitespace / JSON / YAML / shebang hooks.
- `bats` test suite covering the CLI contract and the input-validation regexes.
- GitHub Actions: lint + test on every push, weekly `pre-commit autoupdate` (opens a
  PR if hook revs drift; the third-party action is SHA-pinned).
- `dependabot.yml` for GitHub Actions bumps.
- `Makefile` task runner: `make install / lint / fmt / test / clean`.

### Added — project hygiene

- README with badges, layout, and a Development section.
- `CONTRIBUTING.md`, `SECURITY.md`, `CODE_OF_CONDUCT.md` (Contributor Covenant),
  `ROADMAP.md`.
- `.editorconfig`, `.gitattributes`, `.shellcheckrc`, `.markdownlint.yaml`.
- GitHub issue forms, PR template, `CODEOWNERS`.

[Unreleased]: https://github.com/ecukalla/feature-loop/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.6.0
[0.5.4]: https://github.com/ecukalla/feature-loop/releases/tag/v0.5.4
[0.5.3]: https://github.com/ecukalla/feature-loop/releases/tag/v0.5.3
[0.5.2]: https://github.com/ecukalla/feature-loop/releases/tag/v0.5.2
[0.5.1]: https://github.com/ecukalla/feature-loop/releases/tag/v0.5.1
[0.5.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.5.0
[0.4.2]: https://github.com/ecukalla/feature-loop/releases/tag/v0.4.2
[0.4.1]: https://github.com/ecukalla/feature-loop/releases/tag/v0.4.1
[0.4.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.4.0
[0.3.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.3.0
[0.2.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.2.0
[0.1.5]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.5
[0.1.4]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.4
[0.1.3]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.3
[0.1.2]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.2
[0.1.1]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.1
[0.1.0]: https://github.com/ecukalla/feature-loop/releases/tag/v0.1.0
