# Proposal

## Why

Container images, build cache and logs grow until the disk is full and the machine stops working. `setup-wsl` limits
this only for Docker and only on WSL, and the key it writes (`defaultKeepStorage`) is a reserved minimum in current
Docker, not a maximum. Podman and Buildah have no automatic limit at all. Images also end up larger than they need to
be, and carry `.env`, `appsettings*.json` and other config that should be supplied when the container starts.

## What Changes

- New skill `skills/workflow/container-setup/` with two jobs: limit what container engines store on the machine, and
  check that a repo's images are small, multi-stage and free of app config.
- `container-limits.sh`: Docker log rotation and build-cache limits (30GB maximum, 50GB kept free), a Podman log size
  limit, and a weekly cleanup timer. It previews by default, merges into existing config and backs it up.
- `build-image.sh`: one build command for a repo that uses Docker, Podman or Buildah, whichever works on the machine.
- `check-images.sh`: checks Dockerfiles, `.dockerignore` and built images, with an exit code CI can use. The agent
  then reviews each Dockerfile for size and proposes changes.
- All app config stays out of images. The skill shows how to mount each file at the container path where the app
  reads it.
- **BREAKING** `setup-wsl` no longer manages `/etc/docker/daemon.json`. Its Docker options are removed and it points
  to `container-setup` instead, so one skill owns that file.

## Capabilities

### New Capabilities

- `container-setup`: how container engines are limited on a machine, how a repo builds images with whichever engine
  is present, and what is checked in Dockerfiles, ignore files and images.

### Modified Capabilities

<!-- None in openspec/specs/. setup-wsl's spec exists only in the active change add-setup-wsl-skill, so its Docker
     requirement is removed there. See design.md, "setup-wsl hands over Docker". -->

## Impact

- New: `skills/workflow/container-setup/` (`SKILL.md`, three scripts, a `.dockerignore` template) and a test script
  under `scripts/`.
- Edited: `skills/workflow/setup-wsl/` (script and `SKILL.md`), `skills/workflow/cleanup-local-wsl/SKILL.md` (link), `README.md`, the generated `catalog.json` and
  `.claude-plugin/marketplace.json`, and the active change `add-setup-wsl-skill`.
- Runtime: `bash`, coreutils, `python3`. Engines and `systemctl` are detected. No new repo dependencies.
