# Tech Stack

- Nx 20 workspace, pnpm (pinned by `packageManager`), Node >= 24, TypeScript 5.9, ESM only.
- Tests: vitest (TypeScript), `dotnet test` (C#), plain bash suites (skill scripts).
- `apps/cli-npx` bundles with tsup to `dist/main.cjs`; the internal libs are bundled in, not published.
- `apps/cli-dotnet`: net10.0, solution `AiSkills.slnx`, wrapped by Nx `run-commands` targets.
- npm dependency versions are exact, no ranges.
- pnpm settings live in `pnpm-workspace.yaml`, not in package.json's `pnpm` field (pnpm 12 ignores it).
- Keep `pmOnFail: ignore` there: without it pnpm writes a two-document lockfile that Nx 20 cannot parse.
- One shared version: npm owns the bump, NuGet packs with the version read from `apps/cli-npx/package.json`.
