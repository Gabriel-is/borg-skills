# review — sources and changelog

## Trigger

Ankit Jain (Aviator), "Fighting Slop" talk, AI Engineer — https://youtu.be/Hs6nyeN5-bw. Aviator sells Verify, the hosted version of this workflow; everything below is built to run without it.

Core claims taken from the talk:
- Code review's main value is shared understanding, not bug-finding (Microsoft 2013 study: 44% of developers say they review to find bugs; ~14% of comments are about bugs). Review quality drops sharply past ~400 lines (SmartBear/Cisco study, 2006); AI-era PRs are often bigger.
- Review comments split into quality (correct? follows standards?) and decisions (opinions, trade-offs). Fully automating review loses the decisions.
- Six parts: **argue** (author agent vs. reviewer agent with opposing goals, disagreements written down), **capture** (intent + acceptance criteria from the session, not a separate spec), **codify** (mine repeated comments into invariants with scope / verified-by / provenance / owner; promote to deterministic checks via shadow mode), **prove** (evidence per criterion), **debate** (humans review decisions), **own** (humans own the rules, not every line).
- Their self-review-skill attempt failed in one specific way: findings died with the session. Hence: everything written to files in the repo.

## Other sources and what each contributed

| Source | Taken | Not taken |
|---|---|---|
| [Aviator Verify docs](https://docs.aviator.co/verify) and [The New Stack write-up](https://thenewstack.io/ai-code-review-invariants/) | Pre-PR hook that blocks until intent is submitted; an LLM selector that picks which invariants apply and turns them into criteria; decisions credited to human vs. agent; waivers with categories | Hosted previews, dashboard, Slack/PR-comment invariant capture |
| [Anthropic `code-review` plugin](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/code-review) | Independent reviewers with distinct lenses (guidelines, bugs, git history, prior PR comments); 0–100 confidence with a threshold to cut noise; skip what linters catch | Posting to GitHub as the primary output (here the record is primary; the PR body is derived from it) |
| [Every — compound engineering](https://every.to/guides/compound-engineering) | P1/P2/P3 severity; the "compound" step — every review should leave the system better at catching the issue next time; findings persisted as files | 14 parallel specialist agents by default (cost); here 1 reviewer by default, 2–3 lenses only for risky changes |
| [obra/superpowers](https://github.com/obra/superpowers) `requesting-code-review` / `receiving-code-review` / `verification-before-completion` | Fresh subagent reviewer; author verifies each finding before agreeing, no performative agreement; no "done" claims without evidence | — |
| [Greptile memory & learning](https://www.greptile.com/docs/how-greptile-works/memory-and-learning) | Rules inferred from team comments; scope rules to paths; track which rules keep getting dismissed (→ waivers count) | Reaction-based learning (needs a hosted bot) |
| Cross-model review: [openai/codex-plugin-cc](https://github.com/openai/codex-plugin-cc), [ng/adversarial-review](https://github.com/ng/adversarial-review), practitioner reports | Optional second reviewer from another model family; agreement across families raises confidence; bounded argue rounds | Unbounded "argue until convergence" loops (cost, drift); mandatory second vendor |
| [ast-grep](https://ast-grep.github.io/) | Structural rules for promoted invariants; `severity` maps cleanly to shadow (warning) vs. enforced (error) | — |

## Design decisions

- **Record in the repo, not in a service.** `.review/records/*.md` is committed with the change; the PR body is generated from it. Survives sessions, tools, and vendors.
- **Hook binds to code, not to the record commit.** `head:` is the last commit touching files outside `.review/`, so committing the record doesn't invalidate it, but any new code commit does.
- **Two argue rounds max**, then `needs-human`. Contested items are exactly what a human should look at.
- **Same-context fallback is labeled.** When no subagent is available, the record says so; a self-review is weaker evidence.
- **No owner → stays draft.** Straight from the talk: unowned rules go stale.

## Changelog

- 2026-12-05 v0.1 — initial assimilation.
