# Spec Delta

## Purpose

Defines how the WSL machine setup skill configures a WSL2 dev machine so its disk, RAM and Docker usage stay
bounded: what it checks, which settings it manages, how it merges them into existing config, what it must hand to
the user, and when `setup-flow` points to it.

## ADDED Requirements

### Requirement: Preview before writing

The skill SHALL show, for every managed file, each managed key's current value and proposed value before any file
is written. Nothing SHALL be written until the user has seen that preview and confirmed.

#### Scenario: First run on an unconfigured machine

- **WHEN** the user asks to set up WSL on a machine with no `.wslconfig`, no `/etc/wsl.conf` and a `daemon.json`
  without log or build-cache limits
- **THEN** the skill shows the proposed contents for all three, writes nothing, and asks for confirmation

#### Scenario: User changes a default

- **WHEN** the user asks for a different value (for example a 12GB memory cap or a 10GB build cache)
- **THEN** the skill previews again with that value before asking again

### Requirement: Merge into existing config

The scripts SHALL merge managed keys into existing files and SHALL keep every key and section they do not manage.
A managed key that already has a value SHALL keep it unless the user passes that key's option. Before writing a
file that exists, they SHALL save a timestamped backup next to it.

#### Scenario: Existing daemon.json has other settings

- **WHEN** `/etc/docker/daemon.json` contains `insecure-registries` and the user applies the setup
- **THEN** the written file still contains the same `insecure-registries` entry, plus the log and build-cache
  settings, and a backup of the original exists beside it

#### Scenario: Existing .wslconfig has unmanaged keys

- **WHEN** `.wslconfig` contains keys the skill does not manage (for example `networkingMode`)
- **THEN** those keys keep their values and position after apply

#### Scenario: A managed value was set by hand

- **WHEN** `daemon.json` already sets `log-opts.max-size` to `50m` and the user runs the setup without a log-size
  option
- **THEN** `50m` is kept, only unset managed keys are filled, and `--check` counts the key as configured

### Requirement: Idempotent re-run

Running the setup on a machine that already has every managed value SHALL report that nothing needs to change and
SHALL write no file and create no backup. `--check` SHALL exit 0 when everything is configured and non-zero
otherwise, naming what is missing.

#### Scenario: Re-run after apply

- **WHEN** the user runs the setup again after a successful apply
- **THEN** every key is reported as already set and no file is written

### Requirement: No sudo from the agent

The skill SHALL NOT invoke `sudo` and SHALL NOT shut down WSL. Writing under `/etc`, restarting Docker,
`wsl --manage <distro> --set-sparse true` and `wsl --shutdown` SHALL be handed to the user as exact commands, in
the order they must run.

#### Scenario: WSL-side apply

- **WHEN** the user confirms the WSL-side changes
- **THEN** the skill gives the exact `setup-wsl.sh --apply` command for the user to run, and does not run it

#### Scenario: Windows-side apply

- **WHEN** the user confirms the `.wslconfig` changes and WSL interop works
- **THEN** the agent may run `Set-WslConfig.ps1 -Apply` itself, and then hands `wsl --shutdown` to the user

### Requirement: Docker config is validated before it is written

The WSL-side script SHALL validate the merged `daemon.json` with the installed Docker daemon when it is available.
On a validation failure it SHALL write nothing and report the error. When Docker is not installed it SHALL skip
the Docker part and say so, without failing the rest.

#### Scenario: Invalid merged config

- **WHEN** the merged `daemon.json` fails `dockerd --validate`
- **THEN** the original file is left unchanged and the error is shown

#### Scenario: No Docker on the machine

- **WHEN** `docker` is not installed
- **THEN** the WSL config and fstrim parts still run and the report says Docker was skipped

### Requirement: setup-flow points to it once per machine

`setup-flow` SHALL mention `setup-wsl`, with the command to install it, only when it runs inside WSL and the setup
check reports the machine is not configured. It SHALL NOT install or run `setup-wsl` itself; the user does. Outside
WSL, or on a configured machine, it SHALL not mention it.

#### Scenario: Onboarding a second repo on a configured machine

- **WHEN** `setup-flow` runs in WSL and the check reports everything configured
- **THEN** `setup-flow` does not mention `setup-wsl`

#### Scenario: Onboarding on Linux without WSL

- **WHEN** `setup-flow` runs on a machine that is not WSL
- **THEN** `setup-flow` does not mention `setup-wsl`
