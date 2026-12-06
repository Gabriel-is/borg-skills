# Abuse and hardening checklist (reviewer H, specialist P)

## Part A — Bots, scraping and abuse at volume
(OWASP Automated Threats: scraping OAT-011, credential stuffing OAT-008, credential cracking OAT-007, account creation OAT-019, spamming OAT-017, denial of inventory OAT-021, denial of service OAT-015. OWASP API4 unrestricted resource consumption, API6 unrestricted access to sensitive business flows.)

Severity rule for this part: a missing limit is **P2** by default; **P1** when the endpoint is (a) login, OTP/2FA verify, password reset, or signup; (b) a path to a paid upstream (LLM, SMS, email, voice, maps, payment auth) reachable without strong authentication; or (c) returns other users' or bulk data. Hardening with no concrete abuse path is **P3**.

### A1. Rate limits and quotas
- Every endpoint reachable by anonymous or ordinary users has a limit; the limit is keyed on the right thing: **per account/API key** for authenticated traffic, **per IP (and per subnet / ASN for IPv6)** for anonymous traffic, and **per target** for auth endpoints (per username/email/phone, so a botnet cannot spread guesses across IPs).
- Limits are enforced server-side in shared storage (Redis/DB/edge), not in process memory that resets on deploy or differs per instance, and not on the client.
- The client IP comes from a trusted source: `X-Forwarded-For` is honoured only from the known proxy/CDN; otherwise an attacker sets it and gets a fresh limit per request.
- Limited requests get `429` with `Retry-After`; the limit also covers failed and cached responses where relevant.
- Daily/monthly quotas exist for expensive operations in addition to per-second limits (slow-and-low bots stay under burst limits).
- Limits cannot be bypassed by alternate routes: other HTTP methods, trailing slash/case variants, API version prefixes, GraphQL batching and aliases, websocket messages, bulk endpoints, mobile/internal API hosts.

### A2. Enumeration resistance
- Identifiers exposed to clients are not sequential or guessable where knowing an ID gives access or information (use random 128-bit IDs/UUIDv4/ULID-with-auth); **and** access is still authorized (unguessable is not authorized).
- Login, signup, password reset, invite, and "check username/email" respond identically (content, status, and timing) whether or not the account exists.
- Error and status codes do not distinguish "exists but forbidden" from "does not exist" where that leaks (prefer 404 for both on private resources).
- No endpoint returns counts, sequence numbers, or timestamps that let someone measure the business (order numbers, user IDs).
- Search/autocomplete/lookup endpoints cannot be iterated to dump the dataset (minimum query length, limits, auth).

### A3. Pagination and bulk data
- Every list endpoint has a server-enforced maximum page size (ignore or clamp client `limit`), and a bound on total depth (cursor pagination, or cap offset).
- No "return everything" default; no unauthenticated export, feed, sitemap, or GraphQL query that walks the whole dataset.
- Export/report/download features are authenticated, authorized per tenant, rate-limited, logged, and ideally asynchronous with size caps.
- GraphQL: depth and complexity limits, introspection off or restricted in production, batching limits.
- Responses contain only what the UI needs (over-exposure makes scraping worth more). Internal fields, emails, phone numbers, precise locations are not included "just in case".

### A4. Data endpoints and keys in clients
- Data APIs used by the web/mobile client require authentication, or are deliberately public and designed to be scraped.
- No secret key ships in a browser bundle, mobile binary, or public repo. Keys that must be public (maps, analytics, Firebase/Supabase anon) are restricted by referrer/app/bundle ID **and** backed by server-side authorization rules (row-level security actually enabled and tested).
- Third-party API calls that need a secret go through the server, with per-user limits there.
- Signed URLs are short-lived and scoped to one object.

### A5. Signup, login, reset, contact and other forms
- **Credential stuffing / cracking**: per-account and per-IP throttling with backoff or temporary lock (that cannot itself be used to lock victims out indefinitely); breached-password check on set/change; MFA available; notification on new-device login; no account enumeration (A2).
- **Signup abuse**: email/phone verification before the account can do anything costly or public; limit on accounts per IP/device/email domain; disposable-domain handling if it matters; challenge (CAPTCHA/proof-of-work/turnstile) at the points bots hit, verified server-side, with the token bound to the action and single-use.
- **Password reset / OTP / magic link**: throttled per target and per IP; codes ≥6 digits with attempt caps and short expiry; sending is rate-limited (SMS/email bombing and cost); no user-controlled host in the reset link (Host-header poisoning).
- **Contact / invite / share / "email this to a friend" / comment forms**: cannot be used to send arbitrary content to arbitrary recipients (spam relay); rate-limited; content length capped; a challenge if anonymous.
- **Coupons, trials, referrals, votes, likes, inventory holds**: limited per identity; holds expire (denial of inventory).

### A6. Cost amplification (paid upstreams)
For every call to something billed per use (LLM tokens, SMS, email, voice, image/video generation, geocoding, payment auth, storage egress, serverless invocations):
- Reachable only by authenticated users, or anonymous use is tightly capped per IP and globally.
- Per-user and global budget caps (per day/month), enforced before the call; a kill switch.
- Input size capped (prompt length, file size, number of recipients); output capped (`max_tokens`, timeouts); no user control over model/tier/price-relevant parameters beyond an allow-list.
- No amplification: one cheap request cannot trigger N expensive calls (fan-out, retries without backoff, loops driven by user data or by model output).
- Results cached where identical requests are plausible.
- Alerts on spend anomalies. If not visible in code: report as "confirm a budget alert exists at the provider".

### A7. Caching and CDN
- **Cache poisoning**: every request input that changes the response is in the cache key (or the response is not cached): `Host`, `X-Forwarded-Host`, `X-Forwarded-Proto`, locale/accept headers, query params; unkeyed headers are not reflected into responses.
- **Cache deception**: authenticated/personal responses carry `Cache-Control: private, no-store`; path tricks (`/account/x.css`) cannot make the CDN cache private pages; `Vary` is correct.
- Error responses and redirects are not cached long.

### A8. Detection and challenge points
- There is somewhere to put a challenge or block: an edge/WAF/CDN layer or middleware where bot rules can be added without a deploy. If not visible in code, report "confirm".
- Signals available for detection are logged: IP, user agent, account, endpoint, outcome, rate-limit hits.
- Honeypot fields / decoy endpoints where cheap.

### A9. Crawler posture (policy, not security)
- `robots.txt` exists and matches intent (it is advisory only — it stops no hostile bot and must not list secret paths).
- Terms of service state the automated-access policy if scraping matters to the business.
- AI-crawler directives (robots rules, relevant meta tags) set deliberately.
- Report gaps here as P3 and label them "policy".

## Part B — Unknown vulnerabilities: limit the blast radius
You cannot find a zero-day by review. You can check what it would be able to reach. For each component in scope, assume it is compromised and ask what stands between the attacker and everything else.

### B1. Least privilege
- The process runs as a non-root user; no unnecessary capabilities; filesystem writable only where needed.
- Database credentials are scoped: the web app's user cannot `DROP`, read other schemas, or run as superuser; migrations use a separate credential.
- Cloud/IAM roles and API tokens grant the specific actions and resources needed, not `*`; separate credentials per service and per environment.
- Third-party API keys use the narrowest scope the provider offers; read-only where possible.
- Admin functionality is a separate surface (separate route group/host, stricter auth), not flags on the public app.

### B2. Isolation and sandboxing
- Code that handles untrusted, complex input (image/video/PDF/archive parsing, HTML rendering, headless browsers, user-supplied code or templates, document conversion) runs isolated: separate process/container/worker with no secrets, minimal filesystem, CPU/memory/time limits, and no network unless required.
- Tenants are separated at the data layer (tenant ID in every query, or row-level security), not only in application logic.
- Secrets are available only to the components that use them (not one global env shared by everything, not exposed to build steps or client bundles).

### B3. Egress and network
- Outbound network access is restricted to what the service needs (allow-list at network policy/proxy level). An attacker with code execution who cannot connect out cannot easily exfiltrate or fetch a second stage. If not visible in code: report "confirm egress policy".
- Cloud metadata endpoints are not reachable from application code that does not need them (IMDSv2 / hop limit / blocked).
- Internal services require authentication from each other; "it's on the private network" is not a control.
- Databases, caches, queues, admin UIs are not exposed publicly.

### B4. Validation at every trust boundary
- Input is validated against a schema (type, length, range, format, allow-list) at the boundary where it enters, not deep inside; unknown fields rejected or dropped.
- Data from other internal services, queues, webhooks, third-party APIs, the database, and model output is treated as untrusted when it crosses into a new context (it may have been attacker-written earlier).
- Size limits everywhere: body, upload, header, JSON depth, array length, string length, decompressed size (zip bombs), recursion, pagination.
- Output is encoded for its destination at the point of use.

### B5. Safe defaults and fail-closed
- New features are off or least-permissive by default; dangerous options need explicit opt-in.
- When a dependency (auth provider, policy service, rate limiter, feature-flag service) is down, the code denies rather than allows — or the trade-off is written down.
- Timeouts, retries with backoff, and circuit breakers on all outbound calls.

### B6. Recoverability
- Secrets can be rotated without a code change; the record of where each secret is used exists.
- Backups exist and restore has been tested (ask; not visible in code).
- Deploys can be rolled back; migrations are reversible or forward-fix is planned.

## Part C — Supply chain, CI/CD, containers, IaC
(OWASP A03 Software Supply Chain Failures, A08 Software or Data Integrity Failures; OpenSSF Scorecard; SLSA; GitHub Actions hardening guide.)

### C1. Dependencies
- **Lockfile** exists, is committed, and matches the manifest; CI installs with the frozen/locked mode (`npm ci`, `pnpm install --frozen-lockfile`, `yarn --immutable`, `pip install --require-hashes` or a locked tool such as uv/poetry, `cargo --locked`, `go mod verify`).
- **Every new or changed dependency, by name**: it is the intended package (typosquatting, look-alike scopes, dependency confusion between private and public names); it exists and is not days old; it has a real publisher and history; the version is not yanked/deprecated; the diff in the lockfile contains only what the manifest change explains (no unrelated resolved-URL or integrity changes, no registry switch).
- **Install-time code**: `preinstall`/`install`/`postinstall` scripts, `setup.py`, build scripts, `build.rs`, git/URL/tarball dependencies. Prefer `--ignore-scripts` with an allow-list. A new dependency with install scripts is at least P2 for a human to look at.
- **Pinning**: applications pin exact versions via the lockfile; no `latest`, no unbounded ranges for direct production dependencies; no dependencies fetched from mutable URLs/branches.
- **Known vulnerabilities**: scanner results triaged (runtime vs dev-only; reachable or not). Critical/high in a runtime path → P1/P2.
- **Update cadence**: an automated updater (Dependabot/Renovate) is configured with a cooldown/minimum release age so brand-new malicious releases are not auto-merged; security updates are not weeks behind. Missing → P3 follow-up.
- **Provenance**: where the ecosystem supports it, prefer packages with provenance/attestations (npm provenance, PyPI attestations, Sigstore); verify checksums/signatures for binaries downloaded in builds; never `curl | sh` an unpinned URL in builds or Dockerfiles.
- **SBOM**: for anything shipped to others, an SBOM (CycloneDX or SPDX) can be produced in CI (`syft`, `trivy fs --format cyclonedx`, `cdxgen`). Missing → P3.
- **Vendored/copied code** is recorded with source and version, and is covered by scanning.

### C2. GitHub Actions (apply the same ideas to other CI systems)
- **Third-party actions pinned to a full commit SHA** (40 hex) with the version in a comment; tags and branches are mutable (the March 2026 trivy-action incident re-pointed 76 version tags to malware). First-party `actions/*` pinned too in sensitive repos.
- **`permissions:`** set at workflow or job level to the minimum (`contents: read` default); no workflow relies on the repository default token permissions; `id-token: write`, `packages: write`, `contents: write`, `pull-requests: write` only on the jobs that need them.
- **`pull_request_target` and `workflow_run`**: never check out or run the PR's code (`ref: ${{ github.event.pull_request.head.sha }}` followed by build/test/install) with secrets or a write token. This is the classic "pwn request" → P1.
- **Script injection**: no `${{ … }}` expression containing attacker-controllable data (`github.event.*.title`, `.body`, `.head.ref`, `.head.label`, branch names, commit messages, issue/comment text, `github.head_ref`) inside `run:`, or inside `script:` of `actions/github-script`. Pass through `env:` and quote in the shell.
- **Secrets**: not available to workflows triggered by fork PRs; not echoed; not passed on command lines; not written to artifacts or caches; scoped to environments with required reviewers for deploys; prefer OIDC short-lived credentials over long-lived cloud keys.
- **`actions/checkout`** uses `persist-credentials: false` unless the job pushes.
- **Self-hosted runners** are not used for public repositories or untrusted PRs.
- **Caches and artifacts**: a cache written by an untrusted PR is not restored into a privileged job; artifacts from untrusted workflows are not executed or trusted in privileged ones.
- **Triggers**: `issue_comment`/`issues`/`discussion` triggers that run code check the commenter's permission; no `workflow_dispatch` inputs flowing into shells unquoted.
- **Release/publish jobs**: run only from protected branches/tags, with environment protection; build provenance/attestation generated where supported.
- **AI agents in CI** (review bots, coding agents): triggered only by trusted users, read-only token unless needed, no secrets in reach of content from PRs/issues (prompt injection through PR text is a known attack on these).
- Repository settings to confirm (not visible in code → report as "confirm"): branch protection with required reviews and status checks, no force-push to default branch, secret scanning and push protection on, Dependabot alerts on, required 2FA for members, CODEOWNERS covering `.github/` and `.review/`.

### C3. Containers
- Base image pinned by digest (or at least an exact version tag — never `latest`), minimal (distroless/alpine/slim), from a trusted registry.
- `USER` set to non-root; no `--privileged`, no host network/PID, no docker socket mount, capabilities dropped, read-only root filesystem where possible.
- No secrets in `ARG`/`ENV`/`COPY` layers or build context (use build secrets/mounts); `.dockerignore` excludes `.git`, `.env`, keys.
- Multi-stage build so compilers, dev dependencies, and package caches are not in the final image.
- No `curl | sh`, no unpinned `apt-get install`/`pip install` of security-relevant tools without versions/checksums; `ADD <url>` avoided.
- Only needed ports exposed; healthcheck does not leak.

### C4. Infrastructure as code and deployment config
- No public buckets/blob containers/snapshots; no `0.0.0.0/0` ingress to admin ports, databases, caches, queues; security groups minimal.
- IAM/roles without wildcard actions/resources; no long-lived admin keys; cross-account trust scoped.
- Encryption at rest and in transit enabled on data stores; TLS minimum version sane.
- Logging/audit trails enabled (cloud audit logs, load-balancer/WAF logs, DB audit where needed).
- Kubernetes: resource limits, `runAsNonRoot`, no `hostPath`/privileged, NetworkPolicies present, secrets not in plain manifests or Helm values in git, RBAC minimal.
- Serverless/platform config (Vercel/Netlify/Cloudflare/Supabase/Firebase): environment variables scoped per environment; preview deployments not exposing production secrets or data; database row-level security enabled on every exposed table; storage rules not public by default.
- State files and plan outputs with secrets are not committed.

### C5. Repository hygiene
- `.gitignore` covers `.env*`, key files, credentials, local databases, dumps, IDE secrets.
- No secrets anywhere in git history (history scan result; if skipped, say so). A secret found in history is live until rotated.
- `SECURITY.md` / a way to report vulnerabilities exists for public projects (P3).

## Part D — Would anyone notice?
(OWASP A09 Security Logging and Alerting Failures.)
- Security events are logged in a structured way with actor, action, target, result, IP, request ID: logins (success and failure), permission denials, validation failures at trust boundaries, rate-limit hits, admin actions, changes to credentials/roles/keys, payment and export events, calls to paid upstreams with cost.
- Logs do not contain secrets, tokens, full card numbers, passwords, or more personal data than needed; log injection prevented.
- Logs leave the host (central store) so an attacker on the box cannot erase them; retention is defined.
- Alerts exist for: spikes in auth failures, 4xx/5xx rate, rate-limit hits, spend on paid upstreams, new admin created, unusual export volume. If not visible in code: "confirm alerting exists".
- There is an owner and a written first step for "we think we were breached" (P3 if missing; say it plainly — for a non-specialist this is the most valuable hour of preparation).
