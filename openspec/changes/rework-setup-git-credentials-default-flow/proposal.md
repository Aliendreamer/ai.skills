## Why

`setup-git-credentials` pins Git Credential Manager to 2.9.1 while the current release is 3.0.2, and it treats the
GPG + `pass` encrypted store as the normal path. In practice the setup people actually run on Linux/WSL is shorter:

```bash
wget https://github.com/git-ecosystem/git-credential-manager/releases/download/v3.0.2/gcm-linux-x64-3.0.2.deb
sudo apt install ./gcm-linux-x64-3.0.2.deb
git-credential-manager configure
git config --global credential.credentialStore cache
git config --global credential.azreposCredentialType oauth
git config --global credential.msauthUseBroker false
```

That flow needs no GPG key, no `pass` store and no keyring, and it is the one the skill should walk by default. The
skill also decides the sign-in method per host from the environment instead of asking the user which one they want.

## What Changes

- **No pinned GCM version.** The skill looks up the latest release tag, picks the `.deb` asset for the machine's
  architecture (`gcm-linux-x64-<v>.deb` or `gcm-linux-arm64-<v>.deb`), confirms it exists and hands off the download
  and `apt install`. An installed GCM older than the latest release is reported, and the user can upgrade it.
- **New default flow:** install GCM → `git-credential-manager configure` → `credential.credentialStore cache` → for
  Azure DevOps `credential.azreposCredentialType oauth` and `credential.msauthUseBroker false` → sign-in per host →
  clean remotes → verify.
- **Ask the preferred sign-in method** per selected host (OAuth in a browser, OAuth with a device code, or a PAT that
  GCM prompts for and stores), offering only the methods GCM supports for that host and suggesting device code where
  no browser can open.
- **Store choice at the end.** After verification the skill explains that `cache` keeps credentials in memory only
  (900 s by default, gone after expiry or a WSL restart) and asks every time: keep `cache` (optionally with a longer
  `credential.cacheOptions "--timeout <s>"`) or switch to the encrypted, persistent GPG + `pass` store. GPG + `pass`
  is no longer part of the default flow.
- The secure MSAL token cache (GNOME Keyring / Secret Service) and its shell auto-start become optional extras
  offered at the end for Azure DevOps, rather than part of the main scope question.
- Unchanged: no `sudo`, never print or read a secret, confirm before every change, redacted remote checks, remote
  clean-up and PAT revoke reminder, the bundled `gcm-keyring-session.sh` and its contract, known pitfalls.
- Skill `version` 0.1.0 → 0.2.0; description and trigger terms updated (`credential cache`, `msauthUseBroker`,
  `gcm 3`).

## Capabilities

### New Capabilities

<!-- none -->

### Modified Capabilities

- `setup-git-credentials`: default flow, unpinned install, per-host sign-in method chosen by the user, credential
  store choice (cache vs GPG + `pass`) offered at the end, keyring parts optional.

## Impact

- `skills/workflow/setup-git-credentials/SKILL.md` rewritten; `gcm-keyring-session.sh` unchanged.
- `openspec/specs/setup-git-credentials/spec.md` updated on archive.
- `catalog.json` regenerated (description and version); `README.md` line updated if its wording changes.
- No change to the catalog library, the CLIs or the install flow.
