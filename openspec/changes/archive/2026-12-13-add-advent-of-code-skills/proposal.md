## Why

Two Advent of Code skills, `advent-setup` and `advent-day`, live only in the user's `adventOfCode` repo. They are
tied to it: hardcoded tables of past years (2023 C#, 2024 JS, 2025 Dart, 2026 Python), fixed folder names, and a
setup step that edits the skill itself to record each new year. Nobody else can install them, and none of the
existing categories fits puzzle practice.

## What Changes

- New skill category `puzzles`, with its own Claude Code plugin.
- New skill `skills/puzzles/advent-setup/`, rewritten to be repo-agnostic:
  - asks for the language and agrees the folder layout (reusing the repo's existing convention, or proposing one)
    before creating anything;
  - looks up the language's latest stable release **and how a project is set up with it today** (install and
    version manager, scaffold command, project file, built-in test runner, formatter and linter, new features that
    suit puzzle code), compares it with the installed toolchain, and hands any install or upgrade to the user;
  - builds the same three-piece toolkit (helpers, new-day script, timed runner) and records the year in a notes
    table in the repo instead of in the skill.
- New skill `skills/puzzles/advent-day/`: the teaching-first daily workflow, reading the year's setup from the
  repo's notes or files instead of a hardcoded table.
- The originals in the `adventOfCode` repo are left in place; replacing them is that repo's decision.

## Capabilities

### New Capabilities

<!-- none — the skills' behaviour lives in their SKILL.md; no CLI or library contract beyond the category -->

### Modified Capabilities

- `skill-catalog`: the allowed category set gains `puzzles`.

## Impact

- `libs/catalog`: `SKILL_CATEGORIES` and the marketplace plugin descriptions gain `puzzles`.
- `apps/cli-dotnet`: `SkillCategories.All` and the `--category` help text.
- `apps/cli-npx`: picks the category up from `SKILL_CATEGORIES`; README lists it.
- `catalog.json` and `.claude-plugin/marketplace.json` regenerated (two entries, one new plugin).
- `README.md`: plugin table, install line, skill list.
