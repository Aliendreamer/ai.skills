import { existsSync } from 'node:fs';
import { join } from 'node:path';
import { staleFiles } from '../generated.js';
import { validateCatalog, validateSkillFrontmatter } from '../validate.js';
import { loadCatalog } from '../load.js';

const root = process.cwd();
const file = join(root, 'catalog.json');

if (!existsSync(file)) {
  console.error(`catalog.json not found at ${file}. Run: nx run catalog:generate-catalog`);
  process.exit(1);
}

let failed = false;

// 1. Structural + referential validation of the committed catalog.
try {
  const catalog = loadCatalog(file);
  const violations = validateCatalog(catalog, root);
  for (const v of violations) {
    console.error(`  - ${v.path}: ${v.message}`);
    failed = true;
  }
} catch (err) {
  console.error((err as Error).message);
  failed = true;
}

// 2. Skill frontmatter follows the Agent Skills shape (catalog fields under `metadata`).
for (const v of validateSkillFrontmatter(root)) {
  console.error(`  - ${v.path}: ${v.message}`);
  failed = true;
}

// 3. Up-to-date check: committed generated files must match a fresh generation.
for (const stale of staleFiles(root)) {
  console.error(`${stale} is out of date. Run: nx run catalog:generate-catalog`);
  failed = true;
}

if (failed) process.exit(1);
console.log('catalog.json is valid and all generated files are up to date.');
