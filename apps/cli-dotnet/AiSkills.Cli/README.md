# AiSkills.Cli

Install **AI agent skills and app-pattern starter prompts** from the
[ai.skills](https://github.com/Aliendreamer/ai.skills) store into Claude Code, Codex, Cursor,
Copilot and Gemini with one command.

The store is a Git repo. The CLI reads its generated `catalog.json` and fetches each item straight
from GitHub, so you don't need to clone anything.

## Install

Requires the .NET 10 SDK or runtime.

```sh
dotnet tool install -g AiSkills.Cli   # installs the `ai-skills` command
ai-skills                             # no command = interactive wizard
```

The wizard asks you to pick a type (skills, prompts or everything), the items, the target agents
and a scope (project or global). It then installs each chosen item for every chosen agent.

Manage the tool with the usual commands:

```sh
dotnet tool update    -g AiSkills.Cli   # upgrade to latest
dotnet tool uninstall -g AiSkills.Cli   # remove
```

If `ai-skills` isn't found after a global install, add the tools directory to your PATH:
`~/.dotnet/tools` on Linux and macOS, `%USERPROFILE%\.dotnet\tools` on Windows. For a
project-local install, run `dotnet new tool-manifest` once, then `dotnet tool install AiSkills.Cli`,
and invoke it as `dotnet ai-skills`.

## Commands

```sh
ai-skills list [--type skill|prompt] [--agent <agent>] [--category <category>]
ai-skills search <query>
ai-skills info <id>
ai-skills add [ids...] [--all] [--agent <agents>] [--all-agents] [--project|--global] [--yes]
```

Examples:

```sh
ai-skills list --type skill
ai-skills search smarttv
ai-skills add web-security-audit --agent claude,cursor   # one item, two agents
ai-skills add --all --all-agents --yes                   # everything, everywhere
```

## Options

| flag | meaning |
| --- | --- |
| `--agent <list>` | comma-separated targets: `claude`, `codex`, `cursor`, `copilot`, `gemini` |
| `--all-agents` | install for every agent that supports the item |
| `--project` | install into the current repo (default) |
| `--global` | install into your home config |
| `-y`, `--yes` | skip prompts; requires `--agent` or `--all-agents` |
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
`ai-skills list` for the live catalog, or see the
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

## Prefer Node?

The same CLI, with the same commands and flags, is published to npm as
[`@aliendreamer/ai-skills`](https://www.npmjs.com/package/@aliendreamer/ai-skills):

```sh
npx @aliendreamer/ai-skills
```

## License

[MIT](https://github.com/Aliendreamer/ai.skills/blob/main/LICENSE) © Aliendreamer
