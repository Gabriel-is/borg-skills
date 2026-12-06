# Scanners (`scripts/security-scan.sh`)

The script runs whichever security scanners are installed, turns their output into one JSON-lines format, and says plainly what did not run. Three guarantees: it **never installs** anything, it **never uploads** code, and it **never uses an account or token** (`GH_TOKEN`, `GITHUB_TOKEN`, `ZIZMOR_GITHUB_TOKEN`, `SEMGREP_APP_TOKEN`, `BC_API_KEY`, `PRISMA_API_URL` are removed from every tool's environment, and telemetry and version checks are switched off, e.g. `SEMGREP_SEND_METRICS=off`, `TRIVY_SKIP_VERSION_CHECK=true`, `TRIVY_DISABLE_TELEMETRY=true`). The only network use is a tool fetching its vulnerability database or rule pack; `--offline` removes even that.

**Baseline**: install gitleaks, osv-scanner, zizmor and semgrep first; add trivy if the project has Dockerfiles or infrastructure code. Everything else is a fallback.

## Tools

In order of value per install. "Runs when" is decided from the files in the scanned directory (`git ls-files`, or a pruned walk outside git).

| # | Tool | Category | Runs when | Offline | Needs `--trusted` |
|---|---|---|---|---|---|
| 1 | `gitleaks` (or `betterleaks`, same CLI; gitleaks is maintenance-only and betterleaks is its author's successor) | secret | always: working tree (`gitleaks dir`), plus git history (`gitleaks git`, limited to `<merge-base>..HEAD` with `--scope changed`) unless `--no-history` or a shallow clone | always offline | no |
| 1b | `trufflehog` (only without gitleaks/betterleaks) | secret | always; always `--no-verification` (verification sends candidate secrets to third-party APIs) and `--no-update` | offline | no |
| 2 | `osv-scanner` v2 | dependency | a lockfile or manifest exists; always `--no-resolve` (transitive resolution would send package names to deps.dev) and, without `--trusted`, `--no-call-analysis=all` | `--offline-vulnerabilities` always; `--download-offline-databases` only when online; offline with no local DB → skipped; DBs missing for some ecosystems → `ran` with "partial" | no |
| 3 | `zizmor` | ci | `.github/workflows/*.yml` or `action.yml` exists | always `--offline` | no |
| 4 | `semgrep` (or `opengrep`) | sast | always; rules from `SEMGREP_RULES` (env or config), else the `p/default` registry pack | only with a local `SEMGREP_RULES` path, else skipped | no |
| 5 | `trivy` | misconfig, container (+ dependency when osv-scanner did not run) | Dockerfile or IaC exists, or lockfiles without osv-scanner. Never the secret scanner (gitleaks covers it). Refuses 0.69.4–0.69.6 | `--skip-db-update --skip-check-update --offline-scan`; vulnerability scan dropped without a local DB | no |
| 6 | `hadolint` | container | Dockerfiles exist and trivy did not run | offline | no |
| 7 | `checkov` | misconfig | IaC exists and trivy did not run; `--skip-download` | offline | no |
| 8 | `npm audit`, `pnpm audit`, `cargo audit`, `pip-audit`, `govulncheck` | dependency | only when osv-scanner **and** trivy are both absent, and the matching lockfile is at the scan root | npm/pnpm/pip-audit/govulncheck skipped; cargo audit `--no-fetch` | `pip-audit` on requirements without `--hash=`; `govulncheck` |

## Install

Never installed by the skill: it names missing baseline tools once per session and installs only if the user says yes. Do not use `npx --yes`, `curl | sh`, or unpinned `docker run` to get a scanner.

```bash
# bash/zsh (macOS, Homebrew)
brew install gitleaks osv-scanner zizmor semgrep trivy jq
```

```bash
# bash (Linux/WSL) — Python tools in isolated environments
pipx install zizmor
pipx install semgrep
```

```bash
# bash (Linux/WSL) — Go-built tools from their release pages; verify the checksum file before use
# gitleaks:    https://github.com/gitleaks/gitleaks/releases      (gitleaks_<ver>_checksums.txt)
# osv-scanner: https://github.com/google/osv-scanner/releases     (osv-scanner_SHA256SUMS; SLSA provenance)
# trivy:       follow trivy's install docs; check `trivy --version` is not 0.69.4, 0.69.5 or 0.69.6
sha256sum -c --ignore-missing gitleaks_<ver>_checksums.txt
```

```bash
# bash/zsh (any OS with a language toolchain)
go install github.com/zricethezav/gitleaks/v8@latest
go install github.com/google/osv-scanner/v2/cmd/osv-scanner@latest
cargo install --locked zizmor
```

| Tool | macOS (Homebrew) | Linux / WSL | Any (toolchain) |
|---|---|---|---|
| gitleaks | `brew install gitleaks` | distro package, or release binary + checksum | `go install github.com/zricethezav/gitleaks/v8@latest` |
| osv-scanner | `brew install osv-scanner` | release binary (verify SLSA provenance) | `go install github.com/google/osv-scanner/v2/cmd/osv-scanner@latest` |
| zizmor | `brew install zizmor` | `pipx install zizmor` | `cargo install --locked zizmor` |
| semgrep | `brew install semgrep` | `pipx install semgrep` | opengrep: release binary from github.com/opengrep/opengrep |
| trivy | `brew install trivy` | distro repo per trivy docs; **never 0.69.4–0.69.6** | — |
| hadolint | `brew install hadolint` | release binary | — |
| checkov | `brew install checkov` | `pipx install checkov` | — |
| jq | `brew install jq` (preinstalled on macOS 15+) | `apt-get install jq` | — |

**trivy warning**: releases 0.69.4, 0.69.5 and 0.69.6 were compromised in March 2026 (GHSA-69fq-xp46-6x23), along with re-pointed `trivy-action` / `setup-trivy` tags. The script refuses to run them (status `refused`). In CI, pin actions to full commit SHAs.

## Offline preparation

Run once while online, then use `--offline` (or `REVIEW_OFFLINE=1`):

```bash
# bash/zsh, from the project root
osv-scanner scan source --offline-vulnerabilities --download-offline-databases -r .
trivy fs --download-db-only
```

- osv-scanner keeps one zip per ecosystem under `$OSV_SCANNER_LOCAL_DB_CACHE_DIRECTORY` (default: the user cache directory). With osv-scanner 2.7 the files are `<dir>/osv-scalibr/<ecosystem>/all.zip`.
- semgrep: clone a rules repository locally and set `SEMGREP_RULES=/path/to/rules` (environment or `.review/config.env`). The registry rules' licence restricts redistribution: do not vendor them into a repository.

## Flags

```
security-scan.sh [PATH] [--scope changed|all] [--base REF] [--out DIR] [--offline] [--no-history]
                 [--trusted] [--only a,b] [--skip a,b] [--fail-on critical|high|medium|low|none]
                 [--timeout SEC] [--list]
```

- `--scope changed` marks findings outside the changed files `in_scope: false`; only in-scope findings count toward `--fail-on`. The audit uses `--scope all`.
- `--trusted` only for the user's own code: it allows tools that resolve or build the project (unhashed `pip-audit`, `govulncheck`).
- `--list` prints which tools are present, their versions, and install hints, then exits.
- `REVIEW_OFFLINE` and `SEMGREP_RULES` are read from the environment, else from `.review/config.env` (parsed, never sourced).

## Output

In the `--out` directory (default: a new temp directory; the last stdout line is `security-scan: out=<dir>`):

- `raw/<tool>[-<variant>].json`, `raw/<tool>.stderr` — untouched tool output. May contain redacted secret locations; do not commit or upload it.
- `status.tsv` — `tool<TAB>status<TAB>version<TAB>findings<TAB>seconds<TAB>reason`, status one of `ran | missing | skipped | failed | timeout | refused`.
- `findings.jsonl` — one normalized finding per line, sorted by severity then file.
- `summary.txt` — read this first: counts by severity and category, the status table, install hints, what was not covered, and the exit meaning. It never contains finding titles (they can echo untrusted text). A line starting `INCOMPLETE:` names tools that failed or timed out.

Normalized finding (every key always present; `null` when unknown):

```json
{
  "tool": "osv-scanner",
  "category": "secret | sast | dependency | ci | container | misconfig",
  "severity": "critical | high | medium | low | info",
  "rule": "GHSA-xxxx-xxxx-xxxx",
  "title": "short human text, max 160 chars",
  "file": "path/relative/to/scan/root",
  "line": 42,
  "package": "lodash@4.17.20",
  "fixed_in": "4.17.21",
  "cwe": "CWE-1321",
  "url": "https://…",
  "detail": "max 400 chars; never contains a secret value",
  "in_scope": true,
  "fingerprint": "sha1 of tool|rule|file|line|package"
}
```

Secret values never leave `raw/`: gitleaks runs with `--redact`, and the normalizers never copy `Secret`, `Match`, `Raw`, `RawV2`, `SecretParts` or author fields.

## Severity mapping

Scanner severity → the skill's levels: `critical`/`high` → P1, `medium` → P2, `low`/`info` → P3.

| Tool | Rule |
|---|---|
| gitleaks / betterleaks / trufflehog | always `high`; `critical` if trufflehog reports `Verified: true` (impossible with `--no-verification`); a secret only in history stays `high` — it is live until rotated |
| osv-scanner | group `max_severity` (CVSS base score): ≥9.0 critical, ≥7.0 high, ≥4.0 medium, >0 low, unknown → medium |
| npm / pnpm audit | critical, high, moderate → medium, low, info |
| pip-audit, cargo audit | no severity in output → medium |
| govulncheck | vulnerable symbol reached → high; only imported → low |
| semgrep / opengrep | `CRITICAL` critical; `ERROR`/`HIGH` high; `WARNING`/`MEDIUM` medium; `INFO`/`LOW` low |
| trivy | as reported; `UNKNOWN` → medium. Dockerfile results are category `container` |
| zizmor | `determinations.severity` (high/medium/low; informational → info; unknown → low), one level lower when `confidence` is low |
| hadolint | error → medium, warning → low, info/style → info (lint, not vulnerabilities) |
| checkov | `severity` if present, else medium |

Normalizers were checked against real output of gitleaks 8.30.1, trufflehog 3.100.1, osv-scanner 2.7.1, zizmor 1.33.1, semgrep 1.188.0, trivy 0.77.0 (misconfiguration results), hadolint 2.15.1, checkov 3.4.14, npm audit (npm 10), pip-audit 2.10.1 and cargo-audit 0.23.0. The trivy vulnerability, pnpm audit and govulncheck normalizers follow those tools' documented output.

## Exit codes

`0` scan ran, nothing at or above `--fail-on` · `1` findings at or above it · `2` usage error · `3` no scanner ran · `4` tools ran but `jq` is missing, so nothing was normalized (read `raw/`). A tool that fails or times out does not change the exit code by itself; `summary.txt` says `INCOMPLETE:`.

## How the agent uses scan results

Read `summary.txt`. Pass the `findings.jsonl` path to reviewer `S` (categories `sast`, `secret`) and to `H` / `P` (`dependency`, `ci`, `container`, `misconfig`) for triage: each hit becomes `confirmed`, `false-positive: reason` or `not-reachable: reason`. A confirmed `critical`/`high` is a P1 finding. A false-positive call on a `critical`/`high` hit needs its reason in the record. A scanner that reported nothing is one line of evidence in the security statement, not proof of absence. A secret finding always produces the instruction "rotate it — removing it from the code does not un-leak it", and the secret value is never printed, quoted in a record, or posted. Record every tool's status in the record's scanner table and missing tools under `scanners_missing`.

## Limits

- Scanners find known patterns and published advisories only; a vulnerability nobody has published is invisible to them.
- A clean scan is one line of evidence, never a conclusion.
- Dependency scanners need a lockfile to know exact versions.
- A secret in git history stays live until it is rotated, whatever happens to the code.
