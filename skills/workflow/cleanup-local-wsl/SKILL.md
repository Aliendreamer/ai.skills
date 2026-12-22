---
name: cleanup-local-wsl
description: "Use when the user wants to free disk space on a local WSL dev machine. Measures disk usage, dry-runs the bundled scripts (clean-all.sh, clean-project-builds.sh, clean-dev-tools.sh, clean-nvm.sh, wsl-cleanup.sh, wsl-compact.sh) and shows what would go with sizes. After confirmation it deletes regenerable user-space data itself (node_modules, bin/obj, old nvm Node versions, VS Code server leftovers, Gradle and pnpm caches). Every sudo step and the WSL shutdown/compact step is handed to the user as an exact command. Trigger terms - clean up machine, free disk space, WSL disk full, vhdx too big, node_modules, nvm cleanup."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [wsl, disk, cleanup, node_modules, nvm, vscode-server, pnpm, fstrim, vhdx]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Cleanup Local WSL

Free disk space on a local WSL dev machine with the bundled scripts, then hand the user the steps that return the
space to Windows. The scripts live next to this SKILL.md: call them by that path (`<skill-dir>` below). Don't copy
them anywhere.

**Never run `sudo` from this skill.** Never remove a git clone, prune Docker or shut down WSL from this skill either.
Those steps are always given to the user as exact commands.

| Script | Removes | sudo | Who runs it |
| ------ | ------- | ---- | ----------- |
| `clean-all.sh` | Runs the steps below in order: `git gc` (`--gc-repo`) or removal (`--remove-repo`) of any clones named, then `clean-project-builds.sh` (`--root`) and `clean-dev-tools.sh`, then `fstrim` unless `--no-trim` | only for fstrim | agent with `--delete --no-trim` |
| `clean-project-builds.sh [ROOT]` | `node_modules`, `.next`, and `bin`/`obj` only beside a `.csproj`/`.fsproj`/`.vbproj` (default root `~/projects`) | no | agent |
| `clean-dev-tools.sh` | nvm Node versions except current + newest per major, VS Code server VSIX cache/logs/superseded extensions, Gradle caches, pnpm store prune + older stores, corepack pnpm cache | no | agent (user if inside VS Code) |
| `clean-nvm.sh` | nvm Node versions except current + `default` (strict policy) | no | agent |
| `wsl-cleanup.sh` | yarn/uv/pnpm/npm/NuGet caches, apt, journal; optional `--browsers`, `--docker`; then fstrim | **yes** | user |
| `wsl-compact.sh` | fstrim, then detached PowerShell `wsl --shutdown` + `--set-sparse true` | **yes** | user (ends every WSL session) |

Every deleting script does a dry run by default and deletes only with `--delete`. `wsl-compact.sh` asks for
confirmation itself. Unknown options exit non-zero. Missing optional tools (`nvm`, `pnpm`, `docker`, ...) are
reported and skipped.

## Steps

1. **Measure.** `df -h /` and show the size, used and available space.
2. **Ask before the dry run.**
   - **nvm keep policy.** *Default* keeps the current version and the newest of each major. *Strict* keeps only the
     current version and the `default` alias.
   - **Project root** for build output (default `~/projects`). Ask whether any project's `node_modules` must stay
     because the user is working on it right now.
   - **Large git clones** (optional), e.g. a build-artifact or mirror repo. Ask whether each should be compacted
     (`git gc`, `--gc-repo PATH`) or removed (`--remove-repo PATH`). Offer the largest `.git` folders under the root
     as suggestions (`du -sh <root>/*/.git | sort -rh | head`), not decisions.
3. **Dry run.** Show every item that would go, with sizes and totals:
   - `<skill-dir>/clean-all.sh [--root ROOT] [--gc-repo PATH]... [--remove-repo PATH]...`
   - plus `<skill-dir>/clean-nvm.sh` for the strict policy
   - plus `<skill-dir>/wsl-cleanup.sh` so the user sees what their sudo step will clear

   Long output goes to `"$TMPDIR/cleanup-dry-run.txt"`. Summarize it by section, with the largest items first.
4. **Confirm.** Ask the user to confirm the user-space deletions. Remind them to close any VS Code window connected
   to WSL. If they narrow the scope (keep a project, different root, skip a category), dry-run the narrowed
   scope again and show the new report before asking again. If they decline, skip to step 7 and give all the
   commands for later.
5. **Delete (user space, no sudo).** Run in this order:
   - Strict policy only: `<skill-dir>/clean-nvm.sh --delete`, first, so the orchestrator finds no extra Node
     versions.
   - Full scope: `<skill-dir>/clean-all.sh --delete --no-trim [--root ROOT] [--gc-repo PATH]...`. Never pass
     `--remove-repo` here: removing a clone is handed off.
   - Narrowed scope: call the component scripts instead, e.g. `<skill-dir>/clean-project-builds.sh --delete <ROOT>`,
     `<skill-dir>/clean-dev-tools.sh --delete`. The orchestrator passes `--root` but no exclusions.
6. **Show disk after.** Run `df -h /` again and say how much was freed.
7. **Hand off, in order.** Give each command exactly and say what it does:
   1. `<skill-dir>/wsl-cleanup.sh --delete` (add `--browsers` / `--docker` if wanted): clears package-manager caches
      and apt, vacuums the journal to 200M, then runs fstrim. Needs sudo.
   2. Each clone they want removed: `<skill-dir>/clean-all.sh --delete --no-trim --remove-repo PATH`. It refuses
      while the clone has uncommitted or unpushed work.
   3. If step 1 was skipped: `sudo fstrim -av`.
   4. `<skill-dir>/wsl-compact.sh`: trims, then a detached Windows PowerShell runs `wsl --shutdown` and
      `wsl --manage <distro> --set-sparse true`, so Windows gets the space back. **This closes every WSL
      session, including this agent's and every VS Code remote window.** Save work first.

## Guards

- **No sudo, ever.** Not for apt, journal or fstrim, and not as a fallback when a delete fails.
- **VS Code remote session.** If `TERM_PROGRAM=vscode` or `VSCODE_IPC_HOOK_CLI` is set, the agent is running inside
  VS Code connected to WSL. Don't delete VS Code server files. Run only `clean-project-builds.sh --delete` (and
  `clean-nvm.sh --delete` for strict), and hand off `clean-dev-tools.sh --delete` and any
  `git gc` (`git -C <path> gc --prune=now`). The user runs these from a plain terminal with VS Code closed.
- **Failed delete.** If a delete fails (permissions, sandbox, file in use), report the failure and give the user
  the exact command. Don't retry another way and don't work around the sandbox.
- **Session end.** `wsl-compact.sh` shuts WSL down. Never run it, and make it the last command handed off.

## Notes

- Only `bash` and coreutils are required. `nvm`, `pnpm`, `yarn`, `uv`, `npm`, `dotnet`, `docker`, `sudo` and
  `powershell.exe` (WSL interop) are detected and used when they're there.
- `clean-all.sh` finds its helpers next to itself or on `PATH`, so the scripts also work when run by hand.
- Nothing in the scripts is tied to one team or machine: every path is a flag, and missing tools are skipped.
- For the Windows host itself (temp, caches, Windows Update, Docker Desktop disk), use `cleanup-local-windows`.
- To keep the space free afterwards, use `setup-wsl` (systemd so `fstrim.timer` runs, a sparse VHD, RAM caps) and
  `container-setup` (Docker, Podman and Buildah log, build-cache and image limits).
- Deleting a project's `node_modules` means running `pnpm install` / `npm install` again there. `bin`/`obj` come
  back on the next build.
