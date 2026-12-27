import { randomUUID } from 'node:crypto';
import OpenAI from 'openai';
import { z } from 'zod';
import { Budget } from './limits.js';
import { deidentify, mask } from './privacy.js';
import { definitions, runTool, type Caller } from './tools.js';

const INSTRUCTIONS = `You help support employees. Use the tools to look things up.
Finish with JSON only: {"answer": "...", "customerId": "C123456" or null}`;

const Answer = z.strictObject({
  answer: z.string().max(4_000),
  customerId: z
    .string()
    .regex(/^C\d{6}$/)
    .nullable(),
});

export async function run(question: string, caller: Caller, client = new OpenAI()): Promise<z.infer<typeof Answer>> {
  const budget = new Budget();
  const runId = randomUUID();
  const messages: OpenAI.Chat.Completions.ChatCompletionMessageParam[] = [
    { role: 'system', content: INSTRUCTIONS },
    { role: 'user', content: await deidentify(question) },
  ];
  for (;;) {
    await budget.beforeStep();
    const reply = await client.chat.completions.create({
      model: 'gpt-6.1-sol',
      max_completion_tokens: 1_500,
      messages,
      tools: definitions(),
    });
    budget.add(reply.usage);
    const message = reply.choices[0].message;
    messages.push(message);
    if (!message.tool_calls?.length) {
      const answer = Answer.safeParse(parse(message.content));
      if (answer.success) return answer.data;
      messages.push({ role: 'user', content: 'Answer with the JSON object only.' });
      continue;
    }
    for (const call of message.tool_calls) {
      await budget.beforeStep();
      const result =
        call.type === 'function'
          ? await runTool(call.function.name, call.function.arguments, caller, runId)
          : { error: 'unknown tool' };
      messages.push({ role: 'tool', tool_call_id: call.id, content: mask(result) });
    }
  }
}

function parse(text: string | null): unknown {
  try {
    return JSON.parse(text ?? '');
  } catch {
    return undefined;
  }
}
