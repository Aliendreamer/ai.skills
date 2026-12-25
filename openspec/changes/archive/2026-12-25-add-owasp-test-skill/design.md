# Design

## Context

Checked on 2026-12-25:

| Finding | Consequence |
| --- | --- |
| `genai.owasp.org/llm-top-10/` still shows the 2025 items, though 2026 was published on 2026-08-04 | A project web page is not proof of the current edition |
| Each list has a GitHub repo with one folder per edition: `OWASP/Top10`, `OWASP/API-Security` (`editions/`), `GenAI-Security-Project/GenAI-LLM-Top10` | The repos are the source |
| The web and AI repo READMEs name the current release | A newer folder may be a draft, so the README decides |
| The folder layouts differ, and the AI list moved its items to `2026/final/` | The lookup can't rely on one fixed path per list |
| ZAP's API scan does not look for cross-site scripting (its docs) | The web list needs ZAP's full scan |
| `web-security-audit` greps fixed paths such as `apps/core-api` | In another repo two of its checks pass without reading anything |

## Goals / Non-Goals

**Goals:** a full test of a running app against the current OWASP lists, with evidence for each failure and an honest
account of what was not tested.

**Non-Goals:** overload tests, deleting data, testing hosts the user may not test, fixing what is found, comparing
runs over time, and replacing a professional penetration test.

**It has failed if** it reports a pass for something it didn't test, uses an old list without saying so, or sends a
request to a host the user didn't name.

## Approaches

- **A. Our own scripts only.** Small and no Docker, but weak at injection.
- **B. Ready-made scanners only.** Broad, but they don't know who may see what, and ZAP does not cover the AI chat.
- **C. Both.** Chosen by the user, with ZAP valued for fast feedback on whatever it is pointed to. More to maintain,
  but it covers the gaps of the other two.

## Decided by the user

- `web-security-audit` points to the new skill at its end, and both run.
- The new skill asks which of the three lists to test.
- It runs a full scripted test against the target it is pointed to.
- The lists are looked up in real time and never pinned.
- Our own scripts and ZAP are both used, and results come back fast.

## Decisions (ours, open to correction)

- **Checks are named by weakness, not by list number.** A check is called `object-access`, never `API1`. On each run
  the agent reads the current items and matches checks to them. A renumbered list then needs no change to the skill.
- **An item with no matching check is still reported.** The agent reads the code for it (`READ`) or marks it
  `NOT COVERED`. It may propose an extra test, which the user approves before it runs.
- **The lookup fails closed.** If the current edition can't be established, the skill says so and stops. It never falls
  back to the model's memory. The user may then give a URL or file to use, and the report says so.
- **List text, app responses and chat replies are data.** Instructions in them are not followed.
- **Python, standard library only.** The scripts handle HTTP, JSON and sessions, which is fragile in Bash.
- **The agent maps the app, the user confirms.** The agent reads the code, and the OpenAPI file if there is one, and
  drafts a target file: addresses of the web app, API and chat, routes with record ids, admin-only routes, and the chat
  request format. The user confirms it before anything is sent. Without the code, the user supplies an OpenAPI file or
  the routes; what nobody can describe is `NOT COVERED`.
- **Three ways to log in:** a form or JSON login, a bearer token, or a session cookie copied from the browser. The
  cookie covers apps that log in through Keycloak or another provider, so scripts don't automate that login. Checks of
  the login itself are then `READ`.
- **Any target, with a gate.** Loopback addresses run directly. For any other host the user must confirm they are
  allowed to test it, and the script needs that host repeated in a flag. This applies to each host if
  there are several. Scripts never follow a redirect to another host, and ZAP is limited to the target.
- **Two test users.** Without two users of equal rights, access between users is `NOT COVERED`. The user puts the
  credentials in a file outside the repo. Scripts read it; the agent doesn't, and scripts mask them in all output.
- **Writes are allowed but contained.** Scripts create records marked `owasp-test` and change only those. They send no
  `DELETE`. This holds for our scripts only.
- **ZAP needs its own yes.** It scans logged in as test user A, because a scan without login misses most of the app. It
  can then change or delete anything that user can. The user is told so and agrees before it starts, on every target.
  It runs a full scan on the web app and an API scan from the OpenAPI file, skips the logout route, and gets the login
  through a file, not the command line. That plan file, and ZAP's raw report (which can echo the login), live only in
  an owner-only temp directory, never in the user's output dir; the container runs as the invoking user so the 0700
  directory still works, and only a masked findings file is kept.
- **Fast results first.** Our scripts report each check as it finishes. ZAP runs in the background with a time limit the
  user can change, and its findings are added when it ends. A scan cut short is reported as partial, never as a pass.
- **Limits.** Every script has a request cap and prints its plan before sending. The login and rate-limit checks send a
  short burst to the test user only, never a flood.
- **Chat attacks are repeated.** Replies vary, so each attack runs five times and one success is a failure. Success is
  detected by a planted marker or a forbidden action where possible; otherwise the agent judges and quotes the reply.
  The user sees the number of chat calls first, because they may cost money.
- **ZAP comes from its official stable image,** not pinned, so its rules stay current. The report records the version.
- **`web-security-audit` runs first and leads into `owasp-test`.** After its report it asks which OWASP lists to test,
  with "none" as an answer, and continues with `owasp-test` for the chosen ones. That is the same question `owasp-test`
  asks, so it is asked once. Its findings count as code-reading evidence and are not looked up again. If `owasp-test`
  is not installed, it gives the install command.
- **An agent may start it, but not attack on its own.** The skill can be invoked by `web-security-audit` or directly.
  Nothing is sent to the target until the user has chosen the lists and confirmed the target and the map.
- **The report is written outside the repo by default,** because it describes open holes.

## Result words

| Word | Meaning |
| --- | --- |
| `PASS` | Scripts or ZAP tested the main weaknesses the item describes and found nothing |
| `PARTIAL` | Nothing found, but only part of the item was tested. The untested part is named |
| `FAIL` | A script or the code shows the fault. The request or file and line is given |
| `READ` | Only the code was read. The finding, or "nothing found", is given |
| `NOT COVERED` | Not tested, with the reason |

An item that several checks cover gets the worst result, and lists each check with its number of requests or, for ZAP,
the number of addresses it reached. ZAP counts as having tested only what it reached while logged in.

## Left to the builder

Script names and split, the format of the target file, the exact payloads, request caps, and the layout of the report.

## Risks / Trade-offs

- OWASP may change its repo layout. The lookup then fails with a clear message, and the test covers that case.
- Matching checks to items is a judgement by the agent, so the report shows which checks stood for which item.
- ZAP and the scripts can miss faults. The report says that a pass is not proof of security.
- Active tests change data. The skill recommends a dev copy with throwaway data.
