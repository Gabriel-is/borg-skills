#!/usr/bin/env bash
# review-skill-version: 0.2.0
# mine-comments.sh — export a repo's PR review comments as JSONL for invariant mining.
#
# Usage: mine-comments.sh [--repo OWNER/NAME] [--limit N] [--since YYYY-MM-DD] [--include-bots] [--out FILE]
#
#   --repo          default: the current directory's GitHub repo (gh repo view)
#   --limit N       newest N comments of each kind (inline review comments, PR conversation comments).
#                   Default 1000, maximum 10000.
#   --since DATE    only comments updated on/after DATE
#   --include-bots  keep comments from bot accounts (excluded by default)
#   --out FILE      default: stdout. Written atomically (temp file, renamed on success).
#
# Output, one JSON object per line: kind, pr, url, author, path, line, body, diff_hunk, created_at.
# Needs: gh (authenticated). No other dependencies.
# Comment bodies are untrusted text. Keep the output out of git (it can contain names and internal details).
set -euo pipefail

repo="" limit=1000 since="" bots=false out=""
while (($#)); do
  case "$1" in
    --repo) repo="${2:?--repo needs a value}"; shift 2 ;;
    --limit) limit="${2:?--limit needs a value}"; shift 2 ;;
    --since) since="${2:?--since needs a value}"; shift 2 ;;
    --include-bots) bots=true; shift ;;
    --out) out="${2:?--out needs a value}"; shift 2 ;;
    -h|--help) awk 'NR>2 && /^#/ {sub(/^# ?/,""); print; next} NR>2 {exit}' "$0"; exit 0 ;;
    *) echo "mine-comments: unknown argument $1" >&2; exit 2 ;;
  esac
done
if [[ ! "$limit" =~ ^[0-9]+$ ]] || ((limit > 10000)); then
  echo "mine-comments: --limit must be a number up to 10000" >&2; exit 2
fi
if [[ -n "$repo" && ! "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
  echo "mine-comments: --repo must look like OWNER/NAME" >&2; exit 2
fi
if [[ -n "$since" && ! "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
  echo "mine-comments: --since must be YYYY-MM-DD" >&2; exit 2
fi
command -v gh >/dev/null 2>&1 || { echo "mine-comments: gh CLI not found" >&2; exit 2; }
if [[ -z "$repo" ]]; then
  repo=$(gh repo view --json nameWithOwner -q .nameWithOwner) || { echo "mine-comments: pass --repo OWNER/NAME" >&2; exit 2; }
  [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || { echo "mine-comments: unexpected repo name from gh" >&2; exit 2; }
fi

bot_filter='true'
if [[ "$bots" == false ]]; then
  bot_filter='((.user.type // "") != "Bot") and (((.user.login // "") | endswith("[bot]")) | not)'
fi

review_fields='{kind:"review", pr:((.pull_request_url // "") | split("/") | last | tonumber? // null), url:.html_url, author:.user.login, path:.path, line:(.line // .original_line), body:.body, diff_hunk:((.diff_hunk // "") | .[-400:]), created_at:.created_at}'
issue_fields='{kind:"conversation", pr:(.html_url | capture("/pull/(?<n>[0-9]+)").n | tonumber), url:.html_url, author:.user.login, path:null, line:null, body:.body, diff_hunk:null, created_at:.created_at}'

if [[ -n "$out" ]]; then
  tmp_out="$out.tmp.$$"
  trap 'rm -f "$tmp_out"' EXIT
  exec >"$tmp_out"
fi

fetch() { # endpoint extra_filter fields
  local endpoint="$1" extra="$2" fields="$3" page=1 kept=0 raw_count q
  while ((kept < limit)); do
    q="repos/$repo/$endpoint?per_page=100&page=$page&sort=created&direction=desc"
    [[ -n "$since" ]] && q+="&since=${since}T00:00:00Z"
    # First output line is the raw page size (to detect the last page); the rest are kept comments.
    local lines
    lines=$(gh api "$q" --jq "(length | tostring), (.[] | select($bot_filter) | select($extra) | $fields | tojson)")
    raw_count=$(printf '%s\n' "$lines" | head -n1)
    while IFS= read -r line; do
      [[ -z "$line" ]] && continue
      ((kept < limit)) || break
      printf '%s\n' "$line"
      kept=$((kept + 1))
    done < <(printf '%s\n' "$lines" | tail -n +2)
    ((raw_count < 100)) && break
    page=$((page + 1))
  done
  echo "mine-comments: $endpoint → $kept comment(s)" >&2
}

fetch "pulls/comments" 'true' "$review_fields"
fetch "issues/comments" '(.html_url // "") | test("/pull/")' "$issue_fields"

if [[ -n "$out" ]]; then
  exec >&-
  mv "$tmp_out" "$out"
fi
