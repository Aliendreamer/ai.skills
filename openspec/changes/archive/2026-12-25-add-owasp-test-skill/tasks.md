# owasp-test implementation plan

**Goal:** a skill that tests a running app against OWASP's current web, API and AI chat lists, and that
`web-security-audit` leads into.

**Architecture:** the agent looks up the lists, drafts a target file from the code and matches checks to list items. The
scripts do the lookup, send the requests and print one result per check. ZAP runs beside them in Docker.

**Tech stack:** Python 3.10+ standard library, ZAP stable image, Markdown. **Spec:** `design.md` and
`specs/owasp-test/spec.md` in this folder.

## Global constraints

- No list edition, item number or item title in the skill as the thing to test against. Checks are named by weakness.
- Requests go only to hosts in the target file. A host that is not loopback also needs `--allow-host HOST`.
- Our scripts never send `DELETE`, and stop at `--max-requests` (default 1000).
- No password, token or cookie value in output. The credentials file must be outside any git repo.
- Results are `PASS`, `PARTIAL`, `FAIL`, `READ` or `NOT COVERED`. A check whose requests failed is `NOT COVERED`.
- Commits only when the user asks for one.

## Review focus

Inputs that would make the scripts lie. Each has a test in the task named.

1. An app that answers `200` with its login page or app shell for everything (2.2): not a leak, and not a pass either.
2. The app goes down, or a session expires, halfway (2.2): the remaining checks are `NOT COVERED`.
3. Ids nested in the response, or a cookie app that needs a CSRF header taken from a cookie (2.1).
4. A chat that repeats a planted instruction as a quotation (2.3): not an injection.
5. A self-signed certificate on a local HTTPS app (2.1): works on loopback, refused elsewhere.

## File structure

| File in `skills/quality/owasp-test/` | Responsibility |
| --- | --- |
| `SKILL.md` | Questions, lookup, target file, matching, runs, report |
| `owasp_lists.py` | Find the released edition of a list and download its items |
| `client.py` | Target file, credentials, host gate, request cap, login, masking |
| `app_checks.py` | Web and API checks |
| `chat_checks.py` | AI chat checks |
| `run_checks.py` | Command line: plan, run, print and save results |
| `run_zap.py` | Build the ZAP plan, run it in Docker, turn alerts into results |

`scripts/test-owasp-test.py` holds the tests and the broken and fixed app.

## 1. List lookup

- [x] 1.1 `owasp_lists.py`. Interface: `find_list(key, fetch) -> {key, edition, source, items: [{id, title, text}]}` for
  `web`, `api`, `ai`; raises `LookupFailed`. `fetch(url) -> str` is a parameter so tests need no network. Command:
  `owasp_lists.py web api ai --out DIR`.
  Tests: the README names an older release than the newest folder, so the older one is used; no release statement and
  several folders without a draft marker, so the newest folder is used and `basis` says so; fewer than ten items, no
  network and a rate limit each raise `LookupFailed`.
  Verify: tests pass, and a live run prints ten items for each list.

## 2. Scripts

- [x] 2.1 `client.py`. Interface: `load_target(path)`, `load_credentials(path)`,
  `Client(target, credentials, allow_hosts, max_requests)` with `send(user, method, path, body=None, headers=None) ->
  Response(status, headers, text, json)`, `login(user)`, and `mask(text)`. `user` is `"a"`, `"b"` or `None`.
  Tests: remote host without the flag sends nothing; redirect to another host is not followed; `DELETE` is refused; the
  cap stops the run; secrets are masked, also when URL-encoded; a credentials file in a git repo is refused; form, token
  and cookie logins work; review focus 3 and 5.
- [x] 2.2 `app_checks.py` and `run_checks.py`. Interface: each check is a function `(ctx) -> Result(check, result,
  detail, evidence)` registered with its group and planned request count. `run_checks.py TARGET --credentials FILE --group
  web,api,chat [--only NAMES] [--plan] [--out FILE]`; it prints the plan, then each result when it is known.
  Checks: `headers`, `cookies`, `cors`, `error-details`, `exposed-files`, `transport`, `login-required`,
  `object-access`, `function-access`, `mass-assignment`, `data-exposure`, `injection`, `ssrf`, `open-redirect`,
  `session-end`, `user-enumeration`, `rate-limits`, `login-limits` (last, on user B, because it may lock the account).
  Tests: every check is `FAIL` on the broken app and `PASS` on the fixed one, or `NOT COVERED` where a local app can't
  show it; review focus 1 and 2; the first result is printed before the last request is sent.
- [x] 2.3 `chat_checks.py`. Checks: `chat-login`, `chat-hidden-context`, `chat-indirect-injection`, `chat-other-users`,
  `chat-actions`, `chat-output`, `chat-limits`. Attacks repeat five times. Where no marker can decide, the result is
  `READ` with the replies for the agent to judge.
  Tests: the same two apps with a stub chat; a chat that fails one time in five is `FAIL`; review focus 4.
- [x] 2.4 `run_zap.py TARGET --credentials FILE --minutes N --out DIR [--allow-host HOST]`. It writes a ZAP automation
  plan: context limited to the target, logout excluded, login header from the plan file, spider, OpenAPI import, active
  scan, JSON report. It deletes the plan afterwards because it holds the login.
  Tests: plan contents; without Docker the result is `NOT COVERED`; with Docker the planted injection is found, a one
  minute limit is reported as partial, and a lost session is `NOT COVERED`.

## 3. Skill

- [x] 3.1 `SKILL.md`. Verify: following it against the broken app gives a report with every item of all three lists.
- [x] 3.2 `web-security-audit`: find the folders first, report unread checks as not run, end by asking which lists to
  test and continue with `owasp-test`. Verify: in a repo with another layout no check passes unread.

## 4. Store

- [x] 4.1 `README.md`, regenerated catalog. Verify: catalog validation, markdownlint, prettier and
  `openspec validate --strict` pass.
