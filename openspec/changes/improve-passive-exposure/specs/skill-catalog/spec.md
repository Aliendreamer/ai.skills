## MODIFIED Requirements

### Requirement: Content convention with frontmatter

The system SHALL define store content as items under `skills/` and `prompts/`, where each item declares its metadata in
YAML frontmatter that is the single source of truth for the catalog.

A skill item SHALL be a folder `skills/<category>/<id>/` containing `SKILL.md`, where `<category>` is one of
`workflow`, `frontend`, `dependencies`, `quality`, `agent-setup`. A prompt item SHALL be a folder `prompts/<id>/`
containing `PROMPT.md`. A skill's category SHALL come from its folder alone; frontmatter does not declare it.

Skill frontmatter SHALL follow the Agent Skills spec. Its top-level keys are `name` (= id) and `description`, plus the
Claude Code fields `disable-model-invocation` and `user-invocable`. The catalog fields `type` (`skill`), `tags` (list),
`agents` (list) and `version` (semver), and any other descriptive key such as `author`, SHALL sit under a `metadata`
map. Prompt frontmatter SHALL stay flat: `name`, `description`, `type` (`prompt`), `tags`, `agents`, `version` and
`appPattern`, all at top level.

An item folder MAY contain auxiliary files beside its `SKILL.md` or `PROMPT.md` — further markdown, executable scripts,
templates, or a licence file. Auxiliary files SHALL NOT carry catalog metadata: the catalog entry is derived from the
item's `SKILL.md` or `PROMPT.md` frontmatter alone, and any frontmatter in an auxiliary file is ignored for catalog
purposes. An item whose behaviour depends on auxiliary files SHALL say so in its description, because they do not reach
every target agent.

#### Scenario: Skill item with valid frontmatter

- **WHEN** `skills/workflow/example-skill/SKILL.md` declares top-level name and description, and `metadata` with type
  `skill`, tags, agents and version
- **THEN** the item is recognized as a valid skill entry in category `workflow`

#### Scenario: Skill with catalog fields at top level is rejected

- **WHEN** a `SKILL.md` declares `tags`, `agents`, `type` or `version` at the top level instead of under `metadata`
- **THEN** validation fails and names the file and the misplaced keys

#### Scenario: Prompt item with valid frontmatter

- **WHEN** `prompts/example-prompt/PROMPT.md` declares the flat fields plus type `prompt` and `appPattern`
- **THEN** the item is recognized as a valid prompt entry

#### Scenario: Non-item files are ignored

- **WHEN** a file such as `skills/README.md` or `skills/workflow/README.md` exists without an item folder
- **THEN** it is not treated as a catalog item

#### Scenario: Auxiliary files do not produce entries

- **WHEN** `skills/workflow/example-skill/` contains `SKILL.md` plus scripts, a `rules/` folder, and a `LICENSE`
- **THEN** exactly one catalog entry is produced, from `SKILL.md`

#### Scenario: Auxiliary frontmatter is ignored

- **WHEN** an auxiliary markdown file inside an item folder carries its own YAML frontmatter
- **THEN** that frontmatter contributes nothing to the catalog

#### Scenario: Ungrouped skill folder is reported

- **WHEN** `skills/example-skill/SKILL.md` exists directly under `skills/`, outside any category folder
- **THEN** catalog generation fails and names the folder, rather than silently skipping it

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
