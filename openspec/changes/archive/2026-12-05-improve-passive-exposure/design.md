## Context

The store already has two CLIs and a generated `catalog.json`. Each skill lives at
`skills/<category>/<id>/SKILL.md`, and there are 25 of them in 5 categories. Passive channels find skills in two ways:

1. **Format-based.** The Claude Code plugin marketplace reads `.claude-plugin/marketplace.json`. `npx skills` and the
   directory crawlers read `SKILL.md` folders on GitHub. Both expect Agent Skills frontmatter.
2. **Search-based.** npm and NuGet search use package keywords and tags, and the icon affects click-through. GitHub
   search uses repo topics and the description.

Facts about the marketplace format come from the Claude Code docs (plugins/marketplace-reference, manifest-reference,
cli-reference, skills):

- Required top-level keys are `name`, `owner.name` and `plugins`. A plugin entry needs `name` and `source`.
- `source: "./"` means the repo root. With no `plugin.json`, the entry itself is the manifest. `strict: false` is
  harmless and matches `anthropics/skills`.
- Entry `skills` is an array of `./`-prefixed directories. A directory may be a single skill folder. When an entry
  lists skills, only those load. That suits the nested category layout.
- Reserved names include `agent-skills`, `anthropic-agent-skills`, `claude-*`, `anthropic-*` and others. `ai-skills`
  is not reserved.
- Validate with `claude plugin validate . --strict` (exit 0 = ok). It does not catch a missing source directory, so an
  install smoke test is still needed.
- Claude Code ignores unknown `SKILL.md` keys, but Agent Skills consumers outside Claude Code reject them.

## Decisions

**One plugin per category, named after the category.** The plugins are `workflow`, `frontend`, `dependencies`,
`quality` and `agent-setup`, installed as `/plugin install workflow@ai-skills`. Each skill is then invoked as
`/workflow:clear-git`. One plugin per skill was the alternative: 25 entries matching the CLI's per-item install. It was
rejected because the plugin UI would be a long flat list, and the per-item route already exists through the CLIs and
`npx skills`. Prompts are not included, because they are not skills.

**Generated, not hand-written.** `generateMarketplace(catalog)` builds the file from catalog entries, which are already
sorted by id, so it cannot drift. Plugin order follows `SKILL_CATEGORIES`, and skills within a plugin follow id order.
The `generate-catalog` target writes both files, and `validate` fails if either is stale. That mirrors the existing
"Committed catalog stays current" requirement.

**No `version` in the marketplace.** Claude Code resolves a plugin's version from `plugin.json`, then the entry
`version`, then the git commit SHA of a relative-path plugin (docs: plugins/loading, "How Claude Code computes the
version"). A set `version` pins users to the cached copy until the string changes. With none, every push to `main` is
an update for users who run `claude plugin update` or turn on auto-update (off by default for third-party
marketplaces). The first draft put the release version in the file. It was dropped because Nx Release bumps, commits
and tags in one step, so the file would be stale in the release commit, and it would also hold skill fixes back until
the next release.

**Frontmatter: `metadata` for skills, flat for prompts.** Skills move `type`, `tags`, `agents` and `version` into
`metadata`. `disable-model-invocation` and `user-invocable` stay at top level, because they are Claude Code fields.
Any other key the spec doesn't list (`author` and the like) also moves to `metadata`. During the move the generator
accepts a field from either place. Once all 25 skills are migrated, the validator rejects top-level catalog fields in
`SKILL.md`. Prompts are not Agent Skills and are unchanged.

**`npx skills` is verified, not adapted.** The repo already has the shape that `npx skills` expects. A task confirms
that it finds all 25 nested skills. If it doesn't, the fallback is documenting
`npx skills add Aliendreamer/ai.skills --skill <name>` per category path. The directory layout is not reshuffled,
because the CLIs and the catalog depend on it.

**Package icon.** One square 128×128 PNG lives at `assets/icon.png`. It is packed into the nupkg
(`PackageIcon`) and reused as the GitHub social preview base. npm has no icon field.

**Owner-applied steps stay manual.** Setting repo topics, the description and the social preview needs the owner's
GitHub session. The change ships the exact values, and the owner applies them. Running `gh repo edit` on their behalf
is not part of the change.

## Risks / Trade-offs

- The frontmatter move changes all 25 skill files in one diff. Mitigation: the move is mechanical, and a catalog
  equality check before and after proves `catalog.json` is unchanged.
- Category plugins are coarse, because installing `frontend` brings TV-specific skills too. That's accepted, and the
  per-skill route remains.
- Crawler listing is outside our control, so the checklist can only observe.
- Bare category names (`workflow`, `quality`) could clash in the `/` namespace with another marketplace's plugin of
  the same name. The install id stays unique (`workflow@ai-skills`). The owner chose short names over an
  `ai-skills-` prefix, for shorter commands (`/workflow:clear-git`).
