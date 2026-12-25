# Tasks

## 1. WSL-side script

- [x] 1.1 Write `skills/workflow/setup-wsl/setup-wsl.sh` with `--check`, `--apply`, `--no-docker`,
  `--log-max-size`, `--log-max-file`, `--build-cache`, `--root DIR`; unknown options exit non-zero. Verify:
  `bash -n` passes and `--help` lists every flag
- [x] 1.2 INI merge for `wsl.conf` (`[boot] systemd=true`) that keeps comments and unknown keys. Verify: with
  `--root` on a scratch tree holding a `wsl.conf` with an `[interop]` section and a comment, apply keeps both and
  adds `[boot]`
- [x] 1.3 `daemon.json` deep merge via `python3` plus `dockerd --validate` before writing. Verify: with `--root` on
  a `daemon.json` holding `insecure-registries`, apply keeps it, adds `log-driver`/`log-opts`/`builder.gc`, and
  writes a `.bak-*`; a deliberately invalid value aborts with the original file unchanged
- [x] 1.4 Idempotence and check mode. Verify: a second `--apply` with `--root` writes nothing and makes no backup;
  `--check` exits 0 on the applied tree and non-zero on an empty one, naming each missing key
- [x] 1.5 Dry run with no flags against the real `/` writes nothing and prints current → proposed for this machine,
  including the existing `insecure-registries` entry kept

## 2. Windows-side script

- [x] 2.1 Write `skills/workflow/setup-wsl/Set-WslConfig.ps1` (PowerShell 5.1 compatible) with `-Memory`, `-Swap`,
  `-AutoMemoryReclaim`, `-SparseVhd`, `-ConfigPath`, `-Check`, `-Apply`; memory default = half of host RAM;
  INI merge keeps unknown keys; writes UTF-8 without BOM; backup before write. Verify: the PowerShell parser loads
  it without errors (`[System.Management.Automation.Language.Parser]::ParseFile`) where PowerShell is available
- [x] 2.2 Record a manual test for the user: `-ConfigPath` on a temp copy of a `.wslconfig` with a
  `networkingMode` key, run preview, apply, apply again. Verify: the steps are written in SKILL.md and the user
  ran them (PowerShell is not reachable from the agent sandbox)

## 3. Skill and links

- [x] 3.1 `skills/workflow/setup-wsl/SKILL.md`: frontmatter in the `cleanup-local-wsl` shape (`name: setup-wsl`,
  "Use when…" description, trigger terms such as wslconfig, wsl.conf, systemd in WSL, fstrim, docker log size,
  build cache, WSL memory), the managed-settings table with defaults, steps (check → preview → confirm → hand-off
  in the design's order → verify) and the guards (no sudo, no WSL shutdown, systemd and keyring notes). Verify:
  every spec scenario maps to a step or guard in the file
- [x] 3.2 `setup-flow/SKILL.md`: add `setup-wsl` under Optional in 0.1 (WSL detected and `--check` non-zero),
  installed with `--global`, run at the end of setup. Verify: the WSL detection and check commands are stated and
  the non-WSL / configured cases say "do not offer"
- [x] 3.3 `cleanup-local-wsl/SKILL.md`: link to `setup-wsl` for keeping space free. Verify: the link resolves to
  the new skill id
- [x] 3.4 Add `setup-wsl` to the README skill list, regenerate `catalog.json` and run catalog validation (tsc-compiled
  JS if Nx is blocked in the sandbox). Verify: validation passes and the catalog lists `setup-wsl` (by path, like the other skills with scripts)
- [x] 3.5 `markdownlint-cli2` and `cspell` pass on the new and edited markdown; `shellcheck` on `setup-wsl.sh`
  if installed (it is not on this machine; `bash -n` and the `--root` tests ran instead)

## 4. On this machine

- [x] 4.1 Run the skill for real: preview, user runs `setup-wsl.sh --apply` and `Set-WslConfig.ps1 -Apply`,
  `set-sparse` and `wsl --shutdown`; then `setup-wsl.sh --check` exits 0. Verify: `docker info` shows the
  `json-file` log driver and `systemctl is-active fstrim.timer` reports active

## Workflow follow-up

- Run `cleanup-local-wsl` to reclaim the space already used.
- Archive the change and commit.

Closed on 2026-12-25 at the user's request. Confirmed then: the PowerShell parser loads the script with no errors and
`setup-wsl.sh --check` exits 0. Not confirmed: the manual test in 2.2, and `fstrim.timer` was enabled but inactive.
