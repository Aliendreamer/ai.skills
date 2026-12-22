# Proposal

> **Changed later:** the Docker part (`daemon.json`, its options and its checks) moved to the `container-setup` skill in
> the change `add-container-setup-skill`. Docker is described below as it was first built.

## Why

`cleanup-local-wsl` frees space once, but nothing keeps it free. Without systemd the weekly `fstrim.timer` never
runs, the `ext4.vhdx` is not sparse, so freed blocks stay with WSL. Docker Engine keeps container logs and build
cache with no limit. And with no `.wslconfig`, WSL holds RAM it no longer uses. The machine fills up again and the
cleanup has to be repeated. A one-time machine setup that puts these limits in place stops that.

## What Changes

- New skill `skills/workflow/setup-wsl/` that configures a WSL2 dev machine on both sides, using bundled scripts:
  - `setup-wsl.sh` (WSL side): merges `[boot] systemd=true` into `/etc/wsl.conf`, checks that `fstrim.timer` is
    enabled, and merges container log rotation and build-cache GC limits into `/etc/docker/daemon.json`. It
    validates the merged Docker config before writing anything.
  - `Set-WslConfig.ps1` (Windows side): merges memory and swap caps, `autoMemoryReclaim` and `sparseVhd` into
    `%UserProfile%\.wslconfig`.
- Both scripts preview by default (current value → proposed value per key) and write only with an explicit
  apply flag. They **merge**: keys they do not manage (for example an existing `insecure-registries` entry) are
  kept, and each file is backed up before it is written. A `--check` mode reports whether the machine is already
  configured.
- The agent never runs `sudo`. Writing `/etc`, restarting Docker, `wsl --manage <distro> --set-sparse true` and
  `wsl --shutdown` are handed to the user as exact commands. The agent may run the Windows-side script (user
  profile only, no admin) after the user confirms.
- `setup-flow` gains an optional machine step: on WSL only, when `setup-wsl.sh --check` reports the machine is not
  configured, it offers `setup-wsl`. On a configured machine or outside WSL it says nothing.
- `cleanup-local-wsl` and `setup-wsl` link to each other: setup prevents growth, cleanup reclaims what is there.

## Capabilities

### New Capabilities

- `setup-wsl`: what the WSL machine setup skill checks, which settings it manages and how it merges them into
  existing config, what it must hand to the user, and how `setup-flow` offers it.

### Modified Capabilities

<!-- none — setup-flow has no spec; its new optional step is covered by the setup-wsl spec -->

## Impact

- New files: `skills/workflow/setup-wsl/SKILL.md`, `setup-wsl.sh`, `Set-WslConfig.ps1`.
- Edited: `skills/workflow/setup-flow/SKILL.md` (optional WSL machine step), `skills/workflow/cleanup-local-wsl/SKILL.md`
  (cross-link), `README.md` skill list, regenerated `catalog.json`.
- Runtime: `bash`, coreutils, `python3` (JSON merge). Optional and detected: `docker`/`dockerd`, `systemctl`,
  `powershell.exe` (WSL interop). No new package dependencies in the repo.
- Turning systemd on changes how the distro boots. It takes effect after `wsl --shutdown`.
