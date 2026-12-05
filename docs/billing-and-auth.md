# Billing & auth

feature-loop's engine runs **every phase as `claude -p`** — Claude Code's headless /
"print" mode: build, the test and security gates, simplify, and the retrospective. All of
those calls go through the `fl_claude()` wrapper in `bin/feature-loop`. How they are
billed depends on the auth mode you pick when you launch `feature-loop-docker`.

Interrupting a run with Ctrl-C (or `SIGTERM`) still archives the run, but **skips** the
retrospective so an abort never costs you a final model call.

*Last verified against the source below: 2026-12-05.*

## The two auth modes

| Mode | How you select it | Billed as |
|------|-------------------|-----------|
| API key | `ANTHROPIC_API_KEY=… feature-loop-docker …` | API usage on the Claude Console organization that owns the key |
| Subscription (OAuth) | `feature-loop-docker --auth oauth …` | Your Claude plan's usage limits |

### `--auth oauth` (subscription)

When you are signed in with your Claude plan, `claude -p` and the Claude Agent SDK draw
from your **subscription's usage limits**. The separate monthly credit announced for
June 2026 is not in effect ([see below](#what-happened-to-the-2026-06-15-change)).

The loop makes several `claude -p` calls per iteration (build, two gates) for up to
`FL_MAX_ITERS` iterations, so a few large runs can use a meaningful share of those
limits.

### `ANTHROPIC_API_KEY` (API key)

Runs bill as API usage, at API rates, to the Console organization the key belongs to.
This keeps loop spend separate from your subscription limits.

Since 2026-10-07, Max, Ultra and Team plans include **monthly API credits**. They apply
to `claude -p` and Agent SDK usage only when it runs with an API key from the Console
organization **linked to that plan** — that is, on this path, not on `--auth oauth`. The
amounts are not repeated here; follow the link under [Source](#source).

### Running `/auto-feature` inside Claude Code

The `/auto-feature` command only *launches* `feature-loop-docker`. The interactive
session's own (small) part is billed however that session is signed in; the loop's
phases still run as `claude -p` inside the container and are billed by the runner's auth
mode above — `--auth key` unless you pass `--auth oauth`.

## What happened to the 2026-06-15 change

Earlier versions of this page, the README, and a notice printed by `feature-loop-docker`
said that from 15 June 2026 `--auth oauth` runs would move off subscription limits onto a
separate monthly Agent SDK credit billed at API rates. **Anthropic paused that change**,
and it is not in effect. The notice has been removed; `FL_NO_BILLING_NOTICE`, which
silenced it, is now ignored.

## Keeping usage down

1. **Bound the loop.** Lower `FL_MAX_ITERS`, and keep `$FL_GATES` fast so failures
   surface early.
2. **Cap each phase.** `FL_MAX_BUDGET_USD` passes `--max-budget-usd` to every
   `claude -p` call; `FL_PHASE_TIMEOUT` bounds each by wall-clock.
3. **Skip the reflection.** `FL_RETROSPECTIVE=0` saves one call per run.
4. **Want loop spend separate from your subscription?** Use `ANTHROPIC_API_KEY` instead
   of `--auth oauth`.

See [`featureloop-config.md`](featureloop-config.md) for these variables.

## Source

- [Anthropic Help Center — Use the Claude Agent SDK with your Claude plan](https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan)
  — the "Update June 15, 2026" and "Update October 7, 2026" notes. Billing policy changes;
  if this page and that article disagree, the article is right.
