# Suggested Commands

Run from the repo root. Nx and tsx open Unix sockets, so they fail inside Claude Code's command sandbox (`listen EPERM`, "Failed to start plugin worker"): run them with it off.

- Affected checks: `pnpm nx affected -t lint test typecheck build`
- Everything: `pnpm nx run-many -t lint test typecheck build`
- Regenerate catalog and marketplace: `pnpm generate-catalog`
- Validate catalog: `pnpm validate`
- Markdown: `pnpm lint:md` (`pnpm lint:md:fix`)
- Formatting: `pnpm format:check` (`pnpm format`)
- Quality-gate kit tests: `bash scripts/test-quality-gate.sh`
- Container skill tests: `bash scripts/test-container-setup.sh <limits|build|check|samples|parity>`; suites are independent, run them in parallel. `parity` needs a real Docker.
- OpenSpec: `openspec list`, `openspec validate <change> --strict`

`nx affected` does not cover `skills/`, `prompts/` or `scripts/`: they belong to no Nx project, so "No tasks were run" verifies nothing there.

Release and publish scripts (`pnpm release:*`, `pnpm publish:*`) push to git and public registries: only on explicit request.
