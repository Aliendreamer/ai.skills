# Design

## Context

See proposal.md for the motivation and specs/container-setup/spec.md for the required behavior. The user's own words
for the goal: set up Docker, Podman and Buildah "so you don't crash your machine with images and caching", with images
that are multi-stage and as small as possible, and no config files copied into them.

Facts that shape the design:

- The user's machine: Docker 29.10.2 inside WSL2, a 1TB disk, no Podman or Buildah. Its `daemon.json` has
  `defaultMaxUsedSpace: 30GB`, `defaultMinFreeSpace: 50GB`, `max-size: 10m`, `max-file: 3` and an `nvidia` runtime.
  The user confirmed these limits as the ones to use.
- `setup-wsl.sh` writes `defaultKeepStorage: 20GB`. moby's `daemon/config/builder.go` marks that key deprecated and
  maps it to `defaultReservedSpace`, which is a minimum.
- `dockerd --validate` (29.10.2) answers "configuration OK" for an invented key under `builder.gc`. Validation
  catches broken values and JSON, not unsupported keys.
- The space keys first appear in moby v28.0.0; v27.5.1's `builder.go` has only `defaultKeepStorage`.
- Podman and Buildah have no background cleanup. `podman image prune` removes untagged images and accepts
  `--filter until=`. Its `--build-cache` clears the `RUN --mount=type=cache` data whole: the filter does not reach it
  (`pkg/domain/infra/abi/images.go`). `buildah prune` has only `--all` and `--force`, and always clears that cache.
- `log_size_max` is passed to conmon, whose `--log-size-max` is in bytes.
- Podman and Buildah prefer `.containerignore` over `.dockerignore`. Docker does not read `.containerignore`.
- With `-v`, Docker creates a missing host path as a directory. With `--mount` it reports an error.

House style comes from `setup-wsl` and `cleanup-local-wsl`: scripts sit beside `SKILL.md` and are called by path,
preview by default, and never run `sudo` from the agent.

## Goals / Non-Goals

**Goals:**

- One run limits every engine on the machine, and a second run changes nothing.
- The repo check gives the same answer on a laptop and in CI, with or without an engine.
- Every script can be tested without root and without an engine.

**Non-Goals:**

- Installing engines, Docker Desktop, and Podman run as root.
- Pushing images, multi-architecture builds, Kubernetes manifests and CI pipeline files.
- Rewriting the Dockerfiles in this store's prompts. Running the new check on them is a separate change.
- Windows and macOS machine limits. The build and check scripts should work on macOS but are tested on Linux.

**This fails if** it deletes something the user wanted (a volume, a tagged image), stops containers without warning,
or passes a repo whose image contains config.

## Approaches

The user chose how the repo check works from three options:

- **A. Script only.** Fast and usable in CI, but cannot judge whether an image could be smaller.
- **B. Script plus agent review (chosen).** The script checks facts and works in CI. The agent handles judgement:
  base image, layers, what the app needs at runtime.
- **C. `hadolint` and `dive`.** Less code to maintain, but two more installs, and neither knows the no-config rule.

## Decisions

### Files

| File | Runs from | Purpose |
| ---- | --------- | ------- |
| `SKILL.md` | — | Steps, limits table, review checklist, config mount examples |
| `container-limits.sh` | skill folder | Machine limits and cleanup timer |
| `build-image.sh` | copied into the repo | Build with whichever engine works |
| `check-images.sh` | skill folder, or copied into the repo for CI | Dockerfile, ignore file and image checks |
| `dockerignore.template` | read by the agent | Starting point for a repo with no ignore file |

The two repo scripts are copied only after the user agrees, to `scripts/` unless the repo already keeps scripts
elsewhere. An existing file with the same name is shown as a diff, never overwritten without confirmation.

`SKILL.md` lets the user ask for one job alone. "Check my Dockerfile" must not start a machine setup.

### Machine limits

| Where | Setting | Default | Needs root |
| ----- | ------- | ------- | ---------- |
| `/etc/docker/daemon.json` | `log-driver`, `log-opts` | `json-file`, `10m`, 3 files | yes |
| `/etc/docker/daemon.json` | `builder.gc.enabled`, `defaultMaxUsedSpace` | `true`, `30GB` | yes |
| `/etc/docker/daemon.json` | `builder.gc.defaultMinFreeSpace` | `50GB`, or 20% of the disk if that is less | yes |
| `~/.config/containers/containers.conf.d/50-container-setup.conf` | `[containers] log_size_max` | 10MB | no |
| `~/.config/systemd/user/container-cleanup.{service,timer}` | weekly cleanup | on | no |

- **Free space is capped at 20% of the disk** because on a 100GB disk "keep 50GB free" could clear the cache after
  every build.
- **Version check:** Docker 28 and later get the new keys; older versions get `defaultKeepStorage`.
- **Docker Desktop and rootless Docker** do not read `/etc/docker/daemon.json`. The script detects both, leaves the
  file alone and says where that install keeps its settings.
- **Hand-made choices are respected.** With a `builder.gc.policy` list, Docker ignores the default limits, so the
  script leaves the cache settings alone. With a log driver other than `json-file` or `local`, it adds no size
  options, because Docker rejects them.
- **An existing `defaultKeepStorage`** (written by `setup-wsl`) stays. The script explains it is a minimum, and warns
  if it is higher than the maximum.
- **Podman gets its own drop-in file**, so there is no TOML merge. The log driver isn't changed: with `journald`, the
  journal's own limits apply.
- **Two apply modes:** `--apply-user` (home directory only; the agent may run it after confirmation) and
  `--apply-system` (uses `sudo`, restarts Docker; the user runs it). Also `--check`, `--root DIR` for tests, and an
  option for each limit.
- The daemon.json merge code moves here from `setup-wsl.sh`.

### Weekly cleanup

The timer is a systemd user timer with `Persistent=true`, so a missed run happens at the next login. The commands are
written directly in the service file, because the skill folder may move or be deleted.

- **Docker:** `docker image prune --force --filter until=168h`. Its build cache is already limited by the daemon. If
  the user cannot reach the Docker socket, this line is left out and the preview says so.
- **Podman:** `podman image prune --force --build-cache --filter until=168h`. Podman and Buildah share storage for the
  same user, so this covers both.
- **Buildah without Podman:** `buildah prune --force`.

The user asked for cache older than 7 days. Where the engine has no age filter, the whole cache is cleared weekly:
it can be rebuilt, and leaving it would defeat the purpose. That applies to the mount cache in both engines, and to
untagged images when only Buildah is installed. Docker's cache is limited by size, not by age.

### Build script

`build-image.sh -t NAME[:TAG] [-f FILE] [--target STAGE] [--build-arg K=V] [--secret id=…,src=…] [CONTEXT]`, with
anything after `--` passed to the engine and `--print` to show the command without running it.

- "Works" means the engine answers (`docker info`, `podman info`, `buildah info`), not only that it is installed.
- It finds the ignore file the way Docker does (`<Dockerfile>.dockerignore`, then `.dockerignore`) and passes it to
  Podman and Buildah with `--ignorefile`, so every engine sends the same files.
- Podman and Buildah build with `--format docker` when the Dockerfile has a `HEALTHCHECK`, which the OCI format drops.

### Repo check

`check-images.sh [ROOT] [--image NAME]…` prints `FAIL` and `WARN` lines with file, line and fix. It exits 0 with no
failures, 1 with failures and 2 on wrong usage.

- **Finding the context:** a `# check: context=DIR` comment in the Dockerfile (relative to it), then compose files,
  then the Dockerfile's folder. The output shows which was used, because a wrong context makes the result meaningless.
- **Ignore rules are evaluated in Python**, following Docker's rules (`**`, `!`, last match wins). Building a probe
  image would be exact, but needs an engine and copies the whole context. The tests compare both on the same
  fixtures wherever Docker is available.
- **Two passes:** files that exist, and names that could exist at the context root and in each project folder:
  `.env` and `.env.production`, plus `appsettings.json` and `appsettings.Production.json` when there is a .NET project. The second pass is what makes CI
  correct, since `.env` is not in a checkout.
- **Blocked names:** `.env*` except `.example`, `.sample` and `.template`; `appsettings*.json`;
  `local.settings.json`; `secrets.json`; `application*.yml`, `.yaml` and `.properties`; `config.json`, `.yml`,
  `.yaml` and `.toml` in a project folder; `*.pem`, `*.key`, `*.pfx`, `*.p12`, `*.crt`, `*.cer`; SSH private keys.
  `.npmrc` and `nuget.config` are blocked only when they contain credentials, because builds need them.
- **Build toolchain** means the final stage, or a stage it is based on, uses an SDK image (.NET SDK, Go, Rust, Maven,
  Gradle, a JDK, GCC), runs a compile or bundle command (`dotnet publish`, `go build`, `npm run build`, …), or
  installs compilers without removing them in the same `RUN`. A single Node or Python stage that only installs
  packages passes; the agent's review covers its development dependencies.
- **Exceptions:** `# check: allow=PATH reason` in the Dockerfile, or `allow=toolchain reason`. An exception with no
  reason fails.
- **Development images:** `*.dev.Dockerfile`, or a `# check: dev` comment.
- **`--image`** reads every layer of the saved image, so a file that a later layer deletes is still found. It looks
  at the whole image, not only `WORKDIR`. Only certificates in the system's certificate and library folders, and files
  inside installed packages, are skipped. A private key in those folders still counts. It fails when a layer
  cannot be read to its end, instead of passing an image it did not fully see.
- **Exceptions for `--image`** are full image paths (`allow=/app/certs/ca.crt reason`), because a context path does not
  say where the file lands and a name match would let other files through.
- Secret values are never printed.

### Config at runtime

`SKILL.md` shows `--mount type=bind,…,readonly` and the matching compose `volumes` entry with `type: bind` and
`read_only: true`. The target is the container path, worked out from `WORKDIR` and how the app loads its config. Notes
cover the common surprises: `--env-file` keeps quotes as part of the value, a non-root container user needs read
access to the file, SELinux hosts need a relabel option, and some editors replace a file on save, so the container
needs a restart to see the change.

Front-end tools such as Vite and Next write `VITE_*` and `NEXT_PUBLIC_*` values into the bundle at build time, so a
mount cannot supply them. Those values are public by design and are passed with `--build-arg`, never from an `.env`
file in the image.

### setup-wsl hands over Docker

`setup-wsl` loses its `daemon.json` section and Docker options and moves to version 0.2.0. `setup-flow` pinned an older
commit of `setup-wsl`, which still wrote the Docker settings. A pin needs a pushed commit to point at, so its Phase 3
moved to the new pin, and names `container-setup` too, in a commit of its own after these skills were pushed. Phase 0
keeps its pin, because the skills it installs did not change. On a machine set up from the old pin, `container-setup`
adds the missing maximum.

`setup-wsl`'s spec is still in the active change `add-setup-wsl-skill` and not in `openspec/specs/`, so a delta here
would have nothing to modify. The Docker requirement and its scenarios are removed from that active change instead.
Its open Windows tasks are not affected.

## Risks / Trade-offs

- [Podman and Buildah are not installed on the user's machine] → Test their command lines with stub programs, and mark
  the skill's Podman and Buildah support as untested on a real engine until someone runs it there.
- [Restarting Docker stops running containers] → List them first; only the user runs the restart.
- [Blocking `appsettings.json` stops an app that requires it from starting] → The skill adds the mount in the same
  change that adds the ignore line, and starts the container once when an engine is available.
- [The Python ignore matcher differs from Docker's] → Compare against Docker on shared fixtures.
- [Tagged images can still fill the disk] → They are reported with sizes and removal commands. Deleting them stays the
  user's decision.
- [The blocked list misses an app's own config name] → The agent looks at how the app loads config during its review.

## Migration Plan

Machines set up by `setup-wsl` keep their `daemon.json`; running `container-setup` adds the missing maximum. To undo
the setup, restore the `.bak-*` file and restart Docker, delete the Podman drop-in, and disable the timer.
