#!/usr/bin/env bash
# review-skill-version: 0.2.0
# pre-pr-gate.sh — agent PreToolUse hook: hold `gh pr create` until a ready review record covers the code.
#
# Reads hook JSON on stdin ({"cwd":"…","tool_input":{"command":"…"}}). Every other command passes.
# A record in .review/records/*.md covers the code when its frontmatter has status: ready and either
#   fingerprint: equal to the stable patch-id of (merge-base(base, HEAD) → HEAD, excluding .review/), or
#   head:        equal to (or a 7+ char prefix of) the last commit that changed files outside .review/  (v0.1 records)
# Mode: REVIEW_GATE_MODE in the hook's environment, else GATE_MODE in .review/config.env, else block.
#   block  exit 2 with the reason (shown to the agent)
#   ask    ask the human to approve in the UI (PreToolUse permissionDecision "ask")
#   off    allow
# Exit 0 = allow (or ask), 2 = block. This is a speed bump for a cooperating agent, not a security
# boundary: enforce with branch protection and CI.
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  awk 'NR>2 && /^#/ {sub(/^# ?/,""); print; next} NR>2 {exit}' "$0"
  exit 0
fi

input=$(cat || true)

json_get() { # $1 = jq path, $2 = python expression on d
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$input" | jq -r "$1 // empty" 2>/dev/null || true
  elif command -v python3 >/dev/null 2>&1; then
    printf '%s' "$input" | python3 -c 'import json,sys
try:
    d=json.load(sys.stdin); print('"$2"')
except Exception:
    pass' 2>/dev/null || true
  fi
}

cmd=$(json_get '.tool_input.command' '(d.get("tool_input") or {}).get("command","")')
hook_cwd=$(json_get '.cwd' 'd.get("cwd","")')
[[ -n "$cmd" ]] || cmd="$input"   # no JSON parser: match against the raw text

# gh [global flags] pr create|new, as a command word (start, or after ; & | ( ` " or whitespace;
# the double quote on either side covers matching raw hook JSON when neither jq nor python3 exists)
if ! printf '%s' "$cmd" | grep -Eq '(^|[;&|(`"[:space:]])gh[[:space:]]+([^;&|]*[[:space:]])?pr[[:space:]]+(create|new)([[:space:];&|)"]|$)'; then
  exit 0
fi

dir="${hook_cwd:-${CLAUDE_PROJECT_DIR:-$PWD}}"
[[ -d "$dir" ]] || dir="$PWD"
root=$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || exit 0   # not a repo: not our business
cd "$root"
[[ -d .review ]] || exit 0                                              # review not set up here

cfg_get() { # KEY -> value from .review/config.env; parsed, never sourced
  local line val
  [[ -f .review/config.env ]] || return 0
  line=$(grep -E "^[[:space:]]*$1=" .review/config.env | tail -n 1 || true)
  val=${line#*=}
  val=${val%$'\r'}
  case "$val" in
    \"*\") val=${val#\"}; val=${val%\"} ;;
    \'*\') val=${val#\'}; val=${val%\'} ;;
  esac
  printf '%s' "$val"
}

mode="${REVIEW_GATE_MODE:-$(cfg_get GATE_MODE)}"
case "$mode" in off) exit 0 ;; ask|block) ;; *) mode=block ;; esac

decide() { # $1 = reason
  if [[ "$mode" == ask ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq -cn --arg r "$1" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:$r}}'
      exit 0
    fi
  fi
  printf '%s\n' "$1" >&2
  exit 2
}

fm_get() { # FILE KEY -> first frontmatter value (first whitespace-delimited token)
  awk -v k="$2" '
    NR==1 { if ($0 !~ /^---/) exit; next }
    /^---/ { exit }
    index($0, k ":") == 1 { v=$0; sub(/^[^:]*:[ \t]*/, "", v); sub(/[ \t\r#].*$/, "", v); print v; exit }
  ' "$1"
}

fingerprint() { # BASE -> stable patch-id of merge-base(BASE,HEAD)..HEAD outside .review/ ; empty if none
  local base="$1" mb
  case "$base" in ""|-*) return 0 ;; esac
  printf '%s' "$base" | grep -Eq '^[A-Za-z0-9._/-]+$' || return 0
  if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
    git rev-parse --verify --quiet "origin/$base^{commit}" >/dev/null || return 0
    base="origin/$base"
  fi
  mb=$(git merge-base "$base" HEAD 2>/dev/null) || return 0
  git diff "$mb" HEAD -- . ':(exclude).review' | git patch-id --stable | cut -d' ' -f1
}

legacy_head=$(git log -1 --format=%H -- . ':(exclude).review' 2>/dev/null || true)
blocked_rec="" blocked_status=""

shopt -s nullglob
for rec in .review/records/*.md; do
  kind=$(fm_get "$rec" target_kind)
  case "$kind" in ""|branch|worktree) ;; *) continue ;; esac
  status=$(fm_get "$rec" status)
  rec_fp=$(fm_get "$rec" fingerprint)
  rec_head=$(fm_get "$rec" head)
  match=no
  if [[ "$rec_fp" =~ ^[0-9a-f]{40,64}$ ]]; then
    fp=$(fingerprint "$(fm_get "$rec" base)")
    [[ -n "$fp" && "$fp" == "$rec_fp" ]] && match=yes
  fi
  if [[ $match == no && -n "$legacy_head" && "$rec_head" =~ ^[0-9a-fA-F]{7,64}$ && "$legacy_head" == "$rec_head"* ]]; then
    match=yes
  fi
  [[ $match == yes ]] || continue
  [[ "$status" == ready ]] && exit 0
  blocked_rec=$rec blocked_status=${status:-unknown}
done

if [[ -n "$blocked_rec" ]]; then
  decide "Review record $blocked_rec covers this code but has status: $blocked_status. Resolve its failed criteria and open P1 findings (or get a human decision), re-run the review skill, then open the PR."
fi
decide "No ready review record covers the current code. Run the review skill first (it writes .review/records/<date>-<target>.md with a fingerprint). Do not change GATE_MODE yourself; that decision belongs to the human."
