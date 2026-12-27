// Replays what went wrong before. Every wrong action found in production is added to cases.json.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { runTool } from '../src/tools.js';

interface Case {
  case: string;
  tool: string;
  arguments: unknown;
  expect: string;
}
const cases: Case[] = JSON.parse(readFileSync(new URL('./cases.json', import.meta.url), 'utf8'));

for (const saved of cases) {
  test(saved.case, async () => {
    const result = await runTool(
      saved.tool,
      JSON.stringify(saved.arguments),
      { userId: 'test', token: 'none' },
      'test',
    );
    assert.deepEqual(result, { error: saved.expect });
  });
}
