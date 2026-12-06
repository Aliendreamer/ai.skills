# cleanup-local-windows Specification

## Purpose

Defines how the local Windows cleanup skill frees disk space on a Windows dev machine (the host, not a WSL distro):
what it measures and reports, what it may delete itself after confirmation, what it must always hand to the user,
and the dry-run contract of its bundled PowerShell scripts.

## Requirements

### Requirement: Report before deleting

The skill SHALL show the free space of each fixed drive and a dry-run report before any deletion. The report lists
every path or item that would be removed, with its size and a total. Nothing SHALL be deleted until the user has
seen that report and confirmed.

#### Scenario: First run on a machine

- **WHEN** the user asks to clean up or free disk space on Windows
- **THEN** the skill shows per-drive free space, runs the dry runs, and presents what would be removed with sizes,
  deleting nothing

#### Scenario: User declines

- **WHEN** the user declines the deletion after seeing the report
- **THEN** nothing is removed and the skill ends with the commands the user can run later

#### Scenario: User narrows the scope

- **WHEN** the user wants to keep a category (for example `node_modules` of an active project) or change the
  project root
- **THEN** the skill re-runs the dry run with the narrowed scope and shows the new report before asking again

### Requirement: Agent deletes only non-elevated regenerable user data

After confirmation, the skill MAY run deletions itself only for data under the user's profile or project root that
needs no elevation and is regenerated on demand:

- project build output
- package-manager caches (npm, pnpm unreferenced packages, yarn, NuGet locals)
- VS Code cached VSIXs, logs, cache folders and superseded extension versions
- `%TEMP%` entries older than the cutoff
- user crash dumps

The skill SHALL NOT start an elevated process or request elevation.

#### Scenario: Confirmed user-space cleanup

- **WHEN** the user confirms the reported deletions
- **THEN** the skill removes exactly the reported user-space items without elevation, and shows per-drive free space
  after

#### Scenario: Files in use

- **WHEN** an item cannot be removed because it is locked or access is denied
- **THEN** the script skips it, continues with the rest, and lists the skipped items at the end
- **AND** the skill reports them and does not retry another way

#### Scenario: VS Code is running

- **WHEN** a VS Code process is running while the VS Code cache step would delete
- **THEN** that step is skipped with a message to close VS Code, and the skill hands the command to the user

### Requirement: Elevated, irreversible and service-stopping steps are always handed off

The skill SHALL NOT run any of these, and SHALL give the user each one as an exact command, in order, saying what
it does and that it needs an elevated PowerShell where it does:

- `C:\Windows\Temp`
- the Delivery Optimization cache
- the Windows Update download cache
- DISM component cleanup
- emptying the Recycle Bin
- any step that stops Docker Desktop or WSL, or compacts a virtual disk

#### Scenario: System cleanup hand-off

- **WHEN** the user-space cleanup is done
- **THEN** the skill hands off the elevated system cleanup command, and states that it needs an administrator
  PowerShell

#### Scenario: Recycle Bin

- **WHEN** the Recycle Bin holds items
- **THEN** the report shows its size, and emptying it is handed to the user, never run by the agent

#### Scenario: Docker Desktop disk

- **WHEN** a Docker Desktop disk image is present
- **THEN** the report shows its size, and the skill hands off the compact command
- **AND** states that the command stops Docker Desktop and every running container

#### Scenario: WSL disk

- **WHEN** a WSL distro is installed
- **THEN** the skill does not compact its disk, and points the user to the `cleanup-local-wsl` skill

### Requirement: Bundled scripts are dry run by default

Every bundled script that deletes data SHALL default to a dry run that prints what it would remove, and SHALL delete
only when given an explicit `-Delete` switch. An unknown parameter SHALL fail the script with a non-zero exit before
anything is removed. A missing optional tool SHALL be reported and skipped, not treated as an error.

#### Scenario: Script run without switches

- **WHEN** any bundled cleanup script runs without `-Delete`
- **THEN** it removes nothing and ends by saying how to apply the changes

#### Scenario: Unknown parameter

- **WHEN** a script receives a parameter it does not define
- **THEN** it exits non-zero naming the parameter, and removes nothing

#### Scenario: Optional tool absent

- **WHEN** a tool a step depends on (for example `pnpm`, `dotnet`, Docker Desktop, the Hyper-V module) is absent
- **THEN** that step is reported as skipped and the remaining steps run

#### Scenario: Elevated script not elevated

- **WHEN** an elevation-requiring script is run with `-Delete` from a non-elevated session
- **THEN** it exits non-zero saying it needs an administrator PowerShell, and removes nothing
