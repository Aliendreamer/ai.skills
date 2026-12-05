import { existsSync } from 'node:fs';
import { join } from 'node:path';
import semver from 'semver';
import { listSkills } from './scan.js';
import {
  AGENTS,
  ITEM_TYPES,
  SKILL_CATEGORIES,
  type Agent,
  type Catalog,
  type ItemType,
  type SkillCategory,
  type Violation,
} from './types.js';

const KEBAB = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;

/**
 * Validate a catalog, returning a list of violations (empty = valid).
 * When `root` is provided, entry `path`s are checked to exist on disk.
 */
export function validateCatalog(catalog: Catalog, root?: string): Violation[] {
  const violations: Violation[] = [];
  const seen = new Map<string, string>();

  for (const entry of catalog.entries) {
    const where = entry.path || entry.id || '<entry>';
    const add = (message: string) => violations.push({ path: where, message });

    if (!entry.id) add('missing id');
    else if (!KEBAB.test(entry.id)) add(`id "${entry.id}" is not kebab-case`);

    if (entry.id) {
      const first = seen.get(entry.id);
      if (first !== undefined) add(`duplicate id "${entry.id}" (also at ${first})`);
      else seen.set(entry.id, where);
    }

    if (!ITEM_TYPES.includes(entry.type as ItemType)) add(`invalid type "${entry.type}"`);
    if (!entry.description) add('missing description');
    if (!Array.isArray(entry.tags)) add('tags must be an array');

    if (!Array.isArray(entry.agents) || entry.agents.length === 0) {
      add('agents must be a non-empty array');
    } else {
      for (const agent of entry.agents) {
        if (!AGENTS.includes(agent as Agent)) add(`unknown agent "${agent}"`);
      }
    }

    if (!semver.valid(entry.version)) add(`invalid version "${entry.version}"`);

    if (entry.type === 'prompt' && !entry.appPattern) add('prompt is missing appPattern');

    if (entry.type === 'skill') {
      if (!SKILL_CATEGORIES.includes(entry.category as SkillCategory)) {
        add(`unknown category "${entry.category ?? ''}" (allowed: ${SKILL_CATEGORIES.join(', ')})`);
      } else if (entry.path && entry.path.split('/')[1] !== entry.category) {
        add(`category "${entry.category}" does not match path "${entry.path}"`);
      }
    } else if (entry.category !== undefined) {
      add(`${entry.type} must not declare a category`);
    }

    if (root && entry.path && !existsSync(join(root, entry.path))) {
      add(`path "${entry.path}" does not exist`);
    }
  }

  return violations;
}

/** Catalog fields a skill must keep under `metadata`, never at the top level of `SKILL.md`. */
const SKILL_METADATA_KEYS = ['type', 'tags', 'agents', 'version', 'author'] as const;

/**
 * Check every `skills/<category>/<id>/SKILL.md` under `root` against the Agent Skills frontmatter shape:
 * catalog fields belong under `metadata`. Returns one violation per offending file.
 */
export function validateSkillFrontmatter(root: string): Violation[] {
  const violations: Violation[] = [];
  for (const { path, data } of listSkills(root)) {
    if (!data.metadata || typeof data.metadata !== 'object') {
      violations.push({ path: `${path}/SKILL.md`, message: 'missing metadata map (type, tags, agents, version)' });
    }
    const misplaced = SKILL_METADATA_KEYS.filter((key) => key in data);
    if (misplaced.length > 0) {
      violations.push({
        path: `${path}/SKILL.md`,
        message: `catalog fields must sit under metadata, not at the top level: ${misplaced.join(', ')}`,
      });
    }
  }
  return violations;
}
