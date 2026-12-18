# Proposal

## Why

The skills.sh Snyk audit fails `setup-flow` as CRITICAL. It tells the agent to run an unpinned
`npx -y @aliendreamer/ai-skills` with no prompt, runs Serena from an unpinned git URL, and goes on to
configure the WSL machine. Pinning the store content needs `--ref`. Testing that showed a bug in both
CLIs: `--ref v1.0.0` installs nothing and reports success. GitHub names the tarball's top folder
`ai.skills-1.0.0`, dropping the tag's leading `v`. The CLIs filter on a computed `ai.skills-v1.0.0/`,
which matches no entry.

## What Changes

- Both CLIs (npx `libs/install`, dotnet `Installer`) take the tarball's top-level folder from the archive
  itself instead of computing `<repo>-<ref>`. Any ref works: branch, tag with or without `v`, commit SHA.
- Both CLIs fail with a clear error when the requested item is not in the archive, instead of installing
  an empty folder and reporting success.
- `setup-flow` 0.8.0:
  - It pins the CLI (`@1.0.0`) and the store content (`--ref` = the `v1.0.0` commit).
  - It shows the install command and waits for approval before running it.
  - It pins Serena to `v2.1.0`.
  - It shows a diff before a replace-mode `settings.json` overwrite.
  - It no longer installs or runs `setup-wsl`. On an unconfigured WSL machine it only names the skill and
    the command.
  - It also adds the missing `context-hooks` to the install command.

## Impact

- `libs/install/src/fetch.ts`, `apps/cli-dotnet/AiSkills.Cli/Core/Installer.cs`,
  `apps/cli-dotnet/AiSkills.Cli/Infra/Infrastructure.cs`, and their tests.
- `skills/workflow/setup-flow/SKILL.md`, `catalog.json`.
- Spec `skill-install`: extraction no longer assumes the `<repo>-<ref>/` folder name.
- The open change `add-setup-wsl-skill`: its setup-flow requirement now says setup-flow points to
  `setup-wsl` rather than offering to run it.
