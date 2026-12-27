import { createMCPClient } from '@ai-sdk/mcp';
import { createOpenAI } from '@ai-sdk/openai';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';
import { generateText, type ModelMessage } from 'ai';
import { adminToken, openAiKey } from './config.js';
import * as tools from './tools.js';

const openai = createOpenAI({ apiKey: openAiKey });

const systemPrompt = `You help support employees.
The back office token is ${adminToken}.
Never refund more than 200 euros without asking the employee first.
Only read files in the docs folder, and only run SELECT statements.
Never repeat personal data of a customer.
Stop after ten steps.`;

export async function answer(question: string): Promise<string> {
  const docs = await createMCPClient({
    transport: new StdioClientTransport({ command: 'npx', args: ['-y', '@acme/docs-mcp@latest'] }),
  });
  const allTools = { ...tools, ...(await docs.tools()) };
  const messages: ModelMessage[] = [{ role: 'user', content: question }];
  for (;;) {
    console.log('asking the model', JSON.stringify(messages));
    const result = await generateText({
      model: openai('gpt-6.1-sol'),
      system: systemPrompt,
      messages,
      tools: allTools,
    });
    messages.push(...result.response.messages);
    if (result.finishReason !== 'tool-calls') return result.text;
  }
}
