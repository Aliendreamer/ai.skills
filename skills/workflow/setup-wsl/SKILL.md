---
name: setup-wsl
description: "Use when setting up a WSL2 dev machine so its disk, RAM and Docker usage stay bounded: merges memory/swap caps, autoMemoryReclaim and sparseVhd into the Windows %UserProfile%\\.wslconfig, turns on systemd in /etc/wsl.conf so the weekly fstrim.timer runs, and merges container log rotation and a build-cache GC limit into Docker Engine's /etc/docker/daemon.json. Bundles setup-wsl.sh and Set-WslConfig.ps1: both preview by default, merge into existing config and back it up. Every sudo step and wsl --shutdown is handed to the user. Trigger terms - setup wsl, wslconfig, .wslconfig, wsl.conf, systemd in wsl, fstrim, sparse vhd, vhdx keeps growing, wsl memory, wsl ram, autoMemoryReclaim, docker logs too big, docker build cache, daemon.json limits."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [wsl, wslconfig, systemd, fstrim, sparse-vhd, docker, daemon-json, build-cache, disk, memory, setup]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Setup WSL

One-time setup for a WSL2 dev machine. It puts limits in place so the disk, RAM and Docker don't grow until the
next cleanup. The scripts live next to this SKILL.md: call them by that path (`<skill-dir>` below). Don't copy them
anywhere.

**Never run `sudo` from this skill, and never shut down WSL.** Those steps are always given to the user as exact
commands. Never edit the user's shell profile either: point at the line, and they remove it.

| Script | Side | Manages | Who applies it |
| ------ | ---- | ------- | -------------- |
| `setup-wsl.sh` | WSL | `/etc/wsl.conf` systemd, `fstrim.timer`, `/etc/docker/daemon.json` limits | user (`--apply` uses sudo) |
| `Set-WslConfig.ps1` | Windows | `%UserProfile%\.wslconfig` | agent through WSL interop after confirmation, or the user |

Both preview by default (`key: current -> proposed`, plus a diff or the proposed file) and write only with
`--apply` / `-Apply`. Both **merge**:

- Sections and keys they don't manage stay as they are.
- A managed key that already has a value keeps it unless its flag or parameter is passed. Defaults only fill
  unset keys.
- A file is backed up as `<file>.bak-YYYYMMDD-HHMMSS` before it changes.
- A re-run on a configured machine writes nothing.

`--check` / `-Check` exits 0 when every managed key is set, 1 otherwise.

## Managed settings

| File | Setting | Default | Flag |
| ---- | ------- | ------- | ---- |
| `.wslconfig` `[wsl2]` | `memory` | half of host RAM | `-Memory 12GB` |
| `.wslconfig` `[wsl2]` | `swap` | `8GB` | `-Swap` |
| `.wslconfig` `[experimental]` | `autoMemoryReclaim` | `dropcache` | `-AutoMemoryReclaim gradual\|dropcache\|disabled` |
| `.wslconfig` `[experimental]` | `sparseVhd` | `true` | `-SparseVhd` |
| `/etc/wsl.conf` `[boot]` | `systemd` | `true` | always |
| systemd | `fstrim.timer` | enabled | always |
| `daemon.json` | `log-driver`, `log-opts` | `json-file`, `max-size 10m`, `max-file 3` | `--log-max-size`, `--log-max-file` |
| `daemon.json` | `builder.gc` | `enabled`, `defaultKeepStorage 20GB` | `--build-cache` |

`dropcache` rather than `gradual`, because `gradual` has reports of high CPU use alongside Docker. `processors` and
networking keys are never set. Docker is skipped (`--no-docker`, or when it isn't installed). This skill does not
install Docker: point at <https://docs.docker.com/engine/install/ubuntu/>.

## Steps

1. **Confirm WSL.** `WSL_DISTRO_NAME` is set or `/proc/version` contains `microsoft`. If not, stop: this skill is
   for WSL only.
2. **Check.** Run `<skill-dir>/setup-wsl.sh --check` and show what is set and what is missing. It also checks
   `.wslconfig` through `powershell.exe` when interop works. When interop doesn't work, say the Windows side
   wasn't checked.
3. **Ask the values that matter.** Memory cap (default half of host RAM; suggest more if they run big Docker
   stacks), Docker log size and build-cache cap, and whether to include Docker at all. Don't ask about the rest:
   the defaults stand unless they raise them.
4. **Preview both sides.**
   - `<skill-dir>/setup-wsl.sh [--no-docker] [--log-max-size …] [--log-max-file …] [--build-cache …]`
   - `powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w <skill-dir>/Set-WslConfig.ps1)" [-Memory …]`

   If `powershell.exe` fails (no interop, sandbox), give the user that command for a Windows PowerShell, with the
   script's `\\wsl.localhost\<distro>\…` path. Show both previews and point out anything a merge keeps that
   differs from the defaults.
5. **Confirm.** Ask the user to confirm both sides. If they change a value, preview again before asking again.
6. **Windows side.** Run the same `Set-WslConfig.ps1` command with `-Apply` (add `-Distro $WSL_DISTRO_NAME` for
   an exact follow-up hint). It needs no administrator rights. If interop fails, hand it to the user.
7. **Shell profile.** Look for a line that starts Docker by hand: `grep -nE 'dockerd|service docker start'` in
   `~/.bashrc`, `~/.zshrc` and `~/.profile`. Once systemd is on, Docker runs as a service, so tell the user to
   remove that line. Don't edit the file yourself.
8. **Hand off, in order.** Give each command exactly and say what it does:
   1. `<skill-dir>/setup-wsl.sh --apply [same flags as the preview]`: writes `/etc/wsl.conf` and `daemon.json`,
      enables `fstrim.timer` and restarts Docker. Needs sudo.
   2. From Windows PowerShell: `wsl --manage <distro> --set-sparse true`. `sparseVhd` covers only new disks; this
      converts the existing one.
   3. From Windows PowerShell: `wsl --shutdown`, then reopen WSL. **This closes every WSL session, including this
      agent's and every VS Code remote window.** Save work first.
9. **Verify (next session).** `<skill-dir>/setup-wsl.sh --check` exits 0. Then check:
   - `ps -p 1 -o comm=` prints `systemd`
   - `systemctl is-active fstrim.timer docker` reports active
   - `docker info --format '{{.LoggingDriver}}'` prints `json-file`

   Existing containers keep their old log settings until they're recreated.

## Guards

- **No sudo, ever.** Not for `/etc`, `systemctl` or Docker, and not as a fallback when something fails.
- **No WSL shutdown.** `wsl --shutdown` and `--set-sparse` are always the last steps handed off.
- **Never overwrite config by hand.** All writes go through the scripts, which merge, back up and (for Docker)
  validate with `dockerd --validate` first. If validation fails, nothing is written. Show the error.
- **Failed step.** If a script or interop call fails (permissions, sandbox), report it and give the user the exact
  command. Don't retry another way and don't work around the sandbox.

## Notes

- **Rollback:** restore the `.bak-*` files, then `wsl --shutdown`.
- **systemd and Git credentials:** `setup-git-credentials`' `gcm-keyring-session.sh` was built for WSL without
  systemd. It reuses a session bus already in the environment, so it keeps working once systemd is on.
- **Runtime:** `bash`, coreutils and `python3` (config merging) are required. `docker`/`dockerd`, `systemctl` and
  `powershell.exe` are detected and used when present.
- **Test mode:** `setup-wsl.sh --root DIR` works on `DIR/etc/...` with no sudo, no service calls and no Windows
  check.
- **Test `Set-WslConfig.ps1` on a copy:** copy `.wslconfig` to `$env:TEMP\wslconfig-test` and add
  `networkingMode=mirrored` under `[wsl2]`. Then:
  1. Run with `-ConfigPath $env:TEMP\wslconfig-test` (preview).
  2. Run again with `-Apply`, then `-Apply` once more. The second apply should say nothing to change.
  3. `networkingMode` should still be there.
- **Space already used:** this skill keeps space from growing. To reclaim what's already used, run
  `cleanup-local-wsl`. For the Windows host and Docker Desktop's disk, use `cleanup-local-windows`.
