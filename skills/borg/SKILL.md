---
name: borg
description: Assimilate an idea into a new or improved agent skill in the borg-skills repo. Use when the user shares a video, article, repo, product or idea and says to "borg it", make a skill of it, or add it to borg-skills. Researches how others solve the same problem before building, so the result is never a copy of one source.
---

# Borg: assimilate a source into a skill

The user's source is the trigger, not the spec. A single talk or post is one team's answer, often shaped by the product they sell. The job is the best version of the *capability*, built from several sources and the user's own goals.

## 1. Ingest the trigger

- Video: get the transcript (with timestamps). Article/repo: read it in full.
- Write down, in 5–10 bullets: the problem it solves, the mechanism, the claimed results, and what the author is selling (vendor bias is normal; note it).
- Separate **principles** (portable) from **product features** (need their service).

## 2. Research the field (minimum 4 other sources)

Search for, and read, at least one from each bucket that exists:

| Bucket | Examples of where to look |
|---|---|
| Official/first-party | Anthropic, OpenAI, GitHub plugins and docs for the same job |
| Open-source skills/plugins | skill marketplaces, popular `SKILL.md` repos, Claude Code plugins, Codex plugins |
| Commercial products | how paid tools frame and solve it (features worth copying without the service) |
| Evidence | studies, postmortems, benchmarks, practitioner write-ups that report what failed |

For each source capture: what it does, what it does better than the trigger, known failure modes. Keep a source table; it becomes `SOURCES.md`.

## 3. Synthesize

- Build a comparison: capability × source. Mark where sources agree (keep), disagree (decide and write down why), and gaps none cover.
- Prefer mechanisms that are **deterministic where possible, model-judged where necessary**.
- Prefer things that persist outside the chat session (files in the repo) over things that live only in context.
- Cut anything that needs a paid service, a specific person's setup, or secrets. Optional integrations are fine if the skill works without them.

## 4. Build

Layout under `skills/<name>/`:

- `SKILL.md` — frontmatter `name` + `description` (the description decides when the skill fires: say what it does *and* when to use it). Body under ~300 lines; push detail into `references/`.
- `references/` — loaded only when a step needs it; link each from SKILL.md with when-to-read.
- `scripts/` — deterministic helpers in bash that runs on macOS's bash 3.2 and on Linux (no bash-4 features, no GNU-only flags), or Python stdlib. `set -euo pipefail`, `--help`, no network unless the job is network. Scripts never `source` or `eval` anything from the target project, read filenames NUL-separated, and validate values before passing them to other programs.
- `templates/` — files the skill copies into a target project.
- `SOURCES.md` — source table, what was taken/rejected, changelog.

Public-repo rules: no personal names, paths, tokens, account IDs, internal URLs, or employer content. Anything user-specific goes in a config the skill reads from the target project, not in the skill.

## 5. Verify

- Run every script against a scratch git repo; test the failure paths too.
- Read SKILL.md cold, as an agent with no context: can each step be executed without guessing?
- Check the description triggers on the obvious phrasings and not on unrelated ones.
- Security-review your own scripts as if a hostile repository will run them: file names, branch names, config files and tool output are attacker-controlled.
- Run the skill's own review on the skill (`review skills/<name>`), and `shellcheck` on every script.

## 6. Ship and iterate

- Add the skill to the README table. Branch + PR.
- Every later change: one changelog line in `SOURCES.md` with the real-world reason ("reviewer flagged style nits as P1 three times → tightened severity rubric").
