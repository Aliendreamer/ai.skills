# Tasks

## 1. Split the monorepo skeleton

- [x] 1.1 Save today's skeleton with placeholders filled, plus `docker compose config` for both stacks, as the baseline
- [x] 1.2 Move the .NET files and settings to `backends/dotnet/` as in design decision 5. Verify: skeleton plus overlay
  gives the same resolved compose configuration as the baseline, and `nx release --dry-run` still finds the backend
  version in `Directory.Build.props`
- [x] 1.3 Verify: no `dotnet`, `csproj` or `ASPNETCORE` reference is left in `skeleton/`, and the stack without a backend
  is valid

## 2. Fastify application

- [x] 2.1 Build the app in a scratch workspace, tests first: config, migrations, repositories, session store, login,
  routes. Verify: fast tests pass without Docker at 90% line coverage or more, and integration tests pass
- [x] 2.2 Verify every `backend-prompts` scenario against the running stack with real Keycloak, including two replicas
  starting together, two requests during one refresh, and a search of the logs for tokens
- [x] 2.3 Verify the production image starts from `.ts` files and stops cleanly

## 3. Fastify overlay

- [x] 3.1 Add `backends/fastify/`: dev and coverage Dockerfiles, `backend.yml`, build context and coverage script.
  Verify: `stack.sh up` is healthy, `build.sh backend local` builds, and `nx release --dry-run` proposes a version from
  `package.json`

## 4. Prompts

- [x] 4.1 Write `prompts/fastify-webapi/PROMPT.md` from the working build: layout, pins, auth flow, skills and exceptions,
  gate commands, checks. Verify: the skill command, copied from the prompt, installs all five
- [x] 4.2 Update `nx-monorepo/PROMPT.md`: the backend question, the copy step, the area descriptions. Verify: both copy
  sequences, run as written, give the workspaces from 1.2 and 3.1
- [x] 4.3 Update `fe-ssr-tanstack`, `dotnet-webapi`, `setup-flow` and the three READMEs. Verify: no text in the frontend
  prompt requires .NET
- [x] 4.4 Have a fresh agent build the backend from the prompt alone. Verify: its app passes the prompt's own checks, and
  every gap it reports is fixed or answered

## 5. Integration

- [x] 5.1 Regenerate the catalog, bump versions, run lint, tests, build, markdownlint and `openspec validate --strict`,
  and review the full diff. Verify: all pass, then commit

## Workflow follow-up

- Move `setup-flow`'s store pin only if a skill it installs has changed.
- Push and release when the owner says so.
