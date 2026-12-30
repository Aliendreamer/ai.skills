# ai.skills

[![npm](https://img.shields.io/npm/v/@aliendreamer/ai-skills)](https://www.npmjs.com/package/@aliendreamer/ai-skills)
[![NuGet](https://img.shields.io/nuget/v/AiSkills.Cli)](https://www.nuget.org/packages/AiSkills.Cli)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![Claude Code plugin marketplace](https://img.shields.io/badge/Claude_Code-plugin_marketplace-d97757)](#claude-code-plugin-marketplace)
[![Agent Skills](https://img.shields.io/badge/Agent_Skills-npx_skills_add-4f46e5)](#npx-skills)

A store for **AI agent skills and app-pattern starter prompts**, with one-command installers for
Claude Code, Codex, Cursor, Copilot, and Gemini — via `npx` (Node) or a `dotnet tool` (.NET), or
straight from Claude Code's plugin marketplace.

The Git repo **is** the store: a generated `catalog.json` lists every item, and the CLIs fetch
content straight from GitHub — no clone required.

## Install skills without a CLI

### Claude Code plugin marketplace

The repo is a Claude Code plugin marketplace named `ai-skills`, with one plugin per skill category:

| plugin | what it holds |
| --- | --- |
| `workflow` | build cycle, git hygiene, conventional commits, Azure DevOps time logs |
| `frontend` | TV D-pad focus audits, TV compatibility, semantic HTML, `useEffect` guard |
| `dependencies` | exact version pins, circular imports, monorepo hygiene |
| `quality` | web security, Postgres rules, deprecated GraphQL usage, markdown quality |
| `agent-setup` | Claude Code hardening, context hooks, skill tuning |
| `puzzles` | Advent of Code: set up a year in any language, solve a day teaching-first |

Inside Claude Code (2.1.275 or later), install a category in one step:

```text
/plugin install workflow --marketplace Aliendreamer/ai.skills
/plugin install frontend --marketplace Aliendreamer/ai.skills
/plugin install dependencies --marketplace Aliendreamer/ai.skills
/plugin install quality --marketplace Aliendreamer/ai.skills
/plugin install agent-setup --marketplace Aliendreamer/ai.skills
/plugin install puzzles --marketplace Aliendreamer/ai.skills
```

Or add the marketplace once and pick plugins from it:

```text
/plugin marketplace add Aliendreamer/ai.skills
/plugin install workflow@ai-skills
```

Skills then run as `/<plugin>:<skill>`, e.g. `/workflow:clear-git`. Plugins carry no pinned version, so
`claude plugin update workflow@ai-skills` (or auto-update, under `/plugin` → Marketplaces) picks up every
change on `main`. Prompts aren't skills, so they install only through the CLIs below.

### npx skills

Every skill follows the open [Agent Skills](https://agentskills.io) format, so the generic
[`skills`](https://skills.sh) installer works too, for any agent it supports:

```sh
npx skills add Aliendreamer/ai.skills
```

## Install the CLI

Two interchangeable CLIs — same commands and flags. Pick whichever fits your stack.

### npx (Node)

No install needed; runs the published package on demand:

```sh
npx @aliendreamer/ai-skills          # bare = interactive wizard
npx @aliendreamer/ai-skills list
```

### dotnet (.NET global tool)

Published to NuGet as [`AiSkills.Cli`](https://www.nuget.org/packages/AiSkills.Cli); installs the
`ai-skills` command on your PATH:

```sh
dotnet tool install -g AiSkills.Cli           # install globally
ai-skills                                      # bare = interactive wizard
ai-skills list
```

Manage it with the usual dotnet-tool commands:

```sh
dotnet tool install -g AiSkills.Cli --version 0.5.0   # pin a specific version
dotnet tool update    -g AiSkills.Cli                 # upgrade to latest
dotnet tool uninstall -g AiSkills.Cli                 # remove
```

If `ai-skills` isn't found after a global install, add the tools directory to your PATH
(`~/.dotnet/tools` on Linux/macOS, `%USERPROFILE%\.dotnet\tools` on Windows) — the installer prints a
one-time hint. For a project-local install instead of global, run `dotnet new tool-manifest` once,
then `dotnet tool install AiSkills.Cli` and invoke it as `dotnet ai-skills`.

## Usage

Below, `ai-skills` is the installed dotnet tool command. With npx, replace it with
`npx @aliendreamer/ai-skills` (e.g. `npx @aliendreamer/ai-skills add web-security-audit`).

```sh
ai-skills list [--type skill|prompt] [--agent <agent>] [--category <category>]
ai-skills search <query>
ai-skills info <id>
ai-skills add [ids...] [--all] [--agent <agents>] [--all-agents] [--project|--global] [--yes]
```

Examples (shown via npx — drop the prefix if you installed the dotnet tool):

```sh
npx @aliendreamer/ai-skills                                                # bare = the interactive wizard
npx @aliendreamer/ai-skills add web-security-audit --agent claude,cursor   # one item, two agents
npx @aliendreamer/ai-skills add --all --all-agents                         # everything, everywhere
```

- **Skills** install for `claude`, `codex`, `copilot` (a `SKILL.md` folder) and `cursor` (a single
  `.mdc`). **Prompts** install for all five, rendered to each agent's format: a markdown command
  (claude/codex/cursor), a `.prompt.md` (copilot), or TOML (gemini).
- Running the CLI with **no command** launches the interactive wizard directly (it's the default
  command). `add` with no ids does the same: pick a type (skills / prompts / everything), multi-select
  the items, multi-select the agents, then choose one scope — each chosen item is installed to
  **every** chosen agent. A failure for one item/agent pair is reported without aborting the rest.
- You can step **back** at any point: choose **← Back** on the type/scope menus, or submit an empty
  selection on the item/agent menus to return to the previous step (back from the first step cancels).
- Target agents non-interactively with `--agent claude,cursor` (comma-separated) or `--all-agents`.
  `--project` (default) installs into the current repo; `--global` into your home config. `--yes`
  skips prompts and requires `--agent` or `--all-agents`.
- Point at a fork/branch with `--repo <owner/repo>` / `--ref <ref>` (or `AI_SKILLS_REPO` /
  `AI_SKILLS_REF`).

## What's in the store

Items live under `skills/<category>/<id>/SKILL.md` and `prompts/<id>/PROMPT.md`; related items share a tag,
so `ai-skills search <tag>` surfaces a whole set. The lists below are a snapshot — run
`ai-skills list` for the live catalog.

### Skills

Skills are grouped by category under `skills/<category>/<id>/`; `ai-skills list --category <name>`
shows one group. Smart-TV skills also share the `smarttv` tag and React gates the `react-dev` tag.

`workflow` — how work gets done:

- `developer-flow` — the brainstorm → OpenSpec → TDD → verify → archive build cycle.
- `setup-flow` — onboard a repo or agent to that workflow: skills, instruction block, settings, hooks.
- `azure-devops-workflow` — read an Azure DevOps ticket to seed developer-flow; optionally write back.
- `setup-git-credentials` — install the latest Git Credential Manager on Linux/WSL with your chosen sign-in for
  GitHub, GitLab and Azure DevOps; credential cache by default, GPG + `pass` or keyring optional; no PAT in URLs.
- `complexity-sizing` — derive Story Points from an ADO work item's Complexity field.
- `daily-activity-log` — file the day's ADO time-log Tasks, one per Activity.
- `daily-log-check` — check who on duty filed their ADO time-log Tasks for a day.
- `conventional-commits` — write Conventional Commits messages.
- `clear-git` — prune local and remote branches, keeping protected patterns and open-PR branches.
- `cleanup-local-wsl` — free disk on a WSL dev machine; deletes user-space build/tool leftovers, hands off sudo steps.
- `cleanup-local-windows` — free disk on the Windows host; deletes user caches/build output, hands off admin steps.
- `setup-wsl` — one-time WSL machine setup: `.wslconfig` RAM/disk limits, systemd + fstrim; merges into existing
  config, hands off sudo steps.
- `setup-pi` — the Pi coding agent in one folder, in a sandbox where it changes only the project and reads the ones next
  to it; Claude or local Ollama models, plugins and MCP servers of your choice; asks first, explains, then offers a check.
- `container-setup` — keep Docker, Podman and Buildah from filling the disk; build with whichever is installed; check
  that images are multi-stage, small and carry no `.env`, appsettings or other config.
- `upgrade-linux` — upgrade Ubuntu/Debian (WSL or not) to the latest LTS in order, with a read-only pre-flight check
  and fixes for `Prompt=never`, hijacking sources and pins, and old-package file conflicts; hands off sudo steps.

`frontend` — UI, TV and React:

- `audit-tv-focus` — audit a component/screen for TV D-pad focus + Magic Remote correctness.
- `compact-tv-check` — check code for Chromium 70 / TV-platform compatibility.
- `design-review` — review UI changes against a reference TV app as a designer.
- `norigin-focus` — audit Norigin `useFocusable` for missing `autoRestoreFocus`.
- `scaffold-tv-screen` — scaffold a TV screen (focus, D-pad, Magic Remote, RSC/client split).
- `semantic-html-audit` — flag non-semantic clickables; enforce native `<button>`.
- `use-effect-guard` — flag `useEffect` not syncing with an external system.

`dependencies` — packages and workspace structure:

- `audit-package-version` — enforce exact dependency versions (no `^`/`~`) in npm + .NET.
- `circular-check` — detect circular imports in `src/`.
- `monorepo-hygiene` — audit an Nx + pnpm monorepo against the nx-monorepo skeleton.

`quality` — audits and lint gates:

- `graphql-audit` — flag `@deprecated` fields/args used in `.graphql` operations.
- `llm-security-audit` — audit any app or agent that calls a model: ten guardrails, each enforced in code or only asked
  for in a prompt? Bundles a read-only scanner that can fail CI. Leads into `owasp-test`.
- `md-files-audit` — markdown formatting and markdownlint-cli2 setup.
- `owasp-test` — test a running app against the current OWASP web/API/AI-chat lists with real requests, plus an OWASP
  ZAP scan; the lists are looked up live, never pinned. `web-security-audit` leads into it.
- `postgres-rules` — 15 production rules for migrations, queries, roles and backups, plus a read-only database report.
- `web-security-audit` — app-security regression checks (auth, cookies, CORS, OIDC, secrets).

`agent-setup` — configuring the agents themselves:

- `context-hooks` — Claude Code hooks that speak once per session instead of every turn, plus a Stop hook that
  runs the repo's quality gates.
- `llm-setup-audit` — harden Claude Code config (permissions, sandbox, hooks, secrets).
- `skill-optimizer` — tune skills for activation, clarity and cross-model reliability.

`puzzles` — puzzle and coding-challenge practice:

- `advent-setup` — start an Advent of Code year: agree the layout, check the language's latest release and current
  setup, build helpers, a new-day script and a timed runner.
- `advent-day` — solve a day teaching-first: approach first, example before input, walk-through, then comments.

### Prompts

- `nx-monorepo` — the Nx + pnpm workspace the app prompts drop into, with a .NET or Fastify backend: task
  wiring, commit hygiene, a docker-compose local-dev stack, test/coverage for every app, and Nx Release.
- `dotnet-webapi` — build a .NET FastEndpoints backend (EF/Postgres, Keycloak, cookie sessions),
  public or private behind an SSR BFF.
- `fastify-webapi` — build the same API with Fastify and TypeScript (plain SQL on Postgres, Keycloak,
  server-side sessions), with the `mcollina` skills installed.
- `fe-ssr-tanstack` — build the TanStack Start SSR BFF frontend half.

## Repository layout

```text
skills/            store skills, skills/<category>/<id>/SKILL.md
prompts/           store prompts (one PROMPT.md per folder)
catalog.json       generated index — do not hand-edit
.claude-plugin/    generated Claude Code marketplace (marketplace.json) — do not hand-edit
assets/            package icon (NuGet) and repo artwork
libs/catalog/      catalog types + generate / validate / load (TypeScript)
libs/install/      agent adapters, GitHub fetch, install logic (TypeScript)
apps/cli-npx/      the npx CLI, bundled to a single self-contained file
apps/cli-dotnet/   the dotnet tool (Spectre.Console.Cli)
openspec/          specifications and change history
scripts/           publish / release scripts
```

It is an Nx + pnpm monorepo; the dotnet project uses the .NET SDK with xUnit tests.

## Development

```sh
pnpm install
pnpm nx run-many -t lint test build typecheck   # all quality gates
pnpm generate-catalog                           # rebuild catalog.json + .claude-plugin/marketplace.json
pnpm validate                                   # validate catalog + frontmatter + up-to-date check
pnpm lint:md                                    # markdownlint the authored docs
```

## Authoring content

Each item's YAML frontmatter is the single source of truth for the catalog. Skills follow the
[Agent Skills](https://agentskills.io) shape: only `name` and `description` (plus Claude Code's
`disable-model-invocation` / `user-invocable`) sit at the top level, and catalog fields go under `metadata`:

```yaml
---
name: my-skill # = id; kebab-case; matches the folder name
description: "one-line summary"
metadata:
  type: skill
  tags: [example]
  agents: [claude, codex, cursor, gemini, copilot]
  version: 0.1.0
  author: your-name
---
```

Prompts are not Agent Skills and keep the same fields flat at the top level, plus `appPattern: <slug>`.
`pnpm validate` rejects a skill that leaves `type`, `tags`, `agents`, `version` or `author` at the top level.

After adding or editing content, run `pnpm generate-catalog` and commit `catalog.json` and
`.claude-plugin/marketplace.json`. Use exact
dependency versions (no `^`/`~`) — see the `audit-package-version` skill.

## Contributing

1. Add a skill at `skills/<category>/<id>/SKILL.md` (one of the categories above) or a prompt at
   `prompts/<id>/PROMPT.md`, using the frontmatter shown above (`name` must equal the folder).
2. Run `pnpm generate-catalog` and commit the updated `catalog.json` and `.claude-plugin/marketplace.json`.
3. Make the gates pass: `pnpm nx run-many -t lint test build typecheck`, `pnpm lint:md`,
   `pnpm validate`.
4. Use Conventional Commits and exact dependency versions (the `audit-package-version` skill
   enforces the latter).
5. Open a pull request.

## License

[MIT](LICENSE) © Aliendreamer
