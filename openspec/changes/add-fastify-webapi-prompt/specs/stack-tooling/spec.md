# Spec Delta

## ADDED Requirements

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

## MODIFIED Requirements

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
