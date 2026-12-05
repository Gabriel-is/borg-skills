#!/usr/bin/env bash
# pre-pr-gate.sh — agent PreToolUse hook: block `gh pr create` until a ready review record exists.
#
# Reads hook JSON on stdin ({"tool_input":{"command":"..."}}). Passes every other command through.
# Looks in .review/records/*.md for frontmatter `status: ready` and `head:` equal to (or a 7+ char
# prefix of) the last commit that changed files outside .review/.
# Exit 0 = allow, 2 = block (reason on stderr, shown to the agent).
# Bypass for humans: prefix the command with REVIEW_SKIP=1.
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

input=$(cat || true)

cmd=""
if command -v jq >/dev/null 2>&1; then
  cmd=$(printf '%s' "$input" | jq -r '.tool_input.command // empty' 2>/dev/null || true)
elif command -v python3 >/dev/null 2>&1; then
  cmd=$(printf '%s' "$input" | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("tool_input",{}).get("command",""))
except Exception: pass' 2>/dev/null || true)
else
  cmd="$input"   # crude fallback: match against the raw JSON
fi

if ! printf '%s' "$cmd" | grep -Eq '(^|[;&|(`[:space:]])gh[[:space:]]+pr[[:space:]]+create'; then
  exit 0
fi
if printf '%s' "$cmd" | grep -Eq '(^|[[:space:]])REVIEW_SKIP=1([[:space:]]|$)'; then
  exit 0
fi

dir="${CLAUDE_PROJECT_DIR:-$PWD}"
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0   # not a repo: not our business
cd "$root"

head=$(git log -1 --format=%H -- . ':(exclude).review' 2>/dev/null || true)
[[ -n "$head" ]] || exit 0

shopt -s nullglob
for rec in .review/records/*.md; do
  fm=$(awk 'NR==1 && /^---/ {in_fm=1; next} in_fm && /^---/ {exit} in_fm {print}' "$rec")
  rec_head=$(printf '%s\n' "$fm" | sed -n 's/^head:[[:space:]]*\([0-9a-fA-F]*\).*/\1/p' | head -n1)
  rec_status=$(printf '%s\n' "$fm" | sed -n 's/^status:[[:space:]]*\([a-z]*\).*/\1/p' | head -n1)
  if [[ ${#rec_head} -ge 7 && "$head" == "$rec_head"* ]]; then
    if [[ "$rec_status" == "ready" ]]; then
      exit 0
    fi
    echo "Review record $rec covers this code but has status: ${rec_status:-unknown}. Resolve its fail verdicts / open P1 findings (or get a human decision), re-run the review skill, then open the PR." >&2
    exit 2
  fi
done

short=$(git rev-parse --short "$head")
echo "No review record for the current code ($short). Run the review skill first: it writes .review/records/<date>-<branch>.md with head: $head and status: ready. A human can bypass with REVIEW_SKIP=1." >&2
exit 2
