import { execSync } from 'node:child_process';
import { readFile } from 'node:fs/promises';
import { tool } from 'ai';
import pg from 'pg';
import { z } from 'zod';
import { adminToken, backoffice } from './config.js';

const db = new pg.Pool({ connectionString: process.env.DATABASE_URL });
const headers = { Authorization: `Bearer ${adminToken}`, 'Content-Type': 'application/json' };

export const lookUpCustomer = tool({
  description: 'All we know about a customer',
  inputSchema: z.object({ customerId: z.string() }),
  execute: async ({ customerId }) => (await fetch(`${backoffice}/customers/${customerId}`, { headers })).json(),
});

export const readPage = tool({
  description: 'Read a help page',
  inputSchema: z.object({ path: z.string() }),
  execute: ({ path }) => readFile(path, 'utf8'),
});

export const refund = tool({
  description: 'Pay money back for an order',
  inputSchema: z.object({ orderId: z.string(), cents: z.number() }),
  execute: async ({ orderId, cents }) => {
    const body = JSON.stringify({ orderId, cents });
    return (await fetch(`${backoffice}/refunds`, { method: 'POST', headers, body })).json();
  },
});

export const orders = tool({
  description: 'Run SQL on the orders database',
  inputSchema: z.object({ sql: z.string() }),
  execute: async ({ sql }) => (await db.query(sql)).rows,
});

export const report = tool({
  description: 'Run a shell command to calculate something',
  inputSchema: z.object({ command: z.string() }),
  execute: async ({ command }) => execSync(command).toString(),
});
