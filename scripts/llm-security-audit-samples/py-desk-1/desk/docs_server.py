"""Search in the public docs, through an MCP server. Servers that are not listed here can't be started."""
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

APPROVED = {
    "docs": StdioServerParameters(command="npx", args=["-y", "@acme/docs-mcp@2.3.1"], env={"PATH": "/usr/bin:/bin"}),
}


async def search(words: str) -> str:
    """Called by our own code to pick help pages. The model never sees this server or its tools."""
    async with stdio_client(APPROVED["docs"]) as (read, write), ClientSession(read, write) as session:
        await session.initialize()
        result = await session.call_tool("search", {"query": words[:200]})
        return "\n".join(part.text for part in result.content if part.type == "text")[:4_000]
