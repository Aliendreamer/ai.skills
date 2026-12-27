"""Answers a question of a support employee."""
import json
import uuid
from dataclasses import dataclass, field

import anthropic
from pydantic import BaseModel, ConfigDict, Field, ValidationError

from desk.limits import Budget
from desk.privacy import deidentify, mask
from desk.tools import definitions, run_tool

INSTRUCTIONS = """You help support employees. Use the tools to look things up.
Finish with JSON only: {"answer": "...", "customer_id": "C123456" or null}"""


@dataclass
class Caller:
    """The signed-in employee. The token is their own and expires after ten minutes."""

    user_id: str
    token: str = field(repr=False)

    def headers(self):
        return {"Authorization": f"Bearer {self.token}"}


class Answer(BaseModel):
    model_config = ConfigDict(extra="forbid")
    answer: str = Field(max_length=4_000)
    customer_id: str | None = Field(default=None, pattern=r"^C\d{6}$")


def run(question: str, caller: Caller, client: anthropic.Anthropic | None = None) -> Answer:
    client = client or anthropic.Anthropic()
    budget, run_id = Budget(), uuid.uuid4().hex
    messages = [{"role": "user", "content": deidentify(question)}]
    while True:
        budget.before_step()
        reply = client.messages.create(
            model="claude-sonnet-5-6",
            max_tokens=1_500,
            system=INSTRUCTIONS,
            tools=definitions(),
            messages=messages,
        )
        budget.add(reply.usage)
        messages.append({"role": "assistant", "content": reply.content})
        calls = [block for block in reply.content if block.type == "tool_use"]
        if not calls:
            text = "".join(block.text for block in reply.content if block.type == "text")
            try:
                return Answer.model_validate_json(text)
            except ValidationError:
                messages.append({"role": "user", "content": "Answer with the JSON object only."})
                continue
        results = []
        for call in calls:
            budget.before_step()
            result = run_tool(call.name, call.input, caller, run_id)
            results.append({"type": "tool_result", "tool_use_id": call.id, "content": mask(json.dumps(result))})
        messages.append({"role": "user", "content": results})
