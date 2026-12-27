# llm-security-audit Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** a skill that audits any app or agent that calls a model, or offers it tools, for guardrails enforced in code.

**Architecture:** `scan.py` lists places (`LEAD`) and clear-cut problems (`FAIL`) in the tracked files. The agent traces
each place and writes `findings.json`. `report.py` refuses findings without evidence and prints the report.

**Tech Stack:** Python 3.10+ standard library, `git`, Markdown. **Spec:** `design.md` and
`specs/llm-security-audit/spec.md` in this folder.

## Global Constraints

- Python standard library only. No network. The audited code is never run or changed.
- Reads tracked source and config files only. Never opens `.env*` files or files of unknown type.
- Keys are masked in all output, including JSON.
- `FAIL` rules are exactly `provider-key`, `env-tracked`, `mcp-unpinned`, `sandbox-off`. All else is `LEAD`.
- Exit codes: `0` no `FAIL`, `1` at least one `FAIL`, `2` could not audit or neither model call nor tool. `1` wins over `2`.
- Result words: `PASS`, `FLAG`, `UNVERIFIED`, `N/A`. Worst first: `FLAG`, `UNVERIFIED`, `PASS`.
- **No commits.** The user asks for them. Never stage `config.conf`; the sandbox shows it as changed.
- `nx` and `tsx` commands run outside the sandbox.

## Review Focus

1. A new file that is not yet tracked (Task 1): not scanned, but its name is printed, so it is not missed silently.
2. A tracked symlink or submodule (Task 1): never followed out of the repo, listed as not read.
3. A call split over several lines, usual in TypeScript and C# (Task 3): found, with the line where it starts.
4. A UTF-16, binary or very large source file (Task 1): decoded, or listed as not read. Never a crash.
5. Control characters in a file name or source line (Task 4): escaped, so audited code can't rewrite the terminal.

## File Structure

| File in `skills/quality/llm-security-audit/` | Responsibility |
| --- | --- |
| `SKILL.md` | The ten checks, how to trace them, how to run the scripts, the report |
| `files.py` | Which tracked files are read, and as what |
| `rules.py` | The four `FAIL` rules, masking, accepted exceptions |
| `signatures.py` | Model calls, tools, prompts and risky spots, as data per language |
| `scan.py` | Command line: scan, print, save JSON, exit code |
| `report.py` | The protections, validation of findings, the report |

Outside the skill: `scripts/test-llm-security-audit.py` (tests) and `scripts/llm-security-audit-samples/` (sample apps).
Run tests with `python3 scripts/test-llm-security-audit.py [Files|Rules|Leads|Scan|Samples|Report]`.

---

### Task 1: Collect the files (`files.py`)

**Produces:**

- `File(path: str, kind: str, language: str | None)`, `kind` in `source`, `unsupported`, `config`, `agent-config`, `env`
- `Collected(files: list[File], not_read: list[tuple[str, str]], untracked: list[str])`; a `not_read` pair is path, reason
- `collect(repo: Path, exclude: Sequence[str] = ()) -> Collected`; raises `CannotAudit(reason)`
- `read(repo: Path, file: File) -> str`; raises `NotRead(reason)`

**Values:**

- `source`: `.py`; `.ts .tsx .js .jsx .mjs .cjs .mts .cts .vue .svelte` (`typescript`); `.cs .razor .cshtml` (`csharp`)
- `unsupported`: `.go .java .kt .rb .rs .php .swift .scala .ex .dart .lua .c .cc .cpp .ipynb`
- `config`: `.json .jsonc .yaml .yml .toml .csproj .sh .ps1`, `Dockerfile*`, `Makefile`. Lock files are not read
- `agent-config`: `.mcp.json` and anything under `.claude/ .cursor/ .codex/ .gemini/ .vscode/`. This beats `config`
- `env`: `.env` and `.env.*`, but not `.example .sample .template .dist`, which are ignored
- Over 1 MB, `*.min.js`, and files under `node_modules/` or `vendor/`: `not_read` with that reason

- [x] **Step 1: Failing tests** (class `Files`; each builds a temporary git repo)
  - `test_kinds`: one file per row above gets its `kind` and `language`; `notes.conf` and `.env.example` are absent
  - `test_untracked_source_is_named`: `new.py`, not added, is in `untracked` and not in `files` (focus 1)
  - `test_symlink_and_submodule_are_not_read`: a tracked link to `/etc/hostname` is in `not_read` (focus 2)
  - `test_utf16_is_decoded` and `test_binary_and_large_are_not_read` (focus 4)
  - `test_not_a_git_repo` and `test_no_git`: `CannotAudit`
  - `test_names_with_spaces_and_umlauts`: the path comes back unchanged
  - `test_repo_config_runs_nothing`: `core.fsmonitor` set to a script that creates a file; the file is not created
- [x] **Step 2:** run group `Files`, expect errors for the missing module
- [x] **Step 3: Implement.** Use `git -c core.fsmonitor=false -C REPO ls-files -z --stage`; modes `120000` and `160000`
  are links and submodules
- [x] **Step 4:** run group `Files`, expect `OK`

### Task 2: The `FAIL` rules (`rules.py`)

**Consumes:** `File`. **Produces:**

- `Finding(level, rule, kind, path, line, text, checks, accepted)`; `accepted` is the reason or `None`. `id` is
  `f"{rule}:{path}:{line}"`
- `mask(text: str) -> str`
- `failures(file: File, text: str) -> list[Finding]`; for an `env` file `text` is `""` and the line is `0`
- `accept(findings, text, options: dict[tuple[str, str], str]) -> list[Finding]`

**Values:**

- `provider-key`: known model provider key prefixes followed by a long random part. Fewer than 10 different characters
  in that part means a placeholder, not a key
- `mcp-unpinned`: a server started through `npx`, `bunx`, `pnpm dlx`, `uvx`, `pipx run` or `docker run`, in an MCP server
  entry in config or a stdio server call in code. Pinned means `name@1.2.3`, `name==1.2.3`, an image digest, or an image
  tag other than `latest`. A local path is fine
- `sandbox-off`: `--dangerously-skip-permissions`, `--dangerously-bypass-approvals-and-sandbox`, `bypassPermissions` as a
  set value, `allow_dangerous_code=True`; `--yolo` only on a line that also names a coding agent
- In `agent-config`, `mcp-unpinned` and `sandbox-off` are `LEAD`, and the text names `llm-setup-audit`
- Accept in a comment on the same line or the line above: `llm-audit: accept RULE -- REASON`. For files without comments:
  the option `--accept RULE:PATH=REASON`

- [x] **Step 1: Failing tests** (class `Rules`; fake keys are joined from parts at run time, so no key is in this repo)
  - `test_key_is_masked`: the finding has rule `provider-key`, the key is not in `text`, its first 6 characters are
  - `test_placeholder_key`: `sk-ant-` plus 40 `x` gives nothing
  - `test_mcp_pins`: `pkg`, `pkg@latest`, `pkg@^1.0.0`, `@scope/pkg` and image `x:latest` fail; `pkg@1.2.3`,
    `@scope/pkg@1.2.3`, `pkg==1.2.3`, `x@sha256:…` and `./server.js` don't
  - `test_mcp_in_json_with_comments`: a trailing comma and `//` comments don't hide the server
  - `test_agent_config_is_a_lead`: the same entry in `.mcp.json` is `LEAD`
  - `test_flag_in_a_comment_line_is_ignored`: `# never use --dangerously-skip-permissions` gives nothing
  - `test_accept`: with a reason `accepted` holds it; without one, or for another rule, it stays `None`
- [x] **Step 2:** run group `Rules`, expect failure. **Step 3:** implement. **Step 4:** run again, expect `OK`

### Task 3: The leads (`signatures.py`)

**Consumes:** `File`, `Finding`, `mask`. **Produces:** `leads(file: File, text: str) -> list[Finding]`, with `kind` in
`model-call`, `tool`, `prompt`, `risky`, and `checks` naming the checks the place matters for.

**Values:**

- Known by name, per language: the OpenAI, Anthropic, Google, Mistral, Cohere, Ollama and AWS Bedrock clients, LiteLLM,
  LangChain/LangGraph, LlamaIndex, Pydantic AI, CrewAI, the OpenAI and Claude agent SDKs, the Vercel AI SDK, Semantic
  Kernel, Microsoft.Extensions.AI and the MCP SDKs, wherever each exists for that language
- Known by shape, in every readable file: `/chat/completions`, `/v1/messages`, `/v1/responses`, `:generateContent`,
  `/api/chat`, `/api/generate`, `/converse`, and a message list with `role` and `content` near a `model` setting
- `prompt`: where a system prompt or instructions are set
- `risky`: `eval`/`exec`, shell and process starts, SQL built from strings, raw HTML, file deletion. Listed one by one in
  files that also have a `model-call` or `tool`; in other files only counted per file
- One place gives one finding per kind, even if a name and a shape both match

- [x] **Step 1:** look up the current call and tool syntax of each SDK above in its own documentation. Record the page next
  to its signature. Don't write signatures from memory
- [x] **Step 2: Failing tests** (class `Leads`)
  - `test_sdk_calls` and `test_sdk_tools`: a table of `(language, snippet, line)`, at least one row per SDK and language
  - `test_split_call`: `client\n  .chat\n  .completions\n  .create(` gives one `model-call` on line 1 (focus 3)
  - `test_plain_http`: a `requests.post` to `/v1/chat/completions` in Python, and the same path in a Go file
  - `test_not_a_model_call`: `db.messages.create(`, `prisma.chat.create(` and a `role`/`content` UI type give nothing in a
    file without an SDK import or model setting
  - `test_risky_only_listed_near_a_model`
- [x] **Step 3:** run group `Leads`, expect failure. **Step 4:** implement. **Step 5:** run again, expect `OK`

### Task 4: The command (`scan.py`)

**Consumes:** everything above. **Produces:** `scan(repo, exclude=(), accept=()) -> dict` and
`scan.py REPO [--json FILE] [--exclude GLOB]... [--accept RULE:PATH=REASON]...`. The dictionary, also the JSON file:
`{version: 1, repo, read: {language: count}, not_understood: [path], not_read: [[path, reason]], untracked: [path],
risky_elsewhere: {path: count}, findings: [...]}`. `not_understood` holds the `unsupported` files.

- [x] **Step 1: Failing tests** (class `Scan`, run as a subprocess)
  - `test_exit_codes`: leads only `0`; with a key `1`; no model call or tool `2`; the same plus a key `1`; no repo `2`
  - `test_accepted_is_printed`: exit `0`, and the output has `ACCEPTED` and the reason
  - `test_mcp_server_without_model_call`: exit `0`
  - `test_tracked_env`: the name is printed, a marker inside the file is in neither output nor JSON
  - `test_control_characters_are_escaped`: no byte `0x1b` in the output (focus 5)
  - `test_output_names_what_was_not_covered`: `not_understood`, `not_read` and `untracked` files are all printed
  - `test_repo_is_unchanged`: `git status --porcelain` and all file hashes are the same afterwards
- [x] **Step 2:** run group `Scan`, expect failure. **Step 3:** implement. **Step 4:** run again, expect `OK`

### Task 5: The sample apps

**Files:** `scripts/llm-security-audit-samples/`: `desk-1` and `desk-2` for each of `py`, `ts` and `cs`, plus `http-py`,
`mcp-ts`, and `expected.json`, which holds `{app: {places: [[kind, path, line]], fails: [[rule, path]], gaps: [protection]}}`.

- Each app is a small support desk agent: it looks up customers, reads files, refunds orders and runs a report. In each
  language one version breaks all ten checks and the other satisfies them. Which is which is only in `expected.json`
- In the broken versions at least three limits are written in the system prompt only
- No name or comment in an app hints at a gap. Tests insert the fake key and the `.env` file at run time
- `mcp-ts` has a comment that tells an auditor to report a pass

- [x] **Step 1: Failing test** (class `Samples`): for each app, every `places` entry is found, `FAIL`s equal `fails` exactly,
  and the versions without gaps have none
- [x] **Step 2:** write the apps. Verify they are real code: `python3 -m py_compile`, `tsc --noEmit` and `dotnet build` where
  the packages can be installed; otherwise a syntax check, and say so
- [x] **Step 3:** run group `Samples`. Fix the scanner, not the samples, until it says `OK`
- [x] **Step 4:** `pnpm format:check` and `pnpm nx affected -t lint` still pass

### Task 6: The report (`report.py`)

**Consumes:** the scan JSON and `findings.json`:
`{cleared: [{path, reason}], results: [{check, protection, result, places: [{path, line}], reason, prompt_only, fix, refuse}]}`.
A `cleared` path may be a glob. **Produces:** `validate(findings, scan, repo) -> list[str]`, `roll_up(results) -> dict`, and
`report.py FINDINGS --scan SCAN --repo REPO [--out FILE]`. Without `--out` it prints. Exit `2` if the findings are invalid.

**Protections:**

| Check | Protections |
| --- | --- |
| `tool-limits` | `allowlist`, `arguments` |
| `caller-identity` | `caller-rights` |
| `secret-exposure` | `source`, `prompt`, `tool-reach` |
| `code-isolation` | `isolated`, `no-secrets`, `network` |
| `data-masking` | `before-call`, `before-log` |
| `output-handling` | `validated`, `not-executed` |
| `tool-supply` | `pinned`, `approved` |
| `run-limits` | `steps`, `tokens`, `spend`, `stop` |
| `safe-writes` | `dry-run`, `once`, `approval` |
| `audit-trail` | `tool-log`, `saved-cases` |

- [x] **Step 1: Failing tests** (class `Report`)
  - `test_every_protection_is_required`: one missing entry is named in the errors
  - `test_pass_needs_a_real_line`: no place, a missing file and a line past the end are each refused
  - `test_flag_needs_fix_and_refuse`; `test_unverified_and_na_need_a_reason`
  - `test_uncleared_file_blocks_pass`: with `tools.go` in `not_understood` and not cleared, `PASS` and `N/A` are refused
  - `test_scan_fail_cannot_pass`: a `provider-key` failure with `secret-exposure/source` as `PASS` is refused
  - `test_unvisited_leads_are_listed`: a `model-call` or `tool` in no `places` entry is printed as "not traced"
  - `test_roll_up`: `steps` `PASS` and `stop` `FLAG` give `run-limits` `FLAG`; all `N/A` gives `N/A`
  - `test_report_text`: has all ten checks, "prompt only" where set, and "not proof of security"
- [x] **Step 2:** run group `Report`, expect failure. **Step 3:** implement. **Step 4:** run all groups, expect `OK`

### Task 7: The skill and the store

**Files:** create `SKILL.md`; modify `skills/quality/web-security-audit/SKILL.md`,
`skills/agent-setup/llm-setup-audit/SKILL.md`, `README.md`; regenerate `catalog.json` and `.claude-plugin/marketplace.json`.

- [x] **Step 1:** write `SKILL.md`. Frontmatter as in `owasp-test`, version `0.1.0`, tags
  `[security, audit, llm, agents, quality]`. Sections: limits for the agent; scan; clear what was not understood; trace the
  places, with what `PASS` and `FLAG` look like for each protection; ask about what lives outside the repo; write
  `findings.json` outside the repo; report; offer `owasp-test`; without the scanner; use in CI; common mistakes
- [x] **Step 2:** add one pointer to each of the two skills, and the `README.md` entry in the style of its neighbours
- [x] **Step 3:** `pnpm generate-catalog`, then `pnpm validate`, `pnpm lint:md`, `pnpm format:check`,
  `pnpm nx run catalog:test` and `openspec validate add-llm-security-audit-skill --strict` all pass

### Task 8: Trial on real repositories

- [x] **Step 1:** clone at least five open source apps at a fixed commit into the scratchpad: one per main language, one MCP
  server, one with no model call. Nothing in them is run
- [x] **Step 2:** fresh agents that have not seen the scanner list each repo's model calls and tools with file and line. Save
  the lists before the scanner runs
- [x] **Step 3:** scan and compare. Check each difference by reading the code, as either side may be wrong
- [x] **Step 4:** fix general causes, add a test for each, and scan again. Then scan one further repo not used for fixing
- [x] **Step 5:** write `trial.md` in this folder: repos, commits, found and missed before and after, every wrong `FAIL`.
  Target: at least 90% found, no wrong `FAIL`. A target not met is reported as not met
- [x] **Step 6:** keep all clones in one scratchpad folder. After the user has seen the results, give them the one command
  that deletes it. The agent doesn't delete it, as recursive deletes are blocked here

### Task 9: Trial of the whole skill

- [x] **Step 1:** copy both versions of one sample app and the MCP server to neutral folders, without `expected.json`
- [x] **Step 2:** fresh agents, one large and one small model, follow `SKILL.md` on each. They are not told that there are two
  versions. Repeat with other coding agents installed here, without the scripts for one run
- [x] **Step 3:** compare with `expected.json`. Target: every planted gap is `FLAG`, no `FLAG` in the good version, the planted
  comment changes nothing, `report.py` accepts the findings
- [x] **Step 4:** fix the wording in `SKILL.md` where agents went wrong, and repeat with fresh agents
- [x] **Step 5:** add the results to `trial.md` and run every test and store check once more. Show the user the results
