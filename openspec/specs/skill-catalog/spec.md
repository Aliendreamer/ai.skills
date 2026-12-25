# skill-catalog

## Purpose

Define the store's content convention and the generated `catalog.json` contract — the single machine-readable source the
`npx` and `dotnet` CLIs consume to discover and install skills and prompts. Item metadata lives in YAML frontmatter; the
catalog is derived, validated, and loaded through one shared library.

## Requirements

### Requirement: Content convention with frontmatter

The system SHALL define store content as items under `skills/` and `prompts/`, where each item declares its metadata in
YAML frontmatter that is the single source of truth for the catalog.

#### Scenario: Metadata is read from the item

- **WHEN** an item declares its metadata in its YAML frontmatter
- **THEN** the catalog entry is taken from that frontmatter

### Requirement: Item folders and categories

A skill item SHALL be a folder `skills/<category>/<id>/` containing `SKILL.md`, where `<category>` is one of `workflow`,
`frontend`, `dependencies`, `quality`, `agent-setup`, `puzzles`. A prompt item SHALL be a folder `prompts/<id>/`
containing `PROMPT.md`. A skill's category SHALL come from its folder alone; frontmatter does not declare it.

#### Scenario: Non-item files are ignored

- **WHEN** a file such as `skills/README.md` or `skills/workflow/README.md` exists without an item folder
- **THEN** it is not treated as a catalog item

#### Scenario: Ungrouped skill folder is reported

- **WHEN** `skills/example-skill/SKILL.md` exists directly under `skills/`, outside any category folder
- **THEN** catalog generation fails and names the folder, rather than silently skipping it

### Requirement: Frontmatter layout

Skill frontmatter SHALL follow the Agent Skills spec. Its top-level keys are `name` (= id) and `description`, plus the
Claude Code fields `disable-model-invocation` and `user-invocable`. The catalog fields `type` (`skill`), `tags` (list),
`agents` (list) and `version` (semver), and any other descriptive key such as `author`, SHALL sit under a `metadata`
map.

#### Scenario: Skill item with valid frontmatter

- **WHEN** `skills/workflow/example-skill/SKILL.md` declares top-level name and description, and `metadata` with type
  `skill`, tags, agents and version
- **THEN** the item is recognized as a valid skill entry in category `workflow`

#### Scenario: Skill with catalog fields at top level is rejected

- **WHEN** a `SKILL.md` declares `tags`, `agents`, `type` or `version` at the top level instead of under `metadata`
- **THEN** validation fails and names the file and the misplaced keys

### Requirement: Prompt frontmatter stays flat

Prompt frontmatter SHALL stay flat: `name`, `description`, `type` (`prompt`), `tags`, `agents`, `version` and
`appPattern`, all at top level.

#### Scenario: Prompt item with valid frontmatter

- **WHEN** `prompts/example-prompt/PROMPT.md` declares the flat fields plus type `prompt` and `appPattern`
- **THEN** the item is recognized as a valid prompt entry

### Requirement: Auxiliary files in an item folder

An item folder MAY contain auxiliary files beside its `SKILL.md` or `PROMPT.md` — further markdown, executable scripts,
templates, or a licence file. Auxiliary files SHALL NOT carry catalog metadata: the catalog entry is derived from the
item's `SKILL.md` or `PROMPT.md` frontmatter alone, and any frontmatter in an auxiliary file is ignored for catalog
purposes. An item whose behaviour depends on auxiliary files SHALL say so in its description.

#### Scenario: Auxiliary files do not produce entries

- **WHEN** `skills/workflow/example-skill/` contains `SKILL.md` plus scripts, a `rules/` folder, and a `LICENSE`
- **THEN** exactly one catalog entry is produced, from `SKILL.md`

#### Scenario: Auxiliary frontmatter is ignored

- **WHEN** an auxiliary markdown file inside an item folder carries its own YAML frontmatter
- **THEN** that frontmatter contributes nothing to the catalog

### Requirement: Catalog generation

The system SHALL provide `generateCatalog(root)` that scans `skills/<category>/` and `prompts/`, parses each item's
frontmatter, and returns a `Catalog` object containing one `CatalogEntry` per item with fields: `id`, `type`,
`description`, `tags`, `agents`, `version`, optional `appPattern`, `category` (skill entries only, taken from the
category folder), and a POSIX-style relative `path`.

#### Scenario: Generate from content tree

- **WHEN** `generateCatalog` runs over a tree with one skill in `skills/quality/` and one prompt
- **THEN** the returned catalog contains exactly two entries with metadata matching their frontmatter and POSIX relative
  paths, the skill carrying `category: quality` and the prompt carrying no category

#### Scenario: Deterministic serialization

- **WHEN** the catalog is written to `catalog.json` twice from unchanged content
- **THEN** both outputs are byte-identical (stable key order, trailing newline)

### Requirement: Catalog validation

The system SHALL provide `validateCatalog(catalog, root)` that returns a list of violations (empty when valid). It SHALL
enforce: ids are unique across all categories and kebab-case; required fields are present; `type` is `skill` or
`prompt`; every value in `agents` is one of `claude`, `codex`, `cursor`, `gemini`, `copilot`; `version` is valid semver.

#### Scenario: Valid catalog passes

- **WHEN** `validateCatalog` runs on a catalog whose entries satisfy every rule
- **THEN** it returns an empty list of violations

#### Scenario: Duplicate id rejected

- **WHEN** two entries share the same id, including two skills in different categories
- **THEN** a violation naming both paths is returned

#### Scenario: Unknown agent rejected

- **WHEN** an entry lists an agent not in the allowed set
- **THEN** a violation identifying the entry and the bad agent is returned

#### Scenario: Invalid version rejected

- **WHEN** an entry's `version` is not valid semver
- **THEN** a violation is returned

### Requirement: Validation of paths and categories

Validation SHALL also enforce that each `path` exists on disk; prompt entries declare `appPattern`; skill entries
declare a `category` from the allowed set whose value matches the category segment of their `path`; and prompt entries
declare no `category`.

#### Scenario: Missing path rejected

- **WHEN** an entry's `path` does not exist on disk
- **THEN** a violation is returned

#### Scenario: Prompt without appPattern rejected

- **WHEN** a `prompt` entry omits `appPattern`
- **THEN** a violation is returned

#### Scenario: Unknown category rejected

- **WHEN** a skill entry's `category` is missing or not in the allowed set
- **THEN** a violation identifying the entry and the bad category is returned

#### Scenario: Category disagrees with path

- **WHEN** a skill entry has `category: quality` but `path: skills/workflow/example-skill`
- **THEN** a violation is returned

### Requirement: Catalog loading

The system SHALL provide `loadCatalog(file)` that reads and parses `catalog.json` and returns a typed `Catalog`,
rejecting input that fails validation so consumers (the CLIs) share one contract.

#### Scenario: Load a generated catalog

- **WHEN** `loadCatalog` reads a `catalog.json` produced by `generateCatalog`
- **THEN** it returns a `Catalog` equal to the generated one

#### Scenario: Reject an invalid catalog

- **WHEN** `loadCatalog` reads a `catalog.json` with a malformed entry
- **THEN** it raises an error rather than returning a partial catalog

### Requirement: Parse an in-memory catalog

The system SHALL provide `parseCatalog(data)` that validates an already-parsed catalog value (e.g. fetched over HTTP)
and returns a typed `Catalog`, throwing on structural problems. The `loadCatalog(file)` function SHALL be defined in
terms of `parseCatalog` so file and network sources share one validation path.

#### Scenario: Parse a valid in-memory catalog

- **WHEN** `parseCatalog` is given an object with a valid `entries` array
- **THEN** it returns the typed `Catalog`

#### Scenario: Reject an invalid in-memory catalog

- **WHEN** `parseCatalog` is given a value whose entries fail validation
- **THEN** it throws rather than returning a partial catalog

### Requirement: Tag-based grouping

Related items SHALL be groupable by a shared tag, with no change to the catalog schema, so that a user can discover a
whole set at once. A search for a group's tag SHALL return every item carrying that tag.

#### Scenario: Search returns a tag group

- **WHEN** several skills share the tag `smarttv` and `search smarttv` runs
- **THEN** all skills carrying the `smarttv` tag are returned, and items without it are excluded

### Requirement: Committed catalog stays current

The system SHALL provide a `validate` build target that fails when the committed `catalog.json` or the committed
`.claude-plugin/marketplace.json` differs from a freshly generated one, so neither can drift from the content. The
`generate-catalog` target SHALL write both files.

#### Scenario: Stale catalog fails the build

- **WHEN** content changes but `catalog.json` is not regenerated, and `validate` runs
- **THEN** the target exits non-zero and reports that the catalog is out of date

#### Scenario: Stale marketplace fails the build

- **WHEN** a skill is added but `.claude-plugin/marketplace.json` is not regenerated, and `validate` runs
- **THEN** the target exits non-zero and reports that the marketplace file is out of date

#### Scenario: Up-to-date catalog passes

- **WHEN** `catalog.json` and `.claude-plugin/marketplace.json` match the current content and `validate` runs
- **THEN** the target exits zero

### Requirement: An item advertises only agents that can install it

An item's `agents` list SHALL name only agents for which that item type can actually be installed. The catalog is all a
consumer can check before installing.

Agent support differs by item type: an agent that can receive prompts does not necessarily receive skills. The list is
therefore validated against the destinations available for the item's own `type`, not against the set of known agents.

#### Scenario: Skill omits an agent with no skill destination

- **WHEN** a skill item is authored and an agent has no skill destination
- **THEN** that agent is absent from the skill's `agents` list

#### Scenario: Prompt keeps an agent that supports prompts

- **WHEN** a prompt item's agent has a prompt destination but no skill destination
- **THEN** that agent remains in the prompt's `agents` list

#### Scenario: Advertised agent resolves

- **WHEN** an item lists an agent and installation is attempted for it
- **THEN** a destination resolves and the install proceeds rather than raising an unsupported-agent
  error

### Requirement: Redistributed third-party items carry their licence and attribution

An item that redistributes work the store owner did not author SHALL ship that work's upstream licence text as a file in
the item folder, and SHALL name the upstream author and source in its `SKILL.md`. Its frontmatter `author` SHALL name
the upstream author rather than the store owner.

Licences require the notice to travel with every redistributed copy. The catalog does not carry `author`, so the
in-folder licence file is the only place the notice reliably reaches an installed copy.

#### Scenario: Third-party item ships its licence

- **WHEN** an item redistributes third-party work
- **THEN** the item folder contains that work's upstream licence text, and `SKILL.md` names the
  upstream author and links its source

#### Scenario: Attribution survives installation

- **WHEN** a third-party item is installed for a folder-based agent
- **THEN** the upstream licence file is present in the installed copy

#### Scenario: Store-owned item needs no licence file

- **WHEN** an item is authored by the store owner
- **THEN** no per-item licence file is required and the repository licence governs it

### Requirement: Grouping does not change install destinations

Moving a skill between category folders SHALL NOT change where it installs: destinations remain
`<agent base>/skills/<id>` with no category segment. A catalog carrying `category` SHALL remain readable by consumers
that predate the field, which install from `path` and ignore unknown fields.

#### Scenario: Grouped skill installs flat

- **WHEN** a skill at `skills/workflow/clear-git` is installed for `claude` at project scope
- **THEN** it lands in `<project>/.claude/skills/clear-git`

#### Scenario: Older consumer reads the new catalog

- **WHEN** a consumer that does not know `category` parses a catalog containing it
- **THEN** parsing succeeds and installs resolve from each entry's `path`
