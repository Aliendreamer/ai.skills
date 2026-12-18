# Design

## Context

See proposal.md for the motivation and specs/upgrade-linux/spec.md for the required behaviour. On the author's
machine (2026-12-18) the skill runs on Ubuntu 24.04 under WSL, with five third-party sources: Docker, Google
Chrome, NVIDIA container toolkit, Dart and Ubuntu Pro (ESM).

## Approaches

1. **SKILL.md only.** Steps and troubleshooting as prose, with the agent putting together the checks each time.
   This is the simplest approach, but the checks drift from run to run.
2. **SKILL.md plus a read-only pre-flight script.** (chosen) One command reports every known blocker the same way
   every time. It matches the house style of `setup-wsl` and `cleanup-local-wsl`, which bundle a script called by
   path.
3. **Two skills (routine and release).** Each is smaller, but they share most of their troubleshooting, so it would
   be duplicated.

## Decisions

- **apt only** (Ubuntu, Debian, and derivatives). Fedora, Arch and other non-apt distros are out of scope.
- **The agent never runs `sudo`, never changes the system, and never shuts down WSL.** The script is read-only.
  The skill hands the user each command.
- **Order:** check → `apt update && apt full-upgrade -y` → `autoremove --purge` → `clean` → `fstrim -av` → reboot if
  needed (`wsl --shutdown` from Windows on WSL) → set `Prompt=lts` → `do-release-upgrade` → confirm
  `/etc/os-release`, re-enable third-party sources, repeat the routine upgrade.
- **Troubleshooting is keyed by symptom**, the error text the user sees, so the agent can match it directly.
- **File conflicts** ("trying to overwrite … which is also in package …"): identify the old package from the
  message and check its origin. The user removes it (`dpkg --remove --force-depends`), then runs
  `dpkg --configure -a` and `apt --fix-broken install`, and resumes. Removing beats `--force-overwrite` because the
  old package is what stays in the way.
- **No snap.** The skill and script leave snap out entirely; the user's machines don't use it.
- **The script has a `--root DIR` test mode**, as in `setup-wsl.sh`: it reads `DIR/etc/...` and skips live system
  queries, so it can be tested on a scratch tree.

## Left to the builder

The exact output format of the script (one line per check: `OK` / `WARN` / `BLOCK` plus a hint).
