# stack-tooling Specification

## Purpose

Defines which third-party agent plugins, skills and checks the build prompts and `setup-flow` set up for each stack,
and how those installs are pinned and approved.

## Requirements

### Requirement: Third-party tooling is pinned and approved

Every third-party plugin marketplace or skill that a prompt or `setup-flow` installs SHALL be pinned to a full commit
SHA. The user SHALL be shown what will be installed, and any program it starts by itself, and SHALL approve before
anything is installed.

#### Scenario: Install is proposed

- **WHEN** a prompt or `setup-flow` reaches a third-party install
- **THEN** the user sees the exact commands with their pins, and nothing is installed until they agree

#### Scenario: A plugin starts its own program

- **WHEN** a proposed plugin launches a language server or MCP server
- **THEN** the user is told which one, and whether its version is pinned

#### Scenario: User declines

- **WHEN** the user declines an install
- **THEN** the build continues without it and the final report says it was skipped

### Requirement: The .NET prompt sets up the official .NET plugins

`dotnet-webapi` SHALL register the `dotnet/skills` marketplace in the repository's settings and enable the `dotnet`,
`dotnet-aspnetcore`, `dotnet-data` and `dotnet-test` plugins at project scope.

#### Scenario: Built with Claude Code

- **WHEN** the prompt is followed in Claude Code and the user approves
- **THEN** the repository's settings hold the pinned marketplace and the four enabled plugins

#### Scenario: Built with another agent

- **WHEN** the prompt is followed by an agent that does not use Claude Code plugins
- **THEN** the plugin step is skipped and reported, and the rest of the build is unaffected

### Requirement: House conventions win over plugin advice

`dotnet-webapi` SHALL state, in the built repository's agent instruction file, that the template's conventions take
precedence where a plugin skill disagrees, and SHALL name the endpoint style as FastEndpoints.

#### Scenario: Plugin skill suggests another endpoint style

- **WHEN** a plugin skill recommends minimal APIs or controllers for a new endpoint
- **THEN** the repository's instructions direct the agent to write a FastEndpoints endpoint

### Requirement: The frontend prompt sets up dead-code detection

`fe-ssr-tanstack` SHALL include knip as an exact-pinned dev dependency with a script, and SHALL report no findings on
the freshly built template without ignore rules. A clean knip run SHALL be part of its verification.

#### Scenario: Fresh template

- **WHEN** the template is built as written and knip runs
- **THEN** it exits zero, without generated routes or framework entry files being reported as unused

#### Scenario: Unused export added

- **WHEN** an export that nothing uses is added
- **THEN** knip exits non-zero and names it

### Requirement: The frontend prompt installs typescript-magician

`fe-ssr-tanstack` SHALL install the `typescript-magician` skill from `mcollina/skills` into the repository, so that it
is committed and shared, and SHALL NOT rely on a copy in this store.

#### Scenario: Skill installed

- **WHEN** the user approves the install
- **THEN** the skill's `SKILL.md` and `rules/` are in the repository's skill folder, together with a lock file that
  records the pinned commit

### Requirement: Each app prompt lists its exact gate commands

`dotnet-webapi`, `fastify-webapi` and `fe-ssr-tanstack` SHALL each list the exact commands for the quality gate, for a
standalone repo and for an `nx-monorepo` workspace. The `nx-monorepo` prompt's documented PR gate SHALL run the same
categories.

#### Scenario: Standalone app

- **WHEN** any of these apps is built on its own
- **THEN** its prompt gives commands that can be copied into the gate list unchanged, apart from the project name

#### Scenario: Workspace

- **WHEN** a frontend and either backend live in an `nx-monorepo` workspace
- **THEN** the local gate and the PR gate both cover lint, formatting, typecheck, test and dead code

### Requirement: setup-flow registers marketplaces for the detected stack

When `setup-flow` detects a .NET repository, it SHALL offer the same .NET marketplace and plugins as `dotnet-webapi`,
even when the user has none of them installed. It SHALL record the install command that each teammate runs once.

#### Scenario: .NET repo without plugins

- **WHEN** `setup-flow` runs in a repository with a .NET project and the user has no .NET plugins
- **THEN** it offers the pinned marketplace and the plugins

#### Scenario: Teammate opens the repo

- **WHEN** a teammate clones a repository set up this way
- **THEN** its instructions give them the command that installs the enabled plugins

### Requirement: The Fastify prompt installs the mcollina skills

`fastify-webapi` SHALL install `fastify-best-practices`, `oauth`, `node`, `nodejs-core` and `typescript-magician` from
`mcollina/skills` into the repository, so that they are committed and shared, and SHALL NOT rely on copies in this
store.

#### Scenario: Skills installed

- **WHEN** the user approves the install
- **THEN** all five skills are in the repository's skill folder, with a lock file that records the pinned commit

#### Scenario: Workspace with a Fastify backend and the frontend

- **WHEN** `typescript-magician` was already installed for the frontend
- **THEN** installing the Fastify skills leaves one copy of it, at the same commit

### Requirement: The Fastify login follows the oauth skill

`fastify-webapi` SHALL build login, sessions, token checks and refresh the way the `oauth` skill teaches, and SHALL
state its exceptions in the built repository's agent instruction file. The exceptions are that logout is a `POST` that
also ends the Keycloak session, and that no token is ever returned to the browser.

#### Scenario: Agent extends the login later

- **WHEN** an agent with the skills installed changes the login code
- **THEN** the skill's guidance matches the code it finds, apart from the listed exceptions

#### Scenario: Another skill suggests a token in the redirect

- **WHEN** a skill's example returns a token to the browser after login
- **THEN** the repository's instructions direct the agent to keep the token in the server-side session
