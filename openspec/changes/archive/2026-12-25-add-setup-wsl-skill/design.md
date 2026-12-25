# Design

> **Changed later:** the Docker part (`daemon.json`, its options and its checks) moved to the `container-setup` skill in
> the change `add-container-setup-skill`. Docker is described below as it was first built.

## Context

See proposal.md for the motivation and specs/setup-wsl/spec.md for the required behavior.

What the skill finds on a typical machine (the author's, 2026-12-14):

- No `%UserProfile%\.wslconfig`, no `/etc/wsl.conf`, so systemd is off. `fstrim.timer` is enabled but never fires.
- Docker Engine 28.5.1 installed inside WSL (not Docker Desktop). `/etc/docker/daemon.json` holds only
  `insecure-registries`. That entry is the case the merge has to protect.
- `python3` and `jq` are present. `pwsh` is not, so the PowerShell script runs only on the Windows side, through
  `powershell.exe`.

House style taken from `cleanup-local-wsl` and `setup-git-credentials`: scripts live beside SKILL.md and are called
by path; they preview by default and act only with an explicit flag; the agent never runs `sudo`; every step that
ends the session or needs root is handed to the user as an exact command.

## Goals / Non-Goals

**Goals:**

- One run puts the limits in place; re-runs are no-ops.
- Existing config survives untouched apart from the managed keys.
- The scripts can be tested without root (a target-root option for the bash script, a config-path parameter for
  the PowerShell one).

**Non-Goals:**

- Installing Docker Engine or WSL. If Docker is missing, the skill skips that part and points to Docker's install
  docs.
- Docker Desktop. Its disk is handled by `cleanup-local-windows` (`Compress-DockerDisk.ps1`).
- Networking (`networkingMode`, DNS), GPU, kernel or distro choice. These keys are kept if present, never set.
- Recurring Docker pruning (cron or systemd timers). The build-cache GC limit and log rotation bound growth;
  pruning images stays a deliberate step in `cleanup-local-wsl --docker`.

## Decisions

### Managed settings and defaults

All defaults can be overridden by flags, and the skill asks before applying them.

| File | Key | Default | Why |
| ---- | --- | ------- | --- |
| `.wslconfig` `[wsl2]` | `memory` | half of host RAM, whole GB | Same as WSL's implicit cap, but written down so the user sees and tunes it |
| `.wslconfig` `[wsl2]` | `swap` | `8GB` | Bounds the swap vhdx (the implicit default is 25% of RAM) |
| `.wslconfig` `[experimental]` | `autoMemoryReclaim` | `dropcache` | Gives cached RAM back when idle. `gradual` has reports of high CPU use alongside Docker and cgroup v2 |
| `.wslconfig` `[experimental]` | `sparseVhd` | `true` | New VHDs shrink on fstrim. Existing distros also need `wsl --manage <distro> --set-sparse true` |
| `/etc/wsl.conf` `[boot]` | `systemd` | `true` | Needed for `fstrim.timer` and for running Docker as a service |
| systemd | `fstrim.timer` | enabled | Weekly trim; with a sparse VHD the space goes back to Windows without a manual compact |
| `daemon.json` | `log-driver` / `log-opts` | `json-file`, `max-size: 10m`, `max-file: 3` | Caps each container's logs at ~30MB. `json-file` keeps `docker logs` and tools that read log files working, unlike `local` |
| `daemon.json` | `builder.gc` | `enabled: true`, `defaultKeepStorage: 20GB` | Still the documented build-cache cap in Docker 28. BuildKit evicts down to it |

`processors` is not managed: leaving it unset uses all cores, which is the right default for a dev machine.

### Two scripts, one per side

- `setup-wsl.sh` (bash). Flags: `--check`, `--apply`, `--no-docker`, `--log-max-size`, `--log-max-file`,
  `--build-cache`, and `--root DIR` for tests (paths become `DIR/etc/...`; no `sudo` and no service calls when
  `DIR` is not `/`). Without `--apply` it prints `key: current → proposed` per file and the commands it would run.
  With `--apply` it is run by the user and uses `sudo` for the `/etc` writes, `systemctl enable fstrim.timer` and
  the Docker restart.
- `Set-WslConfig.ps1` (Windows PowerShell 5.1 compatible, no admin). Parameters: `-Memory`, `-Swap`,
  `-AutoMemoryReclaim`, `-SparseVhd`, `-ConfigPath` (default `$env:USERPROFILE\.wslconfig`), `-Check`, `-Apply`.
  It reads host RAM through `Get-CimInstance Win32_ComputerSystem` for the memory default.

Alternative considered: one bash script that writes `.wslconfig` through `/mnt/c`. Rejected because the user
profile path, encoding (`.wslconfig` must not get a UTF-8 BOM that WSL misreads) and line endings are easier to
get right from PowerShell, and the Windows script stays usable from a plain Windows terminal.

### Merging

- **`daemon.json`:** `python3` loads the file (missing → `{}`), deep-merges the managed keys, writes it with a
  2-space indent to a temp file, then validates it with `dockerd --validate --config-file <tmp>` when `dockerd`
  exists. Only after validation does it `sudo install -m 644` it into place. `python3` is used rather than `jq`
  because Ubuntu ships it by default.
- **INI files (`wsl.conf`, `.wslconfig`):** a line-based merge. Find the section, then replace the key's line or
  add it at the end of the section, or add the section at the end of the file. Comments, ordering and unknown
  keys are kept. A file with nothing to change is not touched.
- **Values already set win.** Defaults only fill unset keys. A managed key that already has a value (say a
  hand-set `max-size: 50m`) is kept unless its flag is passed. So `--check` means "every managed key is set", and a
  machine tuned by hand doesn't keep getting offered the setup.
- **Backups:** `<file>.bak-YYYYMMDD-HHMMSS` beside the file, created only when the file exists and is about to
  change.

### Check mode drives setup-flow

`setup-wsl.sh --check` exits 0 only when the WSL side is configured. When `powershell.exe` is reachable it also
runs `Set-WslConfig.ps1 -Check`. When it isn't, the check passes on the WSL side alone and says the Windows side
was not checked. `setup-flow` detects WSL (`WSL_DISTRO_NAME` set or `microsoft` in `/proc/version`) and runs the
check. Only on a non-zero exit does it offer `setup-wsl`: it installs it with `--global` (it is per machine, not per
repo) and runs it at the end of the setup.

### Order of the hand-off

1. User: `setup-wsl.sh --apply` (sudo inside).
2. Agent (or user if interop fails): `Set-WslConfig.ps1 -Apply`.
3. User, from Windows: `wsl --manage <distro> --set-sparse true`, then `wsl --shutdown`, then reopen WSL.
4. Agent: `setup-wsl.sh --check` to confirm systemd is PID 1, `fstrim.timer` is active and Docker reports the new
   settings (`docker info` for the log driver).

## Risks / Trade-offs

- [Turning on systemd changes boot; a Docker that was started from a shell profile or `service` now also starts
  under systemd] → The preview says so, and the skill tells the user to remove any manual `dockerd` or
  `service docker start` line from their shell profile.
- [`gcm-keyring-session.sh` from `setup-git-credentials` assumes no systemd] → SKILL.md notes that with systemd
  the user D-Bus session exists, so that helper is no longer needed. It does not edit the user's profile.
- [Log options apply only to containers created after the restart] → The final report says existing containers
  keep their old log settings until they are recreated.
- [`sparseVhd` / `set-sparse` behavior has varied across WSL releases] → `cleanup-local-wsl`'s manual compact
  stays the fallback, and the two skills link to each other.
- [The memory cap is too low for a heavy workload] → The value is shown before apply and can be changed with a
  flag. Re-running with a new value updates only that key.

## Migration Plan

New skill; nothing to migrate. Rollback on a machine: restore the `.bak-*` files and run `wsl --shutdown`.
