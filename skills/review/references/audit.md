# Whole-repo audit (`review audit [path] [--security-only]`)

An audit reviews code as it stands rather than a change. Posture is always `reviewer` (no edits), tier is `deep`, and everything found is by definition pre-existing. Output: `.review/audits/<date>-<scope>.md` from `templates/audit.md`. An audit never gates a PR.

`--security-only` runs the security lenses and specialists and skips C, X and D. Without it, C and D run on the highest-risk partitions only (step 4).

## 1. Scope and budget

- Inventory: `git ls-files` (or a file walk outside git), minus vendored, generated, minified, lockfiles, and binary files. Count files and lines per top-level directory and language.
- Identify: entry points (servers, routes, CLIs, jobs, functions), authentication and authorization code, data access, configuration and secrets handling, CI/CD, containers and infrastructure code, dependencies, LLM/agent code.
- Tell the user the plan before spending: scope, number of reviewers, what will be sampled rather than read in full. Rough guide: up to ~15k lines read in full; beyond that, read security-critical areas in full and sample the rest — and say which.
- Untrusted repo (not the user's own): static only, as always.

## 2. Scan

`security-scan.sh --scope all` (add `--trusted` only for the user's own repo). History secret scan on. Record every tool's status.

## 3. Threat model — size 3

Full model per `threat-model.md`: inventory, data flows, boundaries, attacker list, ranked risks, unknowns. In a large repo give this to a dedicated agent; it becomes the first section of the report.

## 4. Review

Cross-cutting specialists, each working repo-wide by enumeration (grep/registration tracing), not by reading every file:

| Agent | Brief |
|---|---|
| A | access-control matrix over **every** entry point |
| S-inj | Lens S, sections 3–4 (injection, SSRF, deserialization, paths): enumerate sinks first, then trace back to inputs |
| S-data | Lens S, sections 2, 5–10 (auth/session, browser-facing, crypto, secrets, errors, logic, config) |
| H-abuse | Lens H, part A (bots, scraping, limits, cost) over every public or user-reachable entry point |
| H-arch | Lens H, parts B and D (blast radius, isolation, egress, validation, detection) |
| P | supply chain, CI/CD, containers, IaC — every manifest, workflow, Dockerfile, infra file |
| L | AI/agent checklist, if any LLM code exists |

Plus, unless `--security-only`: C and D on the 2–3 partitions the threat model ranks riskiest.

Large repos: partition S-inj and S-data by component so no agent has more than roughly 5k lines of primary reading. Cap at 12 agents; ask before more. Each agent returns a `coverage:` block — these build the coverage table.

## 5. Merge, score, cluster

As in the default flow (merge → independent scoring → confirmed / unconfirmed / dropped), then cluster confirmed findings by root cause: "ownership checks missing on 14 handlers" is one finding with a list, and one fix (a shared guard), not 14.

## 6. Report

Fill `templates/audit.md`:
1. **Summary in plain language** — the five things to fix first and why, written for someone who is not a security specialist. No jargon without a one-clause explanation.
2. **Findings** by severity: location(s), what an attacker can do, how to fix, effort (S/M/L).
3. **Unconfirmed** security findings and what would confirm each.
4. **Hardening roadmap**: now (this week) · next (this month) · later — mostly from parts A–D of the hardening checklist.
5. **Coverage table**: area × (read in full / sampled / not examined) × by which agent.
6. **Scanner table**: tool, version, status, counts, what was triaged as false positive and why.
7. **Threat model**.
8. **Security statement** with residual risk and the "next steps no code review can do" list.

## 7. Compound

- Systemic findings → draft invariants (so the default flow catches the next instance).
- Offer `templates/security-ci.yml` so the scanners run on every PR.
- Suggest a re-audit date; add open P1/P2 items as follow-ups for `digest`.
