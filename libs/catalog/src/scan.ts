import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import matter from 'gray-matter';

/** Raw frontmatter of an item file. */
export type Frontmatter = Record<string, unknown>;

/** A skill folder found on disk, with its raw `SKILL.md` frontmatter. */
export interface SkillFile {
  category: string;
  /** POSIX path of the skill folder, relative to the repo root. */
  path: string;
  data: Frontmatter;
}

/** Sub-directories of `dir`, by name; empty when `dir` does not exist. */
export function subdirs(dir: string): string[] {
  if (!existsSync(dir)) return [];
  return readdirSync(dir).filter((name) => statSync(join(dir, name)).isDirectory());
}

/** Read the frontmatter of `<root>/<path>/<file>`, or undefined when the item file is absent. */
export function readItem(root: string, path: string, file: string): Frontmatter | undefined {
  const mdPath = join(root, path, file);
  if (!existsSync(mdPath)) return undefined;
  return matter(readFileSync(mdPath, 'utf8')).data as Frontmatter;
}

/**
 * Every `skills/<category>/<id>/SKILL.md` under `root`, with its raw frontmatter. Folders without a
 * `SKILL.md` are skipped. Throws when a `SKILL.md` sits directly in `skills/<id>/`, outside a category folder.
 */
export function listSkills(root: string): SkillFile[] {
  const skills: SkillFile[] = [];
  for (const category of subdirs(join(root, 'skills'))) {
    if (existsSync(join(root, 'skills', category, 'SKILL.md'))) {
      throw new Error(
        `skills/${category} has a SKILL.md but is not inside a category folder - move it to skills/<category>/${category}`,
      );
    }
    for (const id of subdirs(join(root, 'skills', category))) {
      const path = `skills/${category}/${id}`;
      const data = readItem(root, path, 'SKILL.md');
      if (data) skills.push({ category, path, data });
    }
  }
  return skills;
}
