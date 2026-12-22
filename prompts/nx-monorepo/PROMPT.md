---
name: nx-monorepo
description:
  "Scaffold the Nx + pnpm workspace that holds a .NET or Fastify API, a TanStack Start SSR frontend and an nginx proxy — task
  wiring and caching, commit hygiene, a docker-compose local-dev stack with Postgres/Redis/Keycloak, cross-language
  test and coverage runs, and Nx Release that versions .csproj alongside package.json. Ships the config as real files
  in skeleton/ rather than describing them, so they arrive identical. Folder-based agents only."
type: prompt
tags: [monorepo, nx, pnpm, workspace, docker-compose, release, tooling, dotnet, fastify, tanstack]
agents: [claude, codex, copilot]
version: 0.4.0
appPattern: nx-monorepo
author: Aliendreamer
---

# Nx monorepo — workspace skeleton

The workspace that a backend (`dotnet-webapi` or `fastify-webapi`) and `fe-ssr-tanstack` drop into.
Those prompts build the apps; this one builds everything around them.

## How Claude must work on this

- **The skeleton is shipped, not written.** `skeleton/` next to this file holds the config every
  workspace shares, and `backends/dotnet/` and `backends/fastify/` hold what depends on the backend's
  language. Copy them; do not retype them. Prose here explains *why* each piece exists and what to
  change — the file is the content.
- **Copy one backend folder only**, the one chosen in STEP 0. Its paths mirror the workspace, and it
  only adds files, so it never overwrites a shared one:

  ```bash
  cp -R <this-prompt>/skeleton/. .
  cp -R <this-prompt>/backends/<dotnet|fastify>/. .
  ```

- **Substitute placeholders, then verify none remain.** Every `<app-name>`, `<AppName>`,
  `<namespace>`, `<environment>`, `<keycloak-host>` and `<Realm>` is a value you collect in STEP 0.
  `<Version>`, `<PropertyGroup>`, `<Function>` and `<Exclude>` are **not** placeholders — they are
  MSBuild/XML tags. Leave them alone. The registry and image namespace are **not** placeholders
  either: `build.sh` reads them from the environment at push time.
- **Do not invent a deploy mechanism or a CI pipeline.** Neither ships, deliberately. See below.
- Work in the build order at the end. The stack is testable long before the apps exist.

## STEP 0 — ask, then stop and wait

Collect these before writing anything, and stop for the answers:

1. **App name** — PascalCase and kebab-case (`<AppName>` / `<app-name>`). Used in service names,
   image names, hostnames (`app.<app-name>.localhost`) and the Keycloak client.
2. **Which backend** — `dotnet` (built with `dotnet-webapi`), `fastify` (built with `fastify-webapi`), or
   none. Both expose the same API, so nothing else here depends on the answer.
3. **Which other apps** — frontend, proxy, or a subset. The proxy only earns its place if the
   frontend is an SSR BFF.
4. **Container registry** — the registry host and image path prefix, or "none yet". They are not
   written into any file: `build.sh` reads `ACR_REGISTRY` and `IMAGE_NAMESPACE` from the environment,
   so you only document where contributors get them.
5. **Deploy target** — what reads the image tag (GitOps repo, Helm, `kubectl`, a platform API).
   You will *document* this, not implement it.
6. **Keycloak realm name** — `<Realm>`, for the local stack and the backend's authority URL.
7. **Backing services** — what the system actually depends on. The skeleton's local stack ships
   Postgres, Redis and Keycloak; a more complex system will need more (a message broker, object
   storage, a search index, a mail catcher, a second database…) and a simpler one less. Get the full
   list now, because every service lands in `docker-compose.yml`, its coverage twin, the backend's
   connection settings and the `depends_on` graph. Drop what is not used — an unused Redis is a
   container someone has to explain later.
8. **Kubernetes namespace(s) and Keycloak service** — `<namespace>`, `<environment>` and
   `<keycloak-host>` (Keycloak's fully-qualified service and port), if the proxy is included; the
   proxy config uses fully-qualified cross-namespace service names.

**No backend?** Skip the backend folder, then remove what refers to one: the `backend` service and the
`depends_on: backend` lines in both compose files, the `backend` release group in `nx.json`, the
`push:backend` and `deploy:backend` scripts, and the backend steps in `test-all.sh`, `coverage-report.sh`
and `e2e-coverage.sh`. `e2e.sh` and `e2e-coverage.sh` also wait for a login redirect, which only a backend
causes: make both accept a `200` as ready. Traefik's backend routes then answer 502, which is harmless.

## Outcome (what exists when done)

- An Nx + pnpm workspace with cached `build`/`test`/`lint`/`typecheck`, where a change in one app does not
  bust the other's cache.
- Conventional commits enforced at commit time, and formatting applied to staged files.
- `tools/localdev/stack.sh up` brings the whole system up: Postgres, Redis, RedisInsight, Keycloak
  (pre-seeded realm), and the apps, behind one Traefik that routes exactly like the production nginx.
- The browser needs one origin: `app.<app-name>.localhost` serves the frontend, `/api/` and Keycloak's
  OIDC paths, locally and in production.
- One command runs every test across both languages; another produces a combined coverage report.
- `nx release` versions each app from its own manifest (`package.json`, or MSBuild `<Version>` for .NET),
  independently, from conventional commits.
- `nx push <app>` builds and pushes an immutable, commit-traceable image tag.

## The skeleton, area by area

### Task wiring — `nx.json`, `pnpm-workspace.yaml`, `package.json`

`targetDefaults` caches `build`, `test`, `lint`, `typecheck`, `check` and `knip`, with `build` depending on `^build`.

**.NET only:** `apps/backend/project.json` arrives with a `dotnet` named input. Give it to every target you add there
(`"inputs": ["dotnet"]`): the default input is "everything in the project", which includes `bin/` and `obj/`, so without
it each build invalidates its own cache. It lists `.cs`, `.csproj`, `.slnx`, `Directory.Build.props` and the
runsettings. **Fastify** needs no more targets there: Nx picks up its `package.json` scripts.

Both backends arrive with `push` and `deploy` targets like the proxy's. Give the frontend's `project.json` the same.

Root `package.json` pins `packageManager` with a hash — keep that pinned and bump it deliberately;
an unpinned package manager is how a workspace drifts between machines. The `push:*` / `deploy:*`
scripts are thin wrappers over the Nx targets so contributors need no global Nx.

### Commit hygiene — `.husky/`, `commitlint.config.js`, `.lintstagedrc.json`

`commit-msg` runs commitlint (conventional commits — **Nx Release reads these to decide version
bumps**, so this is load-bearing, not decoration). `pre-commit` runs `lint-staged --no-stash`.

**`--no-stash` is deliberate.** The default stashes unstaged changes and restores them after; when
a hook fails mid-run that restore can lose work. Keep the flag.

`lint-staged` formats `json`/`md`/`yml`/`yaml` only — code formatting belongs to each app's own
lint target, where it can be language-aware.

### Local development — `tools/localdev/`

The backend service in both compose files takes its build, environment and volumes from the backend
folder's `backend.yml` and `backend.coverage.yml`, through `extends`. This is checked with
`docker compose`; `podman compose` is untested.

`docker-compose.yml` brings up Postgres (built, not pulled — it needs `pg_cron` and `pg_partman`),
Redis + RedisInsight, Keycloak with the realm from `keycloak/realm.json` and an init container that
grants the API's service account its roles, and the apps with their sources bind-mounted. That is a
starting set, not the set: add the services from STEP 0 item 7 with the same shape (healthcheck,
named volume, `depends_on` with `condition: service_healthy`) and mirror each in
`docker-compose.coverage.yml`; remove the ones the system does not use.

**Routing lives in one file, `traefik/dynamic.yml`**, read through Traefik's file provider. There
are no container labels and no docker socket: the docker provider breaks whenever the daemon's
minimum API version moves, and a mounted socket hands a dev container the host's Docker. A new
service gets its router and service entry there. The file mirrors the production nginx:

| Host and path | Goes to |
| --- | --- |
| `app.<app-name>.localhost` | frontend |
| `app.<app-name>.localhost/api/` | backend |
| `app.<app-name>.localhost/auth/realms/`, `/auth/resources/` | Keycloak (OIDC) |
| `keycloak.<app-name>.localhost` | Keycloak (admin console at `/auth/admin`) |
| `api.<app-name>.localhost` | backend — local Scalar/curl only, never in production |

Every published port is bound to `127.0.0.1`: the dashboard has no auth, Keycloak's admin is
`admin/admin`, and the database credentials are the well-known dev pair.

**Keycloak runs under `/auth` (`KC_HTTP_RELATIVE_PATH`) and takes its hostname from the forwarded
host**, so the issuer is `http://app.<app-name>.localhost/auth/realms/<Realm>` — on the app origin,
exactly as in production. The proxy's network aliases resolve the app host to Traefik inside the
compose network, so the backend fetches the same issuer the browser sees with no `extra_hosts`.

Keycloak keeps its data in the `kcdata` volume, so users and console changes survive restarts. The
realm file is therefore imported **only into an empty Keycloak**: after editing it, run
`stack.sh down -v` (which also resets Postgres). The test user's id is pinned in the realm file
(`00000000-0000-4000-8000-000000000001`), so its `sub` stays the same across re-imports and any
local data keyed on it survives.

`stack.sh` wraps it and is container-runtime agnostic — `docker compose`, `podman compose` or
`docker-compose`, whichever exists:

```bash
tools/localdev/stack.sh up            # build + start detached
tools/localdev/stack.sh down -v       # also drop volumes (fresh DB + Keycloak)
tools/localdev/stack.sh logs [svc]
```

**The Keycloak issuer URL must resolve identically inside containers and in the browser.** Serving
it on the app host and aliasing that host to Traefik is what guarantees it. Get this wrong and
tokens validate in one place and not the other — the failure looks like a broken login, not a DNS
problem.

### Test and coverage — `tools/`

| Script | Does |
| --- | --- |
| `test-all.sh` | every test across both apps, one command |
| `e2e.sh` | brings the stack up, installs browsers, runs Playwright, tears down |
| `coverage-report.sh` | combined coverage for both languages |
| `e2e-coverage.sh` | builds an instrumented stack and reports coverage from E2E traffic |

The backend folder brings the backend half of the instrumented run: a coverage image and
`flush-backend-coverage.sh`, which must leave `coverage-e2e/backend/backend.cobertura.xml`. (.NET adds
`coverage.runsettings`.) `flush-coverage.cjs` supports the frontend half — it flushes
the frontend's coverage buffer so E2E coverage is not lost on container stop.

### Release — `nx.json` `release` block

Projects version **independently** (`projectsRelationship: "independent"`), each from its own
conventional commits, each with its own changelog, tagged `{projectName}@{version}`. There is no
workspace-level changelog.

Nx versions JS projects from `package.json`, which covers the frontend and a Fastify backend.

**.NET only: `tools/nx-release/dotnet-version-actions.cjs` is the least guessable file here.** A .NET
backend has no `package.json` — its version lives in the MSBuild `<Version>` property of
`apps/backend/Directory.Build.props`. This shim teaches Nx Release to read and write that property. It is
wired through `release.version.versionActions` in `apps/backend/project.json`. Don't add
`currentVersionResolver: "disk"` there: Nx rejects it together with conventional commits. Copy the shim
as-is; it contains no project-specific values.

### Proxy — `apps/proxy/`

One nginx container as the single public entrypoint: `/api/` to the backend (auth included — the
SSR server does not proxy it), Keycloak's `/auth/realms/` and `/auth/resources/` to Keycloak,
everything else to the SSR frontend, `/hc` served locally as a 200 for readiness probes. This is what
makes the SSR-BFF architecture coherent — the browser knows one host, and only that host is exposed.

`nginx.conf` ships only the generic routes — `/hc`, `/api/` to the backend, the two Keycloak paths,
`/` to the frontend. The Keycloak admin console (`/auth/admin/`) is deliberately not routed.
Every app has its own routing; per-endpoint overrides go above `/api/`, and a commented recipe in
the file shows the shape. Three things worth reading before editing:

- **Fully-qualified cross-namespace service names.** The proxy may not live in the app's namespace.
- **`proxy_buffering off` on large responses.** Anything over the 256k of `proxy_buffers` spools to
  disk on every request otherwise.
- **`proxy_request_buffering off` on large uploads**, with raised timeouts, so bodies stream
  through instead of spooling. Keep `client_max_body_size` equal to the backend's own limit so the
  edge never refuses first.

The image is plain official `nginx`; `nginx.conf` makes it listen on :8080. Swap the base only if your
platform mandates a non-root image (e.g. `nginxinc/nginx-unprivileged`), and keep the port.

### Deploy — `tools/deploy/build.sh` only

`tools/deploy/backend-context` names the backend image's build context: `apps/backend` for .NET, the
repo root for Fastify, which needs the workspace lockfile.

`build.sh` builds an image and pushes it, tagged `YYYYMMDD.<short-git-sha>`. That tag is the
deployable version and the rollback unit: immutable, and traceable to a commit. Registry settings
come from `ACR_REGISTRY` / `ACR_USER` / `ACR_PASS` / `IMAGE_NAMESPACE` in the environment — no file
fallback, so nothing reaches outside the repo. `local` and `validate` need none of them.

`validate` (proxy only) runs `nginx -t` in the built image. nginx resolves `proxy_pass` hosts at load
time and the in-cluster names do not resolve outside the cluster, so the script maps each upstream to
a dummy address with `--add-host`: it checks the config, not reachability. The proxy's `build`
target **is** `validate`, so the PR gate checks the config without credentials.

**No deploy script ships.** Each app's Nx `deploy` target fails with "deploy not configured" until
you replace it. The contract is one sentence:

> `push` prints a tag on stdout; `deploy` puts that tag where your target reads the image version,
> then triggers or awaits the rollout.

A GitOps flow pipes one into the other. A Helm flow passes it as a value. Both are yours to write —
the mechanism is environment-specific, and a generic one fails on first run for nearly everyone.

### CI — targets, not a pipeline

**No pipeline file ships**, for the same reason. Wire your CI to these targets:

```bash
pnpm install --frozen-lockfile
nx affected -t lint check typecheck test knip build   # PR gate
nx run-many -t push                 # on merge to the release branch
```

`check` (Prettier), `typecheck` and `knip` are `package.json` scripts of the frontend and of a Fastify
backend, which Nx picks up as targets. For a .NET backend, the `lint` target is
`dotnet format --verify-no-changes`, and its build fails on warnings.

The local quality gate is the same list without `build`. With the `setup-flow` skill, put this one line
in `gates.txt`, and a Stop hook runs it whenever the agent tries to finish:

```text
pnpm nx affected -t lint check typecheck test knip
```

Work on a branch: `affected` compares with the base branch, so commits made straight to it look
unaffected.

Use `nx affected` on pull requests and `run-many` on the release branch. Nx's cache is what makes
the PR gate fast; make sure CI restores it.

## Environment-specific — the adopter must replace these

| Item | Where |
| --- | --- |
| Container registry + image namespace | `ACR_REGISTRY` / `IMAGE_NAMESPACE` in the environment |
| Kubernetes namespaces + Keycloak service | `apps/proxy/files/nginx.conf` |
| Keycloak realm, client and test user | `tools/localdev/keycloak/realm.json` |
| Keycloak issuer URL | `tools/localdev/docker-compose.yml` (+ coverage twin) |
| Local routes | `tools/localdev/traefik/dynamic.yml` |
| Deploy target | each app's `deploy` target |

## CRITICAL gotchas (each cost real debugging — bake them in)

- **`lint-staged --no-stash`.** The default can lose unstaged work when a hook fails mid-run.
- **.NET: the `dotnet` named input.** Omit it from a backend target and `bin/`, `obj/` and test output
  count as inputs; CI gets slower and nobody notices why.
- **Fastify: the package must be named `<app-name>-backend`.** The backend Docker files install it with
  `pnpm --filter`, which quietly installs nothing for a name that does not exist.
- **Conventional commits are load-bearing.** Nx Release derives bumps from them. A repo that lets
  `wip:` through gets no release.
- **Keycloak issuer must resolve the same inside and outside containers.** Otherwise login fails in
  a way that looks like an app bug. Keep it on the app host under `/auth`; do not reintroduce a
  separate Keycloak host for OIDC.
- **The realm file is imported only into an empty Keycloak.** `kcdata` persists it, so edits to
  `realm.json` do nothing until `stack.sh down -v`.
- **A Keycloak volume on `data/h2` breaks Keycloak.** That path does not exist in the image, so the
  volume is created root-owned and Keycloak (uid 1000) cannot write it. Mount `data/`.
- **`nx run-many -t build` does not publish.** For the proxy, `build` is `validate` (`nginx -t`);
  for the other two, `build` is the compile. Publish with `-t push`.
- **A dirty worktree produces a lying tag.** `YYYYMMDD.<sha>` describes the commit, not your
  uncommitted changes.

## Verify before claiming done

1. `pnpm install` succeeds and `packageManager` is pinned.
2. `git commit -m "bad message"` is **rejected** by commitlint; a conventional message passes.
3. `tools/localdev/stack.sh up` reaches a healthy state for every service; `down -v` cleans up.
   `curl -s http://app.<app-name>.localhost/auth/realms/<Realm>/.well-known/openid-configuration`
   reports the issuer on the app host, and `/auth/admin/` on the app host does **not** reach
   Keycloak.
4. `nx run-many -t lint check typecheck test knip build` passes, and a second run is served from cache.
5. Touch a file in one app — the other app's cached targets stay cached.
6. `nx release --dry-run` proposes a version for the backend, written to its own manifest.
7. `tools/deploy/build.sh <app> local` builds without credentials; `nx validate proxy` passes
   `nginx -t` outside the cluster.
8. `grep -rnE '<(app-name|AppName|namespace|environment|keycloak-host|Realm)>' .` returns nothing.

## Suggested build order

1. Copy `skeleton/` and the chosen `backends/` folder, substitute placeholders, `pnpm install`.
2. Husky + commitlint — prove a bad commit message is rejected before anything else lands.
3. Nx wiring: `targetDefaults`, `namedInputs`, per-app `project.json`.
4. Local stack: Postgres, Redis, Keycloak first; add apps as they exist.
5. Build the apps — `dotnet-webapi` or `fastify-webapi`, then `fe-ssr-tanstack`.
6. Test and coverage scripts, once there are tests to run.
7. Proxy, once both apps serve.
8. Release config, then `build.sh` and the registry.
9. Write your `deploy` target and wire CI to the targets above.
