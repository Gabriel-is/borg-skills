---
review_skill: 0.2
target_kind: branch                  # branch | worktree
target: {{branch or description}}
base: {{base_ref}}
head: {{sha at review time}}         # informational
fingerprint: {{target.sh fingerprint}}   # the PR gate matches on this; survives commit, rebase and amend
date: {{YYYY-MM-DD}}
status: ready                        # ready | blocked
posture: author                      # author | reviewer
trust: trusted                       # trusted | untrusted | trusted (user override)
tier: standard                       # trivial | quick | standard | deep
reviewers: [C, S, H, X, D]           # plus specialists A, P, L; Q for quick
reviewer_context: subagent           # subagent | subagent+cross-model | same-context
scoring: independent                 # independent | self
criteria_drafted_by: human           # human | agent
lines_changed: {{n}}
scanners_run: []                     # e.g. [gitleaks 8.x, osv-scanner 2.x, zizmor 1.x]
scanners_missing: []                 # e.g. [semgrep, trivy]
supersedes:                          # earlier record for the same target, if any
---

# {{short title}}

<!-- PR-SUMMARY:START — paste this block as the PR body -->

## Intent

{{1–3 sentences: why this change exists}}

## Acceptance criteria

| # | Criterion | Verdict | Evidence |
|---|---|---|---|
| AC-1 | Given … when … then … | pass | `test_x` passes (new) |
| AC-2 | … | unverified | needs staging credentials |
| inv/http-timeout | Every outbound HTTP call sets a timeout | pass | ast-grep: 0 matches |

## Security summary

{{one or two sentences from the security statement: findings confirmed/open, what was not covered}}

## Needs a human

- {{decision, contested finding, or unconfirmed security finding}} — author: {{one line}} / reviewer: {{one line}}

## Decisions

| Decision | By | Why |
|---|---|---|
| {{chose X over Y}} | human | {{reason}} |
| {{accepted risk Z}} | agent | {{reason}} |

## Follow-ups

- [ ] {{item}} ({{finding id or reason}})

<!-- PR-SUMMARY:END -->

## Non-goals

- {{explicitly out of scope}}

## Threat model

{{size 1 line, or the size 2 table + abuse cases + "must not make worse"}}

## Deterministic checks

| Check | Result |
|---|---|
| lint | pass |
| typecheck | pass |
| tests | 142 passed |
| invariants (enforced) | 0 errors |
| invariants (shadow) | 1 warning — agreed with model: yes/no |
| security scan | 0 critical, 1 high, 2 medium — see below |

## Security scan

| Tool | Version | Status | Findings | Triage |
|---|---|---|---|---|
| gitleaks | 8.x | ran | 0 | — |
| osv-scanner | 2.x | ran | 1 high | confirmed → R2 |
| semgrep | — | missing | — | not covered |

## Findings

| ID | Sev | Score | Lens | Location | Claim | Disposition | Note |
|---|---|---|---|---|---|---|---|
| R1 | P1 | 100 | S, A | src/api/invites.ts:42 | Any member can create an admin invite | fixed | commit abc123; test added |
| R2 | P2 | 90 | H | package-lock.json | … | follow-up | |
| R3 | P2 | 85 | C | src/b.py:10 | … | rejected → withdrawn | test_y covers it |

### Unconfirmed (security or P1, score 50–79) — for a human

| ID | Sev | Score | Location | Claim | What would confirm it |
|---|---|---|---|---|---|

### Pre-existing (not introduced by this change)

| ID | Sev | Location | Claim |
|---|---|---|---|

### Dropped (below threshold)

| ID | Score | Claim | Scorer's reason |
|---|---|---|---|

## Evidence

### AC-1
```
$ pytest tests/test_x.py -q
3 passed in 0.41s
```

## Security statement

Scope reviewed: {{…}}
Checks performed: {{…}}
Not performed / not visible: {{…}}
Result: {{…}}
Residual risk: {{…}}
Next steps that no code review can do for you: {{…}}

## Invariant candidates

- {{repeated finding → proposed rule}} (seen in {{other record}})
