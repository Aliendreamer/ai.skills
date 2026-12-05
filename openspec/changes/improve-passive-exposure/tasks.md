## 1. Spec-compliant skill frontmatter

- [x] 1.1 Test first: the generator reads `type`, `tags`, `agents` and `version` from `metadata` (fixture skill in the
  new shape) and still reads flat prompts
- [x] 1.2 Generator reads skill catalog fields from `metadata`, falling back to top level during the migration
- [x] 1.3 Snapshot `catalog.json`, then move `type`, `tags`, `agents`, `version` and `author` under `metadata` in all
  25 `skills/**/SKILL.md` (frontmatter only, body untouched)
- [x] 1.4 Regenerate and confirm `catalog.json` is byte-identical to the snapshot
- [x] 1.5 Test first: the validator rejects top-level catalog fields in a `SKILL.md` and names the keys. Then remove
  the fallback from 1.2
- [x] 1.6 Update the README authoring example to the `metadata` shape

## 2. Plugin marketplace

- [x] 2.1 Test first: `generateMarketplace(catalog, version)` gives one plugin per category in `SKILL_CATEGORIES`
  order, skills in id order with `./` paths, no prompts, and the required fields from the spec
- [x] 2.2 Implement `generateMarketplace` and a deterministic `serializeMarketplace` in `libs/catalog`, exported from
  `index.ts`
- [x] 2.3 The `generate` CLI writes `.claude-plugin/marketplace.json`, and the `validate` CLI fails when it is stale
  (test both)
- [x] 2.4 No `version` in the marketplace (updates follow the git commit), so no release wiring is needed. Test that no
  `version` key is emitted
- [x] 2.5 Run `claude plugin validate . --strict` and confirm exit 0
- [x] 2.6 Owner smoke test: `/plugin marketplace add ./` from a checkout, install `workflow@ai-skills`, and confirm
  `/workflow:clear-git` loads

## 3. npx skills compatibility

- [x] 3.1 Owner runs `npx skills add Aliendreamer/ai.skills` in a throwaway directory after this change is on `main`,
  and confirms it lists all 25 skills
- [x] 3.2 If nested categories are not found, document the working per-skill form in the README and note it in (not needed: the installer found every skill)
  `design.md`

## 4. Package metadata

- [x] 4.1 Add `assets/icon.png` (square PNG, 128×128) and reference it from the csproj as `PackageIcon`, packed at the
  package root
- [x] 4.2 Add `claude`, `agent-skills` and `anthropic` to `PackageTags` and to npm `keywords`
- [x] 4.3 `dotnet pack`, then confirm the nupkg contains `icon.png` and the nuspec lists the icon and tags; `npm pack
  --dry-run` shows the keywords

## 5. README

- [x] 5.1 Add "Claude Code plugin marketplace" and "npx skills" install sections, with the five plugin names
- [x] 5.2 Add a badge or line pointing at the marketplace install

## 6. Owner-applied repository settings (values only, no agent action)

- [x] 6.1 Topics: `agent-skills claude-skills claude-code claude-code-plugin skills ai-agents prompts cursor copilot
  codex gemini-cli dotnet-tool npx`
- [x] 6.2 Description: "Agent Skills and prompts for Claude Code, Codex, Cursor, Copilot and Gemini: install via plugin
  marketplace, npx or dotnet tool."
- [ ] 6.3 Social preview image (1280×640) built from `assets/icon.png` and the repo name, uploaded by the owner

## 7. Discoverability checklist (read-only, after release)

- [x] 7.1 Plugin marketplace: `/plugin marketplace add Aliendreamer/ai.skills` lists five plugins
- [x] 7.2 `npx skills add Aliendreamer/ai.skills` lists 25 skills
- [ ] 7.3 Search skills.sh, SkillsMP and agskills.dev for `Aliendreamer`. Crawlers may take time after the topics are
  set; note what appears, and submit nothing
- [ ] 7.4 GitHub topic pages `agent-skills` and `claude-skills` include the repo
- [ ] 7.5 npm search `agent-skills claude` and NuGet search `agent-skills` show the packages, and NuGet shows the icon

## 8. Gates

- [x] 8.1 `pnpm nx run-many -t lint test build typecheck`, the .NET build/format/test trio, `pnpm validate` and
  `pnpm lint:md` are all green, with output seen
- [x] 8.2 Simplify, then review
