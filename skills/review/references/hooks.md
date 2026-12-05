# Enforcement points

## Claude Code hook: no PR without a review record

Blocks `gh pr create` until `.review/records/` holds a `status: ready` record whose `head:` is the last commit that changed code. Add to the project's `.claude/settings.json` (shared with the team) or `.claude/settings.local.json` (just you):

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "bash \"$CLAUDE_PROJECT_DIR/.review/bin/pre-pr-gate.sh\""
          }
        ]
      }
    ]
  }
}
```

The script reads the hook's JSON on stdin, ignores every command that isn't `gh pr create`, and exits `2` with a reason (which Claude Code shows to the agent) when no matching ready record exists. The agent then runs the review skill. Escape hatch for a human: put `REVIEW_SKIP=1` before the command, e.g. `REVIEW_SKIP=1 gh pr create …`. The skill tells agents never to add it themselves; for a hard gate, delete the `REVIEW_SKIP` check from the project's copy of the script.

Other agents: anything that can run a pre-command hook can call the same script; it only needs `{"tool_input":{"command":"…"}}` on stdin. For plain git, run it from a `pre-push` hook with `echo '{"tool_input":{"command":"gh pr create"}}' | .review/bin/pre-pr-gate.sh`.

## CI: enforce promoted rules

`templates/review-ci.yml` → `.github/workflows/review.yml`. It runs `.review/bin/check-invariants.sh` against the PR's base on every pull request. Only `enforced` rules (`severity: error` in ast-grep, `# review-status: enforced` in checks) fail the build; shadow rules print warnings.
