---
review_skill: 0.2
target_kind: audit
scope: {{whole repo | path}}
commit: {{sha or "not a git repo"}}
date: {{YYYY-MM-DD}}
mode: {{full | security-only}}
trust: {{trusted | untrusted}}
reviewers: [A, S-inj, S-data, H-abuse, H-arch, P]
scoring: independent
files_in_scope: {{n}}
lines_in_scope: {{n}}
scanners_run: []
scanners_missing: []
---

# Audit: {{scope}}

## Summary — what to fix first

{{Plain language, for someone who is not a security specialist. Five items at most. Each: what is wrong, what could happen, what to do, rough effort.}}

1. …

## Findings

| ID | Sev | Score | Area | Location(s) | What an attacker (or a bad day) can do | Fix | Effort |
|---|---|---|---|---|---|---|---|

### Details

#### R1 — {{title}}
- **Where**: …
- **What happens**: …
- **Why it is real**: {{evidence}}
- **Fix**: …

## Unconfirmed

| ID | Sev | Score | Location | Claim | What would confirm it |
|---|---|---|---|---|---|

## Hardening roadmap

- **Now (this week)**: …
- **Next (this month)**: …
- **Later**: …

## Coverage

| Area | Read in full | Sampled | Not examined | By |
|---|---|---|---|---|
| src/api | ✔ | | | A, S-inj |
| infra/ | | | ✔ (no IaC specialist run) | — |

## Security scan

| Tool | Version | Status | Findings | Triage |
|---|---|---|---|---|

## Threat model

{{size 3}}

## Security statement

Scope reviewed: …
Checks performed: …
Not performed / not visible: …
Result: …
Residual risk: …
Next steps that no code review can do for you: …

## Invariant candidates

- …
