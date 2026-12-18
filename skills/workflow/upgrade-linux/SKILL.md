---
name: upgrade-linux
description: "Use when upgrading an Ubuntu or Debian machine (WSL or not): routine apt upgrades and the jump to the latest Ubuntu LTS, in a fixed order, plus troubleshooting when an upgrade fails or is hijacked. Covers do-release-upgrade refusing to run (Prompt=never, the WSL default), 'No new release found', held packages, pins and third-party sources that install an older or newer version, leftovers of an earlier failed attempt, 'trying to overwrite ... which is also in package' file conflicts, interrupted dpkg runs and dpkg lock errors. Bundles a read-only pre-flight script, upgrade-check.sh. Every sudo step and wsl --shutdown is handed to the user. Trigger terms - upgrade ubuntu, update linux, apt upgrade, full-upgrade, do-release-upgrade, upgrade to latest lts, release upgrade fails, package conflict, held back, dpkg error, trying to overwrite, Prompt=never, upgrade wsl ubuntu."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [linux, ubuntu, debian, wsl, apt, upgrade, do-release-upgrade, lts, dpkg, troubleshooting]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: Aliendreamer
---

# Upgrade Linux

Takes an apt-based machine (Ubuntu, Debian, and derivatives; WSL or not) through a routine upgrade and, on Ubuntu,
up to the latest LTS. When a step fails, the troubleshooting section below gives the fix for each error. The script
lives next to this SKILL.md: call it by that path (`<skill-dir>` below).

**Never run `sudo`, never change system files, never remove packages or sources, and never shut down
WSL.** Give each of those steps to the user as an exact command and wait for them to report back. Read-only
commands (`cat`, `apt-cache policy`, `apt list`, `dpkg -S`, the check script) are yours to run.

**Any shell.** The user may be in bash, zsh, fish or another shell. Run the script as `bash <skill-dir>/upgrade-check.sh`.
Keep handed-over commands to plain syntax that works in all of them, and always quote apt patterns
(`apt list '?obsolete'`): unquoted, zsh treats `?` as a glob and fails with "no matches found".

## Steps

Do them in this order. Don't start the release upgrade (step 5) until steps 1–4 are clean.

0. **Check.** Run `bash <skill-dir>/upgrade-check.sh` and `cat /etc/os-release`. Read every `BLOCK` and `WARN`
   line to the user with its hint. Fix the `BLOCK` lines first (see Troubleshooting). The script changes
   nothing; re-run it after each fix.
1. **Routine upgrade.** Hand over:

   ```sh
   sudo apt update && sudo apt full-upgrade -y
   ```

   Read the output with the user. If any packages show as "kept back" or "held back", go to Troubleshooting.
2. **Clean up.**

   ```sh
   sudo apt autoremove --purge
   sudo apt clean
   ```

3. **Trim.** `sudo fstrim -av`. On WSL with a sparse VHD this returns freed space to Windows.
4. **Reboot if one is pending.** The check reports it. On WSL: the user runs `wsl --shutdown` from Windows, then
   reopens the distro. That ends this session, so give it last and say so.
5. **Release upgrade (Ubuntu only).** If the check showed `Prompt=never` or `Prompt=normal`, hand over the `sed`
   line it printed. Then:

   ```sh
   sudo do-release-upgrade
   ```

   It is interactive. The user answers its prompts. On WSL it may warn about running without systemd, or inside
   WSL; those warnings are expected. Answer yes to continue. If it reports **"No new release found"**, see
   Troubleshooting. Don't suggest `-d` unless the user asks.
6. **After the release upgrade.**
   - `cat /etc/os-release` confirms the new version.
   - Run the check again. The release upgrade disables third-party sources (Docker, Chrome, NVIDIA, PPAs): for each
     one the user still needs, give the line to re-enable it for the new release's codename. Use the vendor's
     current install docs for the right line; never guess a codename the vendor doesn't publish yet.
   - Repeat step 1, then step 2.

**Debian:** steps 0–4 apply. A Debian release upgrade means editing the apt sources to the new codename. It is
outside this skill: say so and point to the Debian release notes.

## Troubleshooting

Match the error the user sees. Every fix ends with re-running the step that failed.

| Symptom | Cause | Fix |
| ------- | ----- | --- |
| `Prompt is set to never so upgrading is not possible` | Ubuntu's WSL image ships `Prompt=never` | `sudo sed -i 's/^Prompt=never/Prompt=lts/' /etc/update-manager/release-upgrades` |
| `No new release found` on an LTS | LTS→LTS upgrades are offered only once the new LTS has its first point release (e.g. 26.04.1) | Wait for it. `-d` forces it early, at the user's own risk |
| `The following packages have been kept back` | A phased update, or a new dependency `upgrade` won't add | `full-upgrade` handles new dependencies. Phased updates arrive on their own; don't force them |
| Package won't upgrade at all | Held | `apt-mark showhold`; if the hold isn't deliberate, `sudo apt-mark unhold <pkg>` |
| An older or other version gets installed | A pin, or a third-party source, outranks Ubuntu | See **A source hijacks a package** |
| `Could not get lock /var/lib/dpkg/lock-frontend` | Another apt/dpkg is running, often `unattended-upgrades` after boot | Wait, then retry. **Never delete the lock files** |
| `dpkg was interrupted, you must manually run 'sudo dpkg --configure -a'` | An earlier run stopped midway | `sudo dpkg --configure -a`, then `sudo apt --fix-broken install` |
| `Unmet dependencies` / `broken packages` | Half-finished install | `sudo apt --fix-broken install` |
| `/etc/os-release` shows the new release, but the check reports an interrupted dpkg run | The release upgrade stopped after switching sources, before every package was configured | `sudo dpkg --configure -a`, `sudo apt --fix-broken install`, then step 1 and step 6 |
| `trying to overwrite '<file>', which is also in package <old>` | An old package still owns a file the new one ships | See **File conflict with an old package** |
| `Target ... is configured multiple times` | Duplicate source entries, often from an earlier attempt | See **Leftovers from an earlier attempt** |
| Not enough free space | Caches and old kernels | Step 2 |

### A source hijacks a package

1. `apt-cache policy <pkg>`: shows every version on offer, from which source, at which priority. The `***` marks
   the installed one, and the highest priority wins.
2. Look for the cause: a pin file in `/etc/apt/preferences.d/` (the check lists them), or a third-party source
   offering its own build.
3. Tell the user which source wins and why. Removing a pin or a source is their call. Hand over the `rm` or the
   edit; never do it yourself.

### File conflict with an old package

A release upgrade stops with `trying to overwrite '<file>', which is also in package <old> <version>`. The old
package is a leftover, often from a third-party source or an earlier release, and it blocks the upgrade until it
is removed. This is the known fix:

1. Name `<old>` from the message. Show where it came from: `apt-cache policy <old>`. The `apt list '?obsolete'`
   output from the check often lists it already.
2. Hand over the removal:

   ```sh
   sudo dpkg --remove --force-depends <old>
   ```

3. Then resume:

   ```sh
   sudo dpkg --configure -a
   sudo apt --fix-broken install
   ```

4. If `do-release-upgrade` stopped, run it again; it picks up from the current state. If the user still needs
   what `<old>` provided, reinstall it afterwards from the new release.

Prefer removing to `--force-overwrite`: overwriting leaves the old package installed and in the way for the next
upgrade.

### Leftovers from an earlier attempt

A failed earlier release upgrade leaves files such as `*.distUpgrade` and `*.save` in `/etc/apt/` and
`/etc/apt/sources.list.d/`, and sources commented out "disabled on upgrade to …". The check lists them.

1. Compare each leftover with its live file (`diff`). The live file is what apt uses.
2. Once the live sources are right, hand over deleting the leftovers. Never delete a live `.list` or `.sources`
   file.
3. `sudo apt update` should then run with no "configured multiple times" warnings.

## Guards

- The agent runs read-only commands only. Everything with `sudo`, and `wsl --shutdown`, goes to the user.
- Steps run in order. No release upgrade while the check shows a `BLOCK`, or before the routine upgrade is clean.
- Never delete apt or dpkg lock files. Never edit `/var/lib/dpkg/status` by hand.
- Never remove a package or a source the user hasn't picked.
- Don't suggest `do-release-upgrade -d`, `--force-overwrite` or `--force-all` unless the user asks, and say what
  each one risks when they do.
