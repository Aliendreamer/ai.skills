#!/usr/bin/env bash
# WSL machine setup, WSL side: keeps disk growth bounded.
#   /etc/wsl.conf            [boot] systemd=true   (needed for fstrim.timer and Docker as a service)
#   fstrim.timer             enabled               (weekly trim; with a sparse VHD space returns to Windows)
# Docker, Podman and Buildah limits are set by the container-setup skill.
#
# Preview by default: shows current -> proposed per key and a diff per file, writes nothing.
# Merges: keys it does not manage are kept.
# A file is backed up (<file>.bak-YYYYMMDD-HHMMSS) before it changes.
# --apply needs sudo for /etc and systemctl: the user runs it, not an agent.
# Usage:
#   setup-wsl.sh                        # preview
#   setup-wsl.sh --apply                # write the changes (sudo)
#   setup-wsl.sh --check                # exit 0 if configured, 1 otherwise (also checks .wslconfig via PowerShell)
#   options: --no-windows
#            --root DIR   (test mode: use DIR/etc/..., no sudo, no service calls, no Windows check)
set -uo pipefail

MODE=preview
WINDOWS=true
ROOT=/

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; }
need_val() { [[ $# -ge 2 && -n "$2" ]] || { echo "Option $1 needs a value" >&2; exit 1; }; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply)        MODE=apply ;;
    --check)        MODE=check ;;
    --no-docker|--log-max-size|--log-max-file|--build-cache)
      echo "$1 was removed: Docker limits are now set by the container-setup skill (container-limits.sh)." >&2; exit 1 ;;
    --no-windows)   WINDOWS=false ;;
    --root)         need_val "$@"; ROOT=$2; shift ;;
    -h|--help)      usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 1 ;;
  esac
  shift
done

have() { command -v "$1" >/dev/null 2>&1; }
have python3 || { echo "python3 is required (config merging)." >&2; exit 1; }

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=${ROOT%/}
TEST_MODE=false
SUDO=sudo
if [[ -n "$ROOT" ]]; then TEST_MODE=true; SUDO=; fi
WSL_CONF="$ROOT/etc/wsl.conf"
STAMP=$(date +%Y%m%d-%H%M%S)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/setup-wsl.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# merge ini SRC OUT section key value... : prints "key: current -> proposed" lines, writes OUT only when something changes.
# Exit 10 = changes, 0 = nothing to change, anything else = error.
merge() {
  python3 -I - "$@" <<'PY'
import os, re, sys

kind, src, out = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(src, encoding="utf-8").read() if os.path.exists(src) else ""
changed = False

def report(key, cur, new):
    global changed
    if cur == new:
        print(f"  {key}: {new} (already set)")
    else:
        changed = True
        print(f"  {key}: {'(unset)' if cur is None else cur} -> {new}")

if kind == "ini":
    # args: section key value [section key value ...]
    lines = text.splitlines()
    triples = sys.argv[4:]
    for i in range(0, len(triples), 3):
        section, key, value = triples[i:i + 3]
        start = end = None
        cur_sec = None
        for n, line in enumerate(lines):
            m = re.match(r"^\s*\[([^\]]+)\]\s*$", line)
            if m:
                if cur_sec == section and end is None:
                    end = n
                cur_sec = m.group(1).strip()
                if cur_sec == section and start is None:
                    start = n
        if start is not None and end is None:
            end = len(lines)
        if start is None:
            report(f"[{section}] {key}", None, value)
            if lines and lines[-1].strip():
                lines.append("")
            lines += [f"[{section}]", f"{key}={value}"]
            continue
        hit = None
        for n in range(start + 1, end):
            m = re.match(r"^\s*([^#;=\s][^=]*?)\s*=\s*(.*?)\s*$", lines[n])
            if m and m.group(1).lower() == key.lower():
                hit = (n, m.group(2))
        if hit:
            cur = hit[1]
            same = cur.lower() == value.lower()
            report(f"[{section}] {key}", value if same else cur, value)
            if not same:
                lines[hit[0]] = f"{key}={value}"
        else:
            report(f"[{section}] {key}", None, value)
            ins = end
            while ins > start + 1 and not lines[ins - 1].strip():
                ins -= 1
            lines.insert(ins, f"{key}={value}")
    result = "\n".join(lines) + "\n"

else:
    sys.exit(2)

if changed:
    with open(out, "w", encoding="utf-8") as f:
        f.write(result)
    sys.exit(10)
PY
}

# show_diff CURRENT PROPOSED
show_diff() {
  local cur=$1 new=$2
  [[ -e "$cur" ]] || cur=/dev/null
  diff -u --label "current" --label "proposed" "$cur" "$new" | sed 's/^/    /'
}

# install_file PROPOSED TARGET : backup (if it exists) then install.
install_file() {
  local new=$1 target=$2
  if [[ -e "$target" ]]; then
    $SUDO cp -p "$target" "$target.bak-$STAMP" || return 1
    echo "  backup: $target.bak-$STAMP"
  fi
  $SUDO install -D -m 644 "$new" "$target" || return 1
  echo "  wrote:  $target"
}

pid1_is_systemd() { [[ "$(ps -p 1 -o comm= 2>/dev/null)" == systemd ]]; }

missing=()
fail=false

# --- /etc/wsl.conf ---------------------------------------------------------
echo "==> $WSL_CONF"
merge ini "$WSL_CONF" "$WORK/wsl.conf" boot systemd true
rc=$?
case $rc in
  0) ;;
  10)
    missing+=("wsl.conf [boot] systemd=true")
    if [[ $MODE == preview ]]; then show_diff "$WSL_CONF" "$WORK/wsl.conf"; fi
    if [[ $MODE == apply ]]; then install_file "$WORK/wsl.conf" "$WSL_CONF" || fail=true; fi
    ;;
  *) echo "  could not read $WSL_CONF" >&2; fail=true ;;
esac

# --- fstrim.timer ----------------------------------------------------------
echo
echo "==> fstrim.timer"
if $TEST_MODE; then
  echo "  skipped in --root test mode"
elif ! have systemctl; then
  echo "  systemctl not found, skipping"
else
  state=$(systemctl is-enabled fstrim.timer 2>/dev/null)
  if [[ "$state" == enabled ]]; then
    echo "  enabled (already set)"
  else
    echo "  ${state:-unknown} -> enabled"
    missing+=("fstrim.timer enabled")
    case $MODE in
      preview) echo "  Would run: sudo systemctl enable fstrim.timer" ;;
      apply)   $SUDO systemctl enable fstrim.timer || { echo "  enable failed; run it again after wsl --shutdown"; fail=true; } ;;
    esac
  fi
  if pid1_is_systemd; then
    echo "  systemd is running (PID 1)"
  else
    echo "  note: systemd is not running yet, so the timer cannot fire. It starts after 'wsl --shutdown' (from Windows)."
  fi
fi

# --- Windows side (.wslconfig) ---------------------------------------------
win_ok=skip
if [[ $MODE == check ]] && $WINDOWS && ! $TEST_MODE; then
  echo
  echo "==> .wslconfig (Windows)"
  if have powershell.exe && have wslpath; then
    ps1=$(wslpath -w "$SCRIPT_DIR/Set-WslConfig.ps1")
    if powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$ps1" -Check | tr -d '\r' | sed 's/^/  /'
      [[ ${PIPESTATUS[0]} -eq 0 ]]; then
      win_ok=yes
    else
      win_ok=no
      missing+=(".wslconfig settings")
    fi
  else
    echo "  powershell.exe not reachable: Windows side not checked"
  fi
fi

# --- Summary ---------------------------------------------------------------
echo
for engine in docker podman buildah; do
  have "$engine" && ! $TEST_MODE && { echo "Container engine found: the container-setup skill limits its logs, cache and images."; echo; break; }
done
case $MODE in
  check)
    if [[ ${#missing[@]} -eq 0 ]] && ! $fail; then
      if [[ $win_ok == skip ]]; then echo "Configured (Windows side not checked)."; else echo "Configured."; fi
      exit 0
    fi
    echo "Not configured:"
    printf '  - %s\n' "${missing[@]}"
    exit 1
    ;;
  preview)
    if [[ ${#missing[@]} -eq 0 ]]; then
      echo "Nothing to change on the WSL side."
    else
      echo "Preview only, nothing written. To apply (needs sudo), run:"
      echo "  $SCRIPT_DIR/setup-wsl.sh --apply"
    fi
    $fail && exit 1
    exit 0
    ;;
  apply)
    $fail && { echo "Finished with errors (see above)."; exit 1; }
    if [[ ${#missing[@]} -eq 0 ]]; then
      echo "Nothing to change on the WSL side."
    else
      echo "Done. Next, from Windows PowerShell: wsl --shutdown, then reopen WSL so systemd starts."
    fi
    exit 0
    ;;
esac
