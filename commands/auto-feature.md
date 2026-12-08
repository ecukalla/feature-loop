---
description: Autonomous build→verify→fix loop in a container (build, test, CI gates, security, simplify)
argument-hint: "[--auth oauth] <TICKET> <slug>"
---

Run the feature-loop orchestrator in its container against the current repo. It builds
from `tasks/plan.md`, runs `/test` + the project's CI gates + a security audit in
parallel, loops any failures back into `/build`, then runs `/code-simplify` — all with
no approval prompts (bounded by the container).

Prerequisites:

- `/spec` and `/plan` have already produced `tasks/plan.md`.
- A `.featureloop` config exists in the repo root.
- Auth for the container, one of:
  - `ANTHROPIC_API_KEY` is set in the environment (the default, `--auth key`); or
  - the host is logged in to Claude Code and the runner is called with `--auth oauth`,
    which uses those subscription credentials and needs no key.

  See `docs/billing-and-auth.md` for how each mode is billed.

Execute the runner with the supplied arguments, and stream its output. Runner options
such as `--auth oauth` are passed through as given:

```bash
"${CLAUDE_PLUGIN_ROOT}/bin/feature-loop-docker" $ARGUMENTS
```

When it finishes, the runner prints a `run artefacts` line naming the run's archive
directory. Read `STATUS.md` there and summarize the result: which phases passed, how many
iterations it took, and the branch and worktree to review (the `imported … into …` line).
If the runner reports that the branch was not imported, say so and relay its instructions
instead of retrying.
