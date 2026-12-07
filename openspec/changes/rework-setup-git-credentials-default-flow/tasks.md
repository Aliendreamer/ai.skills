## 1. Baseline (RED)

- [x] 1.1 Run a subagent with the current 0.1.0 `SKILL.md` on the scenario "fresh WSL, Azure DevOps + GitHub, set up
  Git credentials"; record verbatim what it hands off (expected: GCM 2.9.1, GPG + `pass` in the main scope, no
  sign-in method question, no `msauthUseBroker`)

## 2. Rewrite the skill (GREEN)

- [x] 2.1 Frontmatter: description and trigger terms cover the default flow (`credential cache`, `msauthUseBroker`,
  GCM 3), still "Use when…"; `version: 0.2.0`
- [x] 2.2 Replace the five-part table with: default flow steps, then optional extras (store choice, MSAL cache,
  auto-start), each with who runs what
- [x] 2.3 Step 2 checks: add `dpkg --print-architecture`, the installed GCM version, and `msauthusebroker|msauthflow|
  cacheoptions` to the config regexp
- [x] 2.4 Step 3: hosts question, then sign-in method per host with the supported options and no-browser suggestion
- [x] 2.5 Install: latest-release lookup (arch → asset, tag, `curl -fsIL` existence check), user-side lookup when
  blocked, `wget` + `sudo apt install ./<deb>` hand-off, upgrade offer; remove the 2.9.1 pin everywhere
- [x] 2.6 Default config: `configure`, `credentialStore cache` (or keep a working `gpg`), Azure DevOps
  `azreposCredentialType oauth` + `msauthUseBroker false` + `msauthFlow`; per-host auth-mode settings
- [x] 2.7 Verification of the default flow, then the store question (cache ± `cacheOptions` timeout vs GPG + `pass`
  with the existing `.gpg-id` gate), then the Azure DevOps MSAL extras, each re-verified
- [x] 2.8 Known pitfalls: add "`cache` forgets on timeout/WSL restart", "MSAL warning is independent of the store";
  keep the `.deb` asset-name and `azreposUseMicrosoftSharedCache` entries

## 3. Verify the skill (GREEN/REFACTOR)

- [x] 3.1 Re-run scenario 1.1 with the new `SKILL.md`: latest version looked up, default flow commands match the
  user's list, sign-in method asked, GPG only offered at the end
- [x] 3.2 Scenario: GitHub-only on native Ubuntu — no Azure settings set, no MSAL extras offered
- [x] 3.3 Scenario: existing `credentialStore gpg` — store not downgraded silently
- [x] 3.4 Close any loophole found, re-run the failing scenario

## 4. Catalog and docs

- [x] 4.1 Regenerate `catalog.json` and run catalog validation (tsc-compiled JS if Nx is blocked in the sandbox)
- [x] 4.2 Update the `README.md` line for `setup-git-credentials` if its wording changed
- [x] 4.3 `markdownlint-cli2` and `cspell` pass on the changed markdown (add `msauth`, `devicecode` etc. to
  `cspell.json` if needed)
