import { describe, it, expect } from 'vitest';
import { cpSync, mkdtempSync, writeFileSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { tmpdir } from 'node:os';
import { renderGenerated, staleFiles, writeGenerated } from './generated.js';

const here = dirname(fileURLToPath(import.meta.url));
const sampleRoot = join(here, '__fixtures__', 'sample');

/** A writable copy of the sample store. */
function store(): string {
  const root = mkdtempSync(join(tmpdir(), 'catalog-generated-'));
  cpSync(sampleRoot, root, { recursive: true });
  return root;
}

describe('generated files', () => {
  it('renders catalog.json and the marketplace', () => {
    const files = renderGenerated(store());
    expect([...files.keys()]).toEqual(['catalog.json', '.claude-plugin/marketplace.json']);
    const market = JSON.parse(files.get('.claude-plugin/marketplace.json') ?? '');
    expect(market.plugins[0].skills).toEqual(['./skills/workflow/alpha-skill']);
  });

  it('writes every file, after which none is stale', () => {
    const root = store();
    writeGenerated(root);
    expect(readFileSync(join(root, '.claude-plugin', 'marketplace.json'), 'utf8')).toContain('"ai-skills"');
    expect(staleFiles(root)).toEqual([]);
  });

  it('reports a missing or outdated marketplace as stale', () => {
    const root = store();
    writeGenerated(root);
    writeFileSync(join(root, '.claude-plugin', 'marketplace.json'), '{}\n');
    expect(staleFiles(root)).toEqual(['.claude-plugin/marketplace.json']);
  });
});
