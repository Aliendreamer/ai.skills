# @aliendreamer/ai-skills

[![npm](https://img.shields.io/npm/v/@aliendreamer/ai-skills)](https://www.npmjs.com/package/@aliendreamer/ai-skills)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://github.com/Aliendreamer/ai.skills/blob/main/LICENSE)

Install **AI agent skills and app-pattern starter prompts** from the
[ai.skills](https://github.com/Aliendreamer/ai.skills) store into Claude Code, Codex, Cursor,
Copilot and Gemini with one command.

The store is a Git repo. The CLI reads its generated `catalog.json` and fetches each item straight
from GitHub, so you don't need to clone anything.

## Quick start

No install needed. Run the latest version on demand:

```sh
npx @aliendreamer/ai-skills          # no command = interactive wizard
```

The wizard asks you to pick a type (skills, prompts or everything), the items, the target agents
and a scope (project or global). It then installs each chosen item for every chosen agent.

Requires Node.js 24 or later.

## Commands

```sh
npx @aliendreamer/ai-skills list [--type skill|prompt] [--agent <agent>] [--category <category>]
npx @aliendreamer/ai-skills search <query>
npx @aliendreamer/ai-skills info <id>
npx @aliendreamer/ai-skills add [ids...] [--all] [--agent <agents>] [--all-agents] [--project|--global] [--yes]
```

Examples:

```sh
npx @aliendreamer/ai-skills list --type skill
npx @aliendreamer/ai-skills search smarttv
npx @aliendreamer/ai-skills add web-security-audit --agent claude,cursor   # one item, two agents
npx @aliendreamer/ai-skills add --all --all-agents --yes                   # everything, everywhere
```

## Options

| flag | meaning |
| --- | --- |
| `--agent <list>` | comma-separated targets: `claude`, `codex`, `cursor`, `copilot`, `gemini` |
| `--all-agents` | install for every agent that supports the item |
| `--project` | install into the current repo (default) |
| `--global` | install into your home config |
| `--yes` | skip prompts; requires `--agent` or `--all-agents` |
| `--repo <owner/repo>` | read from a fork (or set `AI_SKILLS_REPO`) |
| `--ref <ref>` | read from a branch or tag (or set `AI_SKILLS_REF`) |

`add` with no ids opens the same wizard as the bare command. In the wizard, choose **← Back** on a
menu, or submit an empty selection, to go back a step. If one item/agent pair fails, the CLI
reports it and still installs the rest.

## What gets installed where

- **Skills** install for `claude`, `codex` and `copilot` as a `SKILL.md` folder, and for `cursor`
  as a single `.mdc` rule.
- **Prompts** install for all five agents in each agent's own format: a markdown command for
  claude, codex and cursor, a `.prompt.md` for copilot, and TOML for gemini.

## What's in the store

Skills are grouped by category (`workflow`, `frontend`, `dependencies`, `quality`, `agent-setup`, `puzzles`).
Prompts are app-pattern starters (`nx-monorepo`, `dotnet-webapi`, `fastify-webapi`,
`fe-ssr-tanstack`). Run
`npx @aliendreamer/ai-skills list` for the live catalog, or see the
[repository README](https://github.com/Aliendreamer/ai.skills#whats-in-the-store) for descriptions.

## Other ways to install

The skills also install without this CLI:

- **Claude Code plugin marketplace**: one plugin per category (`workflow`, `frontend`,
  `dependencies`, `quality`, `agent-setup`, `puzzles`).

  ```text
  /plugin marketplace add Aliendreamer/ai.skills
  /plugin install workflow@ai-skills
  ```

- **[`npx skills`](https://skills.sh)**: every skill follows the open Agent Skills format.

  ```sh
  npx skills add Aliendreamer/ai.skills
  ```

Prompts install only through the CLI.

## Prefer .NET?

The same CLI, with the same commands and flags, is published to NuGet as
[`AiSkills.Cli`](https://www.nuget.org/packages/AiSkills.Cli):

```sh
dotnet tool install -g AiSkills.Cli
ai-skills
```

## License

[MIT](https://github.com/Aliendreamer/ai.skills/blob/main/LICENSE) © Aliendreamer
