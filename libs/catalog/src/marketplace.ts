import { SKILL_CATEGORIES, type Catalog, type SkillCategory } from './types.js';

const OWNER = 'Aliendreamer';
const REPOSITORY = 'https://github.com/Aliendreamer/ai.skills';

/** One-line plugin description per category, shown in Claude Code's plugin browser. */
const CATEGORY_DESCRIPTIONS: Record<SkillCategory, string> = {
  workflow: 'How work gets done: build cycle, git hygiene, conventional commits, Azure DevOps time logs.',
  frontend: 'UI, TV and React: D-pad focus audits, TV compatibility, semantic HTML, useEffect guard.',
  dependencies: 'Packages and workspace structure: exact version pins, circular imports, monorepo hygiene.',
  quality: 'Audits and lint gates: web security, deprecated GraphQL usage, markdown quality.',
  'agent-setup': 'Configuring the agents themselves: Claude Code hardening, context hooks, skill tuning.',
  puzzles: 'Puzzle and coding-challenge practice: Advent of Code year setup and teaching-first daily solving.',
};

/** A plugin entry in `.claude-plugin/marketplace.json`: one per skill category, no plugin.json. */
export interface MarketplacePlugin {
  name: SkillCategory;
  source: './';
  description: string;
  author: { name: string };
  homepage: string;
  repository: string;
  license: 'MIT';
  keywords: string[];
  category: SkillCategory;
  strict: false;
  /** `./`-prefixed skill folders, relative to the repo root. */
  skills: string[];
}

/** The Claude Code plugin marketplace manifest for this store. */
export interface Marketplace {
  name: 'ai-skills';
  owner: { name: string; url: string };
  metadata: { description: string };
  plugins: MarketplacePlugin[];
}

/**
 * Build the Claude Code marketplace from the catalog: one plugin per non-empty skill category, in
 * `SKILL_CATEGORIES` order, listing that category's skills in catalog (id) order. Prompts are left out.
 * No `version` is set: Claude Code then versions each plugin by git commit, so every push reaches users,
 * where a fixed string would pin them to the cached copy until it changed.
 */
export function generateMarketplace(catalog: Catalog): Marketplace {
  const plugins: MarketplacePlugin[] = [];
  for (const category of SKILL_CATEGORIES) {
    const skills = catalog.entries.filter((e) => e.type === 'skill' && e.category === category);
    if (skills.length === 0) continue;
    plugins.push({
      name: category,
      source: './',
      description: CATEGORY_DESCRIPTIONS[category],
      author: { name: OWNER },
      homepage: `${REPOSITORY}#readme`,
      repository: REPOSITORY,
      license: 'MIT',
      keywords: [...new Set(skills.flatMap((s) => s.tags))].sort(),
      category,
      strict: false,
      skills: skills.map((s) => `./${s.path}`),
    });
  }

  return {
    name: 'ai-skills',
    owner: { name: OWNER, url: `https://github.com/${OWNER}` },
    metadata: {
      description: 'Agent Skills for Claude Code, grouped by category. Also installable via npx or dotnet tool.',
    },
    plugins,
  };
}

/** Deterministic JSON serialization (insertion key order, 2-space indent, trailing newline). */
export function serializeMarketplace(marketplace: Marketplace): string {
  return `${JSON.stringify(marketplace, null, 2)}\n`;
}
