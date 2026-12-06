## Why

Windows dev machines fill up the same way the WSL side does: temp folders, the Recycle Bin, crash dumps, npm/pnpm/
yarn/NuGet caches, `node_modules` and .NET `bin`/`obj` under Windows-side projects, VS Code caches, the Windows
Update component store and the Docker Desktop disk image. `cleanup-local-wsl` only covers the inside of the WSL
distro. Nothing covers the Windows host, where several of the biggest wins need an elevated PowerShell that an
agent must not run.

## What Changes

- New skill `skills/workflow/cleanup-local-windows/` for an agent running natively on Windows (PowerShell), with
  bundled PowerShell scripts:
  - `Clear-All.ps1`: runs the scripts below that need no elevation, in order, and ends with an elevated hand-off.
  - `Clear-ProjectBuilds.ps1`: `node_modules`, `.next`, and `bin`/`obj` beside a `.csproj`/`.fsproj`/`.vbproj`
    under a root (`-Root`, defaults to the user's projects folder).
  - `Clear-DevCaches.ps1`: npm cache, pnpm store prune, yarn cache, NuGet locals, VS Code cached VSIXs / logs /
    `Cache` folders and superseded extension versions.
  - `Clear-UserTemp.ps1`: `%TEMP%` entries older than a cutoff, user crash dumps (`%LOCALAPPDATA%\CrashDumps`).
  - `Clear-SystemElevated.ps1`: needs admin. `C:\Windows\Temp`, the Delivery Optimization cache,
    `SoftwareDistribution\Download`, `DISM /Online /Cleanup-Image /StartComponentCleanup`, and the Recycle Bin.
  - `Compress-DockerDisk.ps1`: needs admin. Stops Docker Desktop, then compacts its `.vhdx` with `Optimize-VHD`
    (Hyper-V module) or `diskpart` `compact vdisk` as a fallback.
- Same contract as `cleanup-local-wsl`. The skill measures free space per drive and dry-runs every script by default
  (`-Delete` applies). After the user confirms, it runs the non-elevated user-data deletions itself. Every elevated
  step, the Recycle Bin and every step that stops Docker or WSL go to the user as exact commands.
- The WSL `ext4.vhdx` is not compacted here. The skill points the user to `cleanup-local-wsl` (`wsl-compact.sh`)
  for that.
- Assumption: the Recycle Bin holds user files, not regenerable data, so emptying it is always handed off, even
  though it needs no elevation.

## Capabilities

### New Capabilities

- `cleanup-local-windows`: what the Windows host cleanup skill measures, what it may delete itself after
  confirmation, what it must hand to the user (elevated, Recycle Bin, Docker/WSL-stopping steps), and the
  dry-run-by-default contract of its bundled PowerShell scripts.

### Modified Capabilities

<!-- none — fits the existing `workflow` category and auxiliary-files convention in `skill-catalog` -->

## Impact

- New files: `skills/workflow/cleanup-local-windows/SKILL.md` plus six bundled `*.ps1` scripts.
- `catalog.json` and `.claude-plugin/marketplace.json` regenerated, and `README.md` skill list updated.
- `cleanup-local-wsl/SKILL.md` gains a one-line pointer to this skill for the Windows host.
- No change to the catalog library, either CLI or the install flow.
- Runtime: Windows PowerShell 5.1 or PowerShell 7. Optional and detected: `npm`, `pnpm`, `yarn`, `dotnet`, Docker
  Desktop, the Hyper-V PowerShell module, `wsl.exe`.
