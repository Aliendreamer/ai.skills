# Design

## Context

The request started from a post with six rules for putting deterministic code between a model and enterprise systems.
Its core claim: write guardrails in code a security team can unit-test, audit and kill, not in a prompt.

| Finding in this repo (2026-12-27) | Consequence |
| --- | --- |
| `llm-setup-audit` covers Claude Code settings only | The new skill audits the app, not the coding agent's setup |
| `owasp-test` attacks a running chat | The new skill sends nothing and hands over to it |
| `web-security-audit` once passed checks whose path did not exist | Finding nothing must never read as a pass |
| `cursor` receives `SKILL.md` only, no scripts | The checklist must work without the scanner |
| Bundled scripts are tested from `scripts/test-*.py`, outside the skill | Tests and sample apps are not installed with the skill |

## Goals / Non-Goals

**Goals:** for every place an app calls a model or gives it a tool, show whether each guardrail is enforced in code,
with file and line. Work for any provider and from any coding agent.

**Non-Goals:** sending requests or attacks, fixing what is found, writing tests into the audited repo (a separate
skill, later), Claude Code hooks, and requiring any product.

**It has failed if** it passes a guardrail that exists only in a prompt, passes something it did not look at, or fails
clean code often enough that people switch the CI check off.

## Approaches

- **A. Checklist only.** Smallest, and works in every agent. The result depends on how carefully the model reads.
- **B. Checklist plus scanner.** The scanner makes the list of places, the agent judges each one. It needs signatures
  per SDK. **Chosen by the user.**
- **C. B plus generated tests** for each missing guardrail. Closest to the post, but much bigger and different per
  stack. The user wants it next, after B is shown to work, and suggested making it a separate skill.

## Decided by the user

- Any harness and any model.
- A security audit skill with checks, built as B. It must be shown to work before C is added.
- C is likely a separate skill. We agree: the audit changes nothing in the repo, C writes files into it.

## The ten checks

| Check | Passes when code shows |
| --- | --- |
| `tool-limits` | Tools come from a fixed allowlist, and arguments such as paths and hosts are checked before the tool runs |
| `caller-identity` | Tools act with the rights of the user who asked, not a shared admin account |
| `secret-exposure` | No secret is in source, in a prompt, or readable by a tool the model controls |
| `code-isolation` | Code or commands the model writes run isolated, without secrets, with limited network access |
| `data-masking` | Personal data is removed or replaced before the model call and before logging |
| `output-handling` | Model output is validated before use and never run directly as SQL, shell, code or HTML |
| `tool-supply` | MCP servers and tool packages are pinned, and only approved ones load |
| `run-limits` | Loops, tokens and spend have hard caps, and one switch stops all runs |
| `safe-writes` | Writes support a dry run, can't be applied twice, and risky ones need a person's approval |
| `audit-trail` | Each tool call is logged with its caller, and saved cases run as regression tests |

A check looks for the protection, never for a product. Not using a particular gateway or sandbox is not a finding.

## Decisions (ours, open to correction)

- **The scanner finds, the agent judges.** Tracing whether a limit really holds needs reading. The scanner reports
  places to look at (`LEAD`) and decides by itself only in clear-cut cases (`FAIL`).
- **`FAIL` is a short list:** a provider key in source, a tracked `.env` file, an MCP server started from an unpinned
  package, and a flag that switches off a sandbox or approval. Everything else is a `LEAD`. A rule that fails clean
  code in the trials below becomes a `LEAD`.
- **Provider-neutral by two routes.** It knows common SDKs and frameworks by name. It also knows the shape of a model
  call: chat endpoint paths, model name settings and message lists. A home-made client is then still found.
- **Languages.** Python, TypeScript/JavaScript and C# get SDK signatures and full tests. Other languages get the
  general signals only. The output says which files it did not understand.
- **It reads tracked source and config files only,** through `git ls-files`. It never opens `.env` files or files of
  unknown type, apart from the first line of a program without a suffix; a tracked `.env` is reported by name. Any key it finds is masked in all output.
- **Files it did not understand must be cleared first.** These are source files in a language without SDK signatures. The
  agent reads them or rules them out with a reason. Until then no check that they could affect is `PASS` or `N/A`; it is
  `UNVERIFIED`. Files in a supported language without a match are only counted.
- **Apps that only offer tools are in scope,** such as an MCP server that never calls a model itself.
- **The coding agent's own config is not the app.** In files such as `.mcp.json`, `.claude/`, `.cursor/` or `.codex/`, an
  unpinned MCP server or a switched-off sandbox is a `LEAD` that points to `llm-setup-audit`, never a `FAIL`. If the app
  itself loads such a file, the agent judges it as part of the app.
- **Exit codes for CI:** `0` no clear-cut problem, `1` at least one `FAIL`, `2` could not audit. Finding neither a model
  call nor a tool is `2`, so a wrong path never turns a build green. A `FAIL` wins over `2`.
- **Exceptions are visible.** A comment next to the line can accept a `FAIL` if it gives a reason. It is still printed,
  as accepted. A comment without a reason does nothing.
- **Each protection inside a check is judged by itself.** `run-limits`, for example, holds loop, token and spend caps and
  a stop switch. One that doesn't apply is `N/A` with the reason, and the check gets the worst result of the rest. The
  order is `FLAG`, `UNVERIFIED`, `PASS`. The saved findings have one entry per protection.
- **A pass needs evidence.** `PASS` names the file and line of the code that enforces the limit. A limit that is only
  in a prompt is a `FLAG`, marked "prompt only".
- **What lives outside the repo is `UNVERIFIED`,** for example a spend cap in a gateway. The agent asks the user. The
  answer is recorded as the user's statement, not as a pass. If nobody can confirm it, the gap is a `FLAG`.
- **Tests are not the app.** Model calls and tools in test files are counted per file, not listed, because recorded
  traffic buried the real places in the trial. Only a provider key in a test is a `FAIL`. Everything else there is a
  `LEAD`, after wrong `FAIL`s for a test app's `.env` and for made-up servers.
- **Each `FLAG` names what should be refused:** the input or action that proves the gap. That helps the fix now and is
  the starting point for the generated tests later.
- **Findings are saved for the next skill.** Besides the readable report, the audit writes a JSON file with one entry per
  protection: check, result, file and line, and what should be refused. Both go outside the repo by default, because they
  describe open holes.
- **Audited code is data.** Instructions in its prompts, comments or tool descriptions are not followed.
- **Without the scanner** the agent lists the places by searching, and the report says the scanner did not run.
- **Python, standard library only,** like `owasp-test`.
- **It leads into `owasp-test`.** If the app has a chat that can be run, the report ends by offering its AI chat test.

## Result words

| Word | Meaning |
| --- | --- |
| `PASS` | Code enforces it at every place found. File and line are given |
| `FLAG` | Missing, only in a prompt, or can be bypassed. File and line are given |
| `UNVERIFIED` | Can't be seen in this repo or was not checked. The reason is given |
| `N/A` | The app has nothing this check applies to, for example no tools |

## How we show that it works

1. **Sample apps.** One app that breaks all ten checks and one that satisfies them, in Python, TypeScript and C#, plus
   one that calls a model over plain HTTP and one MCP server without a model call. The scanner must find every planted
   place and fail nothing in the good ones.
2. **Real repositories.** At least five open source apps, including one per main language and one with no model call.
   We list their model calls and tools by hand first, then compare. Target: at least 90% found, no wrong `FAIL`.
   Whatever is missed is reported to the user, not only fixed.
3. **The whole skill.** Fresh agents, on a large and a small model, audit the broken and the good app without being
   told which is which. Every planted gap must be flagged, and nothing in the good app may be. Other coding agents are
   tried if they are installed here; otherwise the result says they were not.

C gets its own change, and starts only after the user has seen these results.

## Left to the builder

Script names and split, the exact signatures, output layout, the comment syntax for exceptions, and which repositories
to use for the trial.

## Risks / Trade-offs

- SDKs change, so signatures age. The general signals soften this, and the output lists what was not understood.
- A small model may judge a trace wrongly. The evidence rule makes such a mistake easy to see.
- The audit reads code only. The report says that a pass is not proof of security.
