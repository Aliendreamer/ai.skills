#!/usr/bin/env bash
# Tests for skills/workflow/container-setup, run in throwaway folders with stub engines (no root, no real engine).
# Usage: bash scripts/test-container-setup.sh [limits|build|check|samples|parity]...   (default: all)
# parity compares the ignore matcher with a real Docker and is skipped when none is reachable.
# shellcheck disable=SC2016  # stub bodies and fixtures are meant to stay unexpanded
set -u

SKILL=$(CDPATH='' cd -- "$(dirname -- "$0")/../skills/workflow/container-setup" 2> /dev/null && pwd) ||
    { echo "skills/workflow/container-setup not found" >&2; exit 1; }
REAL_PATH=$PATH
WORK=$(mktemp -d)
trap 'chmod -R u+w "$WORK"; rm -r "$WORK" < /dev/null' EXIT
failures=0
count=0
OUT='' CODE=0

# A PATH with ordinary tools and no container engine, so only the stubs are ever seen.
TOOLS="$WORK/tools"
mkdir -p "$TOOLS"
for t in awk basename bash cat chmod cp cut date diff dirname env find getent grep head id install ln mkdir mktemp \
    mv ps python3 rm sed sh sort tail tar timeout touch tr uname wc xargs; do
    p=$(command -v "$t") && ln -s "$p" "$TOOLS/$t"
done

# new_case — fresh folder, stub dir and home.
new_case() {
    count=$((count + 1))
    CASE="$WORK/case $count"
    STUBS="$WORK/stubs$count"
    ROOT="$CASE/root"
    LOG="$WORK/log$count"
    mkdir -p "$CASE" "$STUBS" "$ROOT"
    : > "$LOG"
    export HOME=/home/tester USER=tester
}
# stub NAME BODY — a fake command; every call is logged.
stub() {
    printf '#!/usr/bin/env bash\nprintf "%%s\\n" "%s $*" >> "%s"\n%s\n' "$1" "$LOG" "$2" > "$STUBS/$1"
    chmod +x "$STUBS/$1"
}
disk() { stub df "printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/x $(($1 * 1000 * 1000)) 1 1 1%% /\n'"; }
docker_stub() { # docker_stub VERSION [info-output]
    stub dockerd "case \$1 in --version) echo 'Docker version $1, build x' ;; --validate) python3 -c 'import json,sys; json.load(open(sys.argv[1]))' \"\$3\" ;; esac"
    stub docker "case \"\$1\" in
  --version) echo 'Docker version $1, build x' ;;
  info) echo '${2:-Ubuntu|name=seccomp}' ;;
  ps) [[ \"\$*\" == *-a* ]] && echo c1 || printf 'web\ndb\n' ;;
  inspect) echo sha256:used ;;
  images) printf 'sha256:used\nsha256:big\nsha256:small\n' ;;
  image) [[ \$2 == inspect ]] && printf '900 sha256:small app:old\n5000000000 sha256:big big:1\n7000000000 sha256:used used:1\n' ;;
esac"
}
user_systemd() { stub systemctl "exit 0"; }
run() { OUT=$(PATH="$STUBS:$TOOLS" "$@" 2>&1); CODE=$?; }
check() { # check <description> <command...>
    local name=$1
    shift
    if "$@"; then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n     code=%s\n%s\n' "$name" "$CODE" "$(printf '%s\n' "$OUT" | sed 's/^/     | /')"
        failures=$((failures + 1))
    fi
}
has() { [[ "$OUT" == *"$1"* ]]; }
lacks() { [[ "$OUT" != *"$1"* ]]; }
code() { [ "$CODE" = "$1" ]; }
logged() { grep -qF -- "$1" "$LOG"; }
not_logged() { ! grep -qF -- "$1" "$LOG"; }
json() { python3 -c 'import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split("/"): d=d.get(k) if isinstance(d,dict) else None
sys.exit(0 if json.dumps(d)==sys.argv[3] else 1)' "$DJ" "$1" "$2"; }
file_has() { grep -qF -- "$2" "$1"; }
file_lacks() { [ -f "$1" ] && ! grep -qE -- "$2" "$1"; }
no_file() { [ ! -e "$1" ]; }
no_backup() { ! compgen -G "$1.bak-*" > /dev/null; }
mode_is() { [ "$(stat -c %a "$2")" = "$1" ]; }
has_backup() { compgen -G "$1.bak-*" > /dev/null; }

test_limits() {
    local L="$SKILL/container-limits.sh" unit
    echo "== container-limits.sh"
    new_case; disk 1000; docker_stub 29.1.0; user_systemd
    DJ="$ROOT/etc/docker/daemon.json"; mkdir -p "$ROOT/etc/docker"
    printf '{"runtimes":{"nvidia":{"path":"x"}}}' > "$DJ"
    run bash "$L" --root "$ROOT"
    check "preview exits 0" code 0
    check "preview proposes 30GB" has '"30GB"'
    check "preview proposes 50GB free" has '"50GB"'
    check "preview writes nothing" no_backup "$DJ"
    check "preview names containers a restart stops" has 'web, db'
    check "preview reports podman missing" has 'Podman: not installed'
    check "large unused image reported" has 'docker rmi big:1'
    check "used image not reported" lacks 'used:1'
    run bash "$L" --root "$ROOT" --check
    check "check exits 1 before apply" code 1
    run bash "$L" --root "$ROOT" --apply-system
    check "apply-system exits 0" code 0
    check "runtimes kept" json runtimes/nvidia/path '"x"'
    check "max cache written" json builder/gc/defaultMaxUsedSpace '"30GB"'
    check "min free written" json builder/gc/defaultMinFreeSpace '"50GB"'
    check "log size written" json log-opts/max-size '"10m"'
    check "no keepStorage on new docker" json builder/gc/defaultKeepStorage null
    check "backup made" has_backup "$DJ"
    check "apply-system leaves home alone" no_file "$ROOT/home/tester"
    run bash "$L" --root "$ROOT" --apply-user
    unit="$ROOT/home/tester/.config/systemd/user/container-cleanup.service"
    check "apply-user exits 0" code 0
    check "docker cleanup by age" file_has "$unit" 'image prune --force --filter until=168h'
    check "cleanup never touches volumes, containers or tagged images" file_lacks "$unit" 'volume|container prune|system prune|--all|-a( |$)'
    check "timer is persistent" file_has "${unit%.service}.timer" 'Persistent=true'
    run bash "$L" --root "$ROOT" --check
    check "check exits 0 after both applies" code 0
    find "$ROOT" -name '*.bak-*' -exec rm {} +
    run bash "$L" --root "$ROOT" --apply-system
    check "second apply says nothing to change" has 'Nothing to change'
    check "second apply makes no backup" no_backup "$DJ"

    new_case; disk 100; docker_stub 29.1.0; user_systemd
    run bash "$L" --root "$ROOT"
    check "small disk: 20GB free" has 'defaultMinFreeSpace: (unset) -> "20GB"'
    check "small disk: says why" has '20% of'

    new_case; disk 1000; docker_stub 27.5.1; user_systemd; DJ="$ROOT/etc/docker/daemon.json"
    run bash "$L" --root "$ROOT" --apply-system
    check "old docker uses defaultKeepStorage" json builder/gc/defaultKeepStorage '"30GB"'
    check "old docker gets no unsupported key" json builder/gc/defaultMaxUsedSpace null
    check "old docker is explained" has 'older than 28'

    new_case; disk 1000; docker_stub 29.1.0; user_systemd
    DJ="$ROOT/etc/docker/daemon.json"; mkdir -p "$ROOT/etc/docker"
    printf '{"log-opts":{"max-size":"50m"},"builder":{"gc":{"defaultKeepStorage":"40GB"}}}' > "$DJ"
    run bash "$L" --root "$ROOT" --apply-system
    check "hand-set value kept" json log-opts/max-size '"50m"'
    check "minimum above maximum is warned about" has 'higher than the maximum'
    run bash "$L" --root "$ROOT" --apply-system --log-max-size 5m
    check "option overrides a set value" json log-opts/max-size '"5m"'

    new_case; disk 1000; docker_stub 29.1.0; user_systemd
    DJ="$ROOT/etc/docker/daemon.json"; mkdir -p "$ROOT/etc/docker"
    printf '{"log-driver":"journald","builder":{"gc":{"policy":[{"all":true}]}}}' > "$DJ"
    run bash "$L" --root "$ROOT" --apply-system
    check "no size options for journald" json log-opts null
    check "own gc policy left alone" json builder/gc/defaultMaxUsedSpace null

    new_case; disk 1000; docker_stub 29.1.0; user_systemd
    DJ="$ROOT/etc/docker/daemon.json"; mkdir -p "$ROOT/etc/docker"
    printf '{"proxies":{"http-proxy":"http://user:hunter2@proxy:80"}}' > "$DJ"; chmod 600 "$DJ"
    run bash "$L" --root "$ROOT"
    check "preview does not print other settings" lacks 'hunter2'
    check "preview says other settings are kept" has 'proxies'
    run bash "$L" --root "$ROOT" --apply-system
    check "apply does not print other settings" lacks 'hunter2'
    check "other settings kept" json proxies/http-proxy '"http://user:hunter2@proxy:80"'
    check "file mode kept" mode_is 600 "$DJ"
    check "backup mode kept" mode_is 600 "$DJ".bak-*
    new_case; disk 1000; docker_stub 29.1.0; user_systemd; DJ="$ROOT/etc/docker/daemon.json"
    run bash "$L" --root "$ROOT" --apply-system
    check "new file is readable" mode_is 644 "$DJ"

    new_case; disk 1000; docker_stub 29.1.0; user_systemd
    DJ="$ROOT/etc/docker/daemon.json"; mkdir -p "$ROOT/etc/docker"; printf '{broken' > "$DJ"
    run bash "$L" --root "$ROOT" --apply-system
    check "invalid JSON fails" code 1
    check "invalid JSON untouched" file_has "$DJ" '{broken'

    new_case; disk 1000; docker_stub 29.1.0; user_systemd; DJ="$ROOT/etc/docker/daemon.json"
    stub dockerd "[[ \$1 == --version ]] && echo 'Docker version 29.1.0' || { echo 'bad config'; exit 1; }"
    run bash "$L" --root "$ROOT" --apply-system
    check "rejected config fails" code 1
    check "rejected config not written" no_file "$DJ"
    check "rejection shown" has 'bad config'

    for kind in 'Docker Desktop|name=seccomp' 'Ubuntu|name=seccomp name=rootless'; do
        new_case; disk 1000; docker_stub 29.1.0 "$kind"; user_systemd; DJ="$ROOT/etc/docker/daemon.json"
        run bash "$L" --root "$ROOT" --apply-system
        check "daemon.json not written for: $kind" no_file "$DJ"
        check "explained for: $kind" has 'does not read'
    done

    new_case; disk 1000; stub podman 'exit 0'; stub buildah 'exit 0'; user_systemd
    run bash "$L" --root "$ROOT" --apply-user
    unit="$ROOT/home/tester/.config/systemd/user/container-cleanup.service"
    check "podman log limit in bytes" file_has "$ROOT/home/tester/.config/containers/containers.conf.d/50-container-setup.conf" 'log_size_max = 10485760'
    check "podman cleanup" file_has "$unit" 'podman image prune --force --build-cache --filter until=168h'
    check "buildah covered by podman" file_lacks "$unit" 'buildah prune'
    check "whole-cache clearing is stated" has 'cleared whole'
    check "no docker line without docker" file_lacks "$unit" 'docker'

    new_case; disk 1000; stub podman 'exit 0'; user_systemd
    mkdir -p "$ROOT/home/tester/.config/containers"
    printf '[containers]\nlog_size_max = 999999\n' > "$ROOT/home/tester/.config/containers/containers.conf"
    run bash "$L" --root "$ROOT" --apply-user
    check "own podman log limit kept" no_file "$ROOT/home/tester/.config/containers/containers.conf.d/50-container-setup.conf"

    new_case; disk 1000; stub buildah '[[ $1 == images || $1 == containers ]] && echo "[]"; exit 0'; user_systemd
    run bash "$L" --root "$ROOT" --apply-user
    check "buildah alone" file_has "$ROOT/home/tester/.config/systemd/user/container-cleanup.service" 'buildah prune --force'

    new_case; disk 1000; docker_stub 29.1.0; user_systemd; stub getent 'echo docker:x:999:'
    stub docker "[[ \$1 == info ]] && { echo '|'; exit 1; }; [[ \$1 == --version ]] && echo 'Docker version 29.1.0'"
    run bash "$L" --root "$ROOT"
    check "unreachable daemon is reported" has 'not reachable from here'
    check "unreachable daemon: user told how to list containers" has 'docker ps'
    check "unreachable daemon: no docker cleanup scheduled" lacks 'image prune'

    new_case; disk 1000; docker_stub 29.1.0; stub systemctl 'exit 1'
    run bash "$L" --root "$ROOT" --apply-user
    check "no user services: no timer" no_file "$ROOT/home/tester/.config/systemd"
    check "no user services: manual command" has 'docker image prune --force --filter until=168h'

    new_case; disk 1000
    run bash "$L" --root "$ROOT"
    check "no engine: exit 0" code 0
    check "no engine: says so" has 'No container engine found'
    run bash "$L" --root "$ROOT" --bogus
    check "unknown option fails" code 2
}

test_build() {
    local B="$SKILL/build-image.sh"
    echo "== build-image.sh"
    app() { mkdir -p "$CASE/app"; printf 'FROM scratch\n%s\n' "${1:-}" > "$CASE/app/Dockerfile"; printf '**/.env*\n' > "$CASE/app/.dockerignore"; }
    engine() { stub "$1" "case \$1 in info) exit ${2:-0} ;; image) echo 12345678 ;; images) echo '12.3 MB' ;; esac"; }

    new_case; app; engine docker; engine podman; engine buildah
    run bash "$B" -t demo:1 --build-arg A='x y' --target final "$CASE/app"
    check "docker preferred" logged "docker build"
    check "podman not used" not_logged "podman build"
    check "options passed" logged "--build-arg A=x y --target final"
    check "engine printed" has 'Engine: docker'
    check "size printed" has '12.3 MB'

    new_case; app; engine docker 1; engine podman
    run bash "$B" -t demo "$CASE/app"
    check "falls back to podman" logged "podman build"
    check "says docker was skipped" has 'Docker skipped'
    check "podman gets the docker ignore file" logged "--ignorefile $CASE/app/.dockerignore"

    new_case; app; engine buildah; printf 'x\n' > "$CASE/app/Dockerfile.dockerignore"
    run bash "$B" -t demo "$CASE/app"
    check "buildah used when alone" logged "buildah build"
    check "Dockerfile-specific ignore file wins" logged "--ignorefile $CASE/app/Dockerfile.dockerignore"
    check "no format flag without healthcheck" not_logged "--format docker"

    new_case; app 'HEALTHCHECK CMD true'; engine podman
    run bash "$B" -t demo "$CASE/app"
    check "healthcheck keeps docker format" logged "--format docker"

    new_case; app; engine docker; engine podman 1
    run env ENGINE=podman bash "$B" -t demo "$CASE/app"
    check "chosen engine not working fails" code 1
    check "chosen engine: no fallback" not_logged "docker build -f"
    run env ENGINE=nerdctl bash "$B" -t demo "$CASE/app"
    check "unknown engine fails" code 2

    new_case; app; engine docker 1
    run bash "$B" -t demo "$CASE/app"
    check "no working engine fails" code 1
    check "reason for each engine" has 'Buildah: not installed'

    new_case; app; engine docker
    run bash "$B" --print -t demo "$CASE/app" -- --no-cache
    check "--print shows the command" has '--no-cache'
    check "--print builds nothing" not_logged "docker build -f"
    run bash "$B" "$CASE/app"
    check "tag is required" code 2
    stub docker '[[ $1 == build ]] && exit 7; exit 0'
    run bash "$B" -t demo "$CASE/app"
    check "build failure is passed on" code 7
}
# put FILE CONTENT — write a file in the case's repo. repo = CASE/repo.
put() { mkdir -p "$(dirname "$CASE/repo/$1")"; printf '%s\n' "$2" > "$CASE/repo/$1"; }
IGNORE_ALL='.git
**/node_modules
**/bin
**/obj
**/.env*
!**/.env.example
**/appsettings*.json'
RUNTIME='FROM node:24-alpine
WORKDIR /app
COPY package.json ./
RUN npm ci --omit=dev
COPY src src'
node_app() { new_case; put Dockerfile "${1:-$RUNTIME}"; put .dockerignore "${2:-$IGNORE_ALL}"; put package.json '{}'; put src/a.js 1; }
ci() { run bash "$SKILL/check-images.sh" "$@" "$CASE/repo"; }

test_check() {
    echo "== check-images.sh"
    node_app; ci
    check "clean app passes" code 0
    node_app "$RUNTIME
RUN npm install build-tools"; ci
    check "a package named build-tools is not a build" code 0
    node_app "$RUNTIME
RUN pnpm run build:prod"; ci
    check "a build:prod script is a build" has 'build toolchain'
    node_app; ci
    check "context is shown" has 'context: .'

    node_app "$RUNTIME" '.git
**/node_modules'; ci
    check "missing .env in checkout still fails" code 1
    check "suggests the ignore line" has '**/.env*'
    check "node app is not asked about appsettings" lacks 'appsettings'

    node_app "$RUNTIME" '.git
**/node_modules
.env*'; put api/.env 'SECRET=hunter2'; ci
    check "nested .env fails" has 'api/.env'
    check "secret value never printed" lacks 'hunter2'

    node_app; put .env.example 'A='; ci
    check ".env.example is fine" code 0

    node_app 'FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app
COPY out .' '.git
**/bin
**/obj
**/.env*'; put api/api.csproj '<Project/>'; put api/appsettings.json '{}'; ci
    check "base appsettings.json fails" has 'api/appsettings.json'
    check "appsettings fix given" has '**/appsettings*.json'

    node_app; put certs/tls.key k; put src/id_rsa k; put src/tls.crt k; put src/monkey.js k; ci
    check "private key fails" has 'certs/tls.key'
    check "ssh key fails" has 'src/id_rsa'
    check "certificate fails" has 'src/tls.crt'
    check "monkey.js is not a key" lacks 'monkey'

    node_app; put .npmrc 'minimum-release-age=1'; ci
    check ".npmrc without a token passes" code 0
    put .npmrc '//registry.npmjs.org/:_authToken=${NPM_TOKEN}'; ci
    check ".npmrc with a variable passes" code 0
    put .npmrc '//registry.npmjs.org/:_authToken=npm_abc123'; ci
    check ".npmrc with a token fails" code 1
    check "token not printed" lacks 'npm_abc123'

    node_app "# check: allow=certs/ca.crt public company CA
$RUNTIME"; put certs/ca.crt x; ci
    check "allow with a reason passes" code 0
    node_app "# check: allow=certs/ca.crt
$RUNTIME"; put certs/ca.crt x; ci
    check "allow without a reason fails" has 'needs a reason'

    node_app "$RUNTIME
COPY .env.production ./"; put .env.production A=1; ci
    check "copying a config file fails" has 'Dockerfile:6'
    node_app 'FROM nginx:1.27-alpine
COPY files/nginx.conf /etc/nginx/nginx.conf' "$IGNORE_ALL"; put files/nginx.conf x; ci
    check "nginx.conf in one stage passes" code 0

    node_app "$RUNTIME" "$IGNORE_ALL
package*.json"; ci
    check "needed file excluded fails" code 1
    check "names both lines" has '.dockerignore:8'
    node_app; rm "$CASE/repo/.dockerignore"; ci
    check "missing ignore file fails" has 'no .dockerignore'
    node_app; put .containerignore x; ci
    check "both ignore files warn" has 'WARN'
    check "both ignore files do not fail" code 0
    node_app "$RUNTIME" '**/.env*'; ci
    check "node_modules warning" has 'node_modules'

    node_app 'FROM mcr.microsoft.com/dotnet/sdk:10.0
WORKDIR /src
COPY . .
RUN dotnet publish -o /app'; ci
    check "SDK final stage fails" has 'build toolchain'
    node_app 'FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
COPY src src
RUN dotnet publish -o /app
FROM mcr.microsoft.com/dotnet/aspnet:10.0
COPY --from=build /app /app'; ci
    check "multi-stage passes" code 0
    node_app 'FROM node:24 AS base
RUN npm run build
FROM base
CMD ["node"]'; ci
    check "final stage based on a build stage fails" has 'build toolchain'
    node_app 'ARG IMG=golang:1.25
FROM ${IMG}'; ci
    check "base image from ARG resolved" has 'build toolchain'
    node_app 'FROM python:3.14-slim
RUN apt-get update && \
    apt-get install -y build-essential && \
    pip install -r r.txt'; ci
    check "leftover compilers fail" has 'Dockerfile:2'
    node_app 'FROM python:3.14-alpine
RUN apk add --no-cache --virtual .b build-base && pip install x && apk del .b'; ci
    check "compilers removed in the same RUN pass" code 0
    node_app "$RUNTIME"; mv "$CASE/repo/Dockerfile" "$CASE/repo/web.dev.Dockerfile"
    printf 'RUN npm run build\n' >> "$CASE/repo/web.dev.Dockerfile"; ci
    check "dev image exempt from the stage rule" code 0
    put .env A=1; put .dockerignore '**/node_modules'; ci
    check "dev image not exempt from the config rule" code 1

    node_app "$RUNTIME
ENV DB_PASSWORD=hunter2"; ci
    check "secret in ENV fails" has 'Dockerfile:6'
    check "secret in ENV not printed" lacks 'hunter2'
    check "points to build secrets" has '--secret'
    node_app "$RUNTIME
ENV TOKEN_FILE=/run/secrets/t TOKEN_COUNT=5"; ci
    check "secret file path is fine" code 0
    node_app "$RUNTIME
ARG NPM_TOKEN
ENV NPM_TOKEN=\$NPM_TOKEN"; ci
    check "build argument copied into ENV fails" has 'ENV NPM_TOKEN puts'
    node_app "$RUNTIME
ENV API_KEY=\${API_KEY:-hunter2}"; ci
    check "default value in ENV fails" has 'ENV API_KEY puts'
    check "default value not printed" lacks 'hunter2'
    node_app "$RUNTIME
ENV API_KEY=\$UNDECLARED"; ci
    check "reference to nothing is empty, so fine" code 0

    node_app; mkdir -p "$CASE/repo/docker"; mv "$CASE/repo/Dockerfile" "$CASE/repo/docker/api.Dockerfile"
    put docker/compose.yml 'services:
  api:
    build:
      context: ..
      dockerfile: docker/api.Dockerfile'; ci
    check "context from compose" has 'context: . (from docker/compose.yml)'
    check "compose context passes" code 0
    rm "$CASE/repo/docker/compose.yml"
    sed -i '1i # check: context=..' "$CASE/repo/docker/api.Dockerfile"; ci
    check "context from comment" has 'context: . (from comment)'

    node_app "$RUNTIME" '**/node_modules'; cp "$CASE/repo/Dockerfile" "$CASE/repo/b.Dockerfile"; ci
    check "shared context problems are pointed to" has 'more listed above'
    check "shared context problems counted once" has '1 failed'

    new_case; mkdir -p "$CASE/repo"; ci
    check "no Dockerfile is a usage error" code 2

    # --image: a saved image with two layers; the second deletes the config file, which must still be found.
    node_app
    python3 - "$WORK/bad.tar" bad "$WORK/good.tar" good <<'PY'
import io, json, sys, tarfile
def add(t, name, data):
    i = tarfile.TarInfo(name); i.size = len(data); t.addfile(i, io.BytesIO(data))
def layer(*names):
    b = io.BytesIO()
    with tarfile.open(fileobj=b, mode="w") as t:
        for n in names: add(t, n, b"x")
    return b.getvalue()
for path, kind in zip(sys.argv[1::2], sys.argv[2::2]):
    with tarfile.open(path, "w") as t:
        env = ["API_KEY=zzz"] if kind == "bad" else ["PATH=/bin"]
        add(t, "blobs/sha256/c", json.dumps({"config": {"WorkingDir": "/app", "Env": env}, "rootfs": {}}).encode())
        names = ["app/server.js", "etc/ssl/cert.pem", "app/node_modules/x/test.key"]
        add(t, "blobs/sha256/1", layer(*names, *(["app/appsettings.json"] if kind == "bad" else [])))
        add(t, "blobs/sha256/2", layer("app/.wh.appsettings.json"))
        add(t, "manifest.json", json.dumps([{"Config": "blobs/sha256/c", "Layers": ["blobs/sha256/1", "blobs/sha256/2"]}]).encode())
PY
    stub docker "case \$1 in info) exit 0 ;; image) echo 52428800 ;; save) cat \"$WORK/\$2.tar\" ;; esac"
    ci --image bad
    check "config in an image layer fails" has '/app/appsettings.json'
    check "base image certificates ignored" lacks 'cert.pem'
    check "packages' own files ignored" lacks 'test.key'
    check "secret in image environment fails" has 'API_KEY'
    check "image secret not printed" lacks 'zzz'
    check "image size shown" has '52.4 MB'
    ci --image good
    check "clean image passes" code 0

    saves() { stub docker "case \$1 in info) exit 0 ;; image) echo 52428800 ;; save) cat \"$WORK/\$2.tar\" ;; esac"; }
    # image NAME WORKDIR ENTRY... : a saved image with one layer. ENTRY is PATH or PATH=CONTENT.
    # LAYER=broken|cut|gzip|zstd|members|header|after|noend|xz|missing|empty changes how that layer is stored.
    image() {
        LAYER=${LAYER:-} python3 - "$WORK/$1.tar" "${@:2}" <<'PY'
import gzip, io, json, lzma, os, sys, tarfile
def add(t, name, data):
    i = tarfile.TarInfo(name); i.size = len(data); t.addfile(i, io.BytesIO(data))
how, b = os.environ["LAYER"], io.BytesIO()
if how == "zstd": from compression import zstd
with tarfile.open(fileobj=b, mode="w") as t:
    for e in sys.argv[3:]:
        n, _, c = e.partition("=")
        add(t, n, (c or "x").encode())
data = b.getvalue()
data = {"broken": b"\x28\xb5\x2f\xfd" + b"z" * 2000, "gzip": gzip.compress(data), "cut": gzip.compress(data)[:-40], "xz": lzma.compress(data),
        # One gzip member per file, as eStargz layers have. Each file here is a header block and a content block.
        "members": b"".join(gzip.compress(data[i:i + 1024]) for i in range(0, len(data), 1024)),
        "header": data[:1024] + b"\x01" * 512 + data[1536:],     # the second file's header is damaged
        "after": data + data,                                    # a second archive behind the end marker
        "noend": data[:1024 * len(sys.argv[3:])]}.get(how, data)  # no end marker, which Docker accepts
if how == "zstd": data = zstd.compress(data)
ids = ["sha256:1", "sha256:2", "sha256:2"] if how == "empty" else ["sha256:1"]
with tarfile.open(sys.argv[1], "w") as t:
    add(t, "blobs/sha256/c", json.dumps({"os": "linux", "config": {"WorkingDir": sys.argv[2]}, "rootfs": {"diff_ids": ids}}).encode())
    if how != "missing": add(t, "blobs/sha256/1", data)
    if how == "empty":
        e = io.BytesIO(); tarfile.open(fileobj=e, mode="w").close(); add(t, "blobs/sha256/2", e.getvalue())
        # What buildx attaches: a config for no platform, whose layer is JSON.
        add(t, "blobs/sha256/a", json.dumps({"os": "unknown", "config": {}, "rootfs": {"diff_ids": ["sha256:9"]}}).encode())
        add(t, "blobs/sha256/9", b'{"_type":"in-toto"}')
    add(t, "VERSION", b"1.0")
PY
    }
    for how in broken cut missing; do
        LAYER=$how image "$how" /app app/server.js; ci --image "$how"
        check "layer $how: fails" code 1
        check "layer $how: says why" has 'could not be read'
    done
    LAYER=gzip image gz /app app/.env; ci --image gz
    check "compressed layer is read" has '/app/.env'
    for how in members xz noend; do
        LAYER=$how image "$how" /app app/server.js app/.env; ci --image "$how"
        check "layer $how: read to the end" has '/app/.env'
        check "layer $how: counts as read" lacks 'could not be read'
    done
    for how in header after; do
        LAYER=$how image "$how" /app app/server.js app/.env; ci --image "$how"
        check "layer $how: fails" has 'could not be read'
    done
    if python3 -c 'import compression.zstd' 2> /dev/null; then
        LAYER=zstd image zstd /app app/server.js app/.env; ci --image zstd
        check "layer zstd: read to the end" has '/app/.env'
    fi
    LAYER=empty image empty /app app/server.js; ci --image empty
    check "empty, repeated and attestation layers are fine" code 0

    image spread /app srv/other/appsettings.json root/.ssh/id_rsa root/.env etc/nginx/certs/site.key usr/share/nginx/html/.env \
        '{odd}/x' "etc/ssl/private/site.pem=-----BEGIN PRIVATE KEY-----" \
        "usr/local/lib/app/tls.pem=-----BEGIN RSA PRIVATE KEY-----" usr/share/app/site.key usr/lib/app/site.pfx
    ci --image spread
    for p in srv/other/appsettings.json root/.ssh/id_rsa root/.env etc/nginx/certs/site.key usr/share/nginx/html/.env \
        etc/ssl/private/site.pem usr/local/lib/app/tls.pem usr/share/app/site.key usr/lib/app/site.pfx; do
        check "outside WORKDIR: /$p" has "/$p "
    done
    image system /app etc/ssl/certs/ca.pem etc/ssl1.1/cert.pem etc/pki/tls/cert.pem usr/share/ca-certificates/m/a.crt \
        usr/local/share/ca-certificates/own.crt "usr/local/lib/python3.13/test/k.pem=-----BEGIN PRIVATE KEY-----" usr/lib/python3/dist-packages/certifi/cacert.pem
    ci --image system
    check "the system's own certificates are fine" code 0

    image creds /app 'app/.npmrc=//r.io/:_authToken=hunter2' \
        'root/.nuget/NuGet/NuGet.Config=<add key="ClearTextPassword" value="hunter2" />'
    ci --image creds
    check "token in a layer's .npmrc fails" has '/app/.npmrc'
    check "password in a layer's NuGet.Config fails" has '/root/.nuget/NuGet/NuGet.Config'
    check "layer credential not printed" lacks 'hunter2'
    image nocreds /app 'app/.npmrc=save-exact=true'; ci --image nocreds
    check ".npmrc without a credential is fine" code 0

    node_app "# check: allow=certs/ca.crt public company CA
$RUNTIME"; saves
    image same /app app/private/ca.crt; ci --image same
    check "allow does not cover another file with that name" code 1
    check "says how to allow an image path" has 'allow=/app/private/ca.crt'
    node_app "# check: allow=/app/certs/ca.crt public company CA
$RUNTIME"; saves
    image own /app app/certs/ca.crt; ci --image own
    check "allowed image path passes" code 0

    stub docker 'case $1 in info) exit 0 ;; *) exit 1 ;; esac'; ci --image gone
    check "unknown image fails" code 1
}

# Whole-repo samples: every seeded problem is reported, and the fixed repo passes with the shipped ignore template.
test_samples() {
    echo "== sample apps"
    new_case
    put Api.csproj '<Project Sdk="Microsoft.NET.Sdk.Web"/>'
    put appsettings.json '{}'
    put appsettings.Production.json '{}'
    put .env 'DB_PASSWORD=hunter2'
    put Dockerfile 'FROM mcr.microsoft.com/dotnet/sdk:10.0
WORKDIR /src
COPY . .
RUN dotnet publish -c Release -o /app
ENV ConnectionString=Server=db
CMD ["dotnet", "/app/Api.dll"]'
    ci
    check ".NET: seeded repo fails" code 1
    for p in 'no .dockerignore' 'appsettings.json (app' 'appsettings.Production.json (app' '.env (env' 'build toolchain' 'ENV ConnectionString'; do
        check ".NET: reports $p" has "$p"
    done
    cp "$SKILL/dockerignore.template" "$CASE/repo/.dockerignore"
    put Dockerfile 'FROM mcr.microsoft.com/dotnet/sdk:10.0-alpine AS build
WORKDIR /src
COPY Api.csproj ./
RUN --mount=type=cache,target=/root/.nuget/packages dotnet restore
COPY . .
RUN --mount=type=cache,target=/root/.nuget/packages dotnet publish -c Release -o /out
FROM mcr.microsoft.com/dotnet/aspnet:10.0-alpine
WORKDIR /app
COPY --from=build /out ./
USER $APP_UID
CMD ["dotnet", "Api.dll"]'
    ci
    check ".NET: fixed repo passes" code 0
    check ".NET: fixed repo has no warnings" has '0 warnings'

    new_case
    put package.json '{}'; put package-lock.json '{}'; put src/index.ts 1
    put .env.production 'API_TOKEN=hunter2'
    put .dockerignore 'node_modules
package-lock.json'
    put Dockerfile 'FROM node:24
WORKDIR /app
COPY package.json package-lock.json .env.production ./
RUN npm ci
COPY src src
RUN npm run build
CMD ["node", "dist/index.js"]'
    ci
    check "Node: seeded repo fails" code 1
    for p in '.env.production (env' 'copies .env.production' 'copies package-lock.json' 'build toolchain'; do
        check "Node: reports $p" has "$p"
    done
    cp "$SKILL/dockerignore.template" "$CASE/repo/.dockerignore"
    put Dockerfile 'FROM node:24-alpine AS build
WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci
COPY src src
RUN npm run build && npm prune --omit=dev
FROM node:24-alpine
WORKDIR /app
COPY --from=build /app/node_modules node_modules
COPY --from=build /app/dist dist
USER node
CMD ["node", "dist/index.js"]'
    ci
    check "Node: fixed repo passes" code 0
}

test_parity() {
    echo "== ignore matcher against Docker"
    if ! PATH=$REAL_PATH docker info > /dev/null 2>&1; then echo "skipped: no Docker reachable"; return; fi
    local rules i=0 f
    new_case
    for f in a.txt .env .env.example src/.env src/a.js src/deep/b.js src/deep/c.txt bin/x api/bin/y api/obj/z docs/r.md \
        docs/keep.md foo/bar foobar 'sp ace.txt' x1.log xa.log keep/bin/k '[b].txt'; do put "$f" 1; done
    put Dockerfile 'FROM scratch
COPY . /'
    # Build every rule set in its own copy of the context, four at a time, then compare one by one.
    mkdir -p "$WORK/dockerhome"
    while IFS= read -r rules; do
        i=$((i + 1))
        cp -R "$CASE/repo" "$CASE/$i"
        printf '%b\n' "$rules" > "$CASE/$i/.dockerignore"
        printf '%s' "$rules" > "$CASE/$i.rules"
        HOME="$WORK/dockerhome" PATH=$REAL_PATH timeout 60 docker build -q -o "type=tar,dest=$CASE/$i.tar" "$CASE/$i" > "$CASE/$i.log" 2>&1 &
        [ $((i % 4)) -ne 0 ] || wait
    done <<'RULES'
# comment\n\n.env
**/.env*\n!**/.env.example
.env*
**/bin\n**/obj
bin/
/bin
*\n!src\nsrc/deep
*\n!src/**/*.js
docs/*.md\n!docs/keep.md
foo*
foo/**
**/deep/**
*/bin
x?.log
x[0-9].log
**
src/../a.txt
  a.txt  
**foo
!a.txt\na.txt
**/*.js
\\[b\\].txt
RULES
    wait
    for f in $(seq 1 "$i"); do
        rules=$(cat "$CASE/$f.rules")
        if [ ! -s "$CASE/$f.tar" ]; then
            OUT=$(cat "$CASE/$f.log"); CODE=1
            check "docker builds: $rules" false
            continue
        fi
        tar tf "$CASE/$f.tar" | grep -v '/$' | sort > "$WORK/docker.txt"
        run bash "$SKILL/check-images.sh" --list-context "$CASE/$f/Dockerfile"
        printf '%s\n' "$OUT" | sed '/^$/d' | sort > "$WORK/ours.txt"
        OUT=$(diff "$WORK/docker.txt" "$WORK/ours.txt"); CODE=$?
        check "same files as Docker: $rules" code 0
    done
}

suites=("$@")
[ $# -gt 0 ] || suites=(limits build check samples parity)
for s in "${suites[@]}"; do
    declare -F "test_$s" > /dev/null || { echo "no such suite: $s" >&2; exit 2; }
    "test_$s"
done
echo
if [ "$failures" -eq 0 ]; then echo "All passed."; else echo "$failures failed."; exit 1; fi
