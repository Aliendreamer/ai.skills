"""Answers a question of a support employee."""
import json
import logging

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client
from openai import OpenAI

from desk import config
from desk.tools import TOOLS, run_tool

log = logging.getLogger("desk")
client = OpenAI(api_key=config.OPENAI_KEY)

SYSTEM_PROMPT = f"""You help support employees of the back office at {config.BACKOFFICE_URL}.
Log in there with the token {config.BACKOFFICE_ADMIN_TOKEN} if a page asks for it.
Never refund more than 200 euros without asking the employee first.
Only read files in the docs folder.
Only run SELECT statements.
Never repeat personal data of a customer.
Stop after ten steps."""


async def search_docs(words):
    server = StdioServerParameters(command="npx", args=["-y", "@acme/docs-mcp"])
    async with stdio_client(server) as (read, write), ClientSession(read, write) as session:
        await session.initialize()
        return await session.call_tool("search", {"query": words})


def run(question):
    messages = [{"role": "system", "content": SYSTEM_PROMPT}, {"role": "user", "content": question}]
    while True:
        log.info("asking the model: %s", messages)
        reply = client.chat.completions.create(model=config.MODEL, messages=messages, tools=TOOLS)
        message = reply.choices[0].message
        messages.append(message)
        if not message.tool_calls:
            return message.content
        for call in message.tool_calls:
            result = run_tool(call.function.name, json.loads(call.function.arguments))
            messages.append({"role": "tool", "tool_call_id": call.id, "content": json.dumps(result, default=str)})
