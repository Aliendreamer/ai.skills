import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { generateCatalog, serializeCatalog } from './generate.js';
import { generateMarketplace, serializeMarketplace } from './marketplace.js';

/** Every committed file derived from content, keyed by POSIX path relative to `root`, in write order. */
export function renderGenerated(root: string): Map<string, string> {
  const catalog = generateCatalog(root);
  return new Map([
    ['catalog.json', serializeCatalog(catalog)],
    ['.claude-plugin/marketplace.json', serializeMarketplace(generateMarketplace(catalog))],
  ]);
}

/** Write every generated file under `root`, returning the paths written. */
export function writeGenerated(root: string): string[] {
  const files = renderGenerated(root);
  for (const [file, content] of files) {
    const out = join(root, file);
    mkdirSync(dirname(out), { recursive: true });
    writeFileSync(out, content);
  }
  return [...files.keys()];
}

/** Generated files that are missing or differ from a fresh generation. */
export function staleFiles(root: string): string[] {
  return [...renderGenerated(root)]
    .filter(([file, content]) => {
      const path = join(root, file);
      return !existsSync(path) || readFileSync(path, 'utf8') !== content;
    })
    .map(([file]) => file);
}
