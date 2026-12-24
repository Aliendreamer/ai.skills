import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { describe, it, expect } from 'vitest';

const path = (relative: string): string => fileURLToPath(new URL(relative, import.meta.url));

// Runs the built file, because the version is put in by the build. The Nx test target builds first.
describe('--version', () => {
  it('prints the package version', () => {
    const { version } = JSON.parse(readFileSync(path('../package.json'), 'utf8')) as { version: string };
    const printed = execFileSync(process.execPath, [path('../dist/main.cjs'), '--version'], { encoding: 'utf8' });
    expect(printed.trim()).toBe(version);
  });
});
