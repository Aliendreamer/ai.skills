# Proposal

## Why

`web-security-audit` is a set of quick greps to run before a merge. It sends no requests, so it can't show whether one
user can read another user's data, whether an input is injectable, or whether an AI chat can be talked out of its
rules. The user wants a full test, based on OWASP's lists, that runs scripts against the app it is pointed to.

## What Changes

- New skill `skills/quality/owasp-test/`. It asks which OWASP lists to test (web, API, AI chat; one or more), asks for
  the target, then tests it with bundled scripts and reports every item of the chosen lists.
- The lists are looked up on every run. The skill holds no list edition, item number or item title.
- ZAP does the broad scan. Our own scripts test what a scanner can't judge: access between users, login, rate limits
  and attacks on the AI chat.
- `web-security-audit` ends by asking which OWASP lists to test, and continues with `owasp-test`. Its checks also stop passing when the path they search
  does not exist in the repo.

## Capabilities

### New Capabilities

- `owasp-test`: how the skill picks lists and a target, finds the current list editions, what its scripts may and may
  not do to a target, how results are reported, and how `web-security-audit` leads into it.

### Modified Capabilities

<!-- None. web-security-audit has no spec; its changes are covered by the owasp-test spec. -->

## Impact

- New: `skills/quality/owasp-test/` (`SKILL.md` and Python scripts) and `scripts/test-owasp-test.py`.
- Edited: `skills/quality/web-security-audit/SKILL.md`, `README.md`, and the generated `catalog.json` and
  `.claude-plugin/marketplace.json`.
- Runtime: `python3` with no extra packages, and network access to GitHub for the lists and to the target. Docker is needed for the ZAP
  part only. No new repo dependencies.
