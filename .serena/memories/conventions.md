# Conventions

## Skills and prompts

- Skill frontmatter: only `name`, `description`, `disable-model-invocation`, `user-invocable` at top level; `type`, `tags`, `agents`, `version`, `author` under `metadata:`. Validation rejects them elsewhere.
- Prompt frontmatter is flat: all fields at top level plus `appPattern`.
- Folder name, frontmatter `name` and catalog id are the same kebab-case string.
- Bump the item's `version` when its content changes, then regenerate the catalog.
- README's skill and prompt lists are hand-maintained; add new items there.
- `setup-flow` installs other skills pinned to a commit: changing a pinned skill needs a second commit that moves the pin.
- Do not add skills a vendor already ships officially.

## Bundled scripts

- Machine-changing scripts preview by default, apply only with an explicit flag, merge into existing config and back it up.
- Steps needing sudo are handed to the user, never run by the agent.
- One owner per config file: `container-setup` owns Docker's `daemon.json`, `setup-wsl` owns `.wslconfig` and `wsl.conf`.
- Bash scripts must pass shellcheck.

## Code

- TypeScript: ESM imports with `.js` suffix; dependencies such as fetch are passed as parameters so tests need no mocking library.
- C#: file-scoped namespaces, interfaces for fetch/install so services are testable.

## Git

- Conventional Commits; they drive the release version bump.
- Commit straight to `main`, only when the user asks. Stage files by name.
