# Security statement and wording rules

A review reduces risk. It cannot prove code secure: static reading misses runtime and configuration; model reviewers miss things and vary between runs; scanners know only known patterns and known advisories; a vulnerability nobody has published yet is invisible to all of them. The user may not be a security specialist and will act on your wording, so the wording must be exact.

## Never write (in records, reports, PR comments, or chat)
- "secure", "safe", "safe to ship/deploy", "rock solid", "hardened", "bulletproof", "fully protected", "no vulnerabilities", "no security issues", "nothing to worry about", "passes security review" (unqualified), "production-ready" as a security claim, "cannot be exploited", "immune".
- A percentage or score for how secure something is.
- "X is protected by Y" when you did not see Y applied in code. Say "not visible in code — confirm".
- "Scanner found nothing, so …" as a conclusion. It is one line of evidence.
- A `pass` on a security criterion without evidence you ran or read (cite it).

## Always write
Every record, audit, and reviewer-posture report ends with this block, filled in honestly. Keep it short; do not pad.

```
## Security statement
Scope reviewed: <target, files/lines, tier>
Checks performed: threat model (<size 1|2|3>); reviewers <S, H, + specialists>; scanners run: <tool version, …>
Not performed / not visible: <scanners missing; history not scanned; code not executed (untrusted); runtime config, cloud/IAM, WAF/CDN rules, secrets management, third-party services not visible in this target; …>
Result: <n> confirmed security findings (<n> P1, <n> P2, <n> P3) — <n fixed, n open>; <n> unconfirmed (listed above for a human); <n> scanner findings triaged as false positive.
Residual risk: <2–4 plain sentences: the most important things that could still be wrong, starting with open P1/unconfirmed items, then what was not looked at.>
Next steps that no code review can do for you: <only the relevant ones from the list below>
```

Phrase a clean result as: "No security findings at or above the confidence threshold in the reviewed scope, using the checks listed. This is not a guarantee: see residual risk."

## "Next steps that no code review can do" (pick the relevant ones)
- Rotate any credential that was ever committed or logged.
- Turn on: secret scanning + push protection, dependency alerts + automated updates with a release-age cooldown, branch protection with required checks, 2FA for all maintainers.
- Put rate limiting and bot rules at the edge (CDN/WAF) in addition to the app, and set spend alerts and hard budget caps on every paid upstream.
- Confirm backups restore, logs are kept off-host, and someone gets alerted on auth-failure and spend spikes.
- Write down who does what in the first hour of a suspected breach.
- For anything handling money, health, or large amounts of personal data: get an independent penetration test before launch and after major changes. This skill is not a substitute.
- Re-run `review audit --security-only` periodically and after dependency or infrastructure changes; new advisories appear against unchanged code.

## Severity honesty
- Do not inflate: a missing header is not P1.
- Do not deflate to get to `status: ready`: an open security P1 blocks; only a human can accept it, and the record names them.
- "Unconfirmed" is a real category. Say what would confirm it (a test, a config check, a question to the owner).
