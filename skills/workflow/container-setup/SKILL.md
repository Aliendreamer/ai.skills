---
name: container-setup
description: "Use when Docker, Podman or Buildah fill the disk, or when a repo's Dockerfiles, .dockerignore or image size need setting up or checking. Limits logs, build cache and old images on the machine; builds with whichever engine works; checks that images are multi-stage, small and carry no .env, appsettings or other config, and shows how to mount that config at runtime. Bundles container-limits.sh, build-image.sh and check-images.sh: limits preview by default, merge and back up. Every sudo step and Docker restart is handed to the user. Trigger terms - docker disk full, docker build cache, daemon.json, docker logs too big, podman prune, buildah, image too big, multi-stage, dockerignore, .env in image, appsettings in image, mount config file."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [docker, podman, buildah, dockerfile, dockerignore, daemon-json, build-cache, multi-stage, image-size, disk, setup]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Container Setup

Two separate jobs. Do the one the user asked for, and offer the other in one line at the end:

- **Machine:** limit what Docker, Podman and Buildah keep on disk. Once per machine.
- **Repo:** build with any engine, and keep images small and free of config. Once per repo, then in CI.

The scripts live next to this SKILL.md: call them by that path (`<skill-dir>` below).

| Script | Does | Who runs it |
| ------ | ---- | ----------- |
| `container-limits.sh` | Previews limits; `--apply-user` writes in the home directory; `--apply-system` writes `daemon.json` and restarts Docker | agent, except `--apply-system` (user, sudo) |
| `build-image.sh` | Builds with Docker, Podman or Buildah, whichever works first | anyone; copied into the repo |
| `check-images.sh` | Checks Dockerfiles, `.dockerignore` and built images | agent and CI |

**Never run `sudo`, restart Docker, or remove a volume, container or tagged image from this skill.**

## Machine: set the limits

| Setting | Default | Option |
| ------- | ------- | ------ |
| Docker: size and number of log files per container | `10m`, 3 files | `--log-max-size`, `--log-max-file` |
| Docker: most the build cache may use | `30GB` | `--max-cache` |
| Docker: disk space to keep free | `50GB`, or 20% of the disk if that is less | `--min-free` |
| Podman: size of a container's log file | `10m` | `--log-max-size` |
| Weekly cleanup: untagged images over 7 days old, and the Podman/Buildah cache | on | `--no-cleanup` |

1. **Preview.** Run `<skill-dir>/container-limits.sh` and show the result. A value that is already set is kept unless
   its option is passed. If the sandbox hides Docker or systemd (`not reachable`, `not available`), say so and give
   the user the same command: their result is the one that counts.
2. **Ask** whether the cache maximum and free space suit them. Leave the other defaults unless they raise them.
3. **Confirm, then apply the user part:** `<skill-dir>/container-limits.sh --apply-user [options]`.
4. **Hand over the system part** when the preview lists it: `<skill-dir>/container-limits.sh --apply-system
   [options]`. First name the running containers it will stop.
5. **Verify.** `<skill-dir>/container-limits.sh --check` exits 0. Containers created earlier keep their old log
   settings until they are recreated.
6. **Report the large unused images** the preview lists, with their `rmi` commands. The user decides; tagged images
   are never cleaned up automatically, so these are usually what still fills a disk.

Docker Desktop and rootless Docker don't read `/etc/docker/daemon.json`. The script says where to set the limits
instead. Podman run as root is not covered. No engine installed: give the install links the script prints and stop.

## Repo: check and fix the images

1. **Check.** Run `<skill-dir>/check-images.sh` in the repo. Look at the `context:` lines first: if one is wrong, the
   rest of that result is too. Set it with a `# check: context=DIR` comment in the Dockerfile.
2. **Find config the script can't know about.** Read how the app loads its config (`AddJsonFile`, `dotenv`,
   `config/`, `settings.toml`, …) and treat every file it reads as app config, whatever its name.
3. **Review each Dockerfile for size:**
   - **Base image.** The runtime image, not the SDK. Then the smaller variants: `-alpine`, `-slim`, .NET
     `-chiseled`, distroless. Check what the app needs first: .NET globalization needs ICU, native modules may need
     glibc, and chiseled and distroless have no shell for health checks or debugging.
   - **Stages.** Build and test in one stage. Copy only the published output into the final one.
   - **Dependencies.** Production only: `npm ci --omit=dev`, `pnpm install --prod`, `pip install --no-cache-dir`.
   - **Layers.** Manifests and install before source, so a code change doesn't reinstall everything. Delete package
     lists in the same `RUN` that downloads them; a later `RUN` doesn't make the image smaller.
   - **Build cache.** `RUN --mount=type=cache,target=…` keeps package caches out of the image.
   - **User and tag.** A non-root `USER`, and a version tag rather than `latest`.
4. **Propose** the edits as one diff: Dockerfile, `.dockerignore`, and the config mount for every file you exclude, so
   the app still starts. For a repo with no `.dockerignore`, start from `<skill-dir>/dockerignore.template`. Wait for
   confirmation.
5. **Offer the scripts.** Copy `build-image.sh`, and `check-images.sh` for CI, into the repo's scripts folder if the
   user agrees. If a file with that name exists, show the diff first.
6. **Measure.** Build before and after with `build-image.sh`, then run `check-images.sh --image NAME` on the result
   and start it once with its config mounted. Report both sizes. If no engine works for you, say the size was not
   measured and give the commands. Never state a saving you did not measure.

The script fails on config and secrets that can reach an image, on a broken or missing `.dockerignore`, and on build
tools in the final stage. Exceptions go in the Dockerfile and need a reason:

```dockerfile
# check: allow=certs/company-ca.crt public CA certificate
# check: allow=/app/certs/company-ca.crt public CA certificate
# check: allow=toolchain this image is the CI builder
# check: dev
```

A path without a leading `/` is a file in the build context. With one, it is the full path inside the image, for
`--image`. An exception never covers another file that only has the same name.

`nginx.conf`, `package.json`, `.csproj` and similar files are allowed: they set up the server or the build, not the
app. `.npmrc` and `nuget.config` are allowed unless they hold a credential.

### Build with any engine

```bash
scripts/build-image.sh -t my-api:1.2.0 -f apps/api/Dockerfile .
ENGINE=podman scripts/build-image.sh -t my-api:1.2.0 .                       # this engine or fail
scripts/build-image.sh -t my-api --secret id=npmrc,src=$HOME/.npmrc .        # a secret only the build sees
```

In the Dockerfile, read that secret with `RUN --mount=type=secret,id=npmrc,target=/root/.npmrc npm ci`.

### Give the container its config at runtime

Mount each file read-only at the **container path where the app reads it**: usually the final stage's `WORKDIR` plus
the file name. The app needs no change.

```bash
docker run \
  --mount type=bind,src="$PWD/config/appsettings.json",dst=/app/appsettings.json,readonly \
  --env-file ./config/.env \
  my-api
```

```yaml
services:
  api:
    image: my-api
    env_file: ./config/.env
    volumes:
      - type: bind
        source: ./config/appsettings.json   # on your machine, never in the image
        target: /app/appsettings.json       # where the app reads it
        read_only: true
        bind:
          create_host_path: false           # a missing file is an error, not an empty folder
```

- **Use `--mount`, not `-v`.** When the host file is missing, `-v` creates an empty folder with its name and the app
  fails in a confusing way. `--mount` stops with an error.
- **`.env`** is passed as environment variables. Mount it like the JSON file only if the app opens it itself.
  `docker run --env-file` keeps quotes as part of the value.
- **Permissions.** The container's user must be able to read the file. With a non-root `USER`, check its mode.
- **SELinux hosts (Fedora, RHEL) with Podman:** add `relabel=shared` to the mount.
- **Changes need a restart.** Many editors replace the file on save, and the container keeps the old one.
- **Front-end builds are different.** Vite and Next write `VITE_*` and `NEXT_PUBLIC_*` values into the bundle at build
  time, so a mount has no effect. They are public anyway: pass them with `--build-arg`. Never pass a secret that way.
- **Keep the real files out of git** when they hold secrets, and commit an example such as `.env.example`.

## Undo

Restore the `daemon.json.bak-*` file and restart Docker. Delete
`~/.config/containers/containers.conf.d/50-container-setup.conf`. Run
`systemctl --user disable --now container-cleanup.timer` and delete the two `container-cleanup.*` unit files.

## Notes

- **Needs** `bash`, coreutils and `python3`. `container-limits.sh --root DIR` is a test mode that uses `DIR/etc` and
  `DIR/$HOME`, with no sudo and no service changes.
- **Podman and Buildah** commands are tested with stand-in programs, not yet on a machine with those engines.
- **Space already used:** `cleanup-local-wsl` frees it. WSL disk and memory limits are in `setup-wsl`.
