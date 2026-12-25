# upgrade-linux Specification

## Purpose

Defines how the Linux upgrade skill takes an apt-based machine (WSL or not) through routine upgrades and to the
latest LTS, what it checks first, and how it guides the user through known failures without running privileged
commands itself.

## Requirements

### Requirement: Read-only pre-flight check

The bundled `upgrade-check.sh` SHALL report the release, the `Prompt=` setting, held packages, apt pin files,
third-party sources, packages whose installed version no configured source offers, leftover `*.distUpgrade`
files, a dpkg lock in use, an interrupted dpkg run, free disk space, and a pending reboot. It SHALL NOT change
anything on the system. It SHALL exit non-zero when a check finds something that blocks a release upgrade.

#### Scenario: WSL image with Prompt=never

- **WHEN** `/etc/update-manager/release-upgrades` holds `Prompt=never`
- **THEN** the script reports it as blocking the release upgrade, gives the command that sets `Prompt=lts`, and
  exits non-zero

#### Scenario: Leftovers from an earlier attempt

- **WHEN** `/etc/apt/sources.list.d` holds `*.distUpgrade` files
- **THEN** the script lists them as leftovers from an earlier release upgrade

#### Scenario: Clean machine

- **WHEN** nothing is held, pinned, interrupted or blocking
- **THEN** every check reports OK and the script exits 0

### Requirement: Ordered upgrade sequence

The skill SHALL take the user through the routine upgrade before any release upgrade, in this order: update and
full-upgrade, autoremove with purge, clean, trim, reboot if required, then the release upgrade, then confirm the
new release, re-enable third-party sources and upgrade again.

#### Scenario: Already on the latest LTS

- **WHEN** `do-release-upgrade` reports no new release
- **THEN** the skill stops after the routine upgrade. It explains that LTS-to-LTS upgrades are offered only from the
  first point release, and does not suggest `-d` unless the user asks.

### Requirement: Privileged steps go to the user

The skill SHALL NOT run `sudo`, change system files, remove packages or sources, or shut down WSL. It SHALL give
each such step to the user as an exact command.

#### Scenario: Package file conflict

- **WHEN** an upgrade stops with `trying to overwrite '<file>', which is also in package <old>`
- **THEN** the skill names `<old>`, shows where it came from, and gives the user the commands to remove it and
  resume. It runs none of them itself.
