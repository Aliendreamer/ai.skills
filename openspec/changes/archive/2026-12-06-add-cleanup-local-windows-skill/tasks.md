## 1. Write the scripts

- [x] 1.1 `Clear-ProjectBuilds.ps1` (`-Root`, `-Delete`): `node_modules`, `.next`, `bin`/`obj` only beside a
  `.csproj`/`.fsproj`/`.vbproj`, skipping `.git`, with no descent into matched folders. Lists sizes and a total.
  Verify: the dry run on a scratch tree lists the right folders
- [x] 1.2 `Clear-DevCaches.ps1` (`-Delete`): npm cache, `pnpm store prune`, yarn cache, `dotnet nuget locals all
  --clear`, and VS Code `CachedExtensionVSIXs` / `logs` / `Cache` / `CachedData` plus superseded
  `%USERPROFILE%\.vscode\extensions` versions. Missing tools are reported as skipped. The VS Code step is skipped
  under `-Delete` while a `Code` process runs. Verify: the dry run prints each section with sizes
- [x] 1.3 `Clear-UserTemp.ps1` (`-OlderThanDays`, default 2, `-Delete`): `%TEMP%` entries older than the cutoff,
  `%LOCALAPPDATA%\CrashDumps`. Locked items are listed at the end. Verify: the dry run shows the count and size
- [x] 1.4 `Clear-SystemElevated.ps1` (`-Delete`): dry run without elevation shows the sizes of `C:\Windows\Temp`,
  the Delivery Optimization cache, `SoftwareDistribution\Download` and the Recycle Bin ("size unknown" where
  unreadable), and prints the DISM command. `-SkipRecycleBin` / `-SkipDism` leave those steps out. `-Delete` without an admin token exits non-zero before removing
  anything. Verify: both behaviours, from a non-elevated `powershell.exe`
- [x] 1.5 `Compress-DockerDisk.ps1` (`-Path`, `-Delete`): finds the Docker Desktop vhdx, shows its size, and says it would
  stop Docker Desktop and compact it. `-Delete` needs admin and uses `Optimize-VHD -Mode Full` or a temp diskpart
  script. Verify: the dry run reports the disk or "not found"
- [x] 1.6 `Clear-All.ps1` (`-Root`, `-OlderThanDays`, `-Delete`): per-drive free space before and after, runs 1.1–1.3
  with the switches passed through, prints the elevated hand-off. Verify: the dry run runs all three and ends with
  the apply hint
- [x] 1.7 All scripts use `[CmdletBinding()]` and are Windows PowerShell 5.1-compatible. Verify: each parses with
  `[System.Management.Automation.Language.Parser]::ParseFile` in `powershell.exe` with no errors

## 2. Write the skill

- [x] 2.1 `SKILL.md` frontmatter matching `cleanup-local-wsl`: `name: cleanup-local-windows`, a "Use when…"
  description naming the scripts and the hand-off rule, trigger terms (clean up Windows, free disk space, C drive
  full, Docker vhdx, temp files), tags, agents, `version: 0.1.0`, author
- [x] 2.2 Body: script table (what each removes, needs admin or not, who runs it), and the steps. Measure drives,
  confirm the root, dry run with `powershell -NoProfile -ExecutionPolicy Bypass -File <skill-dir>\Clear-All.ps1`
  plus the elevated and Docker dry runs, confirm, `Clear-All.ps1 -Delete`, show drives after, then hand off
  `Clear-SystemElevated.ps1 -Delete` and `Compress-DockerDisk.ps1 -Delete` (admin) in order, and point to
  `cleanup-local-wsl` for the WSL disk
- [x] 2.3 Guards from the spec: no elevation by the agent, the Recycle Bin is always handed off, VS Code running,
  locked files reported and never retried, Docker/WSL stops handed off
- [x] 2.4 Add a one-line pointer to `cleanup-local-windows` in `cleanup-local-wsl/SKILL.md` Notes

## 3. Catalog and docs

- [x] 3.1 Add `cleanup-local-windows` to the `README.md` skill list after `cleanup-local-wsl`
- [x] 3.2 Regenerate `catalog.json` / marketplace and run catalog validation. Verify: validate prints "valid and all
  generated files are up to date"
- [x] 3.3 `markdownlint-cli2` and `cspell` pass on the new markdown, with new words added to `cspell.json`

## 4. Verify on the Windows host (non-elevated, via powershell.exe)

- [x] 4.1 Run each deleting script without `-Delete`. Confirm the per-drive free space is unchanged (within noise),
  nothing is removed, and each ends with the apply hint
- [x] 4.2 Run each with an unknown parameter (`-Bogus`) and confirm a non-zero exit naming it
- [x] 4.3 Run `Clear-ProjectBuilds.ps1 -Delete -Root <scratch>` on a scratch tree (a `node_modules`, a `bin` beside
  a `.csproj`, a `bin` with no project file) and confirm only the first two go
- [x] 4.4 Run `Clear-SystemElevated.ps1 -Delete` non-elevated and confirm it exits non-zero with the admin message

## Workflow follow-up

- The user checks `Clear-SystemElevated.ps1 -Delete` and `Compress-DockerDisk.ps1 -Delete` in an admin PowerShell
  before the next release.
- Archive with `openspec archive add-cleanup-local-windows-skill` once reviewed.
