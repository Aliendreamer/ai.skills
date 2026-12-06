---
name: cleanup-local-windows
description: "Use when the user wants to free disk space on a Windows dev machine (the Windows host, not inside WSL). Measures free space per drive, dry-runs the bundled PowerShell scripts (Clear-All.ps1, Clear-ProjectBuilds.ps1, Clear-DevCaches.ps1, Clear-UserTemp.ps1, Clear-SystemElevated.ps1, Compress-DockerDisk.ps1) and shows what would go with sizes. After confirmation it deletes regenerable user data itself (node_modules, bin/obj, npm/pnpm/yarn/NuGet caches, VS Code caches, old temp files, crash dumps). Every admin step, the Recycle Bin and the Docker Desktop disk compaction are handed to the user as exact commands. Trigger terms - clean up Windows, free disk space, C drive full, low disk space, temp files, Docker vhdx too big, Windows Update cleanup."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [windows, disk, cleanup, powershell, node_modules, nuget, vscode, docker, vhdx]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Cleanup Local Windows

Free disk space on a Windows dev machine with the bundled PowerShell scripts, then hand the user the steps that
need an administrator PowerShell. The scripts live next to this SKILL.md: call them by that path (`<skill-dir>`
below). Don't copy them anywhere. Run each one as:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "<skill-dir>\<Script>.ps1" [params]
```

`-ExecutionPolicy Bypass` applies only to that one process. Never change the machine's execution policy.

**Never elevate from this skill**: no `Start-Process -Verb RunAs`, no `sudo`, no admin prompt. Never empty the
Recycle Bin, stop Docker Desktop or shut down WSL either. Those steps are always given to the user as exact
commands.

| Script | Removes | Admin | Who runs it |
| ------ | ------- | ----- | ----------- |
| `Clear-All.ps1` | Runs the three below in order and prints the admin hand-off | no | agent |
| `Clear-ProjectBuilds.ps1 -Root PATH` | `node_modules`, `.next`, and `bin`/`obj` only beside a `.csproj`/`.fsproj`/`.vbproj` | no | agent |
| `Clear-DevCaches.ps1` | npm cache, pnpm store prune, yarn cache, NuGet locals, VS Code cached VSIXs/logs/Cache/CachedData, superseded extension versions | no | agent (skips VS Code while it runs) |
| `Clear-UserTemp.ps1` | `%TEMP%` entries older than `-OlderThanDays` (default 2), `%LOCALAPPDATA%\CrashDumps` | no | agent |
| `Clear-SystemElevated.ps1` | `C:\Windows\Temp`, Delivery Optimization cache, Windows Update downloads, DISM component cleanup, Recycle Bin (`-SkipRecycleBin`, `-SkipDism` to leave out) | **yes** | user |
| `Compress-DockerDisk.ps1 [-Path VHDX]` | Stops Docker Desktop and WSL, compacts the Docker Desktop `.vhdx` | **yes** | user (ends containers and WSL sessions) |

`CleanupHelpers.ps1` is a shared helper the scripts load; don't run it on its own. Its delete never follows
junctions or symlinks (Windows PowerShell 5.1's `Remove-Item -Recurse` does), so pnpm's linked `node_modules`
can't take the store or sibling packages' sources with them.

Every script does a dry run by default and acts only with `-Delete`. An unknown parameter exits non-zero. Missing
tools (`npm`, `pnpm`, `yarn`, `dotnet`, Docker Desktop, the Hyper-V module) are reported and skipped. The admin
scripts' dry runs need no elevation, and they refuse `-Delete` without it.

## Steps

1. **Measure.** Show free space per fixed drive, e.g. with
   `Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3'`. `Clear-All.ps1` prints this too.
2. **Ask before the dry run.**
   - **Project root.** The default is the first existing of `~\source\repos`, `~\projects`, `~\src`. Always confirm
     it, and ask for it when none exist. Several roots mean one `Clear-ProjectBuilds.ps1` run per root.
   - Whether any project's `node_modules` must stay because the user is working on it right now.
   - **Temp cutoff**, if the default of 2 days doesn't suit them.
3. **Dry run.** Show every item that would go, with sizes and totals:
   - `Clear-All.ps1 -Root <root>`
   - `Clear-SystemElevated.ps1` and `Compress-DockerDisk.ps1`, so the user sees what the admin steps would clear

   Summarize by section, largest first.
4. **Confirm.** Ask the user to confirm the user-data deletions, and remind them to close VS Code first. If they
   narrow the scope (keep a project, a different root, skip a category), dry-run the narrowed scope again and show
   the new report before asking again. If they decline, skip to step 7 and give all the commands for later.
5. **Delete (no elevation).** Full scope: `Clear-All.ps1 -Root <root> -Delete`. Narrowed scope: call the component
   scripts with `-Delete` instead.
6. **Show free space after** and say how much was freed.
7. **Hand off, in order.** Give each command exactly and say what it does:
   1. If VS Code was running: close it, then `Clear-DevCaches.ps1 -Delete`.
   2. In an **administrator** PowerShell: `Clear-SystemElevated.ps1 -Delete`. It empties Windows temp, the Delivery
      Optimization cache and the Windows Update download cache, runs DISM component cleanup (can take many
      minutes; updates before it can no longer be uninstalled) and empties the Recycle Bin. Add
      `-SkipRecycleBin` / `-SkipDism` if the user wants those left alone.
   3. In an **administrator** PowerShell, if Docker Desktop is installed: prune inside Docker first
      (`docker system prune`), then `Compress-DockerDisk.ps1 -Delete`. **It stops Docker Desktop, every container
      and every WSL session.**
   4. For the WSL distro's own disk (`ext4.vhdx`), use the `cleanup-local-wsl` skill from inside WSL.

## Guards

- **No elevation, ever.** Not as a fallback either. If a step needs admin, hand it off.
- **Recycle Bin.** It holds user files, not regenerable data. Report its size, and always leave emptying it to
  the user.
- **VS Code running.** `Clear-DevCaches.ps1 -Delete` skips the VS Code step while a `Code` process runs. Report
  that and hand the command off. Don't kill VS Code.
- **Locked files.** The scripts skip files in use and list them at the end. Report them, and don't retry another
  way (no `takeown`, no `handle.exe`, no reboot scheduling).
- **Session end.** `Compress-DockerDisk.ps1` stops Docker and WSL. If this agent runs inside WSL, it would kill the
  agent too. Never run it, and make it the last command handed off.

## Notes

- Requires Windows PowerShell 5.1 (built into Windows 10/11) or PowerShell 7. Nothing else is required.
- Nothing is tied to one machine: every path is a parameter (`-Root`, `-Path`), and the defaults are common
  conventions.
- Deleting a project's `node_modules` means running `pnpm install` / `npm install` again there. `bin`/`obj` come
  back on the next build, and the caches refill on the next restore.
