# Tasks

## 1. Confirm engine facts

- [x] 1.1 Confirm from upstream docs or source: the first Docker version with `defaultMaxUsedSpace`; which of
  `podman image prune`, `podman image prune --build-cache` and `buildah prune` accept an age filter; the unit of
  `log_size_max`. Verify: design.md states each answer with its source, and nothing is left to confirm

## 2. Machine limits

- [x] 2.1 Write `scripts/test-container-setup.sh` with failing cases for `container-limits.sh` using `--root` and stub
  engines: each engine alone, none, large and small disk, old Docker, existing `runtimes`, hand-set values, invalid
  JSON, second run. Verify: it runs and fails only because the script is missing
- [x] 2.2 Write `container-limits.sh` daemon.json part (preview, `--check`, `--apply-system`, limit options, version
  check, running-container warning), moving the merge code from `setup-wsl.sh`. Verify: its cases pass
- [x] 2.3 Add the user part (`--apply-user`): Podman drop-in, cleanup service and timer, manual commands when user
  services are missing, report of large unused tagged images. Verify: its cases pass, and the generated service holds
  no command that removes volumes, containers or tagged images
- [x] 2.4 Preview on this machine. Verify: nothing is written, and the current 30GB/50GB and log settings show as kept

## 3. Build script

- [x] 3.1 Add failing cases, then write `build-image.sh`: engine order, `ENGINE` override, unreachable daemon, no
  engine, ignore file passed to Podman and Buildah, `HEALTHCHECK` format, `--print`. Verify: its cases pass

## 4. Repo check

- [x] 4.1 Add failing fixtures for the ignore matcher and config rules: nested `.env`, `!` exceptions, missing files,
  `.env.example`, `.npmrc` with and without a token, `allow` with and without a reason. Then write that part of
  `check-images.sh`. Verify: fixtures pass and no secret value appears in any output
- [x] 4.2 Add failing fixtures, then the Dockerfile rules: excluded `COPY` source, missing ignore file, both ignore
  files, SDK final stage, nginx single stage, dev images, secret in `ENV`/`ARG`, context lookup. Verify: fixtures pass
- [x] 4.3 Add `--image`. Verify: stub-engine cases pass; with a real Docker, a fixture image holding
  `/app/appsettings.json` fails and a clean one passes
- [x] 4.4 Compare the matcher with Docker's own result on the fixtures. Verify: identical file lists, or the test
  reports that it was skipped because no Docker was reachable

## 5. Skill and links

- [x] 5.1 Write `SKILL.md` and `dockerignore.template`: separate machine and repo jobs, limits table, review checklist,
  config mounts for run and compose. Verify: every spec scenario maps to a script case or a step
- [x] 5.2 Remove the Docker part from `setup-wsl` (script, `SKILL.md`, version 0.2.0), with its old options pointing
  to `container-setup`; drop the Docker requirement from the active change `add-setup-wsl-skill`. Verify:
  `setup-wsl.sh --build-cache 20GB` exits non-zero and names the new skill; both changes pass `openspec validate`
- [x] 5.3 Update the `cleanup-local-wsl` link and the README list; regenerate the
  catalog. Verify: catalog validation, markdownlint and prettier pass

## 6. Whole-skill check

- [x] 6.1 Run the full test script and the skill's repo check against a sample .NET app and a sample Node app. Verify:
  seeded problems are all reported, and the fixed versions pass

## Workflow follow-up

- Run the skill's Podman and Buildah parts on a machine that has them.
- At the next release, move the `setup-wsl` pin in `setup-flow` and point its Phase 3 to `container-setup` too.
- Archive the change and commit when the user asks.
