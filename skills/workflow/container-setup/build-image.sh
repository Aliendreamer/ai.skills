#!/usr/bin/env bash
# Build an image with whichever engine works on this machine: Docker, then Podman, then Buildah.
# Usage:
#   build-image.sh -t NAME[:TAG] [-f FILE] [--target STAGE] [--build-arg K=V]... [--secret id=ID,src=FILE]...
#                  [--print] [CONTEXT] [-- extra engine options]
#   ENGINE=docker|podman|buildah build-image.sh ...   # use this engine or fail
# CONTEXT defaults to the current folder, FILE to CONTEXT/Dockerfile (then CONTEXT/Containerfile).
# Pass secrets with --secret, never with --build-arg: build arguments stay readable in the image.
set -uo pipefail

usage() { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "$1" >&2; exit 2; }
need_val() { [[ $# -ge 2 && -n "$2" ]] || die "Option $1 needs a value"; }

tag=
file=
context=
print=false
opts=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -t|--tag)  need_val "$@"; tag=${tag:-$2}; opts+=(-t "$2"); shift ;;
    -f|--file) need_val "$@"; file=$2; shift ;;
    --target|--build-arg|--secret) need_val "$@"; opts+=("$1" "$2"); shift ;;
    --print)   print=true ;;
    -h|--help) usage; exit 0 ;;
    --)        shift; opts+=("$@"); break ;;
    -*)        die "Unknown option: $1 (put engine options after --)" ;;
    *)         [[ -z "$context" ]] || die "More than one context: $context and $1"; context=$1 ;;
  esac
  shift
done
[[ -n "$tag" ]] || die "An image name is required: -t NAME[:TAG]"
context=${context:-.}
[[ -d "$context" ]] || die "Context is not a folder: $context"
if [[ -z "$file" ]]; then
  file=$context/Dockerfile
  [[ -f "$file" ]] || file=$context/Containerfile
fi
[[ -f "$file" ]] || die "Dockerfile not found: $file"

have() { command -v "$1" >/dev/null 2>&1; }
# works ENGINE : installed and answering. Sets REASON when it is not.
works() {
  have "$1" || { REASON="not installed"; return 1; }
  if have timeout; then timeout 20 "$1" info >/dev/null 2>&1; else "$1" info >/dev/null 2>&1; fi && return 0
  REASON="installed, but '$1 info' fails (is it running, and may this user use it?)"
  return 1
}
label() { case $1 in docker) echo Docker ;; podman) echo Podman ;; *) echo Buildah ;; esac; }

engine=
if [[ -n "${ENGINE:-}" ]]; then
  case $ENGINE in docker|podman|buildah) ;; *) die "ENGINE must be docker, podman or buildah, not '$ENGINE'" ;; esac
  works "$ENGINE" || { echo "ENGINE=$ENGINE: $REASON" >&2; exit 1; }
  engine=$ENGINE
else
  reasons=()
  for e in docker podman buildah; do
    if works "$e"; then engine=$e; break; fi
    reasons+=("$(label "$e"): $REASON")
    [[ "$REASON" == "not installed" ]] || echo "$(label "$e") skipped: $REASON" >&2
  done
  if [[ -z "$engine" ]]; then
    echo "No container engine works on this machine:" >&2
    printf '  %s\n' "${reasons[@]}" >&2
    exit 1
  fi
fi

cmd=("$engine" build -f "$file" "${opts[@]}")
if [[ $engine == docker ]]; then
  export DOCKER_BUILDKIT=1
  # A buildx builder in its own container keeps the result unless it is told to load it.
  docker buildx version >/dev/null 2>&1 && cmd+=(--load)
else
  # Use the ignore file Docker would use, so every engine sends the same files.
  for ignore in "$file.dockerignore" "$context/.dockerignore"; do
    [[ -f "$ignore" ]] && { cmd+=(--ignorefile "$ignore"); break; }
  done
  # The default OCI format drops HEALTHCHECK.
  grep -qiE '^[[:space:]]*HEALTHCHECK[[:space:]]' "$file" && cmd+=(--format docker)
fi
cmd+=("$context")

echo "Engine: $engine"
if $print; then
  printf '%q ' "${cmd[@]}"
  echo
  exit 0
fi
"${cmd[@]}" || exit $?

if [[ $engine == buildah ]]; then
  size=$(buildah images --format '{{.Size}}' "$tag" 2>/dev/null | head -n 1)
else
  size=$("$engine" image inspect --format '{{.Size}}' "$tag" 2>/dev/null | awk '{printf "%.1f MB", $1 / 1000000}')
fi
echo "Built $tag: ${size:-size unknown}"
