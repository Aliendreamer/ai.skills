---
name: web-security-audit
description:
  "Use when reviewing a change, PR, or repo for application security regressions before committing or merging —
  especially after touching auth, cookies, CORS, OIDC, endpoints, secrets/.env, dependencies, or reverse-proxy/compose.
  Built for BFF cookie-session apps (.NET + TanStack + Keycloak behind a proxy) but the checks generalize. For the
  Claude Code agent config itself (settings.json permissions/sandbox/hooks), use llm-setup-audit instead. Leads into
  owasp-test for a full test (OWASP web/API/AI-chat lists) against a running app."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [security, audit, web, dotnet]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
---

# Security Audit (application / repo)

## Overview

A fixed set of checks for known security-regression classes in the **application and its deployment**. Run each from the
repo root, report **PASS** or **FLAG** per check, and investigate every FLAG. The goal is to catch mistakes that are
easy to reintroduce in a single edit (a wildcard CORS, a token in `localStorage`, a committed `.env`, an unsanitized
redirect).

This skill audits the **code and infra you ship**. To audit the **agent's own setup** (`.claude/settings.json` — Bash
permissions, sandbox, hooks), use **llm-setup-audit**. If the app calls a language model or offers it tools, also run
**llm-security-audit**, which checks that code, not a prompt, enforces its limits.

## When to use

- Before committing/merging changes to auth, cookies, CORS, OIDC, endpoints, secrets, or compose.
- As a periodic whole-repo sweep.
- When an automated commit-review flags something and you want the full application picture.

## Checks

Run from repo root. Each line is the command, then what PASS vs FLAG looks like.

**First find the paths.** The commands below name paths from one repo layout (`apps/core-api`, `apps/web/src`). Before
running a check, confirm its path exists; if it doesn't, find the equivalent in this repo (the API project, the SPA
source, the compose file) and use that. A `grep` over a path that isn't there returns no matches, which is **not a
PASS** — report the check as **not run** until you have pointed it at the real location.

### 1. CORS is never `*` with credentials

```bash
# source only (avoid bin/obj artifacts), CORS-specific patterns:
grep -rn --include='*.cs' -E 'AllowAnyOrigin\(|SetIsOriginAllowed|WithOrigins\("\*"\)' apps/core-api   # PASS: no matches
grep -rn --include='*.cs' 'AllowCredentials' apps/core-api    # must pair with WithOrigins(<explicit>)
```

FLAG: `AllowAnyOrigin()`, `SetIsOriginAllowed(_ => true)`, or `WithOrigins("*")` — especially together with
`AllowCredentials()` (browser rejects it, and it's an exfiltration footgun).

### 2. Session cookies are hardened

```bash
grep -rnE 'HttpOnly|SameSite|Secure|Domain' apps/core-api/Auth/AuthCookies.cs
```

PASS: `HttpOnly = true`, `SameSite` set (`Lax`/`Strict`), `Secure` outside Development, `Domain` scoped. FLAG: any auth
cookie missing `HttpOnly`, or `Secure=false` in production.

### 3. Tokens stay server-side (BFF invariant)

```bash
grep -rnE 'localStorage|sessionStorage|Authorization|access_token|Bearer' apps/web/src   # PASS: none
grep -rn 'TokenHash|HashToken' apps/core-api/Auth                                         # cookie stores a HASH, not the raw/JWT
```

FLAG: any access/refresh token in the browser (localStorage, JS-readable cookie, `Authorization` header from the SPA),
or a raw token persisted instead of its hash.

### 4. OIDC has PKCE + state + sanitized returnTo

```bash
grep -rnE 'code_challenge|S256|SanitizeReturnTo|Nonce' apps/core-api/Auth
```

PASS: PKCE `S256`, the callback verifies the `state` nonce against the PKCE cookie, and `returnTo` is reduced to a
single-slash relative path. FLAG: missing state/nonce check (CSRF) or an unsanitized redirect target (open redirect).

### 5. Endpoints are behind auth

```bash
grep -rn --include='*.cs' 'AllowAnonymous' apps/core-api plugins libs                     # only auth endpoints + health
```

FLAG: data/plugin endpoints marked `AllowAnonymous`, or a default-allow auth policy.

### 6. No secrets committed

```bash
git ls-files | grep -E '(^|/)\.env$'        # PASS: empty (real .env is gitignored)
git check-ignore .env                        # PASS: prints .env
git grep -nIE '(password|secret|api[_-]?key|token)[[:space:]]*[:=]'   # review each hit
```

FLAG: a tracked `.env`, or a real credential in source. Dev/harness placeholders (`Test123!`, `dev-secret`, default
Postgres password) in clearly-local harness files are acceptable — confirm they're not reused as production values.

### 7. Build & supply-chain hardening

```bash
grep -n 'TreatWarningsAsErrors' Directory.Build.props     # PASS: true (CA security analyzers fail the build)
ls pnpm-lock.yaml                                         # PASS: lockfile present + committed
```

### 8. Reverse proxy / exposure

```bash
grep -nE '^\s+ports:' docker-compose.yml     # PASS: only the reverse proxy maps a host port
grep -rn 'RequireHttpsMetadata' apps/core-api # derived from the Authority scheme, not blindly true/false
```

FLAG: an internal service (db, keycloak, api) publishing a host port directly; or `RequireHttpsMetadata=false` for an
`https` authority.

## Report format

List each check `1–8` as **PASS** / **FLAG** / **not run**, with the offending file:line for any FLAG and a one-line
fix. Don't claim PASS for a check you didn't run, or whose path you could not find in this repo.

## Then: the full test against a running app

These checks read the code. They send no requests, so they can't show whether one user can read another user's data,
whether an input is injectable, or whether an AI chat can be talked out of its rules. After reporting the checks above,
offer the full test:

> These static checks are done. I can also run the full OWASP test against a running copy of the app — your choice of
> the web list, the API list, the AI-chat list, or none.

- If the user chooses **none**, stop here with the report above.
- If the user chooses one or more lists, continue with the **owasp-test** skill for exactly those lists. Hand it the
  findings above as code-reading evidence so it doesn't repeat them, and do not look the lists up twice — owasp-test
  does that. owasp-test asks the same which-lists question, so you have already asked it: pass the answer on.
- If **owasp-test** is not installed, install it from the store, then continue:

  ```bash
  npx -y @aliendreamer/ai-skills@1.0.0 add owasp-test --agent <agent> --project --yes
  ```

owasp-test sends real attacks, so it first has you confirm the target and the map, and it needs two test users and a
running (ideally throwaway) copy of the app. See its own `SKILL.md`.

## Common mistakes

| Mistake                                             | Why it's wrong                                                          |
| --------------------------------------------------- | ----------------------------------------------------------------------- |
| "It's internal-only, so SSRF/CORS don't matter"     | Internal services are common SSRF/IDOR targets; audit them too          |
| Storing the access token to "make the SPA simpler"  | Breaks the BFF invariant — tokens must never reach JS                   |
| Treating dev placeholder secrets as fine everywhere | Fine in local harness files; never reuse them as real prod values       |
| Publishing a db/keycloak port "just for debugging"  | Widens the attack surface; route through the proxy or use `docker exec` |
