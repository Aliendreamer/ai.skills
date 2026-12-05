## Why

The CLIs get real use (about 400 npm downloads a week; about 1200 total on NuGet), but people only find the store if
they already know the package names. Skill users look in places this repo is not yet set up for: the Claude Code
plugin marketplace, the `npx skills` installer and the skill directories that crawl GitHub for `SKILL.md` files
(skills.sh, SkillsMP, agskills.dev and similar), GitHub topic search, and npm and NuGet search. `mcollina/skills` shows
the pattern. It is a plain repo of Agent Skills that people install with `npx skills add mcollina/skills`, and
crawlers list it without anyone submitting it.

The store's skills also put `type`, `tags`, `agents` and `version` at the top level of their `SKILL.md` frontmatter.
Claude Code ignores those keys, but the open Agent Skills spec allows only `name`, `description`, `license`,
`compatibility`, `allowed-tools` and `metadata`. Strict consumers (claude.ai upload, the Skills API) reject the extra
keys, and crawlers that follow the spec may skip or misread the skills.

Exposure here is **passive only**. The store becomes listable and indexable, and nobody posts, announces, submits or
reaches out. That rule comes from the owner.

## What Changes

- **Spec-compliant skill frontmatter.** Skills move `type`, `tags`, `agents` and `version` under a `metadata:` map.
  The catalog generator and validator read them from there. Prompts keep their flat frontmatter, because they are not
  Agent Skills.
- **Claude Code plugin marketplace.** A generated `.claude-plugin/marketplace.json` (marketplace name `ai-skills`)
  holds one plugin per skill category. Users can then run `/plugin marketplace add Aliendreamer/ai.skills` and
  `/plugin install <category>@ai-skills`. It is generated from the catalog and checked by `validate`, the same as
  `catalog.json`.
- **`npx skills` compatibility.** The repo is confirmed to install through `npx skills add Aliendreamer/ai.skills` with
  every skill found, and that install route is documented.
- **Package metadata for search.** NuGet `AiSkills.Cli` gets a package icon and the `claude`, `agent-skills` and
  `anthropic` tags beside the existing ones. npm `@aliendreamer/ai-skills` gets the matching keywords.
- **README install routes.** Install sections for the plugin marketplace and `npx skills`, plus a marketplace badge,
  next to the existing npx and dotnet sections.
- **GitHub repo settings (owner applies).** A list of topics, a description and a social preview image, which the
  owner applies by hand.
- **Discoverability checklist.** For each passive channel, how to check that the store appears there and is current.
  Every check is read-only.

## Capabilities

### New Capabilities

- `discoverability`: how the store is found without outreach. Covers the plugin marketplace file, `npx skills`
  compatibility, package search metadata, README install routes, the repo settings list and the read-only
  discoverability checklist.

### Modified Capabilities

- `skill-catalog`: skill frontmatter keeps catalog fields under `metadata`, and `validate` also covers
  `.claude-plugin/marketplace.json`.

## Non-goals

- Any post, announcement, newsletter pitch, social media, Show HN or Reddit thread.
- Submitting the repo to directories, opening PRs on awesome lists, or contacting maintainers. Those are outreach. If
  the owner later chooses to do any of them, that is a separate decision.
- New package registries (Homebrew, Scoop, winget, PyPI).
- TanStack Intent. It is for libraries that ship skills inside their own npm package, not for a skill store.

## Impact

- `libs/catalog`: reads frontmatter from `metadata` and adds a marketplace generator, serializer and up-to-date check,
  with tests.
- All 25 `skills/**/SKILL.md` files: frontmatter reshaped, with no change to the body.
- New generated file `.claude-plugin/marketplace.json`. `catalog.json` content is unchanged.
- `apps/cli-dotnet/AiSkills.Cli/AiSkills.Cli.csproj` gets `PackageIcon`, an icon file and tags.
  `apps/cli-npx/package.json` gets keywords.
- `README.md`, plus the authoring section's frontmatter example.
- Installers are unaffected, because they read `catalog.json` only and never skill frontmatter.
