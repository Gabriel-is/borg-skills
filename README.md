# borg-skills

Agent skills assimilated from the best ideas found in the wild — talks, posts, repos, products — then researched against how other people solve the same problem, rebuilt into one strong version, and improved through use.

Skills follow the open `SKILL.md` format, so they work in Claude Code, Codex, and any agent that reads skill folders.

## Skills

| Skill | What it does | Status |
|---|---|---|
| [`review`](skills/review/SKILL.md) | Pre-PR review: captures intent and acceptance criteria, runs deterministic checks, has a fresh-context reviewer argue with the author, collects evidence, and writes a review record the human reads instead of the diff. Grows team rules (invariants) from repeated findings. | v0.1 |
| [`clean`](skills/clean/SKILL.md) | Cleans and organizes media folders (downloads, movies, TV, libraries sorted by person) from a config file: quarantines disguised executables, consistent naming, subtitles beside videos, duplicates by frame fingerprint, HEVC re-encode queue, lossless .ts → .mp4 remux. | v0.1 |
| [`borg`](skills/borg/SKILL.md) | The assimilation process itself: turns a source (video, article, repo, idea) into a researched, multi-source skill in this repo. | v0.1 |

## Install

Claude Code, one skill, user-wide:

```bash
# bash/zsh
git clone https://github.com/Gabriel-is/borg-skills.git ~/src/borg-skills
mkdir -p ~/.claude/skills
ln -s ~/src/borg-skills/skills/review ~/.claude/skills/review
```

Per-project instead: link into `<repo>/.claude/skills/`. Codex reads `~/.codex/skills/` (or `.agents/skills/`); the same symlink works there.

## How a skill gets here

Every skill is built with the [`borg`](skills/borg/SKILL.md) process:

1. **Ingest** the trigger source (often a YouTube talk).
2. **Research** at least 4 other approaches to the same problem — official tools, open-source skills/plugins, commercial products, and the underlying research.
3. **Synthesize**: keep what each does best, drop what fails in practice, resolve conflicts on purpose.
4. **Build** a skill that runs with no paid service and no personal config.
5. **Record provenance** in the skill's `SOURCES.md`: what was taken from where, what was rejected and why.
6. **Iterate from use**: every change after v0.1 lands in the skill's changelog with the real-world reason.

## Layout

```
skills/<name>/
  SKILL.md        # the skill (frontmatter: name, description)
  SOURCES.md      # provenance + changelog
  references/     # loaded on demand
  scripts/        # deterministic helpers
  templates/      # files the skill copies into a project
```

## License

AGPL-3.0-or-later (see LICENSE): use, change and share freely; any copy or modified version, including one offered as a service, has to stay open under the same license.
