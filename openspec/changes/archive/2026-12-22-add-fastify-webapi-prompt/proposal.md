# Proposal

## Why

`dotnet-webapi` is our only backend prompt, so a team that works in TypeScript has no backend that fits our frontend,
proxy and Keycloak setup. The `nx-monorepo` skeleton also assumes .NET in its Docker files, caching, coverage and
release wiring.

## What Changes

- **New prompt `fastify-webapi`.** The same web API as `dotnet-webapi`, built with Fastify and TypeScript that Node runs
  directly. Same routes, server-side sessions with real revocation, Keycloak login, Postgres and coverage gate. Login
  follows the `oauth` skill (`@fastify/oauth2` and `@fastify/session`). Data access is plain SQL through
  `@fastify/postgres`.
- **Agent skills for it.** A pinned install of `fastify-best-practices`, `oauth`, `node`, `nodejs-core` and
  `typescript-magician` from `mcollina/skills`. The prompt builds what they teach and names its few exceptions.
- **`nx-monorepo` asks which backend to use**, dotnet or fastify, and delivers only that backend's files. The .NET files
  move out of the shared skeleton. **BREAKING** for anyone who copies `skeleton/` by hand: a backend overlay is now a
  second copy step.
- **`fe-ssr-tanstack`** refers to either backend. Its behaviour does not change.
- README and both CLI READMEs list the new prompt.

## Capabilities

### New Capabilities

- `backend-prompts`: the API behaviour every backend prompt must produce, so that backends are interchangeable, plus what
  is specific to the Fastify one.
- `nx-workspace`: how the monorepo prompt offers a choice of backend and what each choice delivers.

### Modified Capabilities

- `stack-tooling`: adds the Fastify skills and their precedence rule, and includes `fastify-webapi` among the prompts
  that list exact gate commands.

## Impact

- New `prompts/fastify-webapi/PROMPT.md`.
- `prompts/nx-monorepo/`: `PROMPT.md`, `skeleton/`, and new `backends/dotnet/` and `backends/fastify/`.
- `prompts/fe-ssr-tanstack/PROMPT.md`, `prompts/dotnet-webapi/PROMPT.md` (a pointer to its counterpart).
- `skills/workflow/setup-flow/SKILL.md` (one line, naming the prompts that supply a gate list).
- `README.md`, `apps/cli-npx/README.md`, `apps/cli-dotnet/AiSkills.Cli/README.md`, `catalog.json`.
- No CLI code changes: a prompt's extra folders are already installed with it.
