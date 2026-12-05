# discoverability Specification

## Purpose

How the store is found without outreach: the Claude Code plugin marketplace, `npx skills` compatibility, package
search metadata, README install routes, the repository settings the owner applies, and a read-only checklist for
confirming the store appears in each passive channel.

## Requirements

### Requirement: Exposure is passive only

The store SHALL become discoverable only through listings, crawlers, install formats and package or repo metadata. No
part of this capability SHALL post, announce, submit to a directory, open a pull request on another repository, or
contact anyone. Any step that changes something outside this repository SHALL be handed to the owner as exact values
or commands, not performed by an agent.

#### Scenario: No outreach in the change

- **WHEN** the change's tasks are complete
- **THEN** nothing has been posted, submitted or sent outside this repository, and the owner-applied steps are listed
  as values for the owner to apply

### Requirement: Claude Code plugin marketplace

The repository SHALL contain a generated `.claude-plugin/marketplace.json` with marketplace `name` `ai-skills`,
and `owner.name` `Aliendreamer`. It SHALL hold one plugin per skill category, in `SKILL_CATEGORIES` order, and SHALL
NOT list prompts. It SHALL NOT set a `version` on the marketplace or any plugin, so Claude Code versions each plugin
by git commit and every push to `main` reaches users who update; a fixed string would pin them to the cached copy.

#### Scenario: No pinned version

- **WHEN** the marketplace is generated
- **THEN** no `version` key appears at any level

#### Scenario: File passes Claude Code validation

- **WHEN** `claude plugin validate . --strict` runs at the repository root
- **THEN** it exits 0

#### Scenario: Every skill is reachable through exactly one plugin

- **WHEN** the marketplace is generated from the catalog
- **THEN** each skill entry's path appears in the `skills` list of exactly the plugin named after its category, and no
  prompt path appears

#### Scenario: Install smoke test

- **WHEN** the owner adds the marketplace from a local checkout and installs the `workflow` plugin
- **THEN** the install succeeds, and `/workflow:clear-git` is available

### Requirement: Marketplace plugin entries

Each marketplace plugin SHALL be named after its category, with `source` `./` and `strict` `false`. Its `skills` SHALL
list `./<path>` for every catalog skill in that category, in id order. It SHALL carry a description, `author`,
`homepage`, `repository`, `license: MIT` and `keywords` drawn from its skills' tags.

#### Scenario: Plugin entry shape

- **WHEN** the marketplace is generated from a catalog with skills `b-skill` and `a-skill` in `workflow`
- **THEN** the `workflow` plugin has `source` `./`, `strict` `false`, and
  `skills` `["./skills/workflow/a-skill", "./skills/workflow/b-skill"]`

### Requirement: Installable through npx skills

The repository SHALL be installable with `npx skills add Aliendreamer/ai.skills`, and that installer SHALL find every
skill in the catalog. If it cannot find nested category folders, the README SHALL document the per-skill form that
works, and the gap SHALL be recorded in this spec's design notes.

#### Scenario: All skills are listed

- **WHEN** the `npx skills` installer is pointed at the repository in a throwaway directory
- **THEN** it offers the same 25 skill ids as `catalog.json`

### Requirement: Package search metadata

The NuGet package `AiSkills.Cli` SHALL declare a `PackageIcon` packed from `assets/icon.png` (square PNG, 128×128).
Its `PackageTags` SHALL include `claude`, `agent-skills` and `anthropic` beside the existing tags. The npm package
`@aliendreamer/ai-skills` SHALL declare the same three keywords beside its existing ones.

#### Scenario: Packed nupkg carries the icon and tags

- **WHEN** `dotnet pack` builds `AiSkills.Cli`
- **THEN** the nupkg contains `icon.png`, and its nuspec lists the icon and the added tags

#### Scenario: npm keywords

- **WHEN** the npm package is packed
- **THEN** its `package.json` keywords include `claude`, `agent-skills` and `anthropic`

### Requirement: README documents every install route

`README.md` SHALL document four install routes: npx CLI, dotnet tool, Claude Code plugin marketplace
(`/plugin marketplace add Aliendreamer/ai.skills` then `/plugin install <category>@ai-skills`), and `npx skills add
Aliendreamer/ai.skills`. The marketplace section SHALL list the five plugin names, and its frontmatter example SHALL
show the `metadata` shape.

#### Scenario: Marketplace route documented

- **WHEN** a reader opens the README install section
- **THEN** it shows the marketplace add and install commands and names the five category plugins

### Requirement: Repository settings list

The change SHALL provide the exact GitHub repository settings for the owner to apply: topics (`agent-skills`,
`claude-skills`, `claude-code`, `claude-code-plugin`, `skills`, `ai-agents`, `prompts`, `cursor`, `copilot`, `codex`,
`gemini-cli`, `dotnet-tool`, `npx`), a one-line description, and a social preview image built from `assets/icon.png`.

#### Scenario: Owner can apply settings verbatim

- **WHEN** the owner reads the settings list in the change
- **THEN** every value is final and copyable, and no agent has changed the repository settings

### Requirement: Discoverability checklist

The change SHALL include a read-only checklist that names, for each passive channel, how to check that the store
appears there: plugin marketplace add, `npx skills` listing, skills.sh, SkillsMP, agskills.dev, GitHub topic search,
npm search, and NuGet search. Checking SHALL NOT submit, register or post anything.

#### Scenario: Checklist is read-only

- **WHEN** someone follows the checklist
- **THEN** each step is a search, a page view or a local command, and none creates an account, a submission or a post
