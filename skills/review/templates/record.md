---
branch: {{branch}}
base: {{base_ref}}
head: {{last_code_commit_sha}}      # git log -1 --format=%H -- . ':(exclude).review'
date: {{YYYY-MM-DD}}
status: ready                        # ready | blocked
reviewer: subagent                   # subagent | subagent+cross-model | same-context
criteria_drafted_by: human           # human | agent
lines_changed: {{n}}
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

## Needs a human

- {{decision or contested finding}} — author: {{one line}} / reviewer: {{one line}}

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

## Deterministic checks

| Check | Result |
|---|---|
| lint | pass |
| typecheck | pass |
| tests | 142 passed |
| invariants (enforced) | 0 errors |
| invariants (shadow) | 1 warning — agreed with model: yes/no |

## Findings

| ID | Sev | Conf | Location | Claim | Disposition | Note |
|---|---|---|---|---|---|---|
| R1 | P1 | 90 | src/a.py:42 | … | fixed | commit abc123 |
| R2 | P2 | 75 | src/b.py:10 | … | rejected → withdrawn | test_y covers it |
| R3 | P3 | 85 | src/c.py:7 | … | follow-up | |

## Evidence

### AC-1
```
$ pytest tests/test_x.py -q
3 passed in 0.41s
```

## Invariant candidates

- {{repeated finding → proposed rule}} (seen in {{other record}})
