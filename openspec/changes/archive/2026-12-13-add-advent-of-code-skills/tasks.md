## 1. Category

- [x] 1.1 Add `puzzles` to `SKILL_CATEGORIES` and a plugin description in `libs/catalog/src/marketplace.ts`
- [x] 1.2 Add `puzzles` to `SkillCategories.All` and the `--category` help text in the .NET CLI
- [x] 1.3 Update the category lists in the root, npx and dotnet READMEs

## 2. Skills

- [x] 2.1 `skills/puzzles/advent-setup/SKILL.md`: language first, layout agreed before creating files, latest
  stable release plus current recommended setup looked up (not from memory), install handed to the user, toolkit,
  smoke test, record the year in the repo's notes
- [x] 2.2 `skills/puzzles/advent-day/SKILL.md`: find the year from the repo's notes or files; keep the
  teaching-first workflow; no hardcoded years or languages
- [x] 2.3 Add both to the `README.md` skill list

## 3. Gates

- [x] 3.1 Regenerate `catalog.json` and `.claude-plugin/marketplace.json`; catalog validation passes
- [x] 3.2 Catalog lib and npx CLI tests pass; the .NET CLI builds and its tests pass
- [x] 3.3 `markdownlint-cli2` passes on the new markdown
