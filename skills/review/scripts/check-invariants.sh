#!/usr/bin/env bash
# review-skill-version: 0.2.0
# check-invariants.sh — run the repo's deterministic invariant checks on changed files.
#
# Usage: check-invariants.sh [--trusted-ref REF] [BASE_REF]
#
# Runs, against files changed since merge-base(BASE_REF, HEAD) plus uncommitted/untracked files:
#   .review/rules/*.yml   ast-grep rules. severity: error = enforced (fails), anything else = shadow (warns)
#   .review/checks/*      executables (or *.sh). Line 2 "# review-status: enforced" fails on non-zero exit;
#                         anything else only warns. Each check gets the changed file paths (./-prefixed)
#                         as arguments, possibly split over several invocations for very long lists.
# BASE_REF defaults to BASE_BRANCH in .review/config.env (parsed, never sourced), then the remote
# default branch, then main.
# --trusted-ref REF  take rules and checks from REF (e.g. the PR base) instead of the working tree,
#                    so the change under review cannot weaken or replace them. Files are still the
#                    working tree's. Use it for untrusted changes and in CI.
# Never downloads anything: if ast-grep is missing, enforced rules fail setup (exit 2) and
# shadow rules are skipped.
# Exit: 0 = no enforced violations, 1 = enforced violation(s), 2 = usage/setup error.
set -euo pipefail

usage() { awk 'NR>2 && /^#/ {sub(/^# ?/,""); print; next} NR>2 {exit}' "$0"; }
die() { printf 'check-invariants: %s\n' "$1" >&2; exit 2; }

cfg_get() { # KEY [FILE] -> value from .review/config.env; parsed, never sourced
  local file="${2:-.review/config.env}" line val
  [[ -f "$file" ]] || return 0
  line=$(grep -E "^[[:space:]]*$1=" "$file" | tail -n 1 || true)
  val=${line#*=}
  val=${val%$'\r'}
  case "$val" in
    \"*\") val=${val#\"}; val=${val%\"} ;;
    \'*\') val=${val#\'}; val=${val%\'} ;;
  esac
  printf '%s' "$val"
}

valid_ref() { # REF -> 0 if safe to hand to git
  case "$1" in ""|-*) return 1 ;; esac
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._/@^~-]+$'
}

trusted_ref="" base=""
while (($#)); do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --trusted-ref) [[ $# -ge 2 ]] || die "--trusted-ref needs a value"; trusted_ref="$2"; shift 2 ;;
    --trusted-ref=*) trusted_ref="${1#*=}"; shift ;;
    --) shift; base="${1:-}"; break ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) base="$1"; shift ;;
  esac
done

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repo"
cd "$root"

list="" trusted_dir="" out_f="" err_f="" rc_f=""
# shellcheck disable=SC2329  # invoked by the EXIT trap
cleanup() { rm -rf "$list" "$out_f" "$err_f" "$rc_f" ${trusted_dir:+"$trusted_dir"}; }
trap cleanup EXIT

if [[ -n "$trusted_ref" ]]; then
  valid_ref "$trusted_ref" || die "invalid --trusted-ref '$trusted_ref'"
  git rev-parse --verify --quiet "$trusted_ref^{commit}" >/dev/null || die "--trusted-ref '$trusted_ref' is not a commit"
fi

[[ -n "$base" ]] || base=$(cfg_get BASE_BRANCH)
[[ -n "$base" ]] || base=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
base="${base:-main}"
valid_ref "$base" || die "invalid base ref '$base'"
if ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then
  if git rev-parse --verify --quiet "origin/$base^{commit}" >/dev/null; then
    base="origin/$base"
  else
    die "base ref '$base' not found (shallow clone? run: git fetch --unshallow, or use fetch-depth: 0 in CI)"
  fi
fi
mb=$(git merge-base "$base" HEAD 2>/dev/null) || die "no merge base between '$base' and HEAD (shallow clone? run: git fetch --unshallow, or use fetch-depth: 0 in CI)"

# NUL-separated, ./-prefixed list of changed files (committed, staged, unstaged, untracked).
list=$(mktemp "${TMPDIR:-/tmp}/review-files.XXXXXX")
{ git diff --name-only -z --diff-filter=ACMR "$mb"; git ls-files -z --others --exclude-standard; } |
while IFS= read -r -d '' f; do
  case "$f" in .review/*) continue ;; esac
  if [[ -f "$f" ]]; then printf './%s\0' "$f"; fi
done | sort -zu > "$list"
count=$(( $(tr -cd '\0' < "$list" | wc -c) ))

short_mb=$(git rev-parse --short "$mb")
if ((count == 0)); then
  echo "check-invariants: no changed files since $short_mb ($base)"
  exit 0
fi
echo "check-invariants: $count changed file(s) since $short_mb ($base)"

rules_dir=.review/rules checks_dir=.review/checks
if [[ -n "$trusted_ref" ]]; then
  trusted_dir=$(mktemp -d "${TMPDIR:-/tmp}/review-trusted.XXXXXX")
  for d in .review/rules .review/checks; do
    if git cat-file -e "$trusted_ref:$d" 2>/dev/null; then
      git archive "$trusted_ref" "$d" | tar -x -C "$trusted_dir"
    fi
  done
  rules_dir="$trusted_dir/.review/rules" checks_dir="$trusted_dir/.review/checks"
  differ=$( { git diff --name-only "$trusted_ref" -- .review/rules .review/checks
              git ls-files --others --exclude-standard -- .review/rules .review/checks; } | sort -u)
  if [[ -n "$differ" ]]; then
    n=$(printf '%s\n' "$differ" | wc -l)
    echo "note: $((n)) rule/check file(s) differ from $trusted_ref and were not used:"
    printf '%s\n' "$differ" | sed 's/^/    /'
  fi
fi

errors=0 warnings=0 setup_errors=0
out_f=$(mktemp "${TMPDIR:-/tmp}/review-out.XXXXXX")
err_f=$(mktemp "${TMPDIR:-/tmp}/review-err.XXXXXX")
rc_f=$(mktemp "${TMPDIR:-/tmp}/review-rc.XXXXXX")

# Runs "$@" + file list through xargs; each invocation appends its exit code to $rc_f.
# Result: the first code other than 0/1 if any, else 1 if any invocation returned 1, else 0.
run_over_files() {
  : > "$rc_f" ; : > "$out_f" ; : > "$err_f"
  # shellcheck disable=SC2016  # expanded by the inner sh, not here
  REVIEW_RC_FILE="$rc_f" xargs -0 sh -c '"$@"; echo "$?" >> "$REVIEW_RC_FILE"' sh "$@" \
    < "$list" > "$out_f" 2> "$err_f" || true
  awk 'BEGIN { r = 0; o = -1 } { if ($1 == 1) r = 1; else if ($1 != 0 && o < 0) o = $1 }
       END { if (o >= 0) print o; else print r }' "$rc_f"
}
indent() { sed 's/^/    /' "$1"; }

shopt -s nullglob
rules=("$rules_dir"/*.yml "$rules_dir"/*.yaml)
if ((${#rules[@]} > 0)); then
  # Note: `sg` is often shadow-utils' switch-group command, not ast-grep, so only `ast-grep` is trusted.
  if ! command -v ast-grep >/dev/null 2>&1; then
    hint="install ast-grep: brew install ast-grep | npm install --global @ast-grep/cli@<version> | cargo install ast-grep --locked"
    if grep -lEq '^severity:[[:space:]]*error' "${rules[@]}" 2>/dev/null; then
      echo "check-invariants: enforced ast-grep rule(s) present but ast-grep is not installed; $hint" >&2
      exit 2
    fi
    echo "SKIP      ${#rules[@]} shadow rule(s): ast-grep not installed ($hint)"
    rules=()
  fi
fi
for rule in ${rules[@]+"${rules[@]}"}; do
  name=${rule#"$trusted_dir"/}
  sev=$(sed -n 's/^severity:[[:space:]]*\([a-z]*\).*/\1/p' "$rule" | head -n 1)
  rc=$(run_over_files ast-grep scan --rule "$rule" --color never)
  if ((rc == 0)) && [[ ! -s "$out_f" ]]; then
    echo "ok        $name"
  elif ((rc == 0)); then
    echo "SHADOW    $name"; warnings=$((warnings + 1)); indent "$out_f"
  elif ((rc == 1)) && [[ "$sev" == error ]]; then
    echo "ENFORCED  $name"; errors=$((errors + 1)); indent "$out_f"
  else
    echo "ERROR     $name (ast-grep exit $rc)"; setup_errors=1; indent "$err_f"
  fi
done

for check in "$checks_dir"/*; do
  [[ -f "$check" ]] || continue
  name=${check#"$trusted_dir"/}
  status=$(sed -n '2s/^#[[:space:]]*review-status:[[:space:]]*\([a-z]*\).*/\1/p' "$check" | tr -d '\r')
  if [[ -x "$check" ]]; then
    rc=$(run_over_files "$check")
  elif [[ "$check" == *.sh ]]; then
    rc=$(run_over_files bash "$check")
  else
    echo "SKIP      $name (not executable)"; continue
  fi
  cat "$err_f" >> "$out_f"
  if ((rc == 0)); then
    echo "ok        $name"
  elif [[ "$status" == enforced ]]; then
    echo "ENFORCED  $name (exit $rc)"; errors=$((errors + 1)); indent "$out_f"
  else
    echo "SHADOW    $name (exit $rc)"; warnings=$((warnings + 1)); indent "$out_f"
  fi
done

echo "check-invariants: $errors enforced violation(s), $warnings shadow warning(s)"
((errors == 0)) || exit 1
((setup_errors == 0)) || exit 2
exit 0
