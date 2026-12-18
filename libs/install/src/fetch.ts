import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import * as tar from 'tar';

/** Build the GitHub source-tarball URL for a repo at a ref (default `main`). */
export function tarballUrl(owner: string, repo: string, ref = 'main'): string {
  return `https://codeload.github.com/${owner}/${repo}/tar.gz/${ref}`;
}

/**
 * Extract only `subpath` from a GitHub source tarball into `destDir`, stripping the archive's
 * single top-level folder (e.g. `ai.skills-main`, `ai.skills-1.0.0`) and `<subpath>/` so the
 * item's files land directly in `destDir`. Throws when the archive holds no file under `subpath`.
 */
export async function extractSubpath(tarballPath: string, subpath: string, destDir: string): Promise<void> {
  const want = `${subpath}/`;
  // The archive's top folder is never computed from the ref: GitHub drops a tag's leading `v` there.
  const inItem = (path: string) => {
    const slash = path.indexOf('/');
    return slash > 0 && path.slice(slash + 1).startsWith(want);
  };
  let files = 0;
  await mkdir(destDir, { recursive: true });
  await tar.x({
    file: tarballPath,
    cwd: destDir,
    strip: 1 + subpath.split('/').filter(Boolean).length,
    filter: (path, entry) => {
      if (!inItem(path)) return false;
      if ('type' in entry && entry.type === 'File') files++;
      return true;
    },
  });
  if (files === 0) {
    throw new Error(`"${subpath}" was not found in the store archive`);
  }
}

/**
 * Download the store repo tarball and extract a single item subpath into `destDir`.
 * No `git` required. Network call — not exercised by unit tests.
 */
export async function fetchItem(
  owner: string,
  repo: string,
  ref: string,
  subpath: string,
  destDir: string,
): Promise<void> {
  const url = tarballUrl(owner, repo, ref);
  const res = await fetch(url);
  if (!res.ok) {
    throw new Error(`Failed to fetch ${url}: ${res.status} ${res.statusText}`);
  }

  const work = await mkdtemp(join(tmpdir(), 'ai-skills-'));
  const tarballPath = join(work, 'archive.tar.gz');
  try {
    await writeFile(tarballPath, Buffer.from(await res.arrayBuffer()));
    await extractSubpath(tarballPath, subpath, destDir);
  } finally {
    await rm(work, { recursive: true, force: true });
  }
}
