# setup-git-credentials Specification

## Purpose

Defines how the Git credentials skill installs the latest Git Credential Manager and sets up per-host sign-in (Azure
DevOps, GitHub, GitLab and others) with the user's chosen method, the in-memory credential cache by default with an
optional encrypted store, and an optional secure Microsoft token cache on Ubuntu/Debian (WSL2 or native): what it
asks, what it checks, what it may change itself, what it hands to the user, how it treats secrets, and the contract of
its bundled keyring session script.

## Requirements

### Requirement: Ask the environment, the hosts and the scope before any step

Before running or handing off any setup step, the skill SHALL ask the user whether the machine is WSL, presenting what
it detected; which Git hosts are in use (Azure DevOps, GitHub, GitLab.com, self-hosted GitLab, other), pre-filled from
the hosts of the remotes it found; and, for each selected host, which sign-in method they prefer, offering only the
methods Git Credential Manager supports for that host.

#### Scenario: Hosts pre-filled from remotes

- **WHEN** the remotes it checked point at `github.com` and `dev.azure.com`
- **THEN** the hosts question offers GitHub and Azure DevOps as selected and lets the user add or remove hosts

#### Scenario: WSL detected

- **WHEN** the kernel or environment identifies a WSL instance
- **THEN** the skill says it looks like WSL, asks the user to confirm, and asks the hosts and sign-in methods before
  doing anything else

#### Scenario: User overrides the detection

- **WHEN** the user answers differently from what was detected
- **THEN** the skill follows the user's answer and says which steps that changes

### Requirement: Sign-in methods offered per host

The sign-in methods offered SHALL be: Azure DevOps — OAuth in a browser or with a device code; GitHub — browser, device
code or PAT; GitLab.com — browser or PAT; self-hosted GitLab — a registered OAuth application or PAT; other hosts —
GCM's prompt. Where no browser can open, device code (or PAT for GitLab) SHALL be the suggested answer.

#### Scenario: Sign-in method asked per host

- **WHEN** the user selects GitHub and GitLab.com on WSL without a browser
- **THEN** the skill asks the sign-in method for each, suggests device code for GitHub and PAT for GitLab.com, and
  does not offer device code for GitLab.com

#### Scenario: No Azure DevOps

- **WHEN** the user's hosts are GitHub and GitLab only
- **THEN** the skill sets neither `credential.azreposCredentialType` nor `credential.msauthUseBroker`, and does not
  offer the Microsoft token cache or auto-start extras

### Requirement: The default flow runs without a scope question

The default flow — install GCM, configure it, set the `cache` credential store, the Azure DevOps settings and the
per-host sign-in, clean remotes — SHALL then run without a further scope question, skipping steps already in place. The
credential store choice, the secure Microsoft token cache and its auto-start SHALL be offered as optional extras after
verification, the token cache and auto-start only when Azure DevOps is a selected host.

#### Scenario: Step already in place

- **WHEN** a step's checks show it is already in place (for example GCM at the latest version and
  `credential.credentialStore` set)
- **THEN** the skill reports it as done and does not repeat it unless the user asks

### Requirement: Steps run in dependency order

The skill SHALL walk the steps in an order where each step's preconditions hold: GCM installed before it is
configured; the default flow verified before the optional extras are offered; a GPG key and an initialized `pass`
store before `credential.credentialStore` is set to `gpg`; a reachable Secret Service before the token-cache
verification.

#### Scenario: Switch to GPG without a pass store

- **WHEN** the user chooses the GPG + `pass` store at the end and no `pass` store is initialized
- **THEN** the skill hands off key creation and `pass init` first and sets `credential.credentialStore gpg` only after
  the user confirms they are done and the `.gpg-id` check passes; until then `cache` stays in effect

#### Scenario: Extras before the default flow works

- **WHEN** the default flow's verification has not passed
- **THEN** the skill does not offer the store choice or the token-cache extras and reports what failed instead

### Requirement: Sign-in is configured per selected host

For each selected host the skill SHALL configure Git Credential Manager for the sign-in method the user chose, writing
the method explicitly: for Azure DevOps `credential.azreposCredentialType oauth`, `credential.msauthUseBroker false` and
`credential.msauthFlow` `system` or `devicecode`; for GitHub `credential.https://github.com.gitHubAuthModes` `browser`,
`device` or `pat`.

#### Scenario: Azure DevOps

- **WHEN** the user selects Azure DevOps and chooses device code
- **THEN** after confirmation the skill sets `credential.azreposCredentialType oauth`, `credential.msauthUseBroker
  false` and `credential.msauthFlow devicecode` and shows each resulting value

#### Scenario: GitHub without a browser

- **WHEN** the user chooses device code for GitHub
- **THEN** the skill sets `credential.https://github.com.gitHubAuthModes device` and tells the user the first fetch
  will show a code to enter on another device

### Requirement: Sign-in for GitLab and other hosts

The method SHALL also be written explicitly for GitLab.com `credential.https://gitlab.com.gitLabAuthModes` `browser` or
`pat`; for self-hosted GitLab `credential.<url>.provider gitlab` with either the user's registered OAuth application or
`gitLabAuthModes pat`; for other hosts nothing.

#### Scenario: Self-hosted GitLab

- **WHEN** the user selects a self-hosted GitLab instance
- **THEN** the skill asks whether an OAuth application is registered for GCM; with one, it configures that instance's
  client ID and provider; without one, it configures PAT sign-in so GCM prompts for the PAT once and stores it

### Requirement: Credentials stay in the credential store

In every case the credential SHALL end up in the configured credential store, not in a remote URL or a plain-text file.
When a host-specific helper (for example `gh auth git-credential` or `glab auth git-credential`) overrides GCM for a
selected host, the skill SHALL report it and ask whether to keep it or hand that host to GCM.

#### Scenario: gh helper overrides GCM

- **WHEN** `credential.https://github.com.helper` points at `gh auth git-credential`
- **THEN** the skill reports it and, if the user wants GCM for GitHub, removes those entries after confirmation

### Requirement: GCM is installed from the latest release

The skill SHALL NOT pin a Git Credential Manager version. It SHALL determine the latest release tag and the machine's
architecture, confirm that the matching `gcm-linux-<x64|arm64>-<version>.deb` asset exists, and hand the user the
download and `sudo apt install` commands with that URL and file name filled in.

#### Scenario: Fresh install on x64

- **WHEN** GCM is not installed, the architecture is `amd64` and the latest tag is `v3.0.2`
- **THEN** the skill hands off `wget` of `.../download/v3.0.2/gcm-linux-x64-3.0.2.deb` and
  `sudo apt install ./gcm-linux-x64-3.0.2.deb`, then after the user reports back runs `git-credential-manager
  configure` and shows `git-credential-manager --version`

#### Scenario: Unsupported architecture

- **WHEN** `dpkg --print-architecture` is neither `amd64` nor `arm64`
- **THEN** the skill says no `.deb` is published for it and stops the install step

### Requirement: Release lookup and upgrades

When the skill cannot reach the release metadata itself, it SHALL hand the lookup to the user instead of using a
remembered version. When an installed GCM is older than the latest release, it SHALL report both versions and offer the
same hand-off as an upgrade.

#### Scenario: Release lookup blocked

- **WHEN** the agent's request to the release metadata fails
- **THEN** the skill gives the user the lookup command and waits for the version, and does not fall back to a fixed
  version

### Requirement: Credential store choice is offered at the end

The default flow SHALL set `credential.credentialStore cache`, unless a working `gpg` store is already configured, in
which case it SHALL leave it.

#### Scenario: Azure DevOps only

- **WHEN** Azure DevOps is the only selected host
- **THEN** the skill does not ask the store question, because Azure DevOps OAuth tokens are held by the Microsoft
  token cache and not the credential store, and instead tells the user where those tokens are kept — the Secret
  Service, or the plain-text `~/.local/.IdentityService/msal.cache` — and offers the secure token-cache extra

#### Scenario: Existing GPG store

- **WHEN** the checks find `credential.credentialStore gpg` and an initialized `pass` store
- **THEN** the default flow does not change the store, and the end question asks whether to keep GPG or switch to
  `cache`

### Requirement: The store choice is explained

After the default flow verifies, whenever a host other than Azure DevOps is selected, the skill SHALL ask every time
which store to keep, stating that `cache` holds credentials in memory only — 900 seconds by default, lost on timeout or
WSL restart — and that GPG + `pass` keeps them encrypted on disk but needs a GPG key and a `pass` store.

#### Scenario: Choice after the default flow

- **WHEN** the default flow verifies and a host other than Azure DevOps is selected
- **THEN** the skill asks which store to keep and says what `cache` and GPG + `pass` each mean

### Requirement: Keeping cache or switching to GPG

When the user keeps `cache`, the skill SHALL offer a longer timeout via `credential.cacheOptions "--timeout <seconds>"`.
Choosing GPG + `pass`, it SHALL walk the GPG key, `pass init` and `.gpg-id` gate before setting `credentialStore gpg`,
and tell the user they will sign in once more.

#### Scenario: Keep cache with a longer timeout

- **WHEN** the user keeps `cache` and asks for a working day
- **THEN** after confirmation the skill sets `credential.cacheOptions "--timeout 28800"` and shows the value

### Requirement: Agent changes only user-level Git configuration, after confirmation

The skill MAY run read-only checks at any time. After the user confirms each change, it MAY run `git config --global`
for the credential settings, `git-credential-manager configure`, and `git remote set-url` to a URL without
credentials. It SHALL NOT invoke `sudo`. It SHALL hand the user as exact commands every package install, `gpg` key
generation, `pass init`, `secret-tool` store or clear, shell rc edit, and the first authenticating `git fetch`.

#### Scenario: Confirmed configuration change

- **WHEN** the user confirms a listed `git config` or `set-url` change
- **THEN** the skill runs exactly that change and shows the resulting value

#### Scenario: Step needs sudo or interaction

- **WHEN** a selected step needs `sudo`, a password prompt or a browser/device-code login
- **THEN** the skill prints the exact command with the user's values filled in, waits for the user to report back,
  and re-runs the relevant check

#### Scenario: Change fails

- **WHEN** a change the skill runs fails
- **THEN** the skill reports the failure and hands off the command instead of retrying another way

### Requirement: Secrets are never shown and found exposures are reported

The skill SHALL NOT print, read back or log a token, password or credential file's contents. When it finds a remote
URL with embedded credentials or a plain-text credential store, it SHALL show the location with the secret part
redacted, offer the clean URL or the removal command, and tell the user to revoke the exposed PAT.

#### Scenario: Remote URL contains a PAT

- **WHEN** `git remote -v` shows a URL with a user-info part containing a password or token
- **THEN** the skill shows the remote with the secret replaced by a placeholder, proposes the clean URL, and reminds
  the user to revoke that PAT, naming where for that host (Azure DevOps, GitHub or GitLab)

#### Scenario: SSH remote

- **WHEN** a remote uses SSH
- **THEN** the skill leaves it unchanged and does not flag it

#### Scenario: Plain-text credential file present

- **WHEN** `~/.git-credentials` exists or `credential.helper` is `store`
- **THEN** the skill reports it without reading its contents and hands off its removal after the secure store works

### Requirement: Setup ends with verification

The skill SHALL verify the default flow before offering any extra: the expected `git config` values
(`credential.credentialStore`, a GCM `credential.helper`, and the per-host settings it made), and for each selected host
a `git fetch` the user runs that signs in, followed by a second `git fetch` that completes without a prompt.

#### Scenario: Second fetch needs no sign-in

- **WHEN** the user runs a second `git fetch` against a host after signing in once, within the cache timeout
- **THEN** it completes without a prompt, showing the credential was stored

### Requirement: Extras are verified again

After any extra the skill SHALL re-verify what that extra changed: for the GPG + `pass` store, `credentialStore gpg` and
a fetch that prompts once and then not again; for the Microsoft token cache, a Secret Service round-trip with a
throwaway test secret that is cleared afterwards and an Azure DevOps fetch without the `cannot persist Microsoft
authentication token cache securely` warning. It SHALL report each check as passed or failed.

#### Scenario: Token-cache warning still appears

- **WHEN** the user reports the plain-text fallback warning after setup
- **THEN** the skill offers the secure token-cache extra (or, if done, checks that the fetch ran in a shell with a
  reachable Secret Service and walks it again); it does not suggest `credential.azreposUseMicrosoftSharedCache` as a
  fix

### Requirement: Keyring session script reuses a live session

The bundled keyring session script, when sourced, SHALL export a D-Bus session address with a reachable Secret
Service. It SHALL reuse an existing reachable session (from the environment or one it saved earlier) and start a new
D-Bus session or keyring daemon only when none is reachable. Sourcing it repeatedly, or in many terminals, SHALL NOT
start additional daemons while a reachable session exists. It SHALL NOT prompt or print on success, so it is safe in a
shell rc.

#### Scenario: Second terminal

- **WHEN** the script is sourced in a new terminal while a session started by an earlier terminal is alive
- **THEN** the new terminal uses that session and no new `dbus-daemon` or `gnome-keyring-daemon` process starts

#### Scenario: Stale saved session

- **WHEN** the saved session is no longer reachable (for example after `wsl --shutdown`)
- **THEN** the script starts a new session, saves it, and exports it

#### Scenario: Secret Service already provided

- **WHEN** the current session already offers Secret Service (for example a native desktop or systemd user session)
- **THEN** the script changes nothing
