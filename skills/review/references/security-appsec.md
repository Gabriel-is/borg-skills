# Application security checklist (reviewer S)

Work through each section that applies. A box you could not check goes in your `coverage:` block as "not examined: why". Tags: default severity when exploitable.

## 1. Access control (OWASP A01, API1/3/5) — the most common real-world failure
- [P1] Every new/changed server entry point enforces authentication unless it is deliberately public (and the code says so).
- [P1] Object-level authorization: any ID from the client (path, query, body, header, cookie, JWT claim) is checked against the caller's identity/tenant before read, write, or delete. Look for `findById(req.params.id)` with no owner filter.
- [P1] Function-level authorization: admin/staff/internal operations check role server-side; not hidden by UI only.
- [P1] Mass assignment: request bodies are mapped through an allow-list; client cannot set `role`, `isAdmin`, `ownerId`, `tenantId`, `verified`, `price`, `balance`.
- [P2] List/search endpoints scope results to the caller; filters and sort keys cannot widen scope.
- [P2] Multi-step flows enforce order server-side; state is not trusted from the client.
- [P2] Deny by default: a missing policy/decorator/middleware fails closed.
- [P2] Direct file/object-storage URLs: signed, short-lived, scoped; buckets not public.

## 2. Authentication, sessions, tokens (A07)
- [P1] Passwords hashed with argon2id, scrypt or bcrypt (cost appropriate); never reversible encryption, never fast hashes.
- [P1] No credential, token, OTP, or reset link in logs, URLs, analytics, or error messages.
- [P1] Password reset / email change / magic link: single-use, short-lived, random ≥128 bits, bound to the account, invalidated on use and on password change; response does not reveal whether the account exists.
- [P1] JWT: algorithm pinned (no `none`, no alg confusion), signature verified, `exp` enforced, audience/issuer checked, secret not hard-coded or weak; sensitive data not in the payload.
- [P2] Session cookies: `HttpOnly`, `Secure`, `SameSite=Lax` or stricter, rotated on login and privilege change, invalidated server-side on logout.
- [P2] OAuth/OIDC: `state` and PKCE used; redirect URIs exact-match; tokens validated against the right issuer; no tokens in the fragment handed to third-party scripts.
- [P2] MFA / step-up cannot be skipped by calling a later endpoint directly.
- [P2] API keys: stored hashed, scoped, revocable, shown once.

## 3. Injection of every kind (A05)
For each sink, is any part of the argument attacker-influenced, and is it parameterized/encoded *for that sink*?
- [P1] SQL/NoSQL/ORM raw queries: parameters bound, never string-built; NoSQL operators (`$where`, `$ne`) not accepted from JSON bodies; dynamic column/table/order-by names allow-listed.
- [P1] OS command: no shell with interpolated input; argument arrays; `--` before user-supplied args; no user-controlled executable path.
- [P1] Code/template: no `eval`, `Function`, `exec`, `pickle.loads`, dynamic `import`/`require` of user input; server-side template injection (user input compiled as a template).
- [P1] Deserialization of untrusted data in formats that instantiate types (pickle, Java serialization, YAML unsafe load, PHP unserialize, .NET BinaryFormatter).
- [P1] Path traversal: user input in filesystem paths is canonicalized and confined to a base dir; archive extraction (zip-slip); symlink following.
- [P2] LDAP, XPath, XML (XXE: external entities disabled), header injection/response splitting (CR/LF), log injection, CSV/formula injection in exports, email header injection, GraphQL depth/complexity.
- [P2] Prototype pollution (`merge`/`extend`/`set` on user-supplied keys such as `__proto__`).
- [P2] Regex built from user input.

## 4. SSRF and outbound requests (A01/API7)
- [P1] Any server-side fetch of a user-influenced URL/host: scheme allow-list (https), resolved IP checked against private/link-local/metadata ranges (169.254.169.254, fd00::/8, localhost, 10/8, 172.16/12, 192.168/16) **after** DNS resolution and on every redirect; redirects limited or disabled.
- [P2] Webhook/callback URLs, image/link preview fetchers, PDF/HTML renderers, import-from-URL features, SSO metadata URLs.
- [P2] Outbound calls have timeouts and size limits.

## 5. Browser-facing: XSS, CSRF, clickjacking, CORS, headers
- [P1] No untrusted data through an HTML escape hatch (`innerHTML`, `dangerouslySetInnerHTML`, `v-html`, `|safe`, `document.write`), into `href`/`src` without scheme check (`javascript:`), or into inline script/JSON-in-HTML without encoding.
- [P1] State-changing requests authenticated by cookies have CSRF protection (token, or SameSite plus origin check); no state change on GET.
- [P1] CORS: no reflected `Origin` with `Access-Control-Allow-Credentials: true`; no `*` on authenticated APIs; origin allow-list is exact.
- [P2] Content-Security-Policy present and without `unsafe-inline`/`unsafe-eval` for scripts where feasible; `frame-ancestors` (or `X-Frame-Options`) set; `X-Content-Type-Options: nosniff`; `Referrer-Policy`; HSTS on production hosts.
- [P2] Open redirects: redirect targets from input are allow-listed or relative-only.
- [P2] File uploads: type checked by content, size capped, stored outside the web root or served with `Content-Disposition: attachment` from a separate origin; filenames not trusted; SVG/HTML uploads not served inline.
- [P2] `postMessage` handlers verify origin; third-party scripts use SRI or are self-hosted.

## 6. Cryptography (A04)
- [P1] No home-made crypto; no MD5/SHA-1 for security; no ECB; no static or reused IV/nonce; authenticated encryption (AES-GCM, ChaCha20-Poly1305).
- [P1] Secrets, tokens, IDs that must be unguessable come from a CSPRNG (`crypto.randomBytes`, `secrets`, `SecureRandom`), not `Math.random`/`rand`.
- [P1] TLS verification never disabled (`verify=False`, `rejectUnauthorized: false`, `InsecureSkipVerify`).
- [P2] Secret comparison is constant-time (HMAC/webhook signatures, tokens).
- [P2] Keys are not hard-coded, are rotatable, and are scoped per environment.
- [P2] Webhook signatures verified against the raw body, with timestamp tolerance (replay).

## 7. Secrets and sensitive data (A02/A04)
- [P1] No credentials, private keys, tokens, connection strings in code, tests, fixtures, comments, example configs, notebooks, or committed `.env` files. A leaked secret must be **rotated**, not just deleted — say so.
- [P1] Secrets not sent to the client bundle (`NEXT_PUBLIC_*`, `VITE_*`, `REACT_APP_*`, mobile app binaries) unless designed to be public and restricted server-side.
- [P2] Secrets and personal data not logged, not in exception messages, not in URLs, not in analytics events.
- [P2] API responses return only the fields the caller needs (no whole ORM objects; no password hashes, tokens, internal IDs, other users' emails).
- [P2] Sensitive data encrypted at rest where the platform expects it; backups and exports included.

## 8. Errors, logging, exceptional conditions (A09/A10)
- [P2] Errors returned to clients do not include stack traces, SQL, file paths, secrets, or internal hostnames; debug mode off in production config.
- [P2] Fail closed: an exception in an auth/permission/validation path denies; `catch` blocks do not turn failures into success.
- [P2] Security-relevant events are logged with who/what/when (login success/failure, permission denied, password/email change, admin actions, payment events) — without the secrets themselves.
- [P2] Resource handling under failure: partial writes rolled back; locks released; limits on body size, upload size, recursion, pagination.

## 9. Business logic and data integrity (A06/A08)
- [P1] Money/credits/inventory operations are atomic and idempotent; race conditions (double-spend, double-redeem, TOCTOU) considered; server recomputes prices and totals.
- [P2] Negative, zero, huge, and fractional quantities; coupon/referral reuse; limits enforced server-side.
- [P2] Integrity of things loaded at runtime: plugins, updates, remote config, CDN scripts are verified (signature/hash) and from pinned sources.

## 10. Configuration (A02)
- [P2] New config defaults are the safe ones; dangerous options need explicit opt-in.
- [P2] Debug/admin/metrics/health endpoints are not exposed unauthenticated with sensitive detail.
- [P2] Default credentials, sample accounts, and seed data cannot reach production.
- [P2] Database/user permissions used by the app are no broader than it needs.
