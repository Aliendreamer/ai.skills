---
name: setup-git-credentials
description: "Use when the user wants Git Credential Manager (GCM) set up or upgraded on Ubuntu/Debian or WSL2, wants Git to stop using a PAT in the remote URL or a plain-text credential file, wants OAuth or device-code sign-in for Azure DevOps, GitHub or GitLab, asks about credential.credentialStore cache vs gpg, msauthUseBroker or azreposCredentialType, or sees 'cannot persist Microsoft authentication token cache securely' / 'using plain-text fallback token cache'. Bundles gcm-keyring-session.sh for a D-Bus + GNOME Keyring session without systemd. Trigger terms - git credentials, setup git linux, git credential manager, gcm, gcm 3, install gcm, credential cache, credentialStore, msauthUseBroker, PAT in URL, token in remote, github auth, gitlab auth, azure devops auth, device code, pass, gpg store, gnome keyring, msal token cache, wsl git auth."
disable-model-invocation: false
user-invocable: true
metadata:
  type: skill
  tags: [git, credentials, gcm, oauth, github, gitlab, azure-devops, credential-cache, gpg, pass, keyring, wsl, security]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.2.0
  author: Aliendreamer
---

# Setup Git Credentials

Take a Linux (Ubuntu/Debian, WSL2 or native) Git setup to Git Credential Manager (GCM) signing in to each host —
Azure DevOps, GitHub, GitLab or any other HTTPS host — with the sign-in method the user picks and no PAT in a remote
URL. The default flow keeps GitHub, GitLab and other hosts' credentials in Git's in-memory cache; an encrypted on-disk
store (GPG + `pass`) and, for Azure DevOps, a secure Microsoft token cache are offered at the end. SSH remotes carry no
token and are left alone.

**Three rules hold for the whole skill:**

- **Never run `sudo`.** Anything that needs it is handed to the user as an exact command.
- **Never print or read a secret.** No token, password, PAT, client secret or credential-file contents in your output,
  your commands' output, or your notes. Redact before displaying (see step 2).
- **Confirm before every change you make yourself.** You may only change global Git credential settings
  (`git config --global`, `git-credential-manager configure`) and remote URLs (`git remote set-url`). Ask once per
  stage, listing the exact commands, then run exactly those. If one fails — permissions, agent sandbox — report it and
  hand the command to the user; do not work around it.

Skip a question the user has already answered ("I only use GitHub" answers the hosts question). If the user leaves a
choice to you, keep what is already in place.

`gcm-keyring-session.sh` lives next to this SKILL.md — call it by that path (`<skill-dir>` below).

## The flow

| Stage | What it changes | Agent runs | User runs |
| ----- | --------------- | ---------- | --------- |
| A. Install GCM (latest) | `git-credential-manager` package, `credential.helper` | release lookup, `git-credential-manager configure` | `wget` + `sudo apt install` of the `.deb` |
| B. Default config | `credentialStore cache`; Azure DevOps: `azreposCredentialType`, `msauthUseBroker`, `msauthFlow` | `git config --global` | — |
| C. Sign-in per host + clean remotes | per-host auth-mode settings, remote URLs | `git config`, `git remote set-url` | OAuth app details (self-hosted GitLab), revoking PATs |
| D. Verify | — | config read-back | first and second `git fetch` per host |
| **Extra 1.** Store choice — every time a non-Azure host is selected | keep `cache` (± timeout) or GPG + `pass` | `git config` after the gate | `apt`, `gpg --full-generate-key`, `pass init` |
| **Extra 2.** Secure MSAL token cache — Azure DevOps only | D-Bus session + GNOME Keyring | `--check` | `apt`, sourcing the script, `secret-tool` test |
| **Extra 3.** Auto-start in new shells — with extra 2 | a copy of the script + one rc line | — | copy + rc edit |

A–D always run (skipping what is already in place). The extras are offered only after D passes.

**Two separate places hold credentials.** The credential store (`cache` or `gpg`) holds GitHub, GitLab and other
hosts' credentials. Azure DevOps OAuth tokens never go there: Microsoft's sign-in library (MSAL) keeps them in its own
token cache — in the Secret Service when one is reachable, otherwise in the **plain-text** file
`~/.local/.IdentityService/msal.cache` (GCM then warns `using plain-text fallback token cache`). Changing one does not
change the other. With Azure DevOps on a machine without a Secret Service, tell the user this after stage D and offer
extra 2.

## Steps

### 1. Ask whether this is WSL

Detect first, then ask — the user's answer wins:

```bash
grep -qi microsoft /proc/sys/kernel/osrelease && echo wsl                   # or WSL_DISTRO_NAME is set
[ -d /run/systemd/system ] && echo systemd                                 # systemd is PID 1
command -v apt-get >/dev/null && echo apt
dpkg --print-architecture                                                  # amd64 or arm64
```

Ask: "This looks like WSL[, without systemd] / native Ubuntu[, with systemd]. Is that right?" (Yes · No). Then ask
"Can a browser open from this shell?" (Yes · No) — it decides which sign-in method step 3 suggests. On WSL also ask
"Is WSLg available (Linux GUI windows open on Windows)?" (Yes · No · Not sure) — extra 2's keyring needs it to show
its unlock prompt. No `apt-get` → say this skill covers Ubuntu/Debian only and stop.

### 2. Check what is already in place

Read-only. Keep the results for the later steps:

```bash
git-credential-manager --version 2>/dev/null
command -v git-credential-manager && dpkg -S "$(command -v git-credential-manager)" 2>/dev/null   # package-owned?
git config --get-all --show-scope credential.helper                 # system, global and local
git config --get-regexp --show-scope '^credential\..+\.helper$'     # per-host helpers, e.g. gh / glab
git config --global --get-regexp \
  '^credential\..*(credentialstore|cacheoptions|authmodes|provider|azreposcredentialtype|msauthusebroker|msauthflow)$'
test -s "${PASSWORD_STORE_DIR:-$HOME/.password-store}/.gpg-id" && echo pass-initialized
test -e ~/.git-credentials && echo plaintext-credentials-file
test -e ~/.local/.IdentityService/msal.cache && echo msal-cache-file
```

The GPG key listing is needed only for extra 1 and the keyring `--check` only for extra 2 — run them there, not
here (`gpg` creates `~/.gnupg` on first run).

`credential.helper` is a list, and an empty entry resets it: only the entries after the last empty one are in effect.

Run the remote commands below in the repo the user is working in (`git -C <repo>` for others).

**Remotes — never run a bare `git remote -v`;** its output can contain the PAT. Use these two instead — one redacts,
one lists only the hosts:

```bash
git remote -v | sed -E -e 's#(https?://)[^/]*:[^/]*@#\1***:***@#' -e 's#(https?://)[^/:@]{20,}@#\1***@#'
git remote -v | sed -E -e 's#^[^\t]*\thttps?://([^/]*@)?([^/]+).*#https \2#' \
                       -e 's#^[^\t]*\t(ssh://)?[^@/]*@([^:/]+).*#ssh \2#' | sort -u
```

Classify each HTTPS remote by what the redacted output shows before the host:

- `***:***@` → **credential embedded** (user:PAT);
- `***@` → a 20+ character user name, **possibly a PAT** (GitHub's `ghp_…`, GitLab's `glpat-…`) — ask the user;
- a short name such as the Azure DevOps organization (`https://org@dev.azure.com/org/...`) → harmless.

If the user says a `***@` name is not a token, leave that remote alone.

`git remote -v` does not show whether a separate push URL is set. Test each remote without printing it:
`git config --get-all remote.<name>.pushurl >/dev/null && echo pushurl-set`.

Ask whether to scan other repositories too: "Scan other repositories for HTTPS remotes?" (Only this repo · Yes,
`~/projects` · Another folder). For a folder: `find <dir> -maxdepth 3 -name .git -type d` and run both commands with
`git -C <repo>` in each.

### 3. Ask the hosts, then the sign-in method per host

**Hosts** — multi-select, pre-selected from the HTTPS hosts found in step 2:

- Azure DevOps (`dev.azure.com`, `*.visualstudio.com`)
- GitHub (`github.com`)
- GitLab.com
- Self-hosted GitLab — ask for the URL
- Other HTTPS host (Bitbucket, Gitea, …) — ask for the URL

**Sign-in method** — one question per selected host, offering only what GCM supports there. Put the suggested option
first: browser when one can open, otherwise device code (GitLab: PAT).

| Host | Options |
| ---- | ------- |
| Azure DevOps | OAuth in a browser · OAuth with a device code |
| GitHub | OAuth in a browser · OAuth with a device code · PAT (GCM prompts once and stores it) |
| GitLab.com | OAuth in a browser · PAT (GitLab has no device flow in GCM) |
| Self-hosted GitLab | registered OAuth application · PAT |
| Other host | nothing to ask — GCM prompts for the credential once and stores it |

Then say which of stages B and C are already done (step 2 results) and that the rest runs next; stage A is decided by
the release lookup in step 4.

| Stage | Done when |
| ----- | --------- |
| A | `git-credential-manager --version` prints the latest release (step 4) and the effective `credential.helper` list ends with it |
| B | `credential.credentialStore` is set, and for Azure DevOps the three settings read back as chosen |
| C | each selected host's auth-mode setting is present, no per-host helper overrides GCM unless the user keeps it, and no remote has an embedded credential |

### 4. Stage A — install GCM from the latest release

Never use a remembered version. Look it up (read-only; agent runs it):

```bash
case "$(dpkg --print-architecture)" in amd64) a=x64 ;; arm64) a=arm64 ;; *) a= ;; esac
v=$(curl -fsSL https://api.github.com/repos/git-ecosystem/git-credential-manager/releases/latest |
    sed -nE 's/.*"tag_name": *"v([^"]+)".*/\1/p')
echo "arch=$a version=$v"
curl -fsIL -o /dev/null \
  "https://github.com/git-ecosystem/git-credential-manager/releases/download/v$v/gcm-linux-$a-$v.deb" && echo asset-ok
```

- `a` empty → no `.deb` is published for this architecture; say so and stop stage A.
- The lookup fails (sandbox, proxy, rate limit) → hand those lines to the user and wait for the version they report.
- GCM installed and already at `$v` → stage A is done. Installed but older → show both versions and offer the
  upgrade (same hand-off). If step 2's `dpkg -S` found no package owning the binary, GCM was installed another way
  (tarball, script): say so and ask the user to remove that install first, or the old binary may stay on `PATH`.

Hand off, with `<arch>` and `<version>` replaced by the lookup's `$a` and `$v` — never by a version from memory:

```bash
wget https://github.com/git-ecosystem/git-credential-manager/releases/download/v<version>/gcm-linux-<arch>-<version>.deb
sudo apt install ./gcm-linux-<arch>-<version>.deb
rm ./gcm-linux-<arch>-<version>.deb
```

When the user reports done, after confirmation run `git-credential-manager configure` and
`git-credential-manager --version`. `configure` rewrites the global `credential.helper` (an empty reset entry, then
GCM) and may add its own entries such as `credential.https://dev.azure.com.useHttpPath` — those are expected.

### 5. Stage B — default config

Each change after confirmation; show the value read back.

**Credential store.** Set even when Azure DevOps is the only host — it is harmless there and ready for any other host
later. If step 2 found `credentialStore gpg` with `pass-initialized`, leave it — the end question
(extra 1) asks whether to keep it. Otherwise:

```bash
git config --global credential.credentialStore cache
```

**Azure DevOps** (only when selected):

```bash
git config --global credential.azreposCredentialType oauth     # Microsoft OAuth tokens, not GCM-created PATs
git config --global credential.msauthUseBroker false           # no OS account broker; use GCM's own flow
git config --global credential.msauthFlow devicecode           # or: system  (browser), per step 3
```

`msauthUseBroker` defaults to `true`. On Linux a broker exists only where Microsoft's identity broker is installed
(managed devices); `false` makes the browser / device-code choice above the one that is used. Settings already at the
wanted value are reported as done, not rewritten.

### 6. Stage C — sign-in per host and clean remotes

Write the chosen method explicitly, so GCM never offers a method the user did not pick. Settings scoped to a URL
(`credential.https://host.<key>`) affect only that host. Each change after confirmation:

| Host + chosen method | Set |
| -------------------- | --- |
| Azure DevOps | done in stage B (`msauthFlow`) |
| GitHub — browser / device code / PAT | `git config --global credential.https://github.com.gitHubAuthModes browser` (or `device`, `pat`) |
| GitLab.com — browser / PAT | `git config --global credential.https://gitlab.com.gitLabAuthModes browser` (or `pat`) |
| Self-hosted GitLab | `git config --global credential.<url>.provider gitlab`, then see below |
| Other host | nothing |

**Self-hosted GitLab.** With a registered OAuth application (an admin creates it with redirect URI
`http://127.0.0.1/` and scopes `read_repository write_repository`), set `credential.<url>.gitLabDevClientId
<application id>` yourself and hand off the secret so it never passes through you:

```bash
printf 'Client secret: '; stty -echo; read -r s; stty echo; echo
git config --global credential.<url>.gitLabDevClientSecret "$s"; unset s
```

With PAT, set `credential.<url>.gitLabAuthModes pat`; the user creates a PAT with
`read_repository`/`write_repository` scopes and pastes it at GCM's prompt on the first fetch.

**Helpers that bypass GCM.** If step 2 found `credential.https://github.com.helper` → `gh auth git-credential`, or a
`glab auth git-credential` helper for a GitLab host, those win over GCM for that host. Ask: keep the CLI's helper, or
use GCM? For GCM, after confirmation remove that host's entries:
`git config --global --unset-all credential.https://github.com.helper`.

**Clean remotes.** For each flagged remote, show the redacted URL and the clean one, and after confirmation rewrite
it without ever echoing the old URL:

```bash
git remote set-url <name> "$(git remote get-url <name> | sed -E 's#^(https?://)[^/]*@#\1#')"
git remote get-url <name>        # now clean — safe to show
```

If step 2 printed `pushurl-set` for that remote, clean the push URL the same way:

```bash
git remote set-url --push <name> "$(git remote get-url --push <name> | sed -E 's#^(https?://)[^/]*@#\1#')"
git remote get-url --push <name>
```

When a credential was found, tell the user: **revoke every PAT that was in a URL or in `~/.git-credentials`** — it
has been on disk in plain text; removing it from the URL does not un-expose it:

- Azure DevOps → User settings → Personal access tokens
- GitHub → Settings → Developer settings → Personal access tokens
- GitLab → Preferences (User settings) → Access tokens

### 7. Stage D — verify

Report each line as passed or failed:

- `git config --global --get credential.credentialStore` → `cache` (or the kept `gpg`)
- `git config --get-all --show-scope credential.helper` — the effective list ends with GCM (the exact path varies)
- `git config --global --get <key>` for each setting from stages B and C → the value set
- **per selected host**, the user runs `git -C <repo> fetch` in a repo of that host (ask for the path if step 2 did
  not find one). The first one signs in with the chosen method (browser, device code or PAT prompt) — or not at all
  if a valid token is already held; a **second** fetch right after must complete with no prompt.

If a second fetch prompts again: for GitHub, GitLab and other hosts the store is not saving — re-check
`credentialStore`, and for `gpg` the `.gpg-id` file and the `GPG_TTY` pitfall below. For Azure DevOps the token is
held by the MSAL cache, not the store — re-check that no `msauthFlow` or broker error was printed. Do not offer the
extras until D passes — report what failed instead.

**Azure DevOps without a Secret Service:** if the fetch printed `using plain-text fallback token cache`, tell the user
now that their Azure DevOps tokens are stored unencrypted in `~/.local/.IdentityService/msal.cache`, and that extra 2
fixes it.

### 8. Extras — offered after D passes

#### Extra 1 — Credential store choice (ask every time a non-Azure host is selected)

Ask only when GitHub, GitLab or another non-Azure host is selected — for Azure DevOps alone the store holds nothing
(its tokens are in the MSAL cache; see extra 2). State the trade-off, then ask "Which credential store?" with the one
in place first:

- **`cache`** — in memory only, 900 s by default; after the timeout or a WSL restart the next fetch signs in again.
  No GPG needed.
- **GPG + `pass`** — encrypted on disk, survives restarts; needs a GPG key and a `pass` store, and GPG may ask for
  its passphrase.

**Keep `cache`:** ask "How long should a sign-in last?" (15 minutes, the default · 1 hour · 8 hours, a working day) and,
for a non-default answer, after confirmation set it and read it back:

```bash
git config --global credential.cacheOptions "--timeout 28800"     # 3600 for 1 hour
```

The timeout applies from the next sign-in: credentials already cached keep the expiry they were stored with.

**Switch to GPG + `pass`:** hand off `sudo apt install -y gnupg pass`. Check for a key — `test -d ~/.gnupg &&
gpg --list-secret-keys --keyid-format LONG` — and if there is none, hand off `gpg --full-generate-key`.

The user then needs their **primary** key ID for `pass init` — not the encryption subkey. Show how to recognize it
on this example listing (made-up IDs):

```text
$ gpg --list-secret-keys --keyid-format LONG
sec   rsa4096/1A2B3C4D5E6F7A8B 2026-01-15 [SC]
      0123456789ABCDEF0123456789ABCDEF01234567
uid                 [ultimate] Jane Doe <jane@example.com>
ssb   rsa4096/8B7A6F5E4D3C2B1A 2026-01-15 [E]
```

The ID after the `/` on the **`sec`** line (`1A2B3C4D5E6F7A8B` here) is the one to use. The `ssb` line is the
subkey — GPG picks it automatically. Hand off `pass init <PRIMARY_KEY_ID>` with the user's own ID from their
listing.

**Gate:** only when `.gpg-id` exists, and after confirmation:

```bash
git config --global credential.credentialStore gpg
git-credential-manager configure
```

Setting `credentialStore gpg` before `pass` is initialized breaks every Git sign-in, on every host; until the gate
passes, `cache` stays in effect. Tell the user each host signs in once more (credentials are not moved between
stores), then repeat the two-fetch check from stage D.

**Already on GPG + `pass`:** ask whether to keep it or switch to `cache`; switching is the one `git config` line from
stage B.

#### Extra 2 — Secure MSAL token cache (Azure DevOps only)

Only when Azure DevOps is selected. First the user checks whether a Secret Service is already reachable from the
shell they run Git in — hand it off (in Claude Code: `! <skill-dir>/gcm-keyring-session.sh --check`). Do not rely on
running it yourself: your shell is not theirs, and a sandbox that blocks the socket looks the same as "not
reachable". Exit 0 and no plain-text warning in stage D → extra 2 is done.

Otherwise offer it, recommended when stage D showed `cannot persist Microsoft authentication token cache securely` /
`using plain-text fallback token cache`. On WSL without WSLg, say up front that the keyring cannot show its prompt
there, so this will most likely fail. Hand off:

```bash
sudo apt install -y dbus-x11 gnome-keyring libsecret-tools
. <skill-dir>/gcm-keyring-session.sh          # in the shell Git will run from
```

The script reuses a live session bus or the one saved by an earlier shell, starts `dbus-launch` only if neither is
reachable, and starts `gnome-keyring-daemon --components=secrets` only if no Secret Service owns the bus. It is
silent on success.

Then hand off the round-trip test, with a throwaway value, never a real password — `lookup` prints it back:

```bash
secret-tool store --label="GCM Test" app gcm-test     # type a dummy value
secret-tool lookup app gcm-test
secret-tool clear app gcm-test
```

GNOME Keyring may ask to create or unlock a keyring. On WSL that prompt needs WSLg; if no prompt can appear and the
store fails, stop here and tell the user — do not configure anything that depends on it — and repeat that their
Azure DevOps tokens stay in the plain-text `msal.cache`. Tell them to run Git from a new terminal: the shell that
sourced the script points at a keyring that cannot unlock, and Azure DevOps fetches from it may hang. Skip extra 3.
Otherwise verify: the round trip returned the dummy value,
the user's `--check` from that shell exits 0, and an Azure DevOps fetch from that shell signs in once more (the keyring
cache starts empty) and shows no warning.

#### Extra 3 — Auto-start in new shells (with extra 2)

Installed skill folders move between agents, so the rc line must not point into `<skill-dir>`. Find the shell with
`basename "$SHELL"` and hand off (shown for zsh; use `~/.bashrc` for bash):

```bash
mkdir -p ~/.local/share/setup-git-credentials
cp <skill-dir>/gcm-keyring-session.sh ~/.local/share/setup-git-credentials/
grep -qF 'setup-git-credentials/gcm-keyring-session.sh' ~/.zshrc ||
  echo '[ -f ~/.local/share/setup-git-credentials/gcm-keyring-session.sh ] && . ~/.local/share/setup-git-credentials/gcm-keyring-session.sh' >> ~/.zshrc
```

Every new terminal then joins the same session instead of starting new daemons. After `wsl --shutdown` the saved
session is gone; the next terminal starts a fresh one and the keyring may ask to be unlocked.

### 9. Remove plain-text leftovers

Only after stage D passes. Hand off each that applies:

- `~/.git-credentials` exists → `rm ~/.git-credentials`. If `credential.helper` lists `store`, remove that entry
  after confirmation: `git config --global --unset credential.helper '^store$'`.
- `~/.local/.IdentityService/msal.cache` exists and extra 2 is done → MSAL now uses the keyring and the file is a
  stale plain-text copy of old tokens: `rm ~/.local/.IdentityService/msal.cache`.
- `msal.cache` exists and extra 2 is not done or failed → do not remove it (Azure DevOps sign-in depends on it); say
  once more that it holds tokens unencrypted.
- If a PAT was found in step 2, remind once more to revoke it, at the host's page listed in stage C.

## Known pitfalls

- **`cache` forgets** on timeout (900 s default) and on WSL restart — repeated sign-ins are expected, not a fault.
  Longer `credential.cacheOptions` timeout or GPG + `pass` (extra 1). This applies to GitHub, GitLab and other hosts
  only — Azure DevOps OAuth tokens live in the MSAL cache.
- **The store does not silence the MSAL warning** — neither `cache` nor `gpg`; the Microsoft token cache is separate
  (extra 2). Until extra 2 works, Azure DevOps tokens sit in plain text in `~/.local/.IdentityService/msal.cache`.
- **`credential.azreposUseMicrosoftSharedCache false` is not the fix** for the warning; a reachable Secret Service is.
- **`gcm-linux_amd64.deb` returns 404** — that is not the asset name. Use `gcm-linux-<x64|arm64>-<version>.deb`.
- **Do not paste `eval "$(dbus-launch --sh-syntax)"` into `.zshrc`** — each terminal starts another bus and keyring.
  Source the bundled script instead (extra 3).
- **GPG cannot prompt for the passphrase** (Git hangs, or gpg reports `Inappropriate ioctl for device`) → the user
  adds `export GPG_TTY=$(tty)` to their rc.
- **`gh auth setup-git` / `glab` silently take over** a host — their per-host helper beats the global GCM one
  (stage C).
- **Windows Credential Manager is not used.** Everything runs on the Linux side; this skill does not set up the
  Windows GCM bridge.
