---
name: review
description: Review a change before it becomes a pull request — capture intent and acceptance criteria, run deterministic checks and team invariants, have a fresh-context reviewer argue with the author, prove each criterion with evidence, and write a review record the human reads instead of the diff. Use before opening a PR, when asked to "review", "self-review", "check my changes", or "is this ready". Also `review init`, `review mine` (turn past PR comments into rules), `review promote <rule>`, `review digest`.
---

# Review

A diff shows what changed, never why or whether it works. This skill produces the things worth reviewing instead: **intent**, **acceptance criteria with evidence**, **invariant results**, and **decisions** (with who made each one). Agents verify; the human decides. Everything is written to `.review/` in the repo so nothing dies with the session.

Modes: `review` (default, below) · [`review init`](#init) · [`review mine`](#mine) · [`review promote <id>`](#promote) · [`review digest`](#digest)

Project files this skill uses (created by `init`; the default mode works without them):

```
.review/
  config.env          # BASE_BRANCH, LINT_CMD, TYPECHECK_CMD, TEST_CMD, CROSS_MODEL_CMD
  invariants.yaml     # the team's standing rules
  rules/*.yml         # ast-grep rules promoted from invariants
  checks/*.sh         # other deterministic checks
  records/*.md        # one review record per reviewed change
  bin/                # copies of this skill's scripts (so CI and hooks need no skill install)
```

## Default mode: review the current change

Track these steps in a task list. Skip none; a step with nothing to do still gets one line in the record.

### 1. Scope

- Base: `$BASE_BRANCH` from `.review/config.env`, else the remote default branch, else `main`. Diff = `git diff $(git merge-base <base> HEAD)` plus uncommitted work.
- Count changed lines, excluding lockfiles, generated and vendored files. **Over ~400 lines**: say so, propose a split along natural seams, and continue only if the user wants one review. If continuing, review in file groups of under 400 lines each.
- Uncommitted changes: review them, but tell the user the record can only be bound to a commit once they commit.

### 2. Capture intent and acceptance criteria

Pull these from what already exists — the user's request in this session, the ticket or issue, a spec or plan file, commit messages, and every point in the session where the agent asked a question and the user made a call. Do not invent requirements.

- **Intent**: 1–3 sentences on why the change exists.
- **Acceptance criteria**: each one independent and pass/fail-shaped. Use Given/When/Then for behavior. Include the negative cases the user decided ("unauthenticated request gets 401, not 500").
- **Non-goals** the session explicitly ruled out.

If the user is present, show intent + criteria and let them correct before going further — a wrong criterion poisons everything after it. If unattended, mark them `drafted-by: agent`.

### 3. Run deterministic checks

Run what exists, in this order, and keep exit codes and the tail of each output:

1. `$LINT_CMD`, `$TYPECHECK_CMD`, `$TEST_CMD` (detect from the project if no config: package.json scripts, Makefile, pyproject, Cargo, go).
2. `.review/bin/check-invariants.sh <base>` — runs `.review/rules/*.yml` (ast-grep) and `.review/checks/*` against changed files.

Failures here are findings with `source: deterministic`. Fix them before spending model time on review, unless the user says otherwise.

### 4. Select invariants that apply

Read `.review/invariants.yaml`. Keep entries with `status: active` or `shadow` whose `scope` matches a changed path and that defensibly apply to this change. Each selected invariant becomes an extra acceptance criterion tagged `source: invariant/<id>`. Format and lifecycle: [references/invariants.md](references/invariants.md).

### 5. Argue: independent reviewer vs. author

The author agent (you) wrote or watched this code being written and is biased toward it. The reviewer must not share that context.

- Spawn a **fresh subagent** with [references/reviewer-brief.md](references/reviewer-brief.md), filled with: intent, criteria, selected invariants, base ref, and the file list. Give it **none** of the session's reasoning. It reads the code itself.
- **Large or risky changes** (auth, payments, data migrations, concurrency, public API, >300 lines): spawn 2–3 reviewers in parallel, each with one lens from the brief (correctness & edge cases · security & data integrity · invariants, history & prior records).
- **Cross-model** (optional, recommended for risky changes): if `$CROSS_MODEL_CMD` is set, pipe the same brief to it (e.g. a read-only Codex or other-vendor CLI) and merge its findings. Findings two model families agree on gain confidence; a different model family misses different things.
- No subagent tool available: do the review pass yourself only after re-reading the diff from scratch with the brief, and mark the record `reviewer: same-context` so the human discounts it.

Then the author responds to **every** finding, after checking it against the actual code:

| Disposition | When |
|---|---|
| `fixed` | Real issue; fix applied (re-run step 3 checks it touches) |
| `accepted-risk` | Real but not worth the complexity; one-line reason |
| `follow-up` | Real, out of scope; becomes a tracked follow-up |
| `rejected` | Reviewer is wrong; cite the code, test, or decision that shows it |

Rules for the author: verify before agreeing; no performative agreement; do not "fix" things just to end the argument — agents over-fix, and unneeded complexity is a cost. Rules for the reviewer: findings need a concrete failure scenario and a location; no quota; style nits only when an invariant demands them.

**One rebuttal round**: send `rejected` and `accepted-risk` items back to the same reviewer with the author's evidence. Reviewer withdraws or holds. Anything still contested becomes `needs-human`. Never more than two rounds.

### 6. Prove each criterion

For every criterion, produce a verdict — `pass`, `fail`, or `unverified` — and the evidence behind it. A `pass` without evidence is not a pass. Evidence types and how to collect them: [references/evidence.md](references/evidence.md). Prefer, in order: an existing or new test that exercises it · a command run with output · an HTTP request/response against a local server · a screenshot of the UI state · an ast-grep result for structural rules.

`fail` → fix and re-prove, or record why it ships anyway (`needs-human`).

### 7. Write the review record

Write `.review/records/<YYYY-MM-DD>-<branch-slug>.md` from [templates/record.md](templates/record.md). Fill the frontmatter `head:` with the SHA of the last commit that changed code outside `.review/` — `git log -1 --format=%H -- . ':(exclude).review'` — so committing the record does not invalidate it. Record **decisions**: every non-obvious choice from the session and the argument, with `by: human` or `by: agent`, and its disposition.

Set `status: ready` only when no criterion is `fail` and no P1 finding is open; otherwise `status: blocked`.

Commit the record with the change. Never add `REVIEW_SKIP=1` to get past the PR hook — that bypass belongs to the human. When opening the PR, use the record's summary block as the PR body (intent, criteria table, decisions needing a human, follow-ups) and link the record file.

### 8. Hand the human the short version

Lead with what needs their judgment, then what's settled:

1. `needs-human` items, each with both sides in one line each.
2. Agent-made decisions worth a second look (`by: agent`, non-trivial).
3. Criteria verdict table (one line each).
4. Follow-ups created.
5. Invariant candidates (see step 9).

Keep it to one screen. The record has the rest.

### 9. Compound

- A finding that matches one in a prior record (grep `.review/records/`) is a repeated comment → propose an invariant (`status: draft`, provenance = both records) and list it in the hand-off.
- A waived invariant or a `rejected` finding that cites an invariant as wrong → note it under the invariant's `waivers`; three waivers means the invariant needs rewording or retiring.

## init

1. Create `.review/` from `templates/`: `config.env`, `invariants.yaml`, `gitignore` → `.review/.gitignore`, empty `rules/` `checks/` `records/`.
2. Copy `scripts/check-invariants.sh`, `scripts/pre-pr-gate.sh`, `scripts/mine-comments.sh` into `.review/bin/`, executable.
3. Detect lint/typecheck/test commands and the base branch; fill `config.env`; show the user.
4. Offer (don't force) the two enforcement points:
   - **Agent hook** — blocks `gh pr create` until a ready record exists for the current code. Snippet: [references/hooks.md](references/hooks.md).
   - **CI** — `templates/review-ci.yml` → `.github/workflows/review.yml`; runs enforced rules on every PR.
5. Suggest `review mine` next if the repo has PR history.

## mine

Turn the team's past review comments into invariant candidates. Full procedure: [references/invariants.md#mining](references/invariants.md#mining).

1. `.review/bin/mine-comments.sh --limit 1000 --out .review/mined.jsonl` (needs `gh` auth). Bots excluded by default.
2. Classify each comment: `bug` · `rule` · `decision` · `nice-to-have` · `noise`. Only `rule` (and bugs that reveal a rule) continue.
3. Reduce → extract → distill: merge near-duplicates into one rule each; keep the 2–3 best source links as provenance; count occurrences.
4. Write the top ~20 by frequency × severity to `invariants.yaml` as `status: draft`, `owner: unassigned`.
5. Show the user the list; they approve, edit, assign owners. Approved → `active`. An invariant without an owner stays `draft`.

`.review/.gitignore` (from `init`) keeps `mined.jsonl` out of git — raw comments can contain names and internal details. On a public repo, check approved invariants for internal details before committing them.

## promote

Make an `active` invariant deterministic. Procedure: [references/invariants.md#promotion](references/invariants.md#promotion).

1. Decide if it can be structural (ast-grep), a command (`checks/*.sh`), or must stay model-judged. Many can't be promoted; that's fine.
2. Write the rule, plus a positive and a negative example, and test both.
3. Set `status: shadow`: the rule runs at `warning` severity, and step 4 of each review still judges the invariant by model. Record agreement/disagreement in each review record.
4. After 5 reviews with no disagreement and no false positive, set `status: enforced` and the rule's severity to `error` (CI fails on it). The model stops judging it.

## digest

Summarize decisions across records since a date (default: 7 days): grouped by area, agent-made decisions first, open follow-ups with age, `needs-human` items that were never resolved, repeated findings that should become invariants, and invariants with 2+ waivers. This is the reading list that keeps the team's mental model current.
