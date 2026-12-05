# Roadmap

Planned work lives in GitHub issues; this page says where it is heading and links to
them. See [CHANGELOG.md](CHANGELOG.md) for what has shipped.

## Direction

Shrink the orchestration, harden the verification. A current model can run
build → test → fix inside one session, so the engine's job is the part a model cannot
grant itself: gates it cannot argue with, an independent evaluator, isolation, spend
limits, and a record of what happened.

The full, ordered list is the tracking issue,
[#155](https://github.com/ecukalla/feature-loop/issues/155).

## Planned

### Safety and correctness

- Isolate the workspace from the host — [#133](https://github.com/ecukalla/feature-loop/issues/133)
- Egress allowlist for the run container — [#134](https://github.com/ecukalla/feature-loop/issues/134)
- Ship the green tip when simplify breaks a gate — [#139](https://github.com/ecukalla/feature-loop/issues/139)
- One pin for the Claude CLI; bump it and agent-skills — [#140](https://github.com/ecukalla/feature-loop/issues/140)

### Verification

- Structured, fail-closed gate verdicts — [#135](https://github.com/ecukalla/feature-loop/issues/135)
- Enforced read-only gates — [#136](https://github.com/ecukalla/feature-loop/issues/136)
- Hard gates vs advisory reviewers — [#137](https://github.com/ecukalla/feature-loop/issues/137)
- Loop memory and stuck detection — [#138](https://github.com/ecukalla/feature-loop/issues/138)
- Evaluator gate that runs the product — [#144](https://github.com/ecukalla/feature-loop/issues/144)

### Cost and measurement

- Cost per phase in the archive; run-level budget — [#142](https://github.com/ecukalla/feature-loop/issues/142)
- Baseline benchmark: one session vs the loop — [#143](https://github.com/ecukalla/feature-loop/issues/143)
- Per-phase model and effort — [#147](https://github.com/ecukalla/feature-loop/issues/147)

### Fitting the mode to the task

- Run profiles and a zero-token fit check — [#150](https://github.com/ecukalla/feature-loop/issues/150)
- `FL_MODE=solo|loop|auto` — [#154](https://github.com/ecukalla/feature-loop/issues/154)
- Plugin-free default prompts — [#141](https://github.com/ecukalla/feature-loop/issues/141)

### Reach

- Opt-in push and pull request — [#145](https://github.com/ecukalla/feature-loop/issues/145)
- GitHub Action: label an issue, get a draft PR — [#146](https://github.com/ecukalla/feature-loop/issues/146)
- Batch mode — [#148](https://github.com/ecukalla/feature-loop/issues/148)
- Plugin evals — [#149](https://github.com/ecukalla/feature-loop/issues/149)
- Docs-drift checks — [#153](https://github.com/ecukalla/feature-loop/issues/153)

## Ideas, not yet ticketed

These have no issue yet. Open one (see
[docs/creating-an-issue.md](docs/creating-an-issue.md)) before starting on any of them.

- `FL_RUNNER=local` — run without Docker.
- `FL_SKIP_BOOTSTRAP` — skip injection for images that already ship Claude and the plugin.
- A prebaked base image for CI speed (documented; not required).
- A CI matrix that builds the overlay against several base images.

## Decided against

- **Per-gate worktrees to allow parallel writers.** The single-writer invariant is being
  enforced ([#136](https://github.com/ecukalla/feature-loop/issues/136)), not relaxed.
- **`/review` as another read-only gate.** Superseded by the evaluator gate
  ([#144](https://github.com/ecukalla/feature-loop/issues/144)).
