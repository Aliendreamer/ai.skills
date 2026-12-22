# Design

## Context

See `proposal.md` for the motivation. `prompts/dotnet-webapi/PROMPT.md` is the reference for behaviour. The base for the
Fastify style is the owner's SmartHubService. Checked on 2026-12-22:

- SmartHubService runs Fastify 5 straight from TypeScript, with Helmet, rate limiting, `under-pressure`, Scalar and
  Redis. It has no database, no user login and no tests.
- Both apps already meet only at the network: port 8080, `/api/*`, cookies and the Keycloak realm. The frontend and the
  proxy contain nothing specific to .NET except wording.
- In the skeleton, .NET shows up in: `nx.json` (`namedInputs.dotnet`, the backend release group's `versionActions`), two
  backend Dockerfiles, `coverage.runsettings`, the backend service in both compose files, parts of `e2e-coverage.sh`,
  `build.sh`'s build context, `dotnet-version-actions.cjs`, `.editorconfig`, `.prettierignore` and `cspell.json`.
- `npx skills@1.12.1 add "mcollina/skills#<sha>"` with the five `--skill` flags installs all five. Tried in a scratch
  repo.

## Goals / Non-Goals

**Goals:** two interchangeable backends; one shared skeleton; plain, readable Fastify code.

**Non-Goals:**

- Changing how the .NET prompt implements login.
- Sharing a database between the two backends, or migrating one to the other.
- A code skeleton for the Fastify app. Like the other app prompts, it is a build playbook.
- Changing SmartHubService.
- Offering the `mcollina` skills from `setup-flow` for existing Fastify repos.

## Decisions

### 1. Plain SQL with `@fastify/postgres` (owner's choice)

| Option | Trade-off |
| --- | --- |
| **`@fastify/postgres`, chosen** | Fewest dependencies, and what the installed skills teach. Row types and migrations are written by hand |
| Drizzle | Closest to EF Core, with generated migrations. Still 0.45, with 1.0 in release candidate |
| Prisma | Mature. Adds a schema language and a generated client |

SQL lives in repository modules (`users`, `sessions`), one function per query, and nowhere else. Services depend on the
repository's type, so fast tests pass a fake.

### 2. Migrations: numbered `.sql` files, run by `postgrator` under a lock

`postgrator` tracks what was applied but does not stop two replicas from migrating at once. Startup takes a Postgres
advisory lock on one connection, migrates, releases it, and only then listens. This matches the .NET app, which also
migrates on startup.

### 3. Login as the `oauth` skill teaches it (owner's choice)

| Step | How |
| --- | --- |
| Start and callback | `@fastify/oauth2` with issuer discovery, PKCE S256, and `state` bound to the session |
| Session | `@fastify/session`, cookie `<slug>_sid`; `regenerate()` after login, so a planted session ID is useless |
| Tokens | Kept in the server-side session, never sent to the browser |
| Token check | `@fastify/jwt` with keys from `get-jwks`: signature, `iss`, `aud` and `exp` on every request |
| Refresh | `@fastify/oauth2`, always storing a rotated refresh token |

Our own additions, because the frontend and the shared contract need them:

- **Logout is `POST` and ends the Keycloak session too.** The skill's example is a `GET` that only destroys the local
  session. The frontend sends a `POST`, a `GET` can be triggered from another site, and without Keycloak's logout the
  next login passes silently.
- **The session store is a small Postgres store.** The skills show Redis through `connect-redis`, but current
  `@fastify/session` needs an atomic `compareAndSet`, which is one conditional `UPDATE` in SQL. It stores a hash of the
  session ID, and keeps revocation in the same database as in .NET.
- **`returnTo`** is sanitized and kept in the session while the user logs in.
- **The local realm gains an audience mapper**, so tokens carry the API's client ID in `aud`. Without it the skill's
  audience check would reject every token. .NET is unaffected: it checks the audience only when one is configured.
- Refresh is deduplicated per session inside a process. If another replica refreshed first, the session is reloaded and
  its newer token used.

Rejected: `openid-client` with our own session code, which would mirror the .NET implementation but contradict the
skills installed beside it. The .NET prompt keeps its own login. Only the behaviour is shared.

### 4. Stack

| Concern | Choice |
| --- | --- |
| Runtime | Node 24 or later, TypeScript 6.0.3 with `erasableSyntaxOnly` and `verbatimModuleSyntax` |
| Schemas | `typebox` 1.x with `@fastify/type-provider-typebox` |
| Configuration | `env-schema`, read once in `config.ts`; nothing else reads `process.env` |
| Cache | `async-cache-dedupe` for subject to user ID, in memory, Redis later, as FusionCache does in .NET |
| Login | `@fastify/oauth2`, `@fastify/session`, `@fastify/cookie`, `@fastify/jwt`, `get-jwks` |
| Protection | `@fastify/helmet`, `@fastify/cors` with exact origins, `@fastify/rate-limit` on login and callback |
| Health | `@fastify/under-pressure`, with a repeated database check behind `/api/health` |
| Docs | `@fastify/swagger` and Scalar, outside production only |
| Logs | Pino JSON with redaction; `pino-pretty` as a dev dependency only |
| Shutdown | `close-with-grace` |
| Tests | `node:test` with `inject()` and its built-in coverage threshold; `@testcontainers/postgresql` for integration |
| Lint | ESLint with `typescript-eslint`, Prettier, knip |

TypeScript stays on 6.0.3, as in the frontend: `typescript-eslint` does not support 7 yet. The skills' examples import
`@sinclair/typebox`, which the current type provider no longer accepts, so the prompt names the right package. All pins
are the newest versions older than seven days, because the template enforces that cooldown.

Left out from SmartHubService: any-origin CORS with credentials, global singletons, throttling and compression (the
proxy's job), `nodemon` (`node --watch`), and pretty logs in production.

### 5. Shared skeleton plus one overlay per backend

```text
prompts/nx-monorepo/
  skeleton/            shared by every workspace
  backends/dotnet/     copied over it for a .NET backend
  backends/fastify/    copied over it for a Fastify backend
```

Overlay paths mirror the workspace, so the copy step is the same for both. An overlay only adds files. It never replaces
a shared one, so shared files cannot drift apart:

- **Compose:** the backend service in the shared files keeps its name, network and `depends_on`, and takes build,
  environment and volumes from the overlay's `backend.yml` through `extends`.
- **Nx:** the `dotnet` named input and `versionActions` move to `apps/backend/project.json` in the .NET overlay. Fastify
  needs neither: Nx versions it from `package.json`.
- **Image build:** `build.sh` reads the backend's build context from an overlay file. .NET builds from `apps/backend`;
  Fastify builds from the repo root, because it needs the workspace lockfile.
- **E2E coverage:** `e2e-coverage.sh` calls an overlay script to flush and report the backend's coverage.

Rejected: two complete skeletons, because every shared fix would be made twice; and one skeleton with conditional
blocks, because the agent would edit files by hand and leave pieces behind.

### 6. Verified by building it

The prompt is followed in a scratch workspace against real Postgres and Keycloak from the skeleton's own stack. Code in
the prompt is copied from that build. The .NET overlay is checked by comparing the assembled workspace with today's
skeleton: the resolved compose configuration must be identical.

## Risks / Trade-offs

- [The two backends drift apart] → `backend-prompts` is the shared contract, and each prompt ends with the same checks.
- [Splitting the skeleton breaks .NET workspaces] → The comparison in decision 6 runs before anything Fastify is added.
- [Some compose runtime handles `extends` differently] → Checked with `docker compose` here. `podman compose` is not
  available on this machine, so the prompt says it is untested.
- [`nodejs-core` is about working on Node itself and rarely applies] → Included because the owner wants it. It loads
  only when a task matches.
- [Hand-written row types can be wrong] → Integration tests run every query against real Postgres.
