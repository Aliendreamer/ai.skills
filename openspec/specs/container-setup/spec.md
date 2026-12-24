# container-setup Specification

## Purpose

Defines how the container setup skill keeps Docker, Podman and Buildah from filling a machine's disk, how a repo builds
images with whichever engine is present, and how its images are kept small and free of app config.

## Requirements

### Requirement: Limits cover the engines that are installed

The skill SHALL detect Docker, Podman and Buildah and set limits only for those present. It SHALL NOT install an
engine. When none is present it SHALL say so and change nothing.

#### Scenario: Only Docker is installed

- **WHEN** the limits preview runs on a machine with Docker and without Podman or Buildah
- **THEN** it proposes Docker limits and a Docker cleanup, and reports Podman and Buildah as not installed

#### Scenario: No engine is installed

- **WHEN** the limits preview runs on a machine with no engine
- **THEN** it says no engine was found, links the install docs and writes nothing

### Requirement: Docker storage limits

The skill SHALL limit Docker's container logs and build cache. The default limits are three 10MB log files per
container, a 30GB maximum build cache and 50GB of disk kept free. On a disk where 50GB is more than 20% of the total,
the default for free space SHALL be 20% of the disk. Each limit SHALL have an option.

#### Scenario: Large disk

- **WHEN** Docker's data is on a 1TB disk and no limit is set
- **THEN** the preview proposes a 30GB maximum cache and 50GB kept free

#### Scenario: Small disk

- **WHEN** Docker's data is on a 100GB disk and no limit is set
- **THEN** the preview proposes 20GB kept free and says why

#### Scenario: Docker Desktop or rootless Docker

- **WHEN** the Docker install does not read `/etc/docker/daemon.json`
- **THEN** the skill does not write that file, and says where that install keeps its settings

#### Scenario: Docker version without a maximum-cache setting

- **WHEN** the installed Docker does not support the maximum-cache setting
- **THEN** the skill uses the older cache-size setting and says so, rather than writing a setting Docker ignores

### Requirement: Preview, merge and back up

The skill SHALL show each managed setting's current and proposed value before writing. It SHALL keep settings it does
not manage, and keep a managed value that is already set unless the user passes its option. It SHALL back up an
existing file before changing it.

#### Scenario: Existing daemon.json has other settings

- **WHEN** `daemon.json` holds a `runtimes` entry and the user applies the limits
- **THEN** the `runtimes` entry is unchanged and a timestamped backup exists

#### Scenario: Machine is already configured

- **WHEN** every managed setting is set and the user applies again
- **THEN** nothing is written, no backup is made, and the check mode exits 0

#### Scenario: Merged config is invalid

- **WHEN** Docker rejects the merged config
- **THEN** the original file is unchanged and the error is shown

#### Scenario: Existing file holds a credential

- **WHEN** `daemon.json` has mode 600 and a proxy URL with a password
- **THEN** the preview does not print that setting's value, and the written file and its backup keep mode 600

### Requirement: The user runs root steps and Docker restarts

The agent SHALL NOT run `sudo` or restart Docker. It SHALL hand those steps over as one exact command and first name
the running containers that the restart will stop. After confirmation it MAY apply changes limited to the user's own
home directory and user services.

#### Scenario: Containers are running

- **WHEN** the Docker limits are ready to apply and two containers are running
- **THEN** the skill names both, says the restart stops them, and gives the command for the user to run

### Requirement: Weekly cleanup

The skill SHALL offer a weekly scheduled cleanup for the current user's engines. It SHALL remove untagged images older
than 7 days and the Podman and Buildah build cache. It SHALL NOT remove volumes, containers or tagged images.

#### Scenario: Tagged image is not in use

- **WHEN** the cleanup runs and a tagged image has no container
- **THEN** the image is kept

#### Scenario: Engine cannot filter cache by age

- **WHEN** the installed engine cannot limit a cache removal to entries older than 7 days
- **THEN** that whole cache is cleared weekly, and the preview says so before the user confirms

#### Scenario: User services are not available

- **WHEN** the machine has no systemd user services
- **THEN** no timer is installed and the skill gives the cleanup commands to run by hand

### Requirement: Large tagged images are reported

The skill SHALL list the largest tagged images that no container uses, with their sizes and the exact command to
remove each. It SHALL NOT remove them.

#### Scenario: Old tagged images fill the disk

- **WHEN** the user runs the skill and unused tagged images exist
- **THEN** they are listed largest first and none is removed

### Requirement: Build with the engine that works

The build script SHALL use the first engine that works, in the order Docker, Podman, Buildah. It SHALL accept the same
options for all three and apply the same ignore file with each. It SHALL print the engine it chose and the final image
size.

#### Scenario: Docker is installed but not reachable

- **WHEN** the Docker command exists, its daemon cannot be reached and Podman works
- **THEN** the script says Docker was skipped and why, and builds with Podman

#### Scenario: User chooses an engine

- **WHEN** the user sets `ENGINE=podman` and Podman is missing or not working
- **THEN** the script fails with that reason and does not use another engine

#### Scenario: No engine works

- **WHEN** no engine works
- **THEN** the script exits non-zero and gives the reason for each engine

### Requirement: App config never enters an image

The check SHALL fail when app config or a secret can reach a build context or is in any layer of a built image. This
covers `.env` files, every `appsettings*.json`, other known app config names, keys and certificates. Build manifests
and server config such as `nginx.conf` are allowed. A file MAY be allowed by name with a written reason.

#### Scenario: Base appsettings.json reaches the context

- **WHEN** `.dockerignore` does not exclude `appsettings.json`
- **THEN** the check fails and names the file and the ignore line that fixes it

#### Scenario: File is missing from the checkout

- **WHEN** the check runs in CI, where `.env` does not exist, and `.dockerignore` would let it through
- **THEN** the check still fails

#### Scenario: Nested file

- **WHEN** `.dockerignore` contains `.env` but the app has `apps/api/.env` in the same context
- **THEN** the check fails and suggests `**/.env*`

#### Scenario: Example file

- **WHEN** the context contains `.env.example`
- **THEN** the check does not fail because of it

#### Scenario: Secret in the Dockerfile

- **WHEN** a Dockerfile sets a password or token value with `ENV` or `ARG`
- **THEN** the check fails, names the line without printing the value, and points to build secrets

#### Scenario: Build argument copied into the environment

- **WHEN** a Dockerfile declares `ARG NPM_TOKEN` and sets `ENV NPM_TOKEN=$NPM_TOKEN`
- **THEN** the check fails, because the value is stored in the image

#### Scenario: Config outside the working directory

- **WHEN** a built image has `WORKDIR /app` and a layer contains `/srv/other/appsettings.json` or `/root/.ssh/id_rsa`
- **THEN** the check fails and names the path

#### Scenario: Unreadable layer

- **WHEN** a layer of the image is damaged, missing or in a format the check cannot read
- **THEN** the check fails and says the image was not fully checked

#### Scenario: Private key in a library folder

- **WHEN** a layer contains a private key under `/usr/local/lib` or `/usr/share`
- **THEN** the check fails, while public certificates in the same folders pass

#### Scenario: Exception for one file

- **WHEN** `/app/certs/ca.crt` is allowed and the image also contains `/app/private/ca.crt`
- **THEN** the check fails for the second file only

### Requirement: Ignore file is correct

The check SHALL fail when a build context has no ignore file, or when the file excludes something the Dockerfile
copies. It SHALL warn when version-control data, dependencies or build output reach the context, and when different
engines would use different ignore files.

#### Scenario: Needed file is excluded

- **WHEN** a Dockerfile copies `package.json` and the ignore file excludes it
- **THEN** the check fails and names both lines

#### Scenario: Both ignore files exist

- **WHEN** a context has both `.dockerignore` and `.containerignore`
- **THEN** the check warns that Docker and Podman would build from different files

### Requirement: Final stage holds only what runs

The check SHALL fail when a production image's final stage contains a build toolchain. A single stage SHALL be accepted
when nothing is built in it. Development images SHALL be exempt from this rule but not from the config rule.

#### Scenario: Final stage uses an SDK image

- **WHEN** a production Dockerfile's only stage is based on a .NET SDK image
- **THEN** the check fails and says to publish in one stage and run in another

#### Scenario: Runtime-only Node image

- **WHEN** a single `node` stage only installs production packages and copies source
- **THEN** a single stage is accepted

#### Scenario: Nothing is built

- **WHEN** a Dockerfile only copies `nginx.conf` into an nginx image
- **THEN** a single stage is accepted

### Requirement: Agent reviews image size

After the check, the agent SHALL review each Dockerfile for a smaller base image, layer order, leftover packages and
development dependencies. It SHALL show proposed edits and wait for confirmation. It SHALL report sizes before and
after from real builds, and SHALL NOT claim a saving it did not measure.

#### Scenario: Engine is available

- **WHEN** the user confirms a Dockerfile change and an engine works
- **THEN** the agent builds before and after and reports both sizes

#### Scenario: No engine is available

- **WHEN** no engine works for the agent
- **THEN** it proposes the change, says the size was not measured, and gives the commands to measure it

### Requirement: Config is mounted at the container path

For each app config file kept out of an image, the skill SHALL show how to mount it read-only at the path where the
app reads it, for a run command and for compose. It SHALL pass `.env` values as environment variables unless the app
reads the file itself.

#### Scenario: .NET app

- **WHEN** an image has `WORKDIR /app` and the app reads `appsettings.json`
- **THEN** the skill shows a read-only mount to `/app/appsettings.json` in both forms

#### Scenario: Front-end value fixed at build time

- **WHEN** a front-end build reads public values such as `VITE_API_URL`
- **THEN** the skill passes them as build arguments and explains that a mount would have no effect

#### Scenario: Host file is missing

- **WHEN** the user starts the container with the documented mount and the host file does not exist
- **THEN** the start fails with an error naming the path, rather than creating an empty directory there

### Requirement: One skill owns Docker's config

`setup-wsl` SHALL NOT read or write `/etc/docker/daemon.json`. When an engine is installed it SHALL point to
`container-setup`. Its former Docker options SHALL exit non-zero with that pointer.

#### Scenario: Former option is used

- **WHEN** a user runs `setup-wsl.sh --build-cache 20GB`
- **THEN** the script exits non-zero, writes nothing and names `container-setup`

### Requirement: setup-flow points to it

`setup-flow` SHALL mention `container-setup`, with the command to install it, only when a container engine is installed
and the machine is not known to be configured. It SHALL NOT install or run it; the user does.

#### Scenario: Limits already set

- **WHEN** `setup-flow` runs on a machine where `container-setup` is installed and its check exits 0
- **THEN** `setup-flow` does not mention `container-setup`

#### Scenario: No container engine

- **WHEN** `setup-flow` runs on a machine without Docker, Podman and Buildah
- **THEN** `setup-flow` does not mention `container-setup`
