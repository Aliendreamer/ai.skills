## Context

See proposal.md (Why) and `specs/cleanup-local-windows/spec.md`. The sibling skill `cleanup-local-wsl` sets the
pattern: bundled scripts beside `SKILL.md`, called by `<skill-dir>` path, dry run by default, the agent deletes only
regenerable user data, privileged steps handed off. No Windows scripts exist yet, so they are written new here.
The installer copies the whole item folder for folder-based agents. Cursor gets only `SKILL.md` as an `.mdc`, the
same limitation `clear-git` and `cleanup-local-wsl` already carry.

## Goals / Non-Goals

**Goals:**

- Scripts that run on Windows PowerShell 5.1 (present on every Windows 10/11) and PowerShell 7.
- One skill an agent can follow end to end: measure → dry run → confirm → user-space delete → hand off.

**Non-Goals:**

- Compacting the WSL `ext4.vhdx`. That stays in `cleanup-local-wsl`.
- Uninstalling programs, Storage Sense configuration, `Disk Cleanup` (`cleanmgr`) automation, browser profile caches.
- Running from WSL through `powershell.exe`. That may work, but it isn't tested or documented.

## Decisions

**PowerShell `.ps1`, not `.cmd` or bash.** The agent runs natively on Windows. PowerShell gives `-WhatIf`-style
switches, `[CmdletBinding()]` parameter validation (an unknown parameter is a terminating error with a non-zero
exit), and `Get-ChildItem` sizes without extra tools. The scripts are 5.1-compatible: no `??`, no ternary, no
`-Parallel`.

**`-Delete` switch, not `-WhatIf`.** This mirrors `--delete` in the WSL scripts, so both skills read the same.
`SupportsShouldProcess` would make deletion the default, which breaks the spec.

**Elevated work grouped in one script.** `Clear-SystemElevated.ps1` holds the elevation-requiring system steps and
the Recycle Bin (`Clear-RecycleBin -Force`). With `-Delete` it checks for an administrator token first and exits
non-zero if it lacks one. Its dry run needs no elevation; folders it can't read are reported as "size unknown". A
single hand-off command is easier for the user than four. The Recycle Bin sits here because it is the one step the
user must decide on, even though it needs no elevation.

**Docker compaction in its own script.** It stops Docker Desktop and `wsl --shutdown`s the `docker-desktop` distro,
so it disrupts more than the system cleanup and is its own hand-off. It finds the disk at the known locations
(`%LOCALAPPDATA%\Docker\wsl\disk\docker_data.vhdx`, older `...\wsl\data\ext4.vhdx`). It uses `Optimize-VHD -Mode
Full` when the Hyper-V module is present, and a `diskpart` script (`select vdisk` / `attach vdisk readonly` /
`compact vdisk` / `detach vdisk`) otherwise.

**`Clear-All.ps1` runs only non-elevated scripts.** It runs `Clear-ProjectBuilds`, `Clear-DevCaches` and
`Clear-UserTemp`, passing `-Delete` and `-Root` through, then prints the elevated hand-off. No `-NoTrim` equivalent
is needed because nothing in it is elevated.

**Project root default.** `-Root` defaults to the first existing of `$HOME\source\repos`, `$HOME\projects` and
`$HOME\src`. The skill always asks to confirm it.

**`%TEMP%` cutoff.** Only entries last written more than 2 days ago (`-OlderThanDays`, default 2), so the installers
and tools that are running keep their files.

**VS Code detection.** If a `Code` / `Code - Insiders` process is running, `Clear-DevCaches` skips the VS Code step
under `-Delete` and says so. That makes the skill's hand-off rule enforced, not just written down.

**General and reusable.** Nothing names one machine or team. Every path is a parameter: `-Root` for projects and
`-Path` for the Docker disk, with common conventions as defaults. The admin script takes `-SkipRecycleBin` and
`-SkipDism`, so the user can leave out the two steps they may not want. The Recycle Bin size comes from the Shell
API (`Shell.Application` namespace 10), which covers every drive and reports an empty bin as such.

**Locked files.** Removal uses `-ErrorAction SilentlyContinue` with `-ErrorVariable`. Failed paths are collected and
printed at the end, never retried.

## Risks / Trade-offs

- [Deleting `node_modules` of an active project forces a reinstall] → the report lists every folder, and the skill
  offers to narrow the root or exclude projects before confirming.
- [Execution policy blocks unsigned scripts] → the skill calls them with `powershell -NoProfile -ExecutionPolicy
  Bypass -File <script>`, scoped to that process. Machine policy is never changed.
- [DISM `/StartComponentCleanup` can take many minutes and blocks rolling back updates] → the hand-off text says so.
  `/ResetBase` is not used.
- [`diskpart` fallback needs exact quoting of the vhdx path] → the script writes a temp diskpart script file instead
  of passing a command line.
- [Elevated paths can't be exercised by the agent] → verification runs every script's dry run and the non-elevated
  `-Delete` paths on the real host through Windows PowerShell 5.1 (`powershell.exe`, non-elevated). The elevated
  `-Delete` paths of `Clear-SystemElevated.ps1` and `Compress-DockerDisk.ps1` are checked by the user in an admin
  PowerShell before release.
