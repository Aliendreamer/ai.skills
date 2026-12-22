# Core

Git repo is the store: both CLIs fetch `catalog.json` and item folders from GitHub at runtime, so `main` is what users get.

## Source map

- `skills/<category>/<id>/SKILL.md`: skills plus bundled scripts. `prompts/<id>/PROMPT.md`: app-pattern prompts; no categories.
- `prompts/nx-monorepo/{skeleton,backends}`: template code shipped to users, not part of this workspace's build.
- `libs/catalog`: scan, generate, validate, parse. `libs/install`: per-agent destinations, fetch, prompt rendering.
- `apps/cli-npx` (TypeScript, commander) and `apps/cli-dotnet` (C#, Spectre): two CLIs with the same commands and flags.
- `openspec/`: `specs/` is current behaviour, `changes/` is work in progress, `changes/archive/` is history.
- `scripts/`: release/publish scripts and bash test suites for bundled skill scripts.

## Invariants

- `catalog.json` and `.claude-plugin/marketplace.json` are generated; never hand-edit. Validation fails when stale.
- CLI behaviour changes go into BOTH CLIs; there is no shared code between TypeScript and C#.
- Skill categories are listed twice: `SKILL_CATEGORIES` in `libs/catalog/src/types.ts` and `SkillCategories` in the .NET `Core/Catalog.cs`.
- `config.conf` holds publish tokens under git-crypt: never read, print, stage or run git-crypt on it.
- Design docs live only in OpenSpec changes, never in `docs/`.

## Further memories

- Languages, versions and pins, and why the pnpm/Nx pairing is fragile: `mem:tech_stack`
- Nx, catalog, test and release commands, including which need the sandbox off: `mem:suggested_commands`
- Skill/prompt frontmatter rules, bundled-script behaviour, commit rules: `mem:conventions`
- Checks to run before calling work done, by kind of change: `mem:task_completion`
- Rules for editing these memories: `mem:memory_maintenance`
