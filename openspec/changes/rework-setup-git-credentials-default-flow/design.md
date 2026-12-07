## Context

The skill today walks five parts chosen up front: install GCM 2.9.1, per-host sign-in + clean remotes, GPG + `pass`,
secure MSAL cache, auto-start. The user's working setup on Linux/WSL is GCM 3.0.2 + `credentialStore cache` +
`azreposCredentialType oauth` + `msauthUseBroker false`, and they want that to be the default, the GCM version
unpinned, the sign-in method asked rather than assumed, and GPG offered only as an option at the end.

Facts checked against upstream (2026-12-07):

- Latest release `v3.0.2`; Linux assets `gcm-linux-x64-3.0.2.deb` and `gcm-linux-arm64-3.0.2.deb` (plus `.tar.gz`).
- `credential.msauthUseBroker` defaults to `true` (use the OS account manager as broker). `false` keeps Microsoft
  sign-in on GCM's own browser / device-code flows.
- `credential.azreposCredentialType` defaults to `oauth`; setting it is explicit, not required.
- `credential.gitHubAuthModes`: `browser`, `device`, `pat`, `basic` (`oauth` = browser + device).
- `credential.gitLabAuthModes`: `browser`, `pat`, `basic` — no device flow.
- `credential.msauthFlow`: `auto`, `embedded`, `system` (browser), `devicecode`.
- `credential.cacheOptions`: passed to `git credential-cache`; default timeout 900 s, e.g. `"--timeout 28800"`.

## Goals / Non-Goals

**Goals:**

- The common case — fresh Linux/WSL, Azure DevOps and/or GitHub — is the user's six commands, walked with the
  skill's checks, confirmations and verification.
- The skill never goes stale on a GCM version.
- The user chooses the sign-in method and the credential store knowingly.

**Non-Goals:**

- Changing `gcm-keyring-session.sh` or its contract.
- Windows Credential Manager bridging, non-apt distros, macOS (unchanged from the original change).
- Migrating credentials between `cache` and GPG + `pass` — switching stores means signing in once more.

## Decisions

**Flow shape: default path, then optional extras.** Steps become: 1 ask WSL → 2 read-only checks → 3 ask hosts and
sign-in method per host → 4 default flow (install/upgrade GCM, `configure`, `credentialStore cache`, Azure DevOps
settings, per-host sign-in settings, clean remotes) → 5 verify → 6 offer extras: store choice (keep `cache` ± timeout,
or GPG + `pass`), and for Azure DevOps the secure MSAL cache + auto-start → 7 remove plain-text leftovers. The old
up-front five-part multi-select is dropped: the default path is not optional, and the extras are asked at the point
where the user can judge them (after the basic sign-in works). Parts already in place are still detected and skipped.

**`azreposCredentialType oauth` and `msauthUseBroker false` only when Azure DevOps is a selected host.** Both affect
only the Microsoft provider. Setting them for a GitHub-only user adds config with no effect. Alternative — always set
them, as the user's command list does — was rejected as noise; the user's list was written for an Azure DevOps
machine.

**Sign-in method question per host, options limited to what GCM supports:**

| Host | Options | Setting |
| ---- | ------- | ------- |
| Azure DevOps | browser / device code | `credential.msauthFlow system` / `devicecode` |
| GitHub | browser / device code / PAT | `credential.https://github.com.gitHubAuthModes browser` / `device` / `pat` |
| GitLab.com | browser / PAT | `credential.https://gitlab.com.gitLabAuthModes browser` / `pat` |
| Self-hosted GitLab | OAuth app / PAT | unchanged from today (`provider gitlab`, client ID/secret or `pat`) |
| Other | GCM prompt | nothing to set |

Without a browser (plain WSL, no WSLg/`wslu`), device code is pre-selected and browser is shown with that caveat. The
chosen method is always written explicitly, so GCM never falls back to a method the user did not pick (its
auto-detection would otherwise offer every mode it supports). Azure DevOps PAT
(`azreposCredentialType pat`) is not offered: GCM creates that PAT itself after an OAuth sign-in, so it is not a
different sign-in method for the user.

**Latest release lookup is read-only and done by the agent; download and install are handed off.**

```bash
case "$(dpkg --print-architecture)" in amd64) a=x64 ;; arm64) a=arm64 ;; *) a= ;; esac
v=$(curl -fsSL https://api.github.com/repos/git-ecosystem/git-credential-manager/releases/latest |
    sed -nE 's/.*"tag_name": *"v([^"]+)".*/\1/p')
curl -fsIL -o /dev/null "https://github.com/git-ecosystem/git-credential-manager/releases/download/v$v/gcm-linux-$a-$v.deb"
```

If the agent cannot reach GitHub (sandbox, proxy), it hands the lookup to the user rather than falling back to a
hard-coded version. Hand-off uses the user's own form: `wget <url>` then `sudo apt install ./gcm-linux-<a>-<v>.deb`.
Unsupported architecture → say so and stop part 1.

**Store choice asked every time, at the end.** `cache` is set in the default flow so sign-in works immediately and
needs no GPG. After verification the skill states the trade-off in one line each and asks: keep `cache` (offer a
`cacheOptions` timeout, e.g. 8 h), or switch to GPG + `pass` (the existing part 3 steps and `.gpg-id` gate, then
`credentialStore gpg`). If the check found `credentialStore gpg` already set and working, the default flow leaves it
and the end question becomes "keep gpg or switch to cache".

**Version 0.2.0.** Behaviour changes for existing users (default store differs), so a minor bump.

## Risks / Trade-offs

- [`cache` loses credentials on timeout / WSL restart → repeated sign-ins] → stated plainly at the store question;
  timeout option and GPG + `pass` offered.
- [MSAL plain-text cache warning still appears for Azure DevOps with `cache`, since the MSAL cache is separate from
  the credential store] → the secure MSAL cache extra is offered whenever Azure DevOps is selected, and the
  verification step still checks for the warning.
- [GitHub API rate limit or no network for the agent] → hand the lookup to the user; never fall back to a pinned
  version.
- [Existing 0.1.0 users who already run GPG + `pass`] → detected in checks; the skill never downgrades the store
  without asking.
