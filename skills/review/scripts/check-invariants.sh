#!/usr/bin/env bash
# check-invariants.sh — run the repo's deterministic invariant checks on changed files.
#
# Usage: check-invariants.sh [BASE_REF]
#
# Runs, against files changed since merge-base(BASE_REF, HEAD) plus uncommitted/untracked files:
#   .review/rules/*.yml   ast-grep rules. severity: error = enforced (fails), anything else = shadow (warns)
#   .review/checks/*      executables (or *.sh). Line 2 "# review-status: enforced" fails on non-zero exit;
#                         anything else only warns. Each check gets the changed file paths as arguments.
# BASE_REF defaults to BASE_BRANCH in .review/config.env, then the remote default branch, then main.
# Exit: 0 = no enforced violations, 1 = enforced violation(s), 2 = usage/setup error.
set -euo pipefail

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
fi

root=$(git rev-parse --show-toplevel 2>/dev/null) || { echo "check-invariants: not inside a git repo" >&2; exit 2; }
cd "$root"

base="${1:-}"
if [[ -z "$base" && -f .review/config.env ]]; then
  # shellcheck disable=SC1091
  base=$(set +u; . ./.review/config.env >/dev/null 2>&1; printf '%s' "${BASE_BRANCH:-}")
fi
if [[ -z "$base" ]]; then
  base=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
fi
base="${base:-main}"
if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
  if git rev-parse --verify --quiet "origin/$base^{commit}" >/dev/null; then
    base="origin/$base"
  else
    echo "check-invariants: base ref '$base' not found" >&2; exit 2
  fi
fi
mb=$(git merge-base "$base" HEAD)

files=()
while IFS= read -r f; do
  [[ -f "$f" && "$f" != .review/* ]] && files+=("$f")
done < <({ git diff --name-only --diff-filter=ACMR "$mb"; git ls-files --others --exclude-standard; } | sort -u)

if ((${#files[@]} == 0)); then
  echo "check-invariants: no changed files since $(git rev-parse --short "$mb") ($base)"
  exit 0
fi
echo "check-invariants: ${#files[@]} changed file(s) since $(git rev-parse --short "$mb") ($base)"

errors=0
warnings=0

shopt -s nullglob
rules=(.review/rules/*.yml .review/rules/*.yaml)
if ((${#rules[@]} > 0)); then
  # Note: `sg` is often shadow-utils' switch-group command, not ast-grep, so only `ast-grep` is trusted.
  if command -v ast-grep >/dev/null 2>&1; then
    ag=(ast-grep)
  elif command -v npx >/dev/null 2>&1; then
    ag=(npx --yes @ast-grep/cli)
  else
    echo "check-invariants: ${#rules[@]} ast-grep rule(s) found but ast-grep is not installed (npm i -g @ast-grep/cli)" >&2
    exit 2
  fi
  for rule in "${rules[@]}"; do
    sev=$(sed -n 's/^severity:[[:space:]]*\([a-z]*\).*/\1/p' "$rule" | head -n1)
    set +e
    out=$("${ag[@]}" scan --rule "$rule" --color never "${files[@]}" 2>&1)
    rc=$?
    set -e
    if [[ -n "$out" ]]; then
      if [[ "$sev" == "error" ]]; then
        echo "ENFORCED  $rule"; errors=$((errors + 1))
      else
        echo "SHADOW    $rule"; warnings=$((warnings + 1))
      fi
      printf '%s\n' "$out" | sed 's/^/    /'
    elif ((rc != 0)); then
      echo "ERROR     $rule (ast-grep exit $rc, no output)"; errors=$((errors + 1))
    else
      echo "ok        $rule"
    fi
  done
fi

for check in .review/checks/*; do
  [[ -f "$check" ]] || continue
  status=$(sed -n '2s/^#[[:space:]]*review-status:[[:space:]]*\([a-z]*\).*/\1/p' "$check")
  if [[ -x "$check" ]]; then runner=("$check"); elif [[ "$check" == *.sh ]]; then runner=(bash "$check"); else continue; fi
  set +e
  out=$("${runner[@]}" "${files[@]}" 2>&1)
  rc=$?
  set -e
  if ((rc == 0)); then
    echo "ok        $check"
  elif [[ "$status" == "enforced" ]]; then
    echo "ENFORCED  $check (exit $rc)"; errors=$((errors + 1))
    [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/    /'
  else
    echo "SHADOW    $check (exit $rc)"; warnings=$((warnings + 1))
    [[ -n "$out" ]] && printf '%s\n' "$out" | sed 's/^/    /'
  fi
done

echo "check-invariants: $errors enforced violation(s), $warnings shadow warning(s)"
((errors == 0)) || exit 1
