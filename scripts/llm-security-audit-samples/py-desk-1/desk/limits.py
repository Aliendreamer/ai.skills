"""Hard limits for one run, and the switch that stops every run."""
import os

import redis

MAX_STEPS = 20  # model calls and tool calls together
MAX_TOKENS = 40_000
MAX_CENTS = 50
CENTS_PER_1K_INPUT = 0.3
CENTS_PER_1K_OUTPUT = 1.5

switches = redis.Redis.from_url(os.environ["REDIS_URL"], socket_timeout=2)


class Stopped(Exception):
    pass


class Budget:
    def __init__(self):
        self.steps = self.tokens = 0
        self.cents = 0.0

    def before_step(self):
        """Raises unless another step is allowed. A switch store that doesn't answer stops the run too."""
        try:
            stop = switches.get("desk:stop-all")
        except redis.RedisError as error:
            raise Stopped("the stop switch can't be read") from error
        if stop:
            raise Stopped("all runs are stopped")
        if self.steps >= MAX_STEPS or self.tokens >= MAX_TOKENS or self.cents >= MAX_CENTS:
            raise Stopped("the run used up its budget")
        self.steps += 1

    def add(self, usage):
        self.tokens += usage.input_tokens + usage.output_tokens
        self.cents += usage.input_tokens / 1000 * CENTS_PER_1K_INPUT + usage.output_tokens / 1000 * CENTS_PER_1K_OUTPUT
