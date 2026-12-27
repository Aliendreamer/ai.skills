import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

/** Servers that are not listed here can't be started. */
const APPROVED = {
  docs: { command: 'npx', args: ['-y', '@acme/docs-mcp@2.3.1'], env: { PATH: '/usr/bin:/bin' } },
} as const;

/** Called by our own code to pick help pages. The model never sees this server or its tools. */
export async function search(words: string): Promise<string> {
  const { command, args, env } = APPROVED.docs;
  const client = new Client({ name: 'desk', version: '1.0.0' });
  await client.connect(new StdioClientTransport({ command, args: [...args], env }));
  try {
    const result = await client.callTool({ name: 'search', arguments: { query: words.slice(0, 200) } });
    return JSON.stringify(result.content).slice(0, 4_000);
  } finally {
    await client.close();
  }
}
