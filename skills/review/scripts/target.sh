#!/usr/bin/env bash
# review-skill-version: 0.2.0
# target.sh — work out exactly what is being reviewed, and what can be done with it.
#
# Usage:
#   target.sh resolve [TARGET...] [--base REF] [--staged] [--worktree] [--audit] [--kind KIND]
#   target.sh fingerprint [--base REF] [--head]
#   target.sh --help
#
# resolve: TARGET forms (first match wins; --kind KIND forces the kind):
#   --audit | --staged | --worktree               audit / staged / worktree
#   pr:N  #N  N  https://github.com/O/R/pull/N    pr (fetched to refs/review/pr-N; your branches untouched)
#   A..B  A...B                                   range
#   existing path(s)                              paths (whole files, no diff)
#   a commit or branch name                       commit, or branch when it names another branch
#   (nothing)                                     auto-detect: branch, worktree, or commit HEAD
# Prints key=value lines (never eval them): kind in_git root branch default_branch base merge_base
# head diff_cmd files_file files_count lines_changed untracked_count shallow has_gh posture_hint
# trust_hint sensitive tier_hint fingerprint pr_* and zero or more note= lines.
# files_file is a temp file with one path per line (relative to root); names containing newlines
# are not supported in that list. pr_body_file holds the PR description: untrusted text.
#
# fingerprint: stable patch-id of merge-base(base, HEAD) -> working tree (default, includes staged,
# unstaged and untracked files) or -> HEAD (--head, what the PR gate computes), excluding .review/.
# The same before and after commit, rebase or amend; different as soon as code changes. Empty
# output means no changes.
#
# Never runs project code. Network only for `resolve pr:N` (git fetch, gh pr view).
# Exit: 0 ok; 2 usage error or unresolvable target; 3 not in a git repo for a kind that needs one.
set -euo pipefail

usage() { awk 'NR>2 && /^#/ {sub(/^# ?/,""); print; next} NR>2 {exit}' "$0"; }
die() { printf 'target.sh: %s\n' "$1" >&2; exit "${2:-2}"; }
emit() { printf '%s=%s\n' "$1" "$(printf '%s' "${2:-}" | tr '\n\r' '  ')"; }
note() { notes+=("$1"); }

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

valid_ref() { # REF -> 0 when safe to hand to git
  case "$1" in ""|-*) return 1 ;; esac
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._/@^~:#-]+$'
}
is_commit() { git rev-parse --verify --quiet "$1^{commit}" >/dev/null 2>&1; }

EXCLUDES=(':(exclude).review/records' ':(exclude).review/audits' ':(exclude).review/evidence' ':(exclude).review/reports')
EXCL_TEXT="-- . ':(exclude).review/records' ':(exclude).review/audits' ':(exclude).review/evidence' ':(exclude).review/reports'"

# ---------- base and fingerprint ----------

resolve_base() { # [EXPLICIT] -> resolved ref on stdout, or nothing
  local cand name
  if [[ -n "${1:-}" ]]; then
    valid_ref "$1" || return 0
    if is_commit "$1"; then printf '%s' "$1"; elif is_commit "origin/$1"; then printf 'origin/%s' "$1"; fi
    return 0
  fi
  cand=$(cfg_get BASE_BRANCH)
  valid_ref "$cand" || cand=""
  for name in "$cand" "$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)" main master; do
    [[ -n "$name" ]] || continue
    if is_commit "$name"; then printf '%s' "$name"; return 0; fi
    if is_commit "origin/$name"; then printf 'origin/%s' "$name"; return 0; fi
  done
}

fingerprint() { # $1 = base ref (resolved), $2 = "head" or "worktree"
  local mb tree tmp
  mb=$(git merge-base "$1" HEAD 2>/dev/null) || return 0
  if [[ "$2" == head ]]; then
    tree=HEAD
  else
    # A temporary index captures staged, unstaged and untracked files (respecting .gitignore)
    # without touching the user's index. `git add` writes loose objects for untracked files into
    # .git/objects; that is harmless and `git gc` collects them.
    tmp=$(mktemp "${TMPDIR:-/tmp}/review-index.XXXXXX")
    cp "$(git rev-parse --git-path index)" "$tmp" 2>/dev/null || : > "$tmp"
    GIT_INDEX_FILE="$tmp" git add -A >/dev/null 2>&1 || true
    tree=$(GIT_INDEX_FILE="$tmp" git write-tree)
    rm -f "$tmp"
  fi
  git diff "$mb" "$tree" -- . ':(exclude).review' | git patch-id --stable | cut -d' ' -f1
}

# ---------- file lists ----------

nul_list=""
add_git_names() { # git args... -> append NUL names (minus excluded .review dirs) to $nul_list
  git "$@" | while IFS= read -r -d '' f; do
    case "$f" in .review/records/*|.review/audits/*|.review/evidence/*|.review/reports/*) continue ;; esac
    printf '%s\0' "$f"
  done >> "$nul_list"
}
add_find_names() { # PATH -> pruned file walk, NUL names
  local p="$1"
  case "$p" in /*|./*|../*) ;; *) p="./$p" ;; esac
  find "$p" \( -name .git -o -name node_modules -o -name vendor -o -name dist -o -name build \
       -o -name .venv -o -name target -o -name __pycache__ \) -prune -o -type f -print0 >> "$nul_list"
}

numstat_lines() { # git diff args... -> added+deleted, skipping binary and generated/lock files
  local total=0 rec a d p
  while IFS= read -r -d '' rec; do
    a=${rec%%$'\t'*}; rest=${rec#*$'\t'}; d=${rest%%$'\t'*}; p=${rest#*$'\t'}
    [[ "$a" == - || "$d" == - ]] && continue
    is_generated "$p" && continue
    total=$((total + a + d))
  done < <(git diff --numstat -z --no-renames "$@")
  printf '%s' "$total"
}
is_generated() {
  case "$1" in
    *.lock|package-lock.json|*/package-lock.json|pnpm-lock.yaml|*/pnpm-lock.yaml) return 0 ;;
    go.sum|*/go.sum|*.min.*|dist/*|*/dist/*|vendor/*|*/vendor/*|*.snap|*.pb.go|*_generated.*) return 0 ;;
  esac
  return 1
}
count_lines_of_list() { # NUL list file -> total lines (text files)
  local n
  n=$(xargs -0 cat -- < "$1" 2>/dev/null | wc -l) || n=0
  printf '%s' "$(( n ))"
}

# ---------- argument parsing ----------

[[ $# -gt 0 ]] || { usage; exit 2; }
cmd="$1"; shift
case "$cmd" in
  -h|--help) usage; exit 0 ;;
  resolve|fingerprint) ;;
  *) die "unknown command '$cmd' (resolve | fingerprint | --help)" ;;
esac

targets=() notes=() base_arg="" kind_arg="" flag_kind="" fp_head=no
while (($#)); do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --base) [[ $# -ge 2 ]] || die "--base needs a value"; base_arg="$2"; shift 2 ;;
    --kind) [[ $# -ge 2 ]] || die "--kind needs a value"; kind_arg="$2"; shift 2 ;;
    --staged) flag_kind=staged; shift ;;
    --worktree) flag_kind=worktree; shift ;;
    --audit) flag_kind=audit; shift ;;
    --head) fp_head=yes; shift ;;
    --) shift; while (($#)); do targets+=("$1"); shift; done ;;
    -*) die "unknown option '$1'" ;;
    *) targets+=("$1"); shift ;;
  esac
done

if [[ -n "$base_arg" ]] && ! valid_ref "$base_arg"; then die "invalid --base '$base_arg'"; fi
case "$kind_arg" in ""|pr|branch|worktree|staged|commit|range|paths|audit) ;; *) die "invalid --kind '$kind_arg'" ;; esac

accepted="accepted targets: pr:N, #N, N, a GitHub pull URL, A..B, A...B, existing paths, a commit or branch, --staged, --worktree, --audit"
for t in ${targets[@]+"${targets[@]}"}; do
  case "$t" in -*) die "target '$t' must not start with '-'; $accepted" ;; esac
  [[ -e "$t" ]] && continue
  printf '%s' "$t" | grep -Eq '^[A-Za-z0-9._/@^~:#-]+$' || die "invalid target '$t'; $accepted"
done

in_git=no root=""
if root=$(git rev-parse --show-toplevel 2>/dev/null); then in_git=yes; else root=$PWD; fi

# ---------- fingerprint subcommand ----------

if [[ "$cmd" == fingerprint ]]; then
  [[ $in_git == yes ]] || die "not inside a git repository" 3
  cd "$root"
  base=$(resolve_base "$base_arg")
  [[ -n "$base" ]] || die "no base branch found (pass --base REF)"
  if [[ $fp_head == yes ]]; then fingerprint "$base" head; else fingerprint "$base" worktree; fi
  exit 0
fi

# ---------- classify ----------

kind="" tgt="${targets[0]:-}" ntargets=${#targets[@]}
if [[ -n "$kind_arg" ]]; then kind=$kind_arg
elif [[ -n "$flag_kind" ]]; then kind=$flag_kind
elif ((ntargets == 0)); then kind=auto
elif ((ntargets > 1)); then
  for t in "${targets[@]}"; do [[ -e "$t" ]] || die "'$t' is not an existing path; several targets are only accepted as paths"; done
  kind=paths
else
  case "$tgt" in
    pr:*|\#*|https://github.com/*/pull/*) kind="pr" ;;
    *)
      if [[ "$tgt" =~ ^[0-9]+$ ]]; then kind="pr"
      elif [[ "$tgt" == *..* && $in_git == yes ]]; then
        a=${tgt%%..*}; b=${tgt#*..}; b=${b#.}
        if [[ -n "$a" && -n "$b" ]] && (cd "$root" && is_commit "$a" && is_commit "$b"); then kind=range; fi
      fi
      if [[ -z "$kind" && -e "$tgt" ]]; then kind=paths; fi
      if [[ -z "$kind" && $in_git == yes ]] && (cd "$root" && is_commit "$tgt"); then kind=commit; fi
      [[ -n "$kind" ]] || die "cannot resolve target '$tgt'; $accepted"
      ;;
  esac
fi

case "$kind" in
  pr|branch|worktree|staged|commit|range)
    [[ $in_git == yes ]] || die "target kind '$kind' needs a git repository" 3 ;;
esac

# paths inside git: list them relative to the repo root before changing directory
nul_list=$(mktemp "${TMPDIR:-/tmp}/review-files0.XXXXXX")
trap 'rm -f "$nul_list"' EXIT
if [[ "$kind" == auto && $in_git == no ]]; then kind=paths; targets=(.); fi
if [[ "$kind" == paths ]]; then
  ((${#targets[@]})) || targets=(.)
  for t in "${targets[@]}"; do
    [[ -e "$t" ]] || die "path '$t' does not exist"
    if [[ $in_git == yes ]]; then
      add_git_names ls-files -z --full-name -- "$t"
      add_git_names ls-files -z --full-name --others --exclude-standard -- "$t"
    else
      add_find_names "$t"
    fi
  done
fi
if [[ "$kind" == audit && $in_git == no ]]; then add_find_names .; fi

cd "$root"

branch="" default_branch="" base="" merge_base="" head="" diff_cmd="" fp="" untracked=0 lines=0
posture="" trust="" pr_number="" pr_title="" pr_author="" pr_cross="" pr_body_file=""
[[ $in_git == yes ]] && branch=$(git symbolic-ref --quiet --short HEAD 2>/dev/null || true)
if [[ $in_git == yes ]]; then
  default_branch=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)
  default_branch=${default_branch#origin/}
fi

has_gh=no
if command -v gh >/dev/null 2>&1; then
  if gh auth status >/dev/null 2>&1; then has_gh=yes; else has_gh=unauthenticated; fi
fi

# auto-detect
if [[ "$kind" == auto ]]; then
  base=$(resolve_base "$base_arg")
  dirty=$(git status --porcelain --untracked-files=normal 2>/dev/null | head -n 1)
  if [[ -z "$base" ]]; then
    kind=commit tgt=HEAD; note "no base branch found; reviewing the last commit"
  else
    ahead=$(git rev-list --count "$base..HEAD" 2>/dev/null || echo 0)
    base_name=${base#origin/}
    if [[ -n "$branch" && "$branch" != "$base_name" ]] && { ((ahead > 0)) || [[ -n "$dirty" ]]; }; then
      kind=branch
    elif [[ -n "$dirty" ]]; then
      kind=worktree
    else
      kind=commit tgt=HEAD
      note "clean tree on the base branch: ask the user (last commit, a PR number, a path, or an audit); unattended default is the last commit"
    fi
  fi
fi

# a single commit-ish naming a branch other than the current one is a branch review
branch_head=""
if [[ "$kind" == commit && -n "$tgt" && "$tgt" != HEAD && -z "$kind_arg" ]]; then
  if git show-ref --verify --quiet "refs/heads/$tgt" || git show-ref --verify --quiet "refs/remotes/$tgt"; then
    if [[ "$tgt" != "$branch" ]]; then kind=branch branch_head=$tgt; fi
  fi
fi

if [[ "$kind" == branch || "$kind" == worktree ]]; then
  [[ -n "$base" ]] || base=$(resolve_base "$base_arg")
  if [[ -z "$base" ]]; then
    if [[ -n "$base_arg" ]]; then die "base '$base_arg' not found"; fi
    if [[ "$kind" == branch ]]; then
      kind=commit tgt=HEAD; note "no base branch found; reviewing the last commit"
    else
      note "no base branch found; no fingerprint"
    fi
  fi
fi

untracked_names() { add_git_names ls-files -z --others --exclude-standard; }
count_untracked() { git ls-files -z --others --exclude-standard | tr -cd '\0' | wc -c; }
untracked_lines() {
  local t; t=$(mktemp "${TMPDIR:-/tmp}/review-untracked.XXXXXX")
  git ls-files -z --others --exclude-standard > "$t"
  count_lines_of_list "$t"; rm -f "$t"
}

case "$kind" in
  branch)
    if [[ -n "$branch_head" ]]; then
      head=$(git rev-parse "$branch_head^{commit}")
      merge_base=$(git merge-base "$base" "$head" 2>/dev/null) || die "no merge base between '$base' and '$branch_head'"
      diff_cmd="git diff $merge_base $head $EXCL_TEXT"
      add_git_names diff --name-only -z "$merge_base" "$head" -- . "${EXCLUDES[@]}"
      lines=$(numstat_lines "$merge_base" "$head" -- . "${EXCLUDES[@]}")
    else
      head=$(git rev-parse HEAD)
      if ! merge_base=$(git merge-base "$base" HEAD 2>/dev/null); then
        die "no merge base between '$base' and HEAD (shallow clone? run: git fetch --unshallow)"
      fi
      diff_cmd="git diff $merge_base $EXCL_TEXT"
      add_git_names diff --name-only -z "$merge_base" -- . "${EXCLUDES[@]}"
      untracked_names
      untracked=$(( $(count_untracked) ))
      lines=$(( $(numstat_lines "$merge_base" -- . "${EXCLUDES[@]}") + $(untracked_lines) ))
      fp=$(fingerprint "$base" worktree)
    fi
    ;;
  worktree)
    head=$(git rev-parse HEAD)
    [[ -n "$base" ]] && merge_base=$(git merge-base "$base" HEAD 2>/dev/null || true)
    diff_cmd="git diff HEAD $EXCL_TEXT"
    add_git_names diff --name-only -z HEAD -- . "${EXCLUDES[@]}"
    untracked_names
    untracked=$(( $(count_untracked) ))
    lines=$(( $(numstat_lines HEAD -- . "${EXCLUDES[@]}") + $(untracked_lines) ))
    [[ -n "$base" ]] && fp=$(fingerprint "$base" worktree)
    ;;
  staged)
    head=$(git rev-parse --verify --quiet HEAD || true)
    diff_cmd="git diff --cached $EXCL_TEXT"
    add_git_names diff --cached --name-only -z -- . "${EXCLUDES[@]}"
    lines=$(numstat_lines --cached -- . "${EXCLUDES[@]}")
    ;;
  commit)
    head=$(git rev-parse "${tgt:-HEAD}^{commit}")
    if is_commit "$head^2"; then
      diff_cmd="git diff $head^1 $head $EXCL_TEXT"
      add_git_names diff --name-only -z "$head^1" "$head" -- . "${EXCLUDES[@]}"
      lines=$(numstat_lines "$head^1" "$head" -- . "${EXCLUDES[@]}")
    elif is_commit "$head^1"; then
      diff_cmd="git show --format=fuller $head $EXCL_TEXT"
      add_git_names diff --name-only -z "$head^1" "$head" -- . "${EXCLUDES[@]}"
      lines=$(numstat_lines "$head^1" "$head" -- . "${EXCLUDES[@]}")
    else
      diff_cmd="git show --format=fuller $head $EXCL_TEXT"
      add_git_names diff-tree --no-commit-id --name-only -r -z --root "$head" -- . "${EXCLUDES[@]}"
      lines=$(git show --numstat --format= "$head" | awk '$1 != "-" { s += $1 + $2 } END { print s + 0 }')
    fi
    ;;
  range)
    a=${tgt%%..*}; b=${tgt#*..}
    if [[ "$b" == .* ]]; then
      b=${b#.}
      merge_base=$(git merge-base "$a" "$b") || die "no merge base between '$a' and '$b'"
      a=$merge_base
    fi
    a=$(git rev-parse "$a^{commit}"); b=$(git rev-parse "$b^{commit}")
    head=$b
    diff_cmd="git diff $a $b $EXCL_TEXT"
    add_git_names diff --name-only -z "$a" "$b" -- . "${EXCLUDES[@]}"
    lines=$(numstat_lines "$a" "$b" -- . "${EXCLUDES[@]}")
    ;;
  pr)
    case "$tgt" in
      pr:*) pr_number=${tgt#pr:} ;;
      \#*) pr_number=${tgt#\#} ;;
      https://github.com/*)
        pr_number=${tgt##*/pull/}; pr_number=${pr_number%%[/?#]*}
        url_repo=${tgt#https://github.com/}; url_repo=${url_repo%%/pull/*}
        origin_url=$(git remote get-url origin 2>/dev/null || true)
        lc_origin=$(printf '%s' "$origin_url" | tr '[:upper:]' '[:lower:]')
        lc_repo=$(printf '%s' "$url_repo" | tr '[:upper:]' '[:lower:]')
        case "$lc_origin" in
          *"$lc_repo"|*"$lc_repo".git|*"$lc_repo"/) ;;
          *) die "PR URL is for '$url_repo' but origin is '$origin_url'; run from a clone of that repository" ;;
        esac
        ;;
      *) pr_number=$tgt ;;
    esac
    [[ "$pr_number" =~ ^[0-9]+$ ]] || die "invalid PR number in '$tgt'"
    git remote get-url origin >/dev/null 2>&1 || die "no 'origin' remote to fetch the PR from"
    pr_ref="refs/review/pr-$pr_number"
    pr_base=""
    if [[ $has_gh == yes ]]; then
      meta=$(gh pr view "$pr_number" --json number,title,author,baseRefName,headRefOid,isCrossRepository \
        --jq '[(.number|tostring), (.title|gsub("[\r\n\t]";" ")), .author.login, .baseRefName, .headRefOid, (.isCrossRepository|tostring)] | join("\u001f")' 2>/dev/null) \
        || die "gh pr view $pr_number failed"
      IFS=$'\037' read -r _ pr_title pr_author pr_base _ pr_cross <<EOF
$meta
EOF
      pr_body_file=$(mktemp "${TMPDIR:-/tmp}/review-pr-body.XXXXXX")
      gh pr view "$pr_number" --json body --jq .body > "$pr_body_file" 2>/dev/null || true
      valid_ref "$pr_base" || pr_base=""
      me=$(gh api user --jq .login 2>/dev/null || true)
      if [[ "$pr_cross" == true || -z "$me" || "$pr_author" != "$me" ]]; then
        posture=reviewer trust=untrusted
      else
        posture=author trust=unknown
      fi
    else
      note "gh unavailable: PR description and author unknown"
      posture=reviewer trust=untrusted
    fi
    if ! err=$(git fetch --quiet origin "+pull/$pr_number/head:$pr_ref" 2>&1); then
      die "git fetch of PR $pr_number failed: $err"
    fi
    if [[ -n "$pr_base" ]]; then
      is_commit "origin/$pr_base" || git fetch --quiet origin "$pr_base" 2>/dev/null || true
      if is_commit "origin/$pr_base"; then base="origin/$pr_base"; elif is_commit "$pr_base"; then base=$pr_base; fi
    fi
    [[ -n "$base" ]] || base=$(resolve_base "$base_arg")
    [[ -n "$base" ]] || die "cannot find the PR's base branch"
    head=$(git rev-parse "$pr_ref")
    merge_base=$(git merge-base "$base" "$pr_ref" 2>/dev/null) || die "no merge base between '$base' and PR $pr_number"
    diff_cmd="git diff $merge_base $pr_ref $EXCL_TEXT"
    add_git_names diff --name-only -z "$merge_base" "$pr_ref" -- . "${EXCLUDES[@]}"
    lines=$(numstat_lines "$merge_base" "$pr_ref" -- . "${EXCLUDES[@]}")
    ;;
  paths)
    lines=$(count_lines_of_list "$nul_list")
    ;;
  audit)
    if [[ $in_git == yes ]]; then
      head=$(git rev-parse --verify --quiet HEAD || true)
      add_git_names ls-files -z
    fi
    lines=$(count_lines_of_list "$nul_list")
    ;;
esac

# de-duplicated, newline list for agents
sorted=$(mktemp "${TMPDIR:-/tmp}/review-files0s.XXXXXX")
sort -zu "$nul_list" > "$sorted"; mv "$sorted" "$nul_list"
files_file=$(mktemp "${TMPDIR:-/tmp}/review-files.XXXXXX")
tr '\0' '\n' < "$nul_list" > "$files_file"
files_count=$(( $(tr -cd '\0' < "$nul_list" | wc -c) ))
((files_count > 0)) || note "no files in scope"
if [[ "$kind" == paths && $in_git == no && files_count -gt 200 ]]; then
  note "more than 200 files outside git: confirm with the user, or suggest an audit"
fi

# sensitivity from path patterns
lc=$(tr '[:upper:]' '[:lower:]' < "$files_file")
sensitive=""
sens() { if printf '%s\n' "$lc" | grep -Eq "$2"; then sensitive="${sensitive:+$sensitive,}$1"; fi; }
if [[ -n "$lc" ]]; then
  sens auth 'auth|login|session|token|password|oauth|saml|jwt|sso|mfa|otp'
  sens api 'route|controller|handler|resolver|endpoint|api/|middleware'
  sens payments 'payment|billing|checkout|invoice|stripe|subscription'
  sens admin 'admin|permission|role|rbac|acl|policy'
  sens crypto 'crypt|sign|hmac|cert|keys?/'
  sens migrations 'migrat|schema'
  sens deps '(^|/)(package\.json|package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lockb?|requirements[^/]*\.txt|pipfile|pipfile\.lock|pyproject\.toml|poetry\.lock|uv\.lock|setup\.py|setup\.cfg|go\.mod|go\.sum|cargo\.toml|cargo\.lock|gemfile|gemfile\.lock|composer\.json|composer\.lock|pom\.xml|build\.gradle|build\.gradle\.kts|gradle\.lockfile|packages\.lock\.json|[^/]*\.csproj|mix\.exs|mix\.lock|pubspec\.yaml|pubspec\.lock)$'
  sens ci '\.github/workflows/|\.gitlab-ci|jenkinsfile|\.circleci/'
  sens container 'dockerfile|docker-compose|containerfile'
  sens iac '\.tf$|\.tfvars$|k8s/|helm/|kustomiz|cloudformation|pulumi|serverless\.ya?ml'
  sens llm 'llm|prompt|agent|openai|anthropic|langchain|embedding|mcp'
  sens gate '^\.review/(bin|rules|checks|config\.env|invariants\.yaml)|^\.claude/|claude\.md|agents\.md|codeowners'
fi
nsens=0
if [[ -n "$sensitive" ]]; then
  commas=${sensitive//[!,]/}
  nsens=$(( ${#commas} + 1 ))
fi

# tier hint
tier=standard
if [[ "$kind" == audit ]] || ((nsens >= 3)) || ((lines > 1000)); then
  tier=deep
elif ((files_count == 0)); then
  tier=trivial
elif [[ -z "$sensitive" ]] && ! printf '%s\n' "$lc" | grep -Evq '\.md$|\.txt$|(^|/)docs/|(^|/)license[^/]*$'; then
  tier=trivial
fi

# posture and trust hints
case "$kind" in
  branch|worktree|staged) posture=author trust=trusted ;;
  audit) posture=reviewer trust=${trust:-unknown} ;;
  pr) ;;
  *) posture=${posture:-author} trust=${trust:-unknown} ;;
esac

shallow=no
if [[ $in_git == yes && "$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)" == true ]]; then
  shallow=yes; note "shallow clone: history checks and the history secret scan are not possible"
fi

emit kind "$kind"
emit in_git "$in_git"
emit root "$root"
if [[ $in_git == yes ]]; then
  emit branch "$branch"
  emit default_branch "$default_branch"
  emit base "$base"
  emit merge_base "$merge_base"
  emit head "$head"
fi
emit diff_cmd "$diff_cmd"
emit files_file "$files_file"
emit files_count "$files_count"
emit lines_changed "$lines"
emit untracked_count "$untracked"
emit shallow "$shallow"
emit has_gh "$has_gh"
emit posture_hint "$posture"
emit trust_hint "$trust"
emit sensitive "$sensitive"
emit tier_hint "$tier"
[[ -n "$fp" ]] && emit fingerprint "$fp"
if [[ "$kind" == pr ]]; then
  emit pr_number "$pr_number"
  emit pr_title "$pr_title"
  emit pr_author "$pr_author"
  emit pr_cross_repo "$pr_cross"
  emit pr_body_file "$pr_body_file"
fi
for n in ${notes[@]+"${notes[@]}"}; do emit note "$n"; done
exit 0
