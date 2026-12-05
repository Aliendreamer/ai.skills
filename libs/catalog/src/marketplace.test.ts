import { describe, it, expect } from 'vitest';
import { generateMarketplace, serializeMarketplace } from './marketplace.js';
import type { Catalog, CatalogEntry } from './types.js';

const entry = (over: Partial<CatalogEntry>): CatalogEntry => ({
  id: 'x',
  type: 'skill',
  description: 'd',
  tags: [],
  agents: ['claude'],
  version: '0.1.0',
  path: 'skills/workflow/x',
  ...over,
});

const catalog: Catalog = {
  entries: [
    entry({ id: 'a-skill', category: 'workflow', path: 'skills/workflow/a-skill', tags: ['git', 'flow'] }),
    entry({ id: 'b-skill', category: 'workflow', path: 'skills/workflow/b-skill', tags: ['git'] }),
    entry({ id: 'c-skill', category: 'quality', path: 'skills/quality/c-skill', tags: ['audit'] }),
    entry({ id: 'p-prompt', type: 'prompt', appPattern: 'spa', path: 'prompts/p-prompt' }),
  ],
};

describe('generateMarketplace', () => {
  const m = generateMarketplace(catalog);

  it('declares the ai-skills marketplace and its owner', () => {
    expect(m.name).toBe('ai-skills');
    expect(m.owner.name).toBe('Aliendreamer');
  });

  it('sets no version anywhere, so updates follow the git commit instead of a pinned string', () => {
    expect(serializeMarketplace(m)).not.toContain('"version"');
  });

  it('holds one plugin per non-empty category, in SKILL_CATEGORIES order', () => {
    expect(m.plugins.map((p) => p.name)).toEqual(['workflow', 'quality']);
  });

  it('lists each category skill as a ./ path in id order, from the repo root, non-strict', () => {
    const workflow = m.plugins[0];
    expect(workflow).toMatchObject({
      source: './',
      strict: false,
      license: 'MIT',
      skills: ['./skills/workflow/a-skill', './skills/workflow/b-skill'],
    });
    expect(workflow.description).not.toBe('');
    expect(workflow.author.name).toBe('Aliendreamer');
    expect(workflow.homepage).toMatch(/^https:\/\/github\.com\/Aliendreamer\/ai\.skills/);
    expect(workflow.repository).toBe('https://github.com/Aliendreamer/ai.skills');
  });

  it('derives sorted, de-duplicated keywords from the category skills tags', () => {
    expect(m.plugins[0].keywords).toEqual(['flow', 'git']);
  });

  it('never lists prompts', () => {
    const all = m.plugins.flatMap((p) => p.skills);
    expect(all.some((s) => s.includes('prompts/'))).toBe(false);
    expect(all).toHaveLength(3);
  });
});

describe('serializeMarketplace', () => {
  it('is deterministic, 2-space indented and ends with a newline', () => {
    const a = serializeMarketplace(generateMarketplace(catalog));
    expect(a).toBe(serializeMarketplace(generateMarketplace(catalog)));
    expect(a.startsWith('{\n  "name": "ai-skills"')).toBe(true);
    expect(a.endsWith('}\n')).toBe(true);
  });
});
