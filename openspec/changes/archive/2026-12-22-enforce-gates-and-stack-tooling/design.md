# Design

## Context

See `proposal.md` for the motivation. Facts that shape the approach, checked on 2026-12-22 against the Claude Code docs
and the upstream repositories:

- A Stop hook blocks in two ways: exit 2 (stderr goes to the agent), or exit 0 with `{"decision":"block","reason":…}`
  on stdout. Exit 2 is ignored when stderr contains `No such file` or `can't open`, which real build output often does.
- An `async` or `asyncRewake` hook runs in the background. It cannot stop the agent finishing, only wake it later. This
  repo's own Stop hook is of that kind.
- A Stop hook that times out (600 s by default) makes no decision, so it lets the agent finish.
- `stop_hook_active` is true when the agent is already continuing because of a Stop hook. Claude Code ends the turn
  anyway after eight blocks in a row without a tool call.
- `extraKnownMarketplaces` accepts a full commit SHA as `ref` (Claude Code 2.1.324 or later). `enabledPlugins` in a
  repo does not install anything: each person runs `claude plugin install <name>@<marketplace> --scope project`.
- `npx skills@1.12.1 add "mcollina/skills#<sha>" --skill typescript-magician --agent claude-code --copy -y` works. It
  was tried in a scratch repo: it copied the skill with its rules and wrote a `skills-lock.json` holding the commit.

## Goals / Non-Goals

**Goals:** one universal script with a project-owned list; a gate that is cheap when nothing changed and visible when it
gives up.

**Non-Goals:**

- Replacing CI. The local gate is the fast subset, and CI stays authoritative.
- Hooks for Codex, Cursor, Gemini or Copilot. They follow `developer-flow`'s written gate step.
- Changing this repo's own `.claude/settings.json` hook or its local `dev-flow` skill.

## Decisions

### 1. The gate ships in the `context-hooks` kit

`setup-flow` already requires and installs that kit, and it already separates universal scripts from project-owned
files. A new skill would add an install for one script. Files: `kit/quality-gate.sh` and `kit/gates.txt.example`. The
real `gates.txt` sits beside the script and is never shipped, so copying the kit again cannot overwrite it.

Rejected: an inline command in `settings.json`, as this repo does today. It is unreadable, hard to test, and cannot be
updated by re-copying the kit.

### 2. Synchronous, blocking through JSON

The hook is synchronous because an async one does not enforce anything. It blocks with exit 0 and a JSON decision,
since build output can defeat exit 2. The reason text is built with `jq`. Without `jq` it prints a fixed JSON string
that points at the saved log, so a missing tool never opens the gate.

### 3. Own time limit

The hook is wired with `timeout: 600`, and the script stops itself at 540 s in total (`QUALITY_GATE_BUDGET` overrides
it) and reports a failure. This needs `timeout` or `gtimeout`. If neither exists, the script says so once in a message
to the user and runs without a limit.

### 4. Fingerprint instead of a session marker

The fingerprint is a hash of `HEAD`, `git diff HEAD`, the content of untracked files that are not ignored, and
`gates.txt`. A passing fingerprint is stored in the kit's existing state directory, outside the repo. The rules:

| Tree | `stop_hook_active` | Result |
| --- | --- | --- |
| Same as last pass | either | Finish, run nothing |
| Same as last failure | true | Finish, tell the user the gates are red |
| Anything else | either | Run the gates |

A known-red tree is checked again on a fresh turn, because the cause may have been outside the tree. Outside a git
repository there is no fingerprint: the gates run each time, and `stop_hook_active` alone prevents a loop.

### 5. Two tiers of commands

`gates.txt` holds the fast checks. Slow ones (production build, coverage threshold, end-to-end) stay in each prompt's
"Verify before claiming done" and in CI.

| Repo | `gates.txt` |
| --- | --- |
| `dotnet-webapi` alone | `dotnet build <BeName>.slnx -warnaserror -p:TreatWarningsAsErrors=true`; `dotnet format <BeName>.slnx --verify-no-changes`; `dotnet test <BeName>.slnx --no-build` |
| `fe-ssr-tanstack` alone | `pnpm typecheck`; `pnpm lint`; `pnpm check`; `pnpm test`; `pnpm knip` |
| `nx-monorepo` | `pnpm nx affected -t lint check typecheck test knip` |

In a workspace, `check`, `typecheck` and `knip` run as the frontend's own targets, which Nx infers from the app's
scripts. The skeleton's `nx.json` caches them, as it does `lint` and `test`.

The .NET build needs both flags. `-warnaserror` alone fails only the first build: the compiler still writes its output,
and the next incremental build passes. `TreatWarningsAsErrors` makes the compiler itself fail each time.

### 6. Four .NET plugins

| Plugin | Why |
| --- | --- |
| `dotnet` | C# language server, C# and MSBuild guidance |
| `dotnet-aspnetcore` | Web API guidance, subject to the FastEndpoints rule |
| `dotnet-data` | EF Core query guidance |
| `dotnet-test` | Test running, coverage and authoring; supports xUnit |

`dotnet` starts its language server with `dnx roslyn-language-server --yes --prerelease`, which pinning the marketplace
does not pin. We keep it, because C# code intelligence is the main benefit, and disclose it in the approval prompt.
The marketplace is pinned to `33c0c744b09ba5c8c0f73b0ec12cbedbc8806412`.

### 7. knip 6.56.0

The template's `minimumReleaseAge` is seven days, and 6.57.0 was published on 2026-12-19. 6.56.0 (2026-12-13) is the
newest that installs. No config file ships: run on a scaffold built from the prompt, knip handled the routes, the
generated tree, `server.ts` and the CSS-only Tailwind plugin by itself. What it did report was real: optional packages
listed as baseline, and a second import alias nothing used. The prompt fixes those instead of ignoring them.

### 8. `typescript-magician` is installed, not copied

It is pinned to `80b0da77af6efaed18e8741d9905cac5b95ead08` and committed to the built repo with its lock file. Copying
it into this store, as was done with `skill-optimizer`, would mean carrying its licence and tracking its updates.

### 9. Two commits, because of the pin

`setup-flow` installs the kit from a pinned commit of this store, and a commit cannot name itself. The kit,
`developer-flow` and the prompts land in the first commit. The second changes `setup-flow` and moves `--ref` to the
first. The first must be on GitHub, unsquashed, before the second is published.

## Risks / Trade-offs

- [The agent stops to ask a question while a TDD test is deliberately red] → It is sent back once. If it changes
  nothing and stops again, it gets through and the user sees the red gates.
- [Gates slow down every turn that changes files] → Only the fast tier is listed, and Nx caches the rest.
- [The agent edits `gates.txt` to get past a failure] → `developer-flow` forbids it and the file is tracked, so it
  shows in `git diff`. This is not a security boundary.
- [`nx affected` finds nothing for work committed straight to the base branch] → CI still runs on that branch. The
  prompt says to work on a branch.
- [Claude Code older than 2.1.324 rejects the SHA pin] → `setup-flow` checks the version first and asks the user to
  update instead of dropping the pin.
- [Pins go stale] → Each pin is written next to its date and source, as the existing pins are.

## Migration Plan

Nothing changes in existing repos until someone re-runs `setup-flow`, and the gate is then opt-in. To remove it, delete
`gates.txt` or the Stop hook entry.
