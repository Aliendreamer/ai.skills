#!/usr/bin/env bash
# Pre-flight check before upgrading an apt-based machine (Ubuntu, Debian; WSL or not).
# Read-only: it changes nothing, needs no sudo, and only reports what can block or hijack an upgrade.
#
# One line per check:  OK | INFO | WARN | BLOCK  <check>: <finding>   (-> hint on the next line)
# Exit 0 when nothing blocks a release upgrade, 1 when something does, 2 on bad usage.
# Usage:
#   upgrade-check.sh              # check this machine
#   upgrade-check.sh --root DIR   # test mode: read DIR/etc, DIR/var, DIR/run; skip live apt/dpkg queries
set -uo pipefail

ROOT=
LIVE=true
usage() { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --root) [[ $# -ge 2 && -n "$2" ]] || { echo "Option --root needs a value" >&2; exit 2; }
            ROOT=${2%/}; LIVE=false; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

BLOCKED=false
report() { # level check finding [hint]
  printf '%-5s %s: %s\n' "$1" "$2" "$3"
  [[ -n "${4:-}" ]] && printf '      -> %s\n' "$4"
  [[ "$1" == BLOCK ]] && BLOCKED=true
  return 0
}
have() { command -v "$1" >/dev/null 2>&1; }

# --- Release -------------------------------------------------------------------------------------------------
ID=unknown; VERSION_ID=; PRETTY_NAME=unknown
if [[ -r "$ROOT/etc/os-release" ]]; then
  # shellcheck disable=SC1091
  . "$ROOT/etc/os-release"
fi
report INFO release "${PRETTY_NAME} (id=${ID}, version=${VERSION_ID:-?})"
if grep -qi microsoft "$ROOT/proc/version" 2>/dev/null || [[ -n "${WSL_DISTRO_NAME:-}" && $LIVE == true ]]; then
  report INFO wsl "running under WSL" "reboot = 'wsl --shutdown' from Windows, then reopen the distro"
fi

# --- Release-upgrade prompt ----------------------------------------------------------------------------------
RU="$ROOT/etc/update-manager/release-upgrades"
if [[ "$ID" != ubuntu ]]; then
  report INFO release-prompt "not Ubuntu: do-release-upgrade does not apply" \
    "routine upgrades only; a Debian release upgrade means editing the apt sources (not covered by this check)"
elif [[ ! -r "$RU" ]]; then
  report WARN release-prompt "$RU missing" "sudo apt install ubuntu-release-upgrader-core"
else
  PROMPT=$(sed -n 's/^[[:space:]]*Prompt[[:space:]]*=[[:space:]]*//p' "$RU" | tail -n1)
  case "$PROMPT" in
    lts)    report OK release-prompt "Prompt=lts" ;;
    never)  report BLOCK release-prompt "Prompt=never: do-release-upgrade refuses to run (Ubuntu's WSL default)" \
              "sudo sed -i 's/^Prompt=never/Prompt=lts/' /etc/update-manager/release-upgrades" ;;
    normal) report WARN release-prompt "Prompt=normal: offers the next interim release, not the next LTS" \
              "sudo sed -i 's/^Prompt=normal/Prompt=lts/' /etc/update-manager/release-upgrades" ;;
    *)      report WARN release-prompt "Prompt='${PROMPT}' not recognised" "set Prompt=lts in $RU" ;;
  esac
fi

# --- Interrupted dpkg run ------------------------------------------------------------------------------------
if compgen -G "$ROOT/var/lib/dpkg/updates/*" >/dev/null; then
  report BLOCK dpkg-state "an earlier dpkg run was interrupted" \
    "sudo dpkg --configure -a && sudo apt --fix-broken install"
elif [[ $LIVE == true ]] && have dpkg && [[ -n "$(dpkg --audit 2>/dev/null)" ]]; then
  report BLOCK dpkg-state "dpkg --audit lists half-installed or unconfigured packages" \
    "sudo dpkg --configure -a && sudo apt --fix-broken install"
else
  report OK dpkg-state "no interrupted dpkg run"
fi

# --- Package manager busy ------------------------------------------------------------------------------------
if [[ $LIVE == true ]]; then
  BUSY=$(pgrep -a '^(apt|apt-get|dpkg|aptitude|unattended-upgr)$' 2>/dev/null || true)
  if [[ -n "$BUSY" ]]; then
    report BLOCK package-lock "another package manager is running: $(echo "$BUSY" | awk '{print $2}' | sort -u | xargs)" \
      "wait for it to finish (unattended-upgrades often runs after boot); never delete the lock files"
  else
    report OK package-lock "no other package manager running"
  fi
fi

# --- Held packages -------------------------------------------------------------------------------------------
if [[ $LIVE == true ]] && have apt-mark; then
  HELD=$(apt-mark showhold 2>/dev/null | xargs)
  if [[ -n "$HELD" ]]; then
    report WARN held "held packages will not upgrade: $HELD" "sudo apt-mark unhold <pkg> (if the hold is not deliberate)"
  else
    report OK held "no held packages"
  fi
fi

# --- Pins ----------------------------------------------------------------------------------------------------
PINS=()
[[ -s "$ROOT/etc/apt/preferences" ]] && PINS+=("$ROOT/etc/apt/preferences")
for f in "$ROOT"/etc/apt/preferences.d/*; do
  case "$f" in *.dpkg-new|*.dpkg-old|*.dpkg-dist|*.ucf-*) continue ;; esac  # apt ignores these; see leftovers
  [[ -s "$f" ]] && PINS+=("$f")
done
if (( ${#PINS[@]} )); then
  report WARN pins "apt pin files can force an older or other-source version: ${PINS[*]#"$ROOT"}" \
    "apt-cache policy <pkg> shows which source wins and why"
else
  report OK pins "no apt pin files"
fi

# --- Third-party sources -------------------------------------------------------------------------------------
THIRD=(); DISABLED=()
for f in "$ROOT"/etc/apt/sources.list.d/*.list "$ROOT"/etc/apt/sources.list.d/*.sources; do
  [[ -e "$f" ]] || continue
  name=${f##*/}
  case "$name" in ubuntu.sources|debian.sources) continue ;; esac
  if grep -qiE '^[[:space:]]*Enabled:[[:space:]]*no' "$f" \
     || { [[ "$f" == *.list ]] && ! grep -qE '^[[:space:]]*deb' "$f"; }; then
    DISABLED+=("$name")
  else
    THIRD+=("$name")
  fi
done
if (( ${#THIRD[@]} )); then
  report INFO third-party "enabled third-party sources: ${THIRD[*]}" \
    "do-release-upgrade disables these; re-enable each one afterwards"
fi
if (( ${#DISABLED[@]} )); then
  report WARN third-party "disabled sources (often from an earlier release upgrade): ${DISABLED[*]}" \
    "re-enable the ones you still use, for the new release's codename"
fi
(( ${#THIRD[@]} + ${#DISABLED[@]} )) || report OK third-party "no third-party sources"

# --- Leftovers from an earlier release upgrade ---------------------------------------------------------------
LEFT=()
for f in "$ROOT"/etc/apt/sources.list*.distUpgrade "$ROOT"/etc/apt/sources.list.d/*.distUpgrade \
         "$ROOT"/etc/apt/sources.list.d/*.save "$ROOT"/etc/apt/*/*.dpkg-new "$ROOT"/etc/apt/*/*.dpkg-old \
         "$ROOT"/etc/apt/*/*.dpkg-dist; do
  [[ -e "$f" ]] && LEFT+=("${f#"$ROOT"}")
done
if (( ${#LEFT[@]} )); then
  report WARN leftovers "files left by an earlier or unfinished upgrade: ${LEFT[*]}" \
    "diff each against its live file; .dpkg-new/.dpkg-dist are the package's new version of a file you changed"
else
  report OK leftovers "no release-upgrade leftovers"
fi

# --- Packages no configured source offers --------------------------------------------------------------------
if [[ $LIVE == true ]] && have apt; then
  OBS=$(apt list '?obsolete' 2>/dev/null | sed -n 's/\/.*//p' | grep -v '^Listing' | xargs)
  if [[ -n "$OBS" ]]; then
    report WARN obsolete "installed but offered by no configured source: $OBS" \
      "from a disabled third-party source: re-enable it; old-release libraries after a release upgrade are normal (autoremove); a leftover that clashes causes 'trying to overwrite ... also in package'"
  else
    report OK obsolete "every installed package has a source"
  fi
fi

# --- Disk space ----------------------------------------------------------------------------------------------
free_mb() { df -Pm "$1" 2>/dev/null | awk 'NR==2 {print $4}'; }
ROOTFREE=$(free_mb "${ROOT:-/}")
if [[ -n "$ROOTFREE" ]]; then
  if (( ROOTFREE < 3072 )); then
    report BLOCK disk "only ${ROOTFREE} MB free on /: a release upgrade needs several GB" \
      "sudo apt clean && sudo apt autoremove --purge"
  elif (( ROOTFREE < 6144 )); then
    report WARN disk "${ROOTFREE} MB free on /: tight for a release upgrade" "free some space first"
  else
    report OK disk "${ROOTFREE} MB free on /"
  fi
fi
if [[ $LIVE == true ]] && mountpoint -q /boot 2>/dev/null; then
  BOOTFREE=$(free_mb /boot)
  [[ -n "$BOOTFREE" ]] && (( BOOTFREE < 200 )) && report WARN disk "only ${BOOTFREE} MB free on /boot" \
    "sudo apt autoremove --purge removes old kernels"
fi

# --- Pending reboot ------------------------------------------------------------------------------------------
RR=
for f in "$ROOT/run/reboot-required" "$ROOT/var/run/reboot-required"; do [[ -e "$f" ]] && RR=$f && break; done
if [[ -n "$RR" ]]; then
  WHY=$(xargs < "${RR}.pkgs" 2>/dev/null || true)
  report WARN reboot "a reboot is pending${WHY:+ (for: $WHY)}" \
    "reboot before a release upgrade (on WSL: wsl --shutdown from Windows)"
else
  report OK reboot "no reboot pending"
fi

if [[ $BLOCKED == true ]]; then
  echo "Result: BLOCKED - fix the BLOCK lines before upgrading."
  exit 1
fi
echo "Result: ready."
exit 0
