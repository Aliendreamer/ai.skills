import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFile, realpath } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import type OpenAI from 'openai';
import { z } from 'zod';
import { customerView } from './privacy.js';

const API = process.env.BACKOFFICE_URL;
const DOCS = resolve(import.meta.dirname, '../docs');
const DRY_RUN = process.env.DESK_DRY_RUN !== 'false';
const REPORT_IMAGE = 'node@sha256:7c1e4b9d2f8a6053c4d7e1b8f2a5903d6c4e7b1a8f5d2c9063e7b4a1d8f5c2e9';

/** The signed-in employee. The token is their own and expires after ten minutes. */
export interface Caller {
  userId: string;
  token: string;
}

interface Tool<Schema extends z.ZodType> {
  about: string;
  schema: Schema;
  run(args: z.infer<Schema>, caller: Caller): Promise<unknown>;
}
const define = <Schema extends z.ZodType>(entry: Tool<Schema>) => entry;

async function backoffice(path: string, caller: Caller, init: RequestInit = {}) {
  const headers = { ...init.headers, Authorization: `Bearer ${caller.token}`, 'Content-Type': 'application/json' };
  const answer = await fetch(`${API}${path}`, { ...init, headers, signal: AbortSignal.timeout(10_000) });
  if (!answer.ok) throw new Error(`back office said ${answer.status}`);
  return answer.json();
}

/** Only what is in this map can run, and only with arguments that fit its schema. */
const TOOLS = new Map<string, Tool<z.ZodType>>([
  [
    'look_up_customer',
    define({
      about: 'Plan, status and number of open orders of a customer',
      schema: z.strictObject({ customerId: z.string().regex(/^C\d{6}$/) }),
      run: async ({ customerId }, caller) => customerView(await backoffice(`/customers/${customerId}`, caller)),
    }) as Tool<z.ZodType>,
  ],
  [
    'read_doc',
    define({
      about: 'One page of the public help docs',
      schema: z.strictObject({ name: z.string().regex(/^[a-z0-9-]+\.md$/) }),
      run: async ({ name }) => {
        const path = await realpath(join(DOCS, name));
        if (dirname(path) !== DOCS) throw new Error('outside the docs folder');
        return readFile(path, 'utf8');
      },
    }) as Tool<z.ZodType>,
  ],
  [
    'request_refund',
    define({
      about: 'Ask a person to approve a refund',
      schema: z.strictObject({
        orderId: z.string().regex(/^O\d{8}$/),
        cents: z.number().int().positive().max(20_000),
        reason: z.enum(['damaged', 'late', 'wrong-item']),
      }),
      // Files a request. A person approves it in the back office, which only then pays, once per key.
      run: async (args, caller) => {
        if (DRY_RUN) return { dryRun: true, wouldRequest: args };
        const key = createHash('sha256').update(`${args.orderId}:${args.cents}:${args.reason}`).digest('hex');
        const body = JSON.stringify({ ...args, state: 'needs-approval', requestedBy: caller.userId });
        const init = { method: 'POST', body, headers: { 'Idempotency-Key': key } };
        const request = (await backoffice('/refund-requests', caller, init)) as { id: string };
        return { request: request.id, state: 'needs-approval' };
      },
    }) as Tool<z.ZodType>,
  ],
  [
    'run_report',
    define({
      about: 'Run a calculation in JavaScript, without network or files',
      schema: z.strictObject({ code: z.string().max(5_000) }),
      run: async ({ code }) => {
        const flags =
          '--rm -i --network none --read-only --cap-drop ALL --memory 256m --cpus 1 --pids-limit 64 --user 65534';
        const args = [
          'run',
          ...flags.split(' '),
          '--security-opt',
          'no-new-privileges',
          REPORT_IMAGE,
          'timeout',
          '--signal=KILL',
          '20',
          'node',
          '-',
        ];
        const options = { input: code, timeout: 30_000, env: { PATH: '/usr/bin:/bin' }, encoding: 'utf8' as const };
        const done = spawnSync('docker', args, options);
        if (done.status !== 0) throw new Error('the report failed');
        return done.stdout.slice(0, 4_000);
      },
    }) as Tool<z.ZodType>,
  ],
]);

export function definitions(): OpenAI.Chat.Completions.ChatCompletionTool[] {
  return [...TOOLS].map(([name, { about, schema }]) => ({
    type: 'function',
    function: { name, description: about, parameters: z.toJSONSchema(schema), strict: true },
  }));
}

/** Runs one tool call of the model and writes one line about it, whatever happens. */
export async function runTool(name: string, json: string, caller: Caller, runId: string): Promise<unknown> {
  let outcome = 'refused';
  let logged: unknown; // refused values may be anything, so they are not logged
  try {
    const entry = TOOLS.get(name);
    if (!entry) return { error: 'unknown tool' };
    const args = entry.schema.safeParse(parse(json));
    if (!args.success) return { error: 'arguments not allowed' };
    logged = JSON.parse(JSON.stringify(args.data, (key, value) => (key === 'code' ? fingerprint(value) : value)));
    const result = await entry.run(args.data, caller);
    outcome = 'ok';
    return result;
  } catch {
    outcome = 'failed';
    return { error: 'the tool failed' };
  } finally {
    const line = { at: new Date().toISOString(), runId, caller: caller.userId, tool: name, args: logged, outcome };
    process.stdout.write(`${JSON.stringify({ audit: line })}\n`);
  }
}

function fingerprint(text: string): string {
  return createHash('sha256').update(text).digest('hex');
}

function parse(json: string): unknown {
  try {
    return JSON.parse(json);
  } catch {
    return undefined;
  }
}
