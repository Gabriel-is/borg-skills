#!/usr/bin/env bash
# review-skill-version: 0.2.0
# security-scan.sh — run whichever security scanners are installed and normalize their findings.
#
# Usage: security-scan.sh [PATH] [options]
#   PATH                 directory to scan (default: git root, else .)
#   --scope changed|all  changed = also mark which findings are in changed files (needs git + base);
#                        with changed, only in-scope findings count toward --fail-on. Default: all
#   --base REF           base for --scope changed (default: BASE_BRANCH, origin/HEAD, main, master)
#   --out DIR            output directory (default: a new temp dir; path printed on the last line)
#   --offline            no network at all (also REVIEW_OFFLINE=1)
#   --no-history         skip the git-history secret scan
#   --trusted            allow tools that build/resolve/import the project
#   --only a,b  --skip a,b   tool names: gitleaks trufflehog osv-scanner zizmor semgrep trivy hadolint
#                        checkov npm-audit pnpm-audit cargo-audit pip-audit govulncheck
#   --fail-on critical|high|medium|low|none   exit 1 threshold (default high)
#   --timeout SEC        per tool (default 300; uses timeout/gtimeout when present, else unlimited)
#   --list               print the tool table: found/missing, version, install hint; exit 0
#   -h, --help
#
# Never installs anything, never uploads code, never uses an account or token (GH_TOKEN, GITHUB_TOKEN,
# SEMGREP_APP_TOKEN, BC_API_KEY and similar are removed from every tool's environment). The only
# network use is tools fetching their vulnerability database or rule pack; --offline removes that.
# Outputs in the out dir: raw/ (untouched tool output), status.tsv, findings.jsonl (normalized),
# summary.txt (printed too). Secret values are never copied out of raw/.
# Exit: 0 nothing at/above --fail-on; 1 findings at/above it; 2 usage; 3 no scanner ran;
#       4 tools ran but jq is missing, so nothing was normalized (read raw/).
set -euo pipefail

# Tool versions the normalizers were checked against (real output, Linux, 2026-12-05):
#   gitleaks 8.30.1, trufflehog 3.100.1, osv-scanner 2.7.1, zizmor 1.33.1, semgrep 1.188.0,
#   trivy 0.77.0 (misconfig; vulnerability JSON from the documented schema, DB not reachable),
#   hadolint 2.15.1, checkov 3.4.14, npm audit (npm 10), pip-audit 2.10.1, cargo-audit 0.23.0.
#   pnpm audit and govulncheck normalizers follow their documented output and were not run.

VERSION=0.2.0
usage() { awk 'NR>2 && /^#/ {sub(/^# ?/,""); print; next} NR>2 {exit}' "$0"; }
die() { printf 'security-scan: %s\n' "$1" >&2; exit 2; }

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
valid_ref() { case "$1" in ""|-*) return 1 ;; esac; printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._/@^~-]+$'; }
is_commit() { git rev-parse --verify --quiet "$1^{commit}" >/dev/null 2>&1; }

install_hint() {
  case "$1" in
    gitleaks) echo "brew install gitleaks | release binary + checksum from github.com/gitleaks/gitleaks/releases" ;;
    trufflehog) echo "brew install trufflehog | release binary from github.com/trufflesecurity/trufflehog/releases" ;;
    osv-scanner) echo "brew install osv-scanner | release binary from github.com/google/osv-scanner/releases" ;;
    zizmor) echo "brew install zizmor | pipx install zizmor" ;;
    semgrep) echo "brew install semgrep | pipx install semgrep" ;;
    trivy) echo "brew install trivy | distro repo per trivy docs (never 0.69.4-0.69.6)" ;;
    hadolint) echo "brew install hadolint | release binary" ;;
    checkov) echo "brew install checkov | pipx install checkov" ;;
    jq) echo "brew install jq | apt-get install jq" ;;
    *) echo "-" ;;
  esac
}

# ---------- arguments ----------
scan_path="" scope=all base_arg="" out="" offline=no history=yes trusted=no only="" skip="" fail_on=high
tool_timeout=300 list_only=no
while (($#)); do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --scope) [[ $# -ge 2 ]] || die "--scope needs a value"; scope=$2; shift 2 ;;
    --base) [[ $# -ge 2 ]] || die "--base needs a value"; base_arg=$2; shift 2 ;;
    --out) [[ $# -ge 2 ]] || die "--out needs a value"; out=$2; shift 2 ;;
    --offline) offline=yes; shift ;;
    --no-history) history=no; shift ;;
    --trusted) trusted=yes; shift ;;
    --only) [[ $# -ge 2 ]] || die "--only needs a value"; only=",$(printf '%s' "$2" | sed 's/betterleaks/gitleaks/g; s/opengrep/semgrep/g'),"; shift 2 ;;
    --skip) [[ $# -ge 2 ]] || die "--skip needs a value"; skip=",$(printf '%s' "$2" | sed 's/betterleaks/gitleaks/g; s/opengrep/semgrep/g'),"; shift 2 ;;
    --fail-on) [[ $# -ge 2 ]] || die "--fail-on needs a value"; fail_on=$2; shift 2 ;;
    --timeout) [[ $# -ge 2 ]] || die "--timeout needs a value"; tool_timeout=$2; shift 2 ;;
    --list) list_only=yes; shift ;;
    --) shift; [[ $# -gt 0 ]] && scan_path=$1; break ;;
    -*) die "unknown option $1 (see --help)" ;;
    *) [[ -z "$scan_path" ]] || die "only one PATH"; scan_path=$1; shift ;;
  esac
done
case "$scope" in all|changed) ;; *) die "--scope must be changed or all" ;; esac
case "$fail_on" in critical|high|medium|low|none) ;; *) die "--fail-on must be critical|high|medium|low|none" ;; esac
[[ "$tool_timeout" =~ ^[0-9]+$ ]] || die "--timeout must be a number of seconds"
[[ -z "$base_arg" ]] || valid_ref "$base_arg" || die "invalid --base '$base_arg'"

orig_pwd=$PWD
if [[ -z "$scan_path" ]]; then scan_path=$(git rev-parse --show-toplevel 2>/dev/null || printf '.'); fi
[[ -d "$scan_path" ]] || die "not a directory: $scan_path"
abs=$(cd -- "$scan_path" && pwd -P)

in_git=no root="$abs" prefix=""
if root=$(git -C "$abs" rev-parse --show-toplevel 2>/dev/null); then
  in_git=yes
  root=$(cd -- "$root" && pwd -P)
  prefix=$(git -C "$abs" rev-parse --show-prefix)
else
  root=$abs
fi
cfg_file="$root/.review/config.env"

[[ "${REVIEW_OFFLINE:-}" == 1 || "${REVIEW_OFFLINE:-}" == yes ]] && offline=yes
if [[ $offline == no && -z "${REVIEW_OFFLINE+x}" ]]; then
  case "$(cfg_get REVIEW_OFFLINE "$cfg_file")" in 1|yes|true) offline=yes ;; esac
fi
rules="${SEMGREP_RULES:-}"
if [[ -n "$rules" && -e "$orig_pwd/$rules" && "$rules" != /* ]]; then rules="$orig_pwd/$rules"; fi
if [[ -z "$rules" ]]; then
  rules=$(cfg_get SEMGREP_RULES "$cfg_file")
  if [[ -n "$rules" && "$rules" != /* && -e "$root/$rules" ]]; then rules="$root/$rules"; fi
fi
case "$rules" in -*) die "SEMGREP_RULES must not start with '-'" ;; esac

tmo=()
if command -v timeout >/dev/null 2>&1; then tmo=(timeout "$tool_timeout")
elif command -v gtimeout >/dev/null 2>&1; then tmo=(gtimeout "$tool_timeout"); fi

have() { command -v "$1" >/dev/null 2>&1; }
want() { # FAMILY (betterleaks counts as gitleaks, opengrep as semgrep)
  local f=$1
  case "$f" in betterleaks) f=gitleaks ;; opengrep) f=semgrep ;; esac
  if [[ -n "$only" && "$only" != *",$f,"* ]]; then return 1; fi
  [[ "$skip" != *",$f,"* ]]
}
scrubbed() { # cmd... with tokens removed and telemetry off
  env -u GH_TOKEN -u GITHUB_TOKEN -u ZIZMOR_GITHUB_TOKEN -u SEMGREP_APP_TOKEN -u BC_API_KEY -u PRISMA_API_URL \
    DO_NOT_TRACK=1 SEMGREP_SEND_METRICS=off SEMGREP_ENABLE_VERSION_CHECK=0 TRIVY_DISABLE_VEX_NOTICE=1 \
    TRIVY_SKIP_VERSION_CHECK=true TRIVY_DISABLE_TELEMETRY=true CHECKPOINT_DISABLE=1 ZIZMOR_OFFLINE=1 "$@"
}
tool_version() { # BIN
  local v
  v=$(scrubbed "$1" --version 2>&1 </dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n 1 || true)
  [[ -n "$v" ]] || v=$(scrubbed "$1" version 2>&1 </dev/null | grep -Eo '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -n 1 || true)
  printf '%s' "${v:--}"
}

# ---------- --list ----------
if [[ $list_only == yes ]]; then
  printf '%-13s %-8s %-10s %s\n' TOOL STATUS VERSION INSTALL
  for t in gitleaks betterleaks trufflehog osv-scanner zizmor semgrep opengrep trivy hadolint checkov jq; do
    if have "$t"; then printf '%-13s %-8s %-10s %s\n' "$t" found "$(tool_version "$t")" -
    else printf '%-13s %-8s %-10s %s\n' "$t" missing - "$(install_hint "$t")"; fi
  done
  echo "baseline: gitleaks (or betterleaks), osv-scanner, zizmor, semgrep (or opengrep); trivy for Dockerfiles/IaC"
  exit 0
fi

# ---------- output dir ----------
if [[ -n "$out" ]]; then
  mkdir -p -- "$out"; out=$(cd -- "$out" && pwd -P)
else
  out=$(mktemp -d "${TMPDIR:-/tmp}/security-scan.XXXXXX")
fi
raw="$out/raw"; mkdir -p "$raw"
work=$(mktemp -d "${TMPDIR:-/tmp}/security-scan-work.XXXXXX")
trap 'rm -rf "$work"' EXIT
: > "$work/status"

have_jq=no; have jq && have_jq=yes

# ---------- what exists ----------
cd "$abs"
if [[ $in_git == yes ]]; then
  git ls-files -z --cached --others --exclude-standard > "$work/all0" 2>/dev/null || : > "$work/all0"
else
  find . \( -name .git -o -name node_modules -o -name vendor -o -name .venv -o -name target -o -name dist \
       -o -name build \) -prune -o -type f -print0 > "$work/all0"
fi
tr '\0' '\n' < "$work/all0" | sed 's|^\./||' > "$work/all"
tr '[:upper:]' '[:lower:]' < "$work/all" > "$work/all.lc"
exists() { grep -Eq "$1" "$work/all.lc"; }
lock_re='(^|/)(package-lock\.json|npm-shrinkwrap\.json|yarn\.lock|pnpm-lock\.yaml|bun\.lock|requirements[^/]*\.txt|pipfile\.lock|poetry\.lock|uv\.lock|pdm\.lock|go\.mod|cargo\.lock|gemfile\.lock|composer\.lock|pom\.xml|gradle\.lockfile|packages\.lock\.json|mix\.lock|pubspec\.lock|conan\.lock)$'
has_locks=no;  exists "$lock_re" && has_locks=yes
has_wf=no;     exists '(^|/)\.github/workflows/[^/]+\.ya?ml$|(^|/)action\.ya?ml$' && has_wf=yes
has_docker=no; exists '(^|/)(dockerfile|containerfile)[^/]*$|\.dockerfile$' && has_docker=yes
has_iac=no;    exists '\.tf$|\.tfvars$|(^|/)(k8s|kubernetes|helm|charts|kustomize)/|kustomization\.ya?ml$|cloudformation|serverless\.ya?ml$|(^|/)chart\.yaml$' && has_iac=yes

# ---------- changed files (--scope changed) ----------
mb="" clean_tree=no
if [[ $in_git == yes ]]; then
  [[ -z "$(git status --porcelain 2>/dev/null | head -n 1)" ]] && clean_tree=yes
fi
printf '[]' > "$work/changed.json"
if [[ "$scope" == changed ]]; then
  [[ $in_git == yes ]] || die "--scope changed needs a git repository"
  base=""
  if [[ -n "$base_arg" ]]; then
    if is_commit "$base_arg"; then base=$base_arg; elif is_commit "origin/$base_arg"; then base="origin/$base_arg"; fi
  else
    c=$(cfg_get BASE_BRANCH "$cfg_file"); valid_ref "$c" || c=""
    for n in "$c" "$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null || true)" main master; do
      [[ -n "$n" ]] || continue
      if is_commit "$n"; then base=$n; break; elif is_commit "origin/$n"; then base="origin/$n"; break; fi
    done
  fi
  [[ -n "$base" ]] || die "--scope changed: no base found (pass --base REF)"
  mb=$(git merge-base "$base" HEAD 2>/dev/null) || die "--scope changed: no merge base with '$base' (shallow clone? git fetch --unshallow)"
  { git -C "$root" diff --name-only -z "$mb"; git -C "$root" ls-files -z --others --exclude-standard; } \
    | tr '\0' '\n' > "$work/changed"
  if [[ $have_jq == yes ]]; then jq -R -s 'split("\n") | map(select(length > 0))' "$work/changed" > "$work/changed.json"; fi
fi
shallow=no
[[ $in_git == yes && "$(git rev-parse --is-shallow-repository 2>/dev/null || echo false)" == true ]] && shallow=yes

# ---------- running tools ----------
last_rc=0 last_secs=0
run_tool() { # STDOUT STDERR cmd...   (sets last_rc, last_secs; never trips set -e)
  local so=$1 se=$2 start=$SECONDS; shift 2
  set +e
  ${tmo[@]+"${tmo[@]}"} env -u GH_TOKEN -u GITHUB_TOKEN -u ZIZMOR_GITHUB_TOKEN -u SEMGREP_APP_TOKEN \
    -u BC_API_KEY -u PRISMA_API_URL DO_NOT_TRACK=1 SEMGREP_SEND_METRICS=off SEMGREP_ENABLE_VERSION_CHECK=0 \
    TRIVY_DISABLE_VEX_NOTICE=1 TRIVY_SKIP_VERSION_CHECK=true TRIVY_DISABLE_TELEMETRY=true CHECKPOINT_DISABLE=1 \
    ZIZMOR_OFFLINE=1 "$@" > "$so" 2> "$se" < /dev/null
  last_rc=$?
  set -e
  last_secs=$((SECONDS - start))
}
status() { # TOOL STATUS VERSION SECONDS REASON
  printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "${3:--}" "${4:--}" "${5:-}" >> "$work/status"
}
outcome() { # TOOL VERSION OKCODES... -> records ran/failed/timeout for last run
  local tool=$1 ver=$2 c; shift 2
  if [[ $last_rc == 124 && ${#tmo[@]} -gt 0 ]]; then status "$tool" timeout "$ver" "$last_secs" "exceeded ${tool_timeout}s"; return; fi
  for c in "$@"; do
    if [[ "$last_rc" == "$c" ]]; then status "$tool" ran "$ver" "$last_secs" ""; return; fi
  done
  status "$tool" failed "$ver" "$last_secs" "exit $last_rc (see raw/$tool.stderr)"
}
ran_tool() { awk -F'\t' -v t="$1" '$1 == t && $2 == "ran" { f = 1 } END { exit !f }' "$work/status"; }
normalize_list=""   # lines: tool<TAB>filter-name<TAB>raw-file<TAB>strip
queue() { normalize_list="${normalize_list}$1	$2	$3	${4:-}
"; }

# 1. secrets: gitleaks / betterleaks, else trufflehog
secret_bin=""
if want gitleaks && have gitleaks; then secret_bin=gitleaks
elif want gitleaks && have betterleaks; then secret_bin=betterleaks; fi
if [[ -n "$secret_bin" ]]; then
  v=$(tool_version "$secret_bin")
  run_tool "$raw/$secret_bin.stdout" "$raw/$secret_bin.stderr" \
    "$secret_bin" dir . --report-format json --report-path "$raw/$secret_bin-dir.json" --redact --no-banner --exit-code 0
  outcome "$secret_bin" "$v" 0
  [[ -f "$raw/$secret_bin-dir.json" ]] && queue "$secret_bin" gitleaks "$raw/$secret_bin-dir.json"
  if [[ $in_git == yes && $history == yes && $shallow == no ]]; then
    hist=(git "$root" --report-format json --report-path "$raw/$secret_bin-git.json" --redact --no-banner --exit-code 0)
    [[ -n "$mb" ]] && hist+=("--log-opts=$mb..HEAD")
    run_tool "$raw/$secret_bin-git.stdout" "$raw/$secret_bin-git.stderr" "$secret_bin" "${hist[@]}"
    outcome "$secret_bin-history" "$v" 0
    [[ -f "$raw/$secret_bin-git.json" ]] && queue "$secret_bin" gitleaks "$raw/$secret_bin-git.json" "$prefix"
  elif [[ $in_git == yes ]]; then
    status "$secret_bin-history" skipped "$v" - "$( [[ $history == no ]] && echo '--no-history' || echo 'shallow clone')"
  fi
elif have trufflehog && want trufflehog; then
  v=$(tool_version trufflehog)
  # --no-verification: verification would send candidate secrets to third-party APIs.
  run_tool "$raw/trufflehog.json" "$raw/trufflehog.stderr" trufflehog filesystem . --json --no-update --no-verification
  outcome trufflehog "$v" 0 183
  queue trufflehog trufflehog "$raw/trufflehog.json"
elif want gitleaks || want trufflehog; then
  status gitleaks missing - - "install: $(install_hint gitleaks)"
else
  status gitleaks skipped - - "--only/--skip"
fi

# 2. osv-scanner
osv_ran=no
if ! want osv-scanner; then status osv-scanner skipped - - "--only/--skip"
elif ! have osv-scanner; then status osv-scanner missing - - "install: $(install_hint osv-scanner)"
elif [[ $has_locks == no ]]; then status osv-scanner skipped "$(tool_version osv-scanner)" - "no lockfile or manifest found"
else
  v=$(tool_version osv-scanner)
  # osv-scanner v2 subcommand: scan source
  osv_sub=source
  # --no-resolve: no transitive resolution through deps.dev (it would send package names out).
  # --no-call-analysis=all unless --trusted: call analysis loads (and for Rust builds) the project.
  args=(scan "$osv_sub" -r --offline-vulnerabilities --no-resolve)
  [[ $offline == no ]] && args+=(--download-offline-databases)
  [[ $trusted == no ]] && args+=(--no-call-analysis=all)
  run_tool "$raw/osv-scanner.stdout" "$raw/osv-scanner.stderr" osv-scanner "${args[@]}" --format json --output "$raw/osv-scanner.json" .
  nodb=$(grep -o 'could not load db for [^ ]* ecosystem' "$raw/osv-scanner.stderr" 2>/dev/null \
         | sed 's/could not load db for //; s/ ecosystem//' | sort -u | tr '\n' ' ' | sed 's/ $//' || true)
  if [[ $last_rc == 0 || $last_rc == 1 ]] && [[ -s "$raw/osv-scanner.json" ]]; then
    status osv-scanner ran "$v" "$last_secs" "${nodb:+partial: no offline DB for $nodb}"
    osv_ran=yes; queue osv-scanner osv "$raw/osv-scanner.json"
  elif [[ $offline == yes ]] && grep -q 'no offline version of the OSV database' "$raw/osv-scanner.stderr"; then
    status osv-scanner skipped "$v" "$last_secs" "no offline DB (run once online with --download-offline-databases)"
  else
    outcome osv-scanner "$v" 0 1
  fi
fi

# 3. zizmor
if ! want zizmor; then status zizmor skipped - - "--only/--skip"
elif ! have zizmor; then status zizmor missing - - "install: $(install_hint zizmor)"
elif [[ $has_wf == no ]]; then status zizmor skipped "$(tool_version zizmor)" - "no workflows found"
else
  v=$(tool_version zizmor)
  run_tool "$raw/zizmor.json" "$raw/zizmor.stderr" zizmor --offline --format json --no-exit-codes .
  outcome zizmor "$v" 0
  ran_tool zizmor && queue zizmor zizmor "$raw/zizmor.json"
fi

# 4. semgrep / opengrep
sg_bin=""
if have semgrep; then sg_bin=semgrep; elif have opengrep; then sg_bin=opengrep; fi
if ! want semgrep; then status semgrep skipped - - "--only/--skip"
elif [[ -z "$sg_bin" ]]; then status semgrep missing - - "install: $(install_hint semgrep)"
else
  v=$(tool_version "$sg_bin")
  cfg="${rules:-p/default}"
  if [[ $offline == yes && ! -e "$cfg" ]]; then
    status "$sg_bin" skipped "$v" - "no local rules (set SEMGREP_RULES to a local path for offline use)"
  else
    args=(scan --config "$cfg" --json --output "$raw/$sg_bin.json" --quiet --metrics=off --disable-version-check --timeout 10)
    [[ -n "$mb" && $clean_tree == yes ]] && args+=(--baseline-commit "$mb")
    run_tool "$raw/$sg_bin.stdout" "$raw/$sg_bin.stderr" "$sg_bin" "${args[@]}" .
    if [[ $last_rc == 0 || $last_rc == 1 ]] && [[ ! -s "$raw/$sg_bin.json" ]]; then last_rc=99; fi
    outcome "$sg_bin" "$v" 0 1
    ran_tool "$sg_bin" && queue "$sg_bin" semgrep "$raw/$sg_bin.json"
  fi
fi

# 5. trivy
trivy_ran=no
trivy_needed=no
if [[ $has_docker == yes || $has_iac == yes ]] || [[ $has_locks == yes && $osv_ran == no ]]; then trivy_needed=yes; fi
if ! want trivy; then status trivy skipped - - "--only/--skip"
elif ! have trivy; then status trivy missing - - "install: $(install_hint trivy)"
elif [[ $trivy_needed == no ]]; then status trivy skipped "$(tool_version trivy)" - "no Dockerfile or IaC; dependencies covered by osv-scanner"
else
  v=$(tool_version trivy)
  case "$v" in
    0.69.4|0.69.5|0.69.6)
      status trivy refused "$v" - "trivy $v is a known-compromised release (GHSA-69fq-xp46-6x23); reinstall a verified version"
      echo "security-scan: trivy $v is a known-compromised release (GHSA-69fq-xp46-6x23); reinstall a verified version." >&2 ;;
    *)
      sc=misconfig
      [[ $osv_ran == no && $has_locks == yes ]] && sc=vuln,misconfig
      args=(fs --format json --output "$raw/trivy.json" --quiet)
      if [[ $offline == yes ]]; then
        args+=(--skip-db-update --skip-check-update --offline-scan)
        tc="${TRIVY_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/trivy}"
        if [[ $sc == vuln,misconfig && ! -f "$tc/db/trivy.db" && ! -f "$HOME/Library/Caches/trivy/db/trivy.db" ]]; then
          sc=misconfig   # no offline vulnerability DB
        fi
      fi
      if [[ $sc == misconfig && $has_docker == no && $has_iac == no ]]; then
        status trivy skipped "$v" - "no offline vulnerability DB (run trivy fs --download-db-only once online)"
      else
        run_tool "$raw/trivy.stdout" "$raw/trivy.stderr" trivy "${args[@]}" --scanners "$sc" .
        outcome trivy "$v" 0
        if ran_tool trivy; then trivy_ran=yes; queue trivy trivy "$raw/trivy.json"; fi
      fi ;;
  esac
fi

# 6. hadolint (Dockerfiles, only when trivy did not run)
if [[ $has_docker == yes ]]; then
  if [[ $trivy_ran == yes ]]; then status hadolint skipped - - "trivy covers Dockerfiles"
  elif ! want hadolint; then status hadolint skipped - - "--only/--skip"
  elif ! have hadolint; then status hadolint missing - - "install: $(install_hint hadolint)"
  else
    v=$(tool_version hadolint)
    dfs=()
    while IFS= read -r f; do dfs+=("./$f"); done < <(grep -Ei '(^|/)(dockerfile|containerfile)[^/]*$|\.dockerfile$' "$work/all")
    run_tool "$raw/hadolint.json" "$raw/hadolint.stderr" hadolint -f json "${dfs[@]}"
    if [[ $last_rc == 1 ]] && [[ "$(head -c 1 "$raw/hadolint.json")" == "[" ]]; then last_rc=0; fi
    outcome hadolint "$v" 0
    ran_tool hadolint && queue hadolint hadolint "$raw/hadolint.json"
  fi
fi

# 7. checkov (IaC, only when trivy did not run)
if [[ $has_iac == yes ]]; then
  if [[ $trivy_ran == yes ]]; then status checkov skipped - - "trivy covers IaC"
  elif ! want checkov; then status checkov skipped - - "--only/--skip"
  elif ! have checkov; then status checkov missing - - "install: $(install_hint checkov)"
  else
    v=$(tool_version checkov)
    run_tool "$raw/checkov.json" "$raw/checkov.stderr" checkov -d . -o json --quiet --compact --skip-download
    outcome checkov "$v" 0 1
    ran_tool checkov && queue checkov checkov "$raw/checkov.json"
  fi
fi

# 8. ecosystem fallbacks, only when neither osv-scanner nor trivy is available
fallback() { # TOOL BIN TRUST-NEEDED NETWORK FILTER ARGS...
  local tool=$1 bin=$2 need_trust=$3 net=$4 filter=$5 v; shift 5
  if ! want "$tool"; then status "$tool" skipped - - "--only/--skip"; return; fi
  if ! have "$bin"; then return; fi
  v=$(tool_version "$bin")
  if [[ $need_trust == yes && $trusted == no ]]; then status "$tool" skipped "$v" - "needs --trusted (resolves or builds the project)"; return; fi
  if [[ $net == yes && $offline == yes ]]; then status "$tool" skipped "$v" - "needs network (offline)"; return; fi
  run_tool "$raw/$tool.json" "$raw/$tool.stderr" "$bin" "$@"
  if [[ $last_rc != 124 && -s "$raw/$tool.json" ]] && jq -e . "$raw/$tool.json" >/dev/null 2>&1; then last_rc=0; fi
  outcome "$tool" "$v" 0
  ran_tool "$tool" && queue "$tool" "$filter" "$raw/$tool.json"
}
if ! have osv-scanner && ! have trivy; then
  if grep -Eq '(^|/)package-lock\.json$|(^|/)npm-shrinkwrap\.json$' "$work/all.lc" && [[ -f package-lock.json || -f npm-shrinkwrap.json ]]; then
    fallback npm-audit npm no yes npm audit --json
  fi
  [[ -f pnpm-lock.yaml ]] && fallback pnpm-audit pnpm no yes pnpm audit --json
  if [[ -f Cargo.lock ]]; then
    if [[ $offline == yes ]]; then fallback cargo-audit cargo-audit no no cargo audit --json --no-fetch
    else fallback cargo-audit cargo-audit no no cargo audit --json; fi
  fi
  if [[ -f requirements.txt ]]; then
    if grep -q -- '--hash=' requirements.txt; then
      fallback pip-audit pip-audit no yes pip -f json --disable-pip --require-hashes -r requirements.txt
    else
      fallback pip-audit pip-audit yes yes pip -f json -r requirements.txt
    fi
  fi
  [[ -f go.mod ]] && fallback govulncheck govulncheck yes yes govulncheck -json ./...
fi

# ---------- normalize ----------
read -r -d '' JQ_HELPERS <<'JQ' || true
def sev_from_cvss: (tostring | tonumber? // null) as $n
  | if $n == null then "medium" elif $n >= 9 then "critical" elif $n >= 7 then "high"
    elif $n >= 4 then "medium" elif $n > 0 then "low" else "medium" end;
def sev_from_word: (. // "medium") | tostring | ascii_downcase
  | if . == "moderate" or . == "unknown" then "medium"
    elif . == "critical" or . == "high" or . == "medium" or . == "low" or . == "info" then . else "medium" end;
def sev_from_semgrep: (. // "") | tostring | ascii_upcase
  | if . == "CRITICAL" then "critical" elif . == "ERROR" or . == "HIGH" then "high"
    elif . == "WARNING" or . == "MEDIUM" then "medium" elif . == "INFO" or . == "LOW" then "low" else "medium" end;
def sev_from_hadolint: if . == "error" then "medium" elif . == "warning" then "low" else "info" end;
def drop1: if . == "critical" then "high" elif . == "high" then "medium" elif . == "medium" then "low"
  elif . == "low" then "info" else . end;
def sev_from_zizmor: ((.severity // "unknown") | ascii_downcase
    | if . == "high" or . == "medium" or . == "low" then . elif . == "informational" then "info" else "low" end) as $s
  | if ((.confidence // "") | ascii_downcase) == "low" then ($s | drop1) else $s end;
def cwe_of: if . == null then null else ((tostring | capture("(?<c>CWE-[0-9]+)") | .c) // null) end;
JQ

jq_filter() { # NAME -> jq program for that tool's raw output
  case "$1" in
    gitleaks) cat <<'JQ'
.[]? | {tool:$tool, category:"secret", severity:"high", rule:.RuleID,
  title:("Secret: " + ((.Description // .RuleID) | tostring)),
  file:((.File // "") | if $strip != "" and startswith($strip) then .[($strip | length):] else . end),
  line:.StartLine, package:null, fixed_in:null, cwe:"CWE-798", url:null,
  detail:(if (.Commit // "") != "" then "in git history, commit " + .Commit[0:12] + "; live until rotated" else "in working tree" end)}
JQ
    ;;
    trufflehog) cat <<'JQ'
fromjson? | select(type == "object" and has("DetectorName"))
| {tool:"trufflehog", category:"secret", severity:(if .Verified == true then "critical" else "high" end),
   rule:(.DetectorName | tostring), title:("Secret: " + (.DetectorName | tostring)),
   file:(.SourceMetadata.Data.Filesystem.file // .SourceMetadata.Data.Git.file // null),
   line:(.SourceMetadata.Data.Filesystem.line // .SourceMetadata.Data.Git.line // null),
   package:null, fixed_in:null, cwe:"CWE-798", url:null, detail:"in working tree"}
JQ
    ;;
    osv) cat <<'JQ'
.results[]? | (.source.path // "") as $f | .packages[]? | .package as $p | (.groups // []) as $g
| .vulnerabilities[]? | .id as $id
| {tool:"osv-scanner", category:"dependency",
   severity:(([$g[] | select((.ids // []) | any(.[]; . == $id)) | .max_severity] | first // "") | sev_from_cvss),
   rule:$id, title:(.summary // $id), file:$f, line:null,
   package:(($p.name // "?") + "@" + ($p.version // "?")),
   fixed_in:([.affected[]?.ranges[]?.events[]?.fixed // empty] | first // null),
   cwe:((.database_specific.cwe_ids // [])[0] // null),
   url:("https://osv.dev/vulnerability/" + $id), detail:(.details // "")}
JQ
    ;;
    zizmor) cat <<'JQ'
.[]? | select(.ignored | not)
| ((.locations // []) | ((map(select(.symbolic.kind == "Primary")) + .) | .[0]) // {}) as $l
| {tool:"zizmor", category:"ci", severity:(.determinations | sev_from_zizmor), rule:.ident, title:.desc,
   file:($l.symbolic.key.Local.verbatim_path // ([($l.symbolic.key // {}) | .. | strings] | first) // null),
   line:(if $l.concrete.location.start_point.row == null then null else $l.concrete.location.start_point.row + 1 end),
   package:null, fixed_in:null, cwe:null, url:.url, detail:($l.symbolic.annotation // "")}
JQ
    ;;
    semgrep) cat <<'JQ'
.results[]? | {tool:$tool, category:"sast", severity:(.extra.severity | sev_from_semgrep), rule:.check_id,
  title:(.extra.message // .check_id), file:.path, line:.start.line, package:null, fixed_in:null,
  cwe:((.extra.metadata.cwe // null) | if type == "array" then .[0] else . end | cwe_of),
  url:(.extra.metadata.source // null), detail:(.extra.message // "")}
JQ
    ;;
    trivy) cat <<'JQ'
.Results[]? | .Target as $t | (.Type // "") as $ty
| (((.Vulnerabilities // [])[] | {tool:"trivy", category:"dependency", severity:(.Severity | sev_from_word),
     rule:.VulnerabilityID, title:(.Title // .VulnerabilityID), file:$t, line:null,
     package:((.PkgName // "?") + "@" + (.InstalledVersion // "?")), fixed_in:(.FixedVersion // null),
     cwe:((.CweIDs // [])[0] // null), url:(.PrimaryURL // null), detail:(.Description // "")}),
   ((.Misconfigurations // [])[] | select((.Status // "FAIL") == "FAIL")
     | {tool:"trivy", category:(if $ty == "dockerfile" then "container" else "misconfig" end),
        severity:(.Severity | sev_from_word), rule:(.ID // .AVDID), title:.Title, file:$t,
        line:(.CauseMetadata.StartLine // null), package:null, fixed_in:null, cwe:null,
        url:(.PrimaryURL // null), detail:((.Message // "") + " Fix: " + (.Resolution // ""))}))
JQ
    ;;
    hadolint) cat <<'JQ'
.[]? | {tool:"hadolint", category:"container", severity:(.level | sev_from_hadolint), rule:.code, title:.message,
  file:.file, line:.line, package:null, fixed_in:null, cwe:null,
  url:("https://github.com/hadolint/hadolint/wiki/" + (.code | tostring)), detail:""}
JQ
    ;;
    checkov) cat <<'JQ'
(if type == "array" then .[] else . end) | .results.failed_checks[]?
| {tool:"checkov", category:(if (.check_id // "" | test("^CKV2?_DOCKER")) then "container"
                              elif (.check_id // "" | test("^CKV2?_GHA")) then "ci" else "misconfig" end),
   severity:((.severity // "MEDIUM") | sev_from_word), rule:.check_id, title:.check_name,
   file:((.file_path // "") | ltrimstr("/")), line:(.file_line_range[0] // null), package:null, fixed_in:null,
   cwe:null, url:(.guideline // null), detail:(.resource // "")}
JQ
    ;;
    npm) cat <<'JQ'
(.vulnerabilities // {}) | to_entries[] | .key as $k | .value as $v | [($v.via // [])[] | objects] as $via
| {tool:"npm-audit", category:"dependency", severity:($v.severity | sev_from_word),
   rule:(([$via[] | (.url // "") | capture("(?<g>GHSA-[0-9a-z-]+)") | .g] | first) // $k),
   title:(([$via[] | .title // empty] | first) // ("Vulnerable dependency: " + $k)),
   file:"package-lock.json", line:null, package:($k + "@" + ($v.range // "?")),
   fixed_in:(if ($v.fixAvailable | type) == "object" then $v.fixAvailable.version else null end),
   cwe:([$via[] | (.cwe // [])[]] | first // null), url:([$via[] | .url // empty] | first // null), detail:""}
JQ
    ;;
    pnpm) cat <<'JQ'
(.advisories // {}) | to_entries[] | .value as $a
| {tool:"pnpm-audit", category:"dependency", severity:($a.severity | sev_from_word),
   rule:(($a.github_advisory_id // ($a.id | tostring))), title:($a.title // $a.module_name),
   file:"pnpm-lock.yaml", line:null,
   package:(($a.module_name // "?") + "@" + (([($a.findings // [])[] | .version] | first) // "?")),
   fixed_in:($a.patched_versions // null), cwe:(($a.cwe // null) | if type == "array" then .[0] else . end),
   url:($a.url // null), detail:""}
JQ
    ;;
    pip) cat <<'JQ'
.dependencies[]? | select((.vulns // []) | length > 0) | .name as $n | .version as $v | .vulns[]
| {tool:"pip-audit", category:"dependency", severity:"medium", rule:.id, title:(.description // .id),
   file:"requirements.txt", line:null, package:($n + "@" + ($v | tostring)), fixed_in:((.fix_versions // [])[0] // null),
   cwe:null, url:("https://osv.dev/vulnerability/" + .id), detail:""}
JQ
    ;;
    cargo) cat <<'JQ'
.vulnerabilities.list[]? | {tool:"cargo-audit", category:"dependency", severity:"medium", rule:.advisory.id,
  title:.advisory.title, file:"Cargo.lock", line:null, package:(.package.name + "@" + .package.version),
  fixed_in:(((.versions.patched // []) | if length > 0 then join(" or ") else null end)), cwe:null,
  url:(.advisory.url // ("https://rustsec.org/advisories/" + .advisory.id)), detail:""}
JQ
    ;;
    govulncheck) cat <<'JQ'
select(type == "object" and .finding != null) | .finding | {tool:"govulncheck", category:"dependency",
  severity:(if (.trace[0].function // null) != null then "high" else "low" end), rule:.osv,
  title:("Go vulnerability " + .osv), file:"go.mod", line:null,
  package:((.trace[0].module // "?") + "@" + (.trace[0].version // "?")),
  fixed_in:(.fixed_version // null), cwe:null, url:("https://pkg.go.dev/vuln/" + .osv), detail:""}
JQ
    ;;
  esac
}
read -r -d '' JQ_COMMON <<'JQ' || true
| {tool, category, severity,
   rule:(if .rule == null then null else (.rule | tostring) end),
   title:((.title // .rule // "") | tostring | gsub("[\r\n\t]"; " ") | .[0:160]),
   file:(if .file == null or .file == "" then null
         else (.file | tostring | ltrimstr($root + "/") | ltrimstr("./")) end),
   line:(if (.line | type) == "number" and .line > 0 then .line else null end),
   package, fixed_in:(if .fixed_in == null then null else (.fixed_in | tostring) end),
   cwe:(if .cwe == null then null else (.cwe | tostring) end), url,
   detail:((.detail // "") | tostring | gsub("[\r\n\t]"; " ") | .[0:400])}
| .in_scope = (if $scope != "changed" or .file == null then true
               else (($prefix + .file) as $f | $changed[0] | any(.[]; . == $f)) end)
| "\([.tool, .rule, .file, .line, .package] | map(tostring) | join("|") | gsub("[\r\n\t]"; " "))\t\(tojson)"
JQ

hash_key() {
  if have git; then printf '%s' "$1" | git hash-object --stdin
  else printf '%s' "$1" | cksum | awk '{print $1 "-" $2}'; fi
}

norm_failed=""
: > "$out/findings.jsonl"
if [[ $have_jq == yes ]]; then
  : > "$work/keyed"
  while IFS=$'\t' read -r tool fname file strip; do
    [[ -n "$tool" && -s "$file" ]] || continue
    prog="$JQ_HELPERS
$(jq_filter "$fname")
$JQ_COMMON"
    mode=()
    [[ "$fname" == trufflehog ]] && mode=(-R)
    if ! jq -r ${mode[@]+"${mode[@]}"} --arg tool "$tool" --arg strip "$strip" --arg root "$abs" --arg prefix "$prefix" \
         --arg scope "$scope" --slurpfile changed "$work/changed.json" "$prog" "$file" >> "$work/keyed" 2>> "$work/jq.err"; then
      norm_failed="${norm_failed:+$norm_failed, }$tool"
      awk -F'\t' -v t="$tool" 'BEGIN{OFS="\t"} $1 == t && $2 == "ran" { $2 = "failed"; $5 = "output not understood (normalizer)" } { print }' \
        "$work/status" > "$work/status.n" && mv "$work/status.n" "$work/status"
    fi
  done <<EOF
$normalize_list
EOF
  while IFS=$'\t' read -r key json; do
    [[ -n "$json" ]] || continue
    h=$(hash_key "$key")
    printf '%s,"fingerprint":"%s"}\n' "${json%\}}" "$h"
  done < "$work/keyed" > "$work/fp.jsonl"
  jq -s -c 'def rank: {"critical":0,"high":1,"medium":2,"low":3,"info":4}[.severity] // 5;
            unique_by(.fingerprint) | sort_by([rank, (.file // ""), (.line // 0)]) | .[]' \
    "$work/fp.jsonl" > "$out/findings.jsonl"
fi

# ---------- status.tsv, summary ----------
count_for() { # TOOL -> findings count for it
  if [[ $have_jq == yes ]]; then
    jq -s --arg t "${1%-history}" '[.[] | select(.tool == $t)] | length' "$out/findings.jsonl"
  else echo -; fi
}
: > "$out/status.tsv"
while IFS=$'\t' read -r t s v secs reason; do
  n=-
  [[ "$s" == ran && "$t" != *-history ]] && n=$(count_for "$t")
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$t" "$s" "$v" "$n" "$secs" "$reason" >> "$out/status.tsv"
done < "$work/status"

nran=$(awk -F'\t' '$2 == "ran"' "$out/status.tsv" | wc -l)
nran=$((nran))
incomplete=$(awk -F'\t' '$2 == "failed" || $2 == "timeout" { printf "%s%s %s", sep, $1, $2; sep = "; " }' "$out/status.tsv")

covered() { # CATEGORY -> 0 if some tool that covers it ran
  local t
  for t in $2; do awk -F'\t' -v t="$t" '$1 == t && $2 == "ran" { f = 1 } END { exit !f }' "$out/status.tsv" && return 0; done
  return 1
}
not_covered=""
nc() { if ! covered "$1" "$2"; then not_covered="${not_covered:+$not_covered, }$1"; fi; }
nc secret "gitleaks betterleaks trufflehog"
nc sast "semgrep opengrep"
[[ $has_locks == yes ]] && nc dependency "osv-scanner trivy npm-audit pnpm-audit cargo-audit pip-audit govulncheck"
[[ $has_wf == yes ]] && nc ci "zizmor"
[[ $has_docker == yes ]] && nc container "trivy hadolint"
[[ $has_iac == yes ]] && nc misconfig "trivy checkov"
[[ $in_git == yes && ( $history == no || $shallow == yes ) ]] && not_covered="${not_covered:+$not_covered, }secrets in git history"

rank_of() { case "$1" in critical) echo 0 ;; high) echo 1 ;; medium) echo 2 ;; low) echo 3 ;; *) echo 9 ;; esac; }
exit_code=0 exit_text="no findings at or above $fail_on"
if ((nran == 0)); then exit_code=3 exit_text="no scanner ran"
elif [[ $have_jq == no ]]; then exit_code=4 exit_text="jq missing: findings not normalized, read raw/"
elif [[ "$fail_on" != none ]]; then
  thr=$(rank_of "$fail_on")
  nfail=$(jq -s --argjson thr "$thr" --arg scope "$scope" \
    '[.[] | select(({"critical":0,"high":1,"medium":2,"low":3,"info":4}[.severity]) <= $thr)
          | select($scope != "changed" or .in_scope)] | length' "$out/findings.jsonl")
  if ((nfail > 0)); then exit_code=1 exit_text="findings at or above $fail_on"; fi
elif [[ "$fail_on" == none ]]; then exit_text="--fail-on none"
fi

{
  printf 'security-scan %s  root=%s  scope=%s  offline=%s  trusted=%s\n' "$VERSION" "$abs" "$scope" "$offline" "$trusted"
  [[ -n "$incomplete" ]] && printf 'INCOMPLETE: %s\n' "$incomplete"
  if [[ $have_jq == yes ]]; then
    jq -s -r --arg scope "$scope" '
      def c(s): [.[] | select(.severity == s)] | length;
      def k(s): [.[] | select(.category == s)] | length;
      "findings: critical=\(c("critical")) high=\(c("high")) medium=\(c("medium")) low=\(c("low")) info=\(c("info"))"
      + (if $scope == "changed" then "   (in changed files: \([.[] | select(.in_scope)] | length))" else "" end),
      "by category: secret=\(k("secret")) dependency=\(k("dependency")) sast=\(k("sast")) ci=\(k("ci")) container=\(k("container")) misconfig=\(k("misconfig"))"
    ' "$out/findings.jsonl"
  else
    echo "findings: not normalized (jq missing; install: $(install_hint jq)) - read raw/"
  fi
  echo "tools:"
  while IFS=$'\t' read -r t s v n secs reason; do
    nn=-; [[ "$n" != - ]] && nn="$n findings"
    ss=-; [[ "$secs" != - ]] && ss="${secs}s"
    printf '  %-20s %-9s %-9s %-12s %-5s %s\n' "$t" "$s" "$v" "$nn" "$ss" "$reason"
  done < "$out/status.tsv"
  printf 'not covered: %s\n' "${not_covered:-none}"
  printf 'exit: %s (%s)\n' "$exit_code" "$exit_text"
} > "$out/summary.txt"

cat "$out/summary.txt"
echo "security-scan: out=$out"
exit "$exit_code"
