# review — sources and changelog

## Trigger

Ankit Jain (Aviator), "Fighting Slop" talk, AI Engineer — https://youtu.be/Hs6nyeN5-bw. Aviator sells Verify, the hosted version of this workflow; everything below is built to run without it.

Core claims taken from the talk:
- Code review's main value is shared understanding, not bug-finding (Microsoft 2013 study: 44% of developers say they review to find bugs; ~14% of comments are about bugs). Review quality drops sharply past ~400 lines (SmartBear/Cisco study, 2006); AI-era PRs are often bigger.
- Review comments split into quality (correct? follows standards?) and decisions (opinions, trade-offs). Fully automating review loses the decisions.
- Six parts: **argue** (author agent vs. reviewer agent with opposing goals, disagreements written down), **capture** (intent + acceptance criteria from the session, not a separate spec), **codify** (mine repeated comments into invariants with scope / verified-by / provenance / owner; promote to deterministic checks via shadow mode), **prove** (evidence per criterion), **debate** (humans review decisions), **own** (humans own the rules, not every line).
- Their self-review-skill attempt failed in one specific way: findings died with the session. Hence: everything written to files in the repo.

## Other sources and what each contributed

| Source | Taken | Not taken |
|---|---|---|
| [Aviator Verify docs](https://docs.aviator.co/verify) and [The New Stack write-up](https://thenewstack.io/ai-code-review-invariants/) | Pre-PR hook that blocks until intent is submitted; an LLM selector that picks which invariants apply and turns them into criteria; decisions credited to human vs. agent; waivers with categories | Hosted previews, dashboard, Slack/PR-comment invariant capture |
| [Anthropic `code-review` plugin](https://github.com/anthropics/claude-plugins-official/tree/main/plugins/code-review) | Independent reviewers with distinct lenses (guidelines, bugs, git history, prior PR comments); a separate validation pass by an agent that did not produce the finding; skip what linters catch. The 0–100 anchors (0/25/50/75/100) with a threshold of 80 come from the plugin's earlier version; the current command (read 2026-12-05) validates each issue with its own subagent (strongest model for bugs, mid model for guideline issues) and drops what is not validated. v0.2 keeps both: a validator told to disprove, scoring against the anchors. Changed: its guideline, history and prior-comment agents, plus code-comment compliance, are merged into one context reviewer to make room for two security reviewers | Posting to GitHub as the primary output (here the record is primary; the PR body is derived from it); its "pre-existing issues are false positives" rule (here they are reported separately, and a pre-existing security P1 is still reported) |
| [Every — compound engineering](https://every.to/guides/compound-engineering) | P1/P2/P3 severity; the "compound" step — every review should leave the system better at catching the issue next time; findings persisted as files | 14 parallel specialist agents by default (cost); here 5 core reviewers by default, specialists only when triggered; `--quick` for one |
| [obra/superpowers](https://github.com/obra/superpowers) `requesting-code-review` / `receiving-code-review` / `verification-before-completion` | Fresh subagent reviewer; author verifies each finding before agreeing, no performative agreement; no "done" claims without evidence | — |
| [Greptile memory & learning](https://www.greptile.com/docs/how-greptile-works/memory-and-learning) | Rules inferred from team comments; scope rules to paths; track which rules keep getting dismissed (→ waivers count) | Reaction-based learning (needs a hosted bot) |
| Cross-model review: [openai/codex-plugin-cc](https://github.com/openai/codex-plugin-cc), [ng/adversarial-review](https://github.com/ng/adversarial-review), practitioner reports | Optional second reviewer from another model family; agreement across families raises confidence; bounded argue rounds | Unbounded "argue until convergence" loops (cost, drift); mandatory second vendor |
| [ast-grep](https://ast-grep.github.io/) | Structural rules for promoted invariants; `severity` maps cleanly to shadow (warning) vs. enforced (error) | — |
| [Anthropic `/security-review`](https://github.com/anthropics/claude-code-security-review) (command and GitHub Action) | Three-phase method — learn the repo's existing security patterns, compare the change against them, trace data flow; an explicit false-positive exclusion list; a separate filtering pass per finding | Its exclusion of denial of service, rate limiting, resource exhaustion and outdated dependencies: the owner wants bots, scraping, cost abuse and supply chain covered, so here they are in scope under the abuse-and-hardening lens with their own severity rules |
| [OWASP Top 10:2025](https://owasp.org/Top10/2025/), [ASVS 5.0](https://owasp.org/www-project-application-security-verification-standard/), [API Security Top 10 (2023)](https://owasp.org/API-Security/editions/2023/en/0x11-t10/), [Automated Threats to Web Applications](https://owasp.org/www-project-automated-threats-to-web-applications/) | Structure and coverage of the application-security and abuse checklists | — |
| [OWASP Top 10 for LLM Applications](https://genai.owasp.org/llm-top-10/) and the OWASP Agentic Top 10 | The AI/agent checklist (entries cited by name; numbering differs between the 2025 and 2026 lists) | — |
| [GitHub Actions hardening guide](https://docs.github.com/en/actions/security-for-github-actions/security-guides/security-hardening-for-github-actions), [zizmor audits](https://docs.zizmor.sh/audits/), [OpenSSF Scorecard checks](https://github.com/ossf/scorecard/blob/main/docs/checks.md), [SLSA](https://slsa.dev/), the March 2026 trivy incident ([GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23)) | Supply-chain and CI checklist; SHA-pinned actions and base-branch gates in the CI templates; the trivy version guard | — |
| Scanner projects: [gitleaks](https://github.com/gitleaks/gitleaks) / betterleaks, [trufflehog](https://github.com/trufflesecurity/trufflehog), [osv-scanner](https://google.github.io/osv-scanner/), [semgrep](https://semgrep.dev/) / [opengrep](https://github.com/opengrep/opengrep), [trivy](https://trivy.dev/), [zizmor](https://docs.zizmor.sh/), [hadolint](https://github.com/hadolint/hadolint), [checkov](https://www.checkov.io/) | Deterministic secret, dependency, SAST, CI and container/IaC checks behind one normalized output (`scripts/security-scan.sh`) | Any feature that needs an account, a token, or uploading code; trufflehog's live verification (it sends candidate secrets to third parties); osv-scanner's deps.dev resolution |

## Design decisions

- **Record in the repo, not in a service.** `.review/records/*.md` is committed with the change; the PR body is generated from it. Survives sessions, tools, and vendors.
- **Gate binds to a content fingerprint, not a commit SHA** (v0.2). The fingerprint is the stable patch-id of the change outside `.review/`, so it is the same before and after commit, rebase or amend, and changes when code changes. v0.1 records with `head:` still match.
- **One adjudication round**, then `needs-human` (v0.2: a fresh adjudicator agent instead of "send it back to the same reviewer", which most harnesses cannot do). Contested items are exactly what a human should look at.
- **Same-context fallback is labeled.** When no subagent is available, the record says so; a self-review is weaker evidence.
- **Mined rules need an owner to go active.** Straight from the talk: unowned rules go stale. The starter set ships active with `owner: unassigned`, and `init`/`digest` chase owners.
- **Posture and trust** (v0.2). Someone else's code is reported on, not edited; code with no reason to be trusted is never executed, and its config and rules are read from the base ref.
- **Security findings below the threshold are shown, not dropped** (v0.2): a cheap scorer must not be able to bury a real vulnerability.
- **No in-command gate bypass** (v0.2). The gate mode is set by the human (config or environment); an agent could type a bypass flag itself.
- **Scripts never source or eval project files** (v0.2), read file names NUL-separated, and never download tools.
- **CI takes the gate from the base branch** (v0.2), so a pull request cannot weaken the check that runs on it.
- **The skill never says "secure"** (v0.2). Every output carries a security statement: what was checked, what was not, residual risk.

## Changelog

- 2026-12-05 v0.1 — initial assimilation.
- 2026-12-05 v0.2 — any target shape (PR, branch, worktree, staged, commit, range, paths, snippet, audit); posture and trust model; 5 parallel reviewers with independent scoring by default; security program (threat model, appsec / abuse-and-hardening reviewers, specialists, scanner script, security statement); whole-repo audit mode; gate binds to a content fingerprint; scripts hardened after review (config no longer sourced, NUL-safe file lists, no npx fallback, CI runs the base branch's gate).
