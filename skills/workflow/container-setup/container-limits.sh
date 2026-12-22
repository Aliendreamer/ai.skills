#!/usr/bin/env bash
# Keeps Docker, Podman and Buildah from filling the disk. Sets limits only for the engines it finds; installs none.
#   /etc/docker/daemon.json          log rotation, build-cache maximum, free space to keep   (needs sudo)
#   ~/.config/containers/...         Podman log size limit                                   (no sudo)
#   ~/.config/systemd/user/...       weekly cleanup: untagged images over 7 days, Podman/Buildah cache (no sudo)
#
# Preview by default: shows current -> proposed and writes nothing. Existing settings are kept, and so is a managed
# value that is already set unless its option is passed. A file is backed up (<file>.bak-YYYYMMDD-HHMMSS) first.
# Never removes volumes, containers or tagged images; large unused tagged images are only listed.
# Usage:
#   container-limits.sh                  # preview
#   container-limits.sh --check          # exit 0 if every limit is set, 1 otherwise
#   container-limits.sh --apply-user     # write the files in your home directory
#   container-limits.sh --apply-system   # write daemon.json and restart Docker (sudo; you run it, not an agent)
#   options: --log-max-size 10m  --log-max-file 3  --max-cache 30GB  --min-free 50GB  --no-cleanup
#            --root DIR   (test mode: use DIR/etc and DIR/$HOME, no sudo, no restart, no service changes)
set -uo pipefail

MODE=preview
CLEANUP=true
LOG_MAX_SIZE=10m
LOG_MAX_FILE=3
MAX_CACHE=30GB
MIN_FREE=
ROOT=/
EXPLICIT=,   # limits whose option was passed: only these replace a value that is already set
FLAGS=()     # the same options, repeated in the command handed to the user

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }
die() { echo "$1" >&2; exit 2; }
need_val() { [[ $# -ge 2 && -n "$2" ]] || die "Option $1 needs a value"; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)        MODE=check ;;
    --apply-user)   MODE=user ;;
    --apply-system) MODE=system ;;
    --no-cleanup)   CLEANUP=false ;;
    --log-max-size) need_val "$@"; LOG_MAX_SIZE=$2; EXPLICIT+=max-size,; FLAGS+=("$1" "$2"); shift ;;
    --log-max-file) need_val "$@"; LOG_MAX_FILE=$2; EXPLICIT+=max-file,; FLAGS+=("$1" "$2"); shift ;;
    --max-cache)    need_val "$@"; MAX_CACHE=$2; EXPLICIT+=max-cache,; FLAGS+=("$1" "$2"); shift ;;
    --min-free)     need_val "$@"; MIN_FREE=$2; EXPLICIT+=min-free,; FLAGS+=("$1" "$2"); shift ;;
    --root)         need_val "$@"; ROOT=$2; shift ;;
    -h|--help)      usage; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done
[[ "$LOG_MAX_SIZE" =~ ^[1-9][0-9]*[kmg]$ ]] || die "--log-max-size must look like 10m"
[[ "$LOG_MAX_FILE" =~ ^[1-9][0-9]*$ ]] || die "--log-max-file must be a positive integer"
[[ "$MAX_CACHE" =~ ^[1-9][0-9]*(MB|GB)$ ]] || die "--max-cache must look like 30GB"
[[ -z "$MIN_FREE" || "$MIN_FREE" =~ ^[1-9][0-9]*(MB|GB)$ ]] || die "--min-free must look like 50GB"

have() { command -v "$1" >/dev/null 2>&1; }
have python3 || die "python3 is required (config merging)."

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=${ROOT%/}
TEST_MODE=false
SUDO=sudo
if [[ -n "$ROOT" ]]; then TEST_MODE=true; SUDO=; fi
[[ $MODE == user && $EUID -eq 0 ]] && ! $TEST_MODE && die "Run --apply-user as yourself, without sudo."
DAEMON_JSON="$ROOT/etc/docker/daemon.json"
CONFIG_HOME="$ROOT${XDG_CONFIG_HOME:-$HOME/.config}"
$TEST_MODE && CONFIG_HOME="$ROOT$HOME/.config"
PODMAN_CONF="$CONFIG_HOME/containers/containers.conf.d/50-container-setup.conf"
UNIT_DIR="$CONFIG_HOME/systemd/user"
STAMP=$(date +%Y%m%d-%H%M%S)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/container-limits.XXXXXX")
trap 'rm -r "$WORK"' EXIT

missing_system=false
missing_user=false
fail=false

show_diff() {
  local cur=$1 new=$2
  [[ -e "$cur" ]] || cur=/dev/null
  diff -u --label current --label proposed "$cur" "$new" | sed 's/^/    /'
}

cmp_same() { [[ -e "$2" ]] && diff -q "$1" "$2" >/dev/null; }

# install_file SUDO PROPOSED TARGET : backup (if it exists) then write. An existing file keeps its mode and owner.
install_file() {
  local sudo=$1 new=$2 target=$3
  if [[ -e "$target" ]]; then
    $sudo cp -p "$target" "$target.bak-$STAMP" || return 1
    echo "  backup: $target.bak-$STAMP"
    $sudo cp "$new" "$target" || return 1
  else
    $sudo mkdir -p "$(dirname "$target")" && $sudo install -m 644 "$new" "$target" || return 1
  fi
  echo "  wrote:  $target"
}

# --- Engines -----------------------------------------------------------------
DOCKER=false; PODMAN=false; BUILDAH=false
have docker && DOCKER=true
have dockerd && DOCKER=true
have podman && PODMAN=true
have buildah && BUILDAH=true

echo "==> Engines"
docker_info=
docker_kind=engine   # engine | desktop | rootless
docker_major=
if $DOCKER; then
  version=$( { dockerd --version || docker --version; } 2>/dev/null | sed -n 's/^Docker version \([0-9][0-9.]*\).*/\1/p' | head -n 1)
  docker_major=${version%%.*}
  # An unreachable daemon still prints "|" and fails, so only a successful answer counts.
  docker_info=$(docker info --format '{{.OperatingSystem}}|{{join .SecurityOptions " "}}' 2>/dev/null) || docker_info=
  case "$docker_info" in
    "Docker Desktop"*) docker_kind=desktop ;;
    *name=rootless*)   docker_kind=rootless ;;
    "")                have dockerd || docker_kind=desktop ;;
  esac
  echo "  Docker: ${version:-unknown version}$([[ -z "$docker_info" ]] && echo ' (daemon not reachable from here)')"
else
  echo "  Docker: not installed"
fi
if $PODMAN; then echo "  Podman: installed"; else echo "  Podman: not installed"; fi
if $BUILDAH; then echo "  Buildah: installed"; else echo "  Buildah: not installed"; fi

if ! $DOCKER && ! $PODMAN && ! $BUILDAH; then
  echo
  echo "No container engine found: nothing to limit. To install one:"
  echo "  Docker https://docs.docker.com/engine/install/ | Podman https://podman.io/docs/installation"
  exit 0
fi

# --- Docker: /etc/docker/daemon.json -------------------------------------------
# merge_daemon SRC OUT : prints one line per setting. Exit 10 = changes written to OUT, 0 = nothing to change.
merge_daemon() {
  EXPLICIT=$EXPLICIT python3 -I - "$1" "$2" "$LOG_MAX_SIZE" "$LOG_MAX_FILE" "$MAX_CACHE" "$MIN_FREE" "$docker_major" <<'PY'
import json, os, sys

src, out, max_size, max_file, max_cache, min_free, major = sys.argv[1:8]
explicit = os.environ["EXPLICIT"].split(",")

def stop(msg):
    print(f"  {msg}", file=sys.stderr)
    sys.exit(2)

try:
    text = open(src, encoding="utf-8").read() if os.path.exists(src) else ""
except OSError as e:
    stop(f"{src} cannot be read, nothing written: {e.strerror}")
try:
    data = json.loads(text) if text.strip() else {}
except json.JSONDecodeError as e:
    stop(f"{src} is not valid JSON, nothing written: {e}")
if not isinstance(data, dict):
    stop(f"{src} is not a JSON object, nothing written")
changed = False

def lookup(path):
    node = data
    for p in path:
        node = node.get(p) if isinstance(node, dict) else None
    return node

def setting(path, value, flag=None):
    global changed
    node = data
    for p in path[:-1]:
        node = node.setdefault(p, {})
        if not isinstance(node, dict):
            stop(f"{'.'.join(path[:-1])} in {src} is not an object, nothing written")
    name, cur = ".".join(path), node.get(path[-1])
    if cur == value:
        print(f"  {name}: {json.dumps(cur)} (already set)")
    elif cur is not None and flag not in explicit:
        print(f"  {name}: {json.dumps(cur)} (set, kept)")
    else:
        print(f"  {name}: {'(unset)' if cur is None else json.dumps(cur)} -> {json.dumps(value)}")
        node[path[-1]] = value
        changed = True

def size(v):
    units = {"KB": 10**3, "MB": 10**6, "GB": 10**9, "TB": 10**12}
    s = str(v).upper().replace("IB", "B").strip()
    try:
        return float(s[:-2]) * units[s[-2:]] if s[-2:] in units else float(s.rstrip("B"))
    except ValueError:
        return 0

driver = data.get("log-driver", "json-file")
if driver in ("json-file", "local"):
    setting(("log-driver",), "json-file")
    setting(("log-opts", "max-size"), max_size, "max-size")
    setting(("log-opts", "max-file"), max_file, "max-file")
else:
    print(f"  log-driver: {json.dumps(driver)} (set, kept): it does not take size options, so limit its logs there")

gc = ("builder", "gc")
if lookup(gc + ("policy",)):
    print("  builder.gc.policy: set by hand, so the default cache limits do not apply. Left alone")
elif lookup(gc + ("enabled",)) is False:
    print("  builder.gc.enabled: false (set, kept): WARNING, the build cache has no limit")
else:
    setting(gc + ("enabled",), True)
    if major and int(major) < 28:
        print("  note: this Docker is older than 28 and has no maximum-cache setting, so its cache-size setting is used")
        setting(gc + ("defaultKeepStorage",), max_cache, "max-cache")
    else:
        setting(gc + ("defaultMaxUsedSpace",), max_cache, "max-cache")
        setting(gc + ("defaultMinFreeSpace",), min_free, "min-free")
        keep = lookup(gc + ("defaultKeepStorage",)) or lookup(gc + ("defaultReservedSpace",))
        if keep:
            print(f"  builder.gc minimum: {json.dumps(keep)} is always kept for cache (it is not a maximum)")
            if size(keep) > size(lookup(gc + ("defaultMaxUsedSpace",))):
                print("  WARNING: that minimum is higher than the maximum. Lower or remove it")

# Names only: other settings can hold credentials, such as a proxy URL with a password.
others = [k for k in data if k not in ("log-driver", "log-opts", "builder")]
if changed and others:
    print(f"  other settings are kept as they are: {', '.join(others)}")

if changed:
    with open(out, "w", encoding="utf-8") as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    sys.exit(10)
PY
}

# Free space to keep: 50GB, or 20% of the disk when that is less (50GB on a small disk would empty the cache always).
free_note=
default_min_free() {
  local dir kb gb
  dir=$(python3 -I -c 'import json,sys
try: print(json.load(open(sys.argv[1])).get("data-root") or "/var/lib/docker")
except Exception: print("/var/lib/docker")' "$DAEMON_JSON")
  while [[ ! -e "$dir" && "$dir" != / ]]; do dir=$(dirname "$dir"); done
  kb=$(df -Pk "$dir" 2>/dev/null | awk 'NR==2 {print $2}')
  MIN_FREE=50GB
  [[ "$kb" =~ ^[0-9]+$ ]] || return
  gb=$((kb * 1024 / 5 / 1000000000))
  if [[ $gb -lt 50 ]]; then
    [[ $gb -ge 1 ]] || gb=1
    MIN_FREE=${gb}GB
    free_note="  note: $MIN_FREE is 20% of this disk; keeping 50GB free would clear the cache too often"
  fi
}

running_containers() { docker ps --format '{{.Names}}' 2>/dev/null | paste_list; }
paste_list() { awk 'NR > 1 {printf ", "} {printf "%s", $0}'; }

if $DOCKER; then
  echo
  echo "==> $DAEMON_JSON"
  case $docker_kind in
    desktop)
      echo "  Docker Desktop does not read this file. Set the same limits in Docker Desktop: Settings > Docker Engine."
      ;;
    rootless)
      echo "  Rootless Docker does not read this file. It reads ~/.config/docker/daemon.json: set the same limits there."
      ;;
    engine)
      [[ -n "$MIN_FREE" ]] || default_min_free
      merge_daemon "$DAEMON_JSON" "$WORK/daemon.json"
      rc=$?
      [[ -n "$free_note" ]] && echo "$free_note"
      if [[ $rc -eq 10 ]]; then
        missing_system=true
        valid=true
        if have dockerd && ! out=$(dockerd --validate --config-file "$WORK/daemon.json" 2>&1); then
          valid=false
          fail=true
          echo "  Docker rejected the merged config, nothing written:"
          printf '%s\n' "$out" | sed 's/^/    /'
        fi
        names=$(running_containers)
        if [[ $MODE == preview ]] && $valid; then
          if [[ -n "$names" ]]; then
            echo "  Applying restarts Docker, which stops these running containers: $names"
          elif [[ -z "$docker_info" ]]; then
            echo "  Applying restarts Docker, which stops running containers. List them first: docker ps"
          fi
        fi
        if [[ $MODE == system ]] && $valid; then
          if install_file "$SUDO" "$WORK/daemon.json" "$DAEMON_JSON"; then
            if ! $TEST_MODE; then
              if [[ "$(ps -p 1 -o comm= 2>/dev/null)" == systemd ]]; then
                $SUDO systemctl restart docker || fail=true
              else
                $SUDO service docker restart || fail=true
              fi
              $fail && echo "  Docker did not restart. To undo: restore the .bak-$STAMP file and start Docker again."
            fi
            echo "  note: log limits apply to containers created from now on; recreate existing ones."
          else
            fail=true
          fi
        fi
      elif [[ $rc -ne 0 ]]; then
        fail=true
      fi
      ;;
  esac
fi

# --- Podman: log size ------------------------------------------------------------
if $PODMAN; then
  echo
  echo "==> $PODMAN_CONF"
  own=$(grep -lE '^[[:space:]]*log_size_max[[:space:]]*=' "$CONFIG_HOME/containers/containers.conf" \
    "$CONFIG_HOME/containers/containers.conf.d/"*.conf 2>/dev/null | head -n 1)
  if [[ -n "$own" && "$EXPLICIT" != *,max-size,* ]]; then
    echo "  log_size_max: set in $own (kept)"
  else
    n=${LOG_MAX_SIZE%[kmg]}
    case $LOG_MAX_SIZE in *k) n=$((n * 1024)) ;; *m) n=$((n * 1024 ** 2)) ;; *g) n=$((n * 1024 ** 3)) ;; esac
    printf '# Written by container-setup: limit each container log file (bytes). journald logs use the journal limits.\n[containers]\nlog_size_max = %s\n' "$n" > "$WORK/podman.conf"
    if cmp_same "$WORK/podman.conf" "$PODMAN_CONF" 2>/dev/null; then
      echo "  log_size_max: $n (already set)"
    else
      missing_user=true
      echo "  log_size_max: -> $n"
      [[ $MODE == user ]] && { install_file "" "$WORK/podman.conf" "$PODMAN_CONF" || fail=true; }
    fi
  fi
fi

# --- Weekly cleanup ----------------------------------------------------------------
cleanup=()
if $CLEANUP; then
  echo
  echo "==> Weekly cleanup ($UNIT_DIR/container-cleanup.timer)"
  if have docker; then
    if [[ -n "$docker_info" ]] || getent group docker 2>/dev/null | grep -qE "[:,]$(id -un)(,|\$)"; then
      cleanup+=("$(command -v docker) image prune --force --filter until=168h")
    else
      echo "  Docker skipped: this user cannot reach the Docker daemon"
    fi
  fi
  if $PODMAN; then
    cleanup+=("$(command -v podman) image prune --force --build-cache --filter until=168h")
    echo "  note: Podman's RUN --mount=type=cache data has no age filter, so it is cleared whole every week"
  elif $BUILDAH; then
    cleanup+=("$(command -v buildah) prune --force")
    echo "  note: Buildah has no age filter, so untagged images and build cache are cleared whole every week"
  fi
  if [[ ${#cleanup[@]} -eq 0 ]]; then
    echo "  nothing to schedule"
  elif ! systemctl --user show-environment >/dev/null 2>&1; then
    echo "  systemd user services are not available here, so no timer. Run these by hand now and then:"
    printf '    %s\n' "${cleanup[@]}"
  else
    {
      printf '# Written by container-setup. Removes only untagged images and build cache.\n[Unit]\nDescription=Remove old untagged container images and build cache\n\n[Service]\nType=oneshot\n'
      printf 'ExecStart=-%s\n' "${cleanup[@]}"
    } > "$WORK/container-cleanup.service"
    printf '# Written by container-setup.\n[Unit]\nDescription=Weekly container cleanup\n\n[Timer]\nOnCalendar=weekly\nPersistent=true\nRandomizedDelaySec=10m\n\n[Install]\nWantedBy=timers.target\n' > "$WORK/container-cleanup.timer"
    printf '  runs: %s\n' "${cleanup[@]}"
    changed=false
    for f in container-cleanup.service container-cleanup.timer; do
      cmp_same "$WORK/$f" "$UNIT_DIR/$f" && continue
      changed=true
      missing_user=true
      [[ $MODE == preview && -e "$UNIT_DIR/$f" ]] && show_diff "$UNIT_DIR/$f" "$WORK/$f"
      [[ $MODE == user ]] && { install_file "" "$WORK/$f" "$UNIT_DIR/$f" || fail=true; }
    done
    if ! $TEST_MODE; then
      if [[ $MODE == user ]]; then
        systemctl --user daemon-reload && systemctl --user enable --now container-cleanup.timer || fail=true
      elif ! systemctl --user is-enabled --quiet container-cleanup.timer 2>/dev/null; then
        changed=true
        missing_user=true
      fi
    fi
    $changed || echo "  (already set)"
  fi
fi

# --- Large tagged images nobody uses (report only) ------------------------------------
# list_unused ENGINE : prints "<bytes> <id> <tag>..." for tagged images without a container.
list_unused() {
  local engine=$1 ids used
  used=$("$engine" ps -a -q 2>/dev/null | xargs -r "$engine" inspect --format '{{.Image}}' 2>/dev/null | sed 's/^sha256://')
  ids=$("$engine" images -q --no-trunc --filter dangling=false 2>/dev/null | sort -u)
  [[ -n "$ids" ]] || return 0
  printf '%s\n' "$ids" | xargs "$engine" image inspect --format '{{.Size}} {{.Id}} {{join .RepoTags " "}}' 2>/dev/null |
    USED=$used awk 'BEGIN {n = split(ENVIRON["USED"], a, "\n"); for (i = 1; i <= n; i++) used[a[i]] = 1}
      {id = $2; sub(/^sha256:/, "", id); if (!(id in used) && NF > 2) print}'
}
# Buildah has no size in bytes or inspect format for this, so its JSON is read directly.
list_unused_buildah() {
  python3 -I - "$(buildah images --json 2>/dev/null)" "$(buildah containers --json 2>/dev/null)" <<'PY'
import json, sys
images, containers = (json.loads(a or "[]") or [] for a in sys.argv[1:3])
used = {c.get("imageid") for c in containers}
units = {"B": 1, "KB": 10**3, "MB": 10**6, "GB": 10**9, "TB": 10**12}
for i in images:
    names = i.get("names") or []
    parts = str(i.get("size", "0 B")).split()
    if names and i.get("id") not in used and len(parts) == 2:
        print(int(float(parts[0]) * units.get(parts[1].upper(), 1)), i.get("id"), *names)
PY
}
report_unused() {
  local engine=$1 list=$2
  [[ -n "$list" ]] || return 0
  echo
  echo "==> Largest tagged images no container uses ($engine). Not removed; remove the ones you don't need:"
  printf '%s\n' "$list" | sort -rn | head -n 10 | awk -v e="$engine" \
    '{printf "  %8.1f MB  %s rmi", $1 / 1000000, e; for (i = 3; i <= NF; i++) printf " %s", $i; print ""}'
}
if [[ $MODE == preview ]]; then
  [[ -n "$docker_info" ]] && report_unused docker "$(list_unused docker)"
  if $PODMAN; then report_unused podman "$(list_unused podman)"
  elif $BUILDAH; then report_unused buildah "$(list_unused_buildah)"; fi
fi

# --- Summary ---------------------------------------------------------------------------
echo
$fail && { echo "Finished with errors (see above)."; exit 1; }
case $MODE in
  check)
    if $missing_system || $missing_user; then echo "Not every limit is set. Run without --check to see what is missing."; exit 1; fi
    echo "Every limit is set."
    ;;
  user)   if $missing_user; then echo "Done."; else echo "Nothing to change in your home directory."; fi ;;
  system) if $missing_system; then echo "Done."; else echo "Nothing to change in $DAEMON_JSON."; fi ;;
  preview)
    $CLEANUP || FLAGS+=(--no-cleanup)
    if ! $missing_system && ! $missing_user; then echo "Nothing to change: every limit is set."; exit 0; fi
    echo "Preview only, nothing written. To apply:"
    $missing_user && echo "  $SCRIPT_DIR/container-limits.sh --apply-user${FLAGS[*]:+ ${FLAGS[*]}}"
    $missing_system && echo "  $SCRIPT_DIR/container-limits.sh --apply-system${FLAGS[*]:+ ${FLAGS[*]}}   # sudo, restarts Docker"
    ;;
esac
exit 0
