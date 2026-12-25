# Proposal

## Why

Keeping an Ubuntu or Debian machine (WSL or not) current, and taking it to the next LTS, is a fixed sequence of
apt commands that is easy to get wrong when something breaks. The breakages recur. On WSL, `do-release-upgrade`
refuses to run because Ubuntu's WSL image ships `Prompt=never`. A third-party source or pin can install an older or
newer package than Ubuntu's. A failed earlier attempt can leave state behind. And a release upgrade can stop
because an old package still owns a file the new package needs. Last time, the fix was to remove that old package
by hand, after which the upgrade finished.

## What Changes

- New skill `skills/workflow/upgrade-linux/`. It holds the ordered sequence, from routine maintenance to the latest
  LTS, and a troubleshooting section keyed by the error the user sees.
- A bundled read-only script, `upgrade-check.sh`. It reports, in one run, everything that can block or hijack an
  upgrade: the release, the `Prompt=` setting, held packages, pin files, third-party sources, packages whose
  installed version no configured source offers, leftover `*.distUpgrade` files, a dpkg lock in use, an interrupted
  dpkg run, free disk space, and a pending reboot.
- As in `setup-wsl`, the agent runs only read-only commands. Every `sudo` command, and the WSL shutdown, is handed
  to the user.

## Impact

- New files under `skills/workflow/upgrade-linux/`; `catalog.json` and `.claude-plugin/marketplace.json`
  regenerated; README skill list.
