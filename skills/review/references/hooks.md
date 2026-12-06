# Enforcement points

What these are and are not: the hook is a reminder for a cooperating agent, and the CI job is the enforcement. Neither stops a person from opening a PR in the browser; branch protection with the CI job as a required check does.

## Claude Code hook: no PR without a review record

Add to `.claude/settings.json` (shared) or `.claude/settings.local.json` (just you):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "if": "Bash(gh *)",
            "command": "bash \"$CLAUDE_PROJECT_DIR/.review/bin/pre-pr-gate.sh\""
          }
        ]
      }
    ]
  }
}
```

The `if` filter keeps the script from starting on every shell command; the script itself decides whether the command is `gh pr create` / `gh pr new`. It allows the command when a record in `.review/records/` has `status: ready` and a `fingerprint:` matching the current code (the fingerprint is the same before and after commit, rebase, or amend, and changes when code changes).

Mode — set `GATE_MODE` in `.review/config.env`, or `REVIEW_GATE_MODE` in the environment the agent runs in:

| Mode | Behaviour |
|---|---|
| `block` (default) | The command is refused with the reason; the agent runs the review skill |
| `ask` | You get a permission prompt with the reason and decide |
| `off` | No gate |

There is deliberately no in-command bypass: an agent could type it. Agents are told never to change the mode.

A hook runs with your user's permissions. `.review/bin/pre-pr-gate.sh` is a file in the repo — review changes to it like any code, and add `.review/` and `.github/` to CODEOWNERS.

Other agents: anything that can run a pre-command hook can call the script with `{"cwd":"…","tool_input":{"command":"…"}}` on stdin; exit 2 means block.

## CI

- `templates/review-ci.yml` → `.github/workflows/review.yml`: runs enforced invariant rules on every PR, taking the script, rules and checks **from the base branch** so a PR cannot weaken its own gate. New or changed rules take effect once merged.
- `templates/security-ci.yml` → `.github/workflows/security.yml` (optional): runs `security-scan.sh` on PRs and weekly.
- Make both required status checks in branch protection.
