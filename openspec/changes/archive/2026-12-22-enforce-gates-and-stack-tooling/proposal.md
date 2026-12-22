# Proposal

## Why

A repo built from our prompts should come out with its agent tooling and quality checks already working. Today it does
not:

- `dotnet-webapi` never mentions agent skills or plugins, and `setup-flow` only offers plugins the user already has.
- `fe-ssr-tanstack` sets up neither knip nor the `typescript-magician` skill.
- `developer-flow` calls its quality gates "ENFORCED", but nothing enforces them. `setup-flow` wires reminder hooks
  only, so an agent can finish on red.

## What Changes

- **Enforced gate.** The `context-hooks` kit gains a Stop hook, `quality-gate.sh`. It runs the repo's own gate
  commands, read from a project-owned list, and sends the agent back to work when one fails. It does not re-run on a
  tree that already passed, and it cannot loop forever.
- **`setup-flow`** discovers the repo's gate commands, shows them for approval, writes the list and wires the hook. It
  also registers the plugin marketplaces a detected stack needs in the repo's own settings, and records the install
  command each teammate runs once. Claude Code does not install plugins from repo settings by itself.
- **`developer-flow`** gains a dead-code row (knip) in its gate table and says what enforces the gates, and what to do
  on agents that have no hooks.
- **`dotnet-webapi`** gains an agent-tooling section: the `dotnet/skills` marketplace with the `dotnet`,
  `dotnet-aspnetcore`, `dotnet-data` and `dotnet-test` plugins; a rule that this template's conventions win over plugin
  advice (the ASP.NET Core skill defaults to minimal APIs, we use FastEndpoints); and its exact gate commands.
- **`fe-ssr-tanstack`** gains knip (dependency, script, verify step), a pinned install of `typescript-magician` from
  `mcollina/skills`, and its exact gate commands. Its optional packages (i18next, TanStack Store, the Query
  integration) move out of the baseline to "add when used", and an unused `#/*` import alias goes, because knip
  rightly reports both.
- **`nx-monorepo`** runs `typecheck`, `check` and `knip` in its documented PR gate and caches them, so CI and the local
  gate agree.

Not included: `dotnet-msbuild`, because the `dotnet` plugin already covers MSBuild and this one adds a prerelease MCP
server on top; and `dotnet-nuget`, whose only skill converts existing repos to central package management. Neither
`typescript-magician` nor any .NET skill is copied into this store.

## Capabilities

### New Capabilities

- `quality-gate`: how a repository's quality gates are listed, run and enforced when an agent tries to finish.
- `stack-tooling`: which third-party agent plugins, skills and checks the build prompts and `setup-flow` set up for a
  stack, and how they are pinned and approved.

### Modified Capabilities

None. `context-hooks` covers context-injection hooks only, and those keep their behaviour.

## Impact

- `skills/agent-setup/context-hooks/` (new `kit/quality-gate.sh`, example gate list, `SKILL.md`).
- `skills/workflow/setup-flow/SKILL.md`, `skills/workflow/developer-flow/SKILL.md`.
- `prompts/dotnet-webapi/`, `prompts/fe-ssr-tanstack/`, `prompts/nx-monorepo/` (`PROMPT.md` and the
  skeleton's `nx.json`).
- `catalog.json` and `.claude-plugin/marketplace.json`, regenerated for the version bumps.
- **Release order:** `setup-flow` pins the store to a commit that predates the gate script. The kit has to land first,
  and `setup-flow`'s pin then moves to that commit.
- **Consumers:** repos that re-run `setup-flow` are offered a hook that runs checks whenever the agent stops.
