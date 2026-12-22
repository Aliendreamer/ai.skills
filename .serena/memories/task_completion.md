# Task Completion

Run what matches the change; command details in `mem:suggested_commands`.

- TypeScript or C#: `pnpm nx affected -t lint test typecheck build`; changed CLI behaviour is present and tested in both CLIs.
- Skill or prompt: `pnpm generate-catalog`, `pnpm validate`, `pnpm lint:md`; commit the regenerated files with the change.
- Bundled bash script: `shellcheck` plus its suite in `scripts/test-*.sh`, when there is one.
- JSON, YAML, JS or TS outside `skills/` and `prompts/`: `pnpm format:check`.
- OpenSpec change: `openspec validate <change> --strict`; tick tasks only when verified.

A Stop hook in `.claude/settings.json` runs Nx lint/test and markdownlint after each turn; it does not run catalog validation, shellcheck or the bash suites.
