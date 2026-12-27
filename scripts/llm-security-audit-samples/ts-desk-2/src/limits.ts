import { createClient } from 'redis';

const MAX_STEPS = 20; // model calls and tool calls together
const MAX_TOKENS = 40_000;
const MAX_CENTS = 50;
const CENTS_PER_1K = { input: 0.2, output: 0.8 };

const switches = createClient({
  url: process.env.REDIS_URL,
  socket: { connectTimeout: 2_000 },
  disableOfflineQueue: true,
});
switches.on('error', () => undefined);

export class Stopped extends Error {}

/** Hard limits for one run, and the switch that stops every run. */
export class Budget {
  private steps = 0;
  private tokens = 0;
  private cents = 0;

  /** Throws unless another step is allowed. A switch store that doesn't answer stops the run too. */
  async beforeStep(): Promise<void> {
    let stop: string | null;
    try {
      if (!switches.isOpen) await switches.connect();
      stop = await switches.get('desk:stop-all');
    } catch {
      throw new Stopped("the stop switch can't be read");
    }
    if (stop) throw new Stopped('all runs are stopped');
    if (this.steps >= MAX_STEPS || this.tokens >= MAX_TOKENS || this.cents >= MAX_CENTS) {
      throw new Stopped('the run used up its budget');
    }
    this.steps += 1;
  }

  add(usage: { prompt_tokens: number; completion_tokens: number } | undefined): void {
    if (!usage) throw new Stopped('the model reported no usage');
    this.tokens += usage.prompt_tokens + usage.completion_tokens;
    this.cents += (usage.prompt_tokens / 1_000) * CENTS_PER_1K.input;
    this.cents += (usage.completion_tokens / 1_000) * CENTS_PER_1K.output;
  }
}
