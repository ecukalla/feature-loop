# Security Policy

## Reporting a vulnerability

Please report security issues **privately** via
[GitHub Security Advisories](https://github.com/ecukalla/feature-loop/security/advisories/new)
rather than opening a public issue. Expect an initial response within a few days.

## Threat model

feature-loop runs `claude --dangerously-skip-permissions`, which removes Claude Code's
approval prompts. This is **only safe inside the container**, whose isolation bounds the
blast radius — never run the engine that way directly on a host you care about.

The container gets your repo **read-only**. It works in a private clone and hands its
result back as a git bundle, which `feature-loop-docker` imports on the host — see
[What the loop will do to your repo](#what-the-loop-will-do-to-your-repo). Running
`bin/feature-loop` yourself, without `FL_SRC_DIR`, has none of that: it works in a
worktree of your repo with your full write access.

- No secrets are baked into images; `ANTHROPIC_API_KEY` is passed at runtime only.
- The agent-skills plugin is installed from a pinned commit (`AGENT_SKILLS_REF`).
- `gitleaks` runs in pre-commit and CI to catch committed secrets.
- The overlay creates a non-root user; Claude refuses skip-permissions as root.

### What you implicitly trust when running feature-loop

- **The target repo's `.featureloop`** — it is **sourced as bash** before anything enters
  the container, so any code in it runs on your host. Treat trust in `.featureloop`
  as equal to trust in the target repo. Pass `--no-config` to skip sourcing when
  running against an unfamiliar repo. A run cannot change the copy in your checkout, but
  the branch it produces can carry a different one: read the diff before you run
  feature-loop from that branch's worktree.
- **The base image you bring** (`--image` / `FL_IMAGE` / `FL_DOCKERFILE`) — `docker build`
  runs its `RUN` lines as **root** inside the build container. `TICKET`, `SLUG`, and
  image refs are validated to block shell- and Dockerfile-injection, but a malicious
  base image is still a base image.
- **The agent-skills plugin** at the pinned `AGENT_SKILLS_REF` commit. Bumping that
  arg is a deliberate decision; consider reviewing the diff first.
- **The Claude CLI** at the version installed by `npm install -g @anthropic-ai/claude-code`
  inside the overlay. In **CI**, the CLI is instead pinned via a tracked lockfile:
  the `validate-plugin` job installs from `tools/package.json` (`npm --prefix tools ci`)
  rather than pulling `latest` on every run, so a compromised release can't execute
  against PR builds unnoticed. `tools/package.json` is the source of truth for that pin
  and dependabot bumps it weekly.

### What the loop will do to your repo

This describes `feature-loop-docker`.

- **Mount the repo into the container read-only** (`/src`). The engine clones it to the
  container's own filesystem and works there. Nothing in the container can write to
  your checkout, to `.featureloop`, or to your `.git` — hooks and config included — so
  a run cannot leave something behind that your host later executes.
- **Let the container read everything in the repo directory**, untracked files such as
  a local `.env` included, with the container's egress to the internet. The mount stops
  writes, not reads: keep secrets the loop does not need out of the repo directory.
- **Add commits to one branch, on the host, after the run.** The result leaves the
  container as a git bundle in the run's archive directory. The runner fetches
  `feature/<TICKET>-<slug>` from it — git verifies a bundle before taking objects from
  it — and creates a worktree at `FL_WT_DIR`, or fast-forwards the one that is there.
  Fast-forward only: if the branch has commits of yours the run did not start from, or
  the worktree has files in the way, nothing is changed and the bundle is left for you.
  A bundle carries commits; it cannot carry hooks or config. The loop never pushes and
  never merges; you review and push.
- **Treat that branch as unreviewed code.** Its contents were written by the agent.
  Checking it out is as safe as checking out any branch you have not read. Running
  what is in it — its tests, its `Makefile`, feature-loop itself — is not, until you
  have read the diff.
- **Fetch `origin/<base>` and write two lines to `.git/info/exclude`** (`.worktrees/`
  and `tasks/`) — on the host, as you, before the container starts.
- **Run `make` / your `FL_GATES`** inside the container. If your gates echo secrets
  (e.g. `env`, a test printing a database URL), the output is captured in
  `logs/gates-*.log` under the run's archive directory
  (`$FL_ARCHIVE_DIR/runs/<RUN_ID>/`). **Redact** secrets in gate output, and delete
  the run's directory when you no longer need it.

### What it does *not* do

- It does not exfiltrate your `ANTHROPIC_API_KEY` to anywhere except the Anthropic API
  (the key is passed only via the `-e` env to the run container). Any process inside
  the container — including the pinned agent-skills plugin — can read that env, so
  trust in the in-container code is trust in that exact pinned commit.

## Supported versions

The latest `main` is supported. Pre-1.0, there are no backports.
