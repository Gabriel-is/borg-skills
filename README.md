# borg-skills

Agent skills assimilated from the best ideas found in the wild — talks, posts, repos, products — then researched against how other people solve the same problem, rebuilt into one strong version, and improved through use.

Skills follow the open `SKILL.md` format, so they work in Claude Code, Codex, and any agent that reads skill folders.

## Skills

| Skill | What it does | Status |
|---|---|---|
| [`review`](skills/review/SKILL.md) | Reviews code in any shape (PR, branch, uncommitted work, commit, files, snippet, whole repo) with five parallel reviewers, independent confidence scoring, and a security program: threat model, application-security and abuse/hardening reviewers, deterministic scanners, and an honest residual-risk statement. Writes a review record; grows team rules from repeated findings. | v0.2 |
| [`borg`](skills/borg/SKILL.md) | The assimilation process itself: turns a source (video, article, repo, idea) into a researched, multi-source skill in this repo. | v0.2 |

## Install

Claude Code, one skill, user-wide:

```bash
# bash/zsh
git clone https://github.com/Gabriel-is/borg-skills.git ~/src/borg-skills
mkdir -p ~/.claude/skills
ln -s ~/src/borg-skills/skills/review ~/.claude/skills/review
```

Per-project instead: link into `<repo>/.claude/skills/`. Codex reads `~/.codex/skills/` (or `.agents/skills/`); the same symlink works there.

**`/review` may start the built-in reviewer.** Claude Code's bundled code review answers to `/review`, and Codex has its own `/review`. Typing it may not reach this skill; asking for "the review skill" by name does, and so does linking the folder under another name:

```bash
# bash/zsh
ln -s ~/src/borg-skills/skills/review ~/.claude/skills/vet-review
```

**Requirements**: `git` and `bash` 3.2 or newer (macOS default bash works; Linux and WSL too); `jq` recommended (the scanner script needs it to normalize output); `gh` for pull-request features.

**Optional scanners**: the review skill runs gitleaks, osv-scanner, zizmor, semgrep and trivy when they are installed and never installs them itself. What each adds and how to install it: [`skills/review/references/scanners.md`](skills/review/references/scanners.md).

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
  tests/          # run.sh: tests for the scripts (no network, no scanners needed)
```

## License

MIT
