# nx-workspace Specification

## Purpose

Defines how the monorepo prompt lets the user choose a backend, and what each choice delivers, so that a workspace never
carries files for a stack it does not use.

## Requirements

### Requirement: The user chooses the backend

`nx-monorepo` SHALL ask, together with its other opening questions, whether the backend is dotnet, fastify or absent,
and SHALL write nothing until it has the answer.

#### Scenario: Backend chosen

- **WHEN** the user answers fastify
- **THEN** the prompt directs the build to the shared skeleton, the Fastify files and the `fastify-webapi` prompt

#### Scenario: No backend

- **WHEN** the user wants no backend
- **THEN** no backend files are delivered, and the remaining stack starts without one

### Requirement: Only the chosen backend's files are delivered

Files that depend on the backend's language SHALL be kept apart from the shared skeleton, with one set for each backend.
A finished workspace SHALL contain no file, setting or script that belongs to the other backend.

#### Scenario: Fastify workspace

- **WHEN** a workspace is built with the Fastify backend
- **THEN** it contains no `.csproj`, `ASPNETCORE`, `dotnet` or Directory.Build.props reference

#### Scenario: .NET workspace

- **WHEN** a workspace is built with the .NET backend
- **THEN** local stack, coverage, image build and release behave as they did before backends were separated

### Requirement: The workspace commands are the same for every backend

The local stack, test, coverage, image build, release and quality-gate commands SHALL be the same whichever backend is
chosen.

#### Scenario: Same gate

- **WHEN** the workspace quality gate runs with either backend
- **THEN** the command is the same, and it covers that backend's lint and tests

#### Scenario: Backend release

- **WHEN** `nx release --dry-run` runs after a backend feature commit
- **THEN** it proposes a new backend version, read from that backend's own manifest
