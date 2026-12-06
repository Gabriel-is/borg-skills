# Evidence

Every acceptance criterion gets a verdict and the evidence that justifies it. The reviewer of the PR should be able to check the evidence faster than re-deriving the answer from the diff.

## Verdicts

- `pass` — evidence shows the behavior. Cite it.
- `fail` — evidence shows the opposite, or the check errors.
- `unverified` — couldn't be exercised here; say why and what would verify it (e.g. "needs staging credentials", "needs a device"). Never round `unverified` up to `pass`.

## Evidence types (prefer the first that fits)

| Type | Use for | Record |
|---|---|---|
| Test | logic, units, contracts | test name(s), command, exit code, last ~10 lines of output. A new test is better than a manual check: it keeps proving the criterion after merge. |
| Command | CLI behavior, scripts, migrations | exact command, exit code, relevant output lines |
| HTTP | endpoints, error shapes, auth | start the app locally; request (method, path, key headers, body) and response (status, body excerpt) |
| UI | visual state, flows | screenshot via Playwright or the agent's browser tool; save to `.review/evidence/<record-id>/` and note the path |
| Structural | "every X has Y" rules | ast-grep or grep command and its match count |
| Trace/log | async, background jobs, side effects | the log/trace lines showing the effect, with timestamps |
| Security | "this input cannot reach this sink", "this route requires auth" | the request that was rejected (status + body excerpt), the test that asserts the denial, or the code path cited line by line. Absence of a scanner finding is not evidence of absence. |

## Rules

- Run it, don't predict it. "This should return 401" is not evidence.
- Collect runtime evidence only for trusted targets. For untrusted targets use structural evidence (reading, grep/ast-grep counts) and mark behavioural criteria `unverified`.
- A server started for evidence binds to localhost only.
- Evidence must exercise the **changed** code. A test that passes on the base branch too proves nothing about this change — when practical, show it fails on base or is new.
- Keep excerpts short in the record (≤15 lines each). Binary evidence (screenshots, HAR files) goes in `.review/evidence/`, which is gitignored by default; commit it only if the team wants an audit trail.
- Never put secrets, tokens, real customer data, or personal data in evidence. Redact before writing.
- A local server started for evidence gets stopped afterwards.
