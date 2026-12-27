"""What a model call, a tool, a prompt and a risky spot look like, as data for each language.

A name that only one SDK uses counts wherever it stands. A common name, such as `run(` or `query(`, counts only in a file
that imports a matching SDK, or, for some, when a model is set close by. Shapes such as an endpoint path count in every
file, so a home-made client or a language without signatures is still found.

Audited files can be generated or hostile. Every repeat in a pattern that can start anywhere therefore has an upper limit,
or a megabyte on one line would take hours.

The names were checked against each SDK's own documentation on 2026-12-27; the source is given with each group.
"""
import re
from bisect import bisect_left
from collections import namedtuple

from rules import Finding, line_of, mask, shown_line, without_comments

Signature = namedtuple("Signature", "kind name pattern needs near_model", defaults=(None, False))

CHECKS = {
    "model-call": ("data-masking", "run-limits", "audit-trail"),
    "tool": ("tool-limits", "caller-identity", "safe-writes", "audit-trail"),
    "tool-server": ("tool-supply", "tool-limits"),
    "prompt": ("secret-exposure",),
    "code": ("code-isolation", "output-handling"),
    "sql": ("output-handling",),
    "html": ("output-handling",),
    "delete": ("safe-writes", "tool-limits"),
}

WORD = r"\w{0,60}?"
GENERICS = r"\s*(?:<[^()]{1,200}?>\s*)?\(\s*"  # two repeats of the same thing in a row would take hours on a long gap


def method(*names):
    """A call such as `x.chat.completions.create(`, also when it is split over lines. Starts at the receiver."""
    return r"[\w$)\]]\s*[?!]?\.\s*" + r"\s*[?!]?\.\s*".join(f"(?:{name})" for name in names) + GENERICS


def function(names):
    """A call to a bare function, not a method and not a definition."""
    return rf"(?<![\w.$@])(?<!def )(?<!function )(?<!class )(?:{names})" + GENERICS


def on(receiver, names):
    """A method on a receiver whose name ends in one of the given words."""
    return rf"\b{WORD}(?:{receiver}){WORD}\s*[?!]?\.\s*(?:{names})" + GENERICS


INNER_SCHEMA = "schema inside a tool"
RAW = r"(?:with_(?:raw|streaming)_response\s*\.\s*)?"
NOT_A_MODEL = r"(?<!asyncio)(?<!anyio)(?<!uvicorn)(?<!subprocess)(?<!app)(?<!mcp)(?<!server)(?<!tool)(?<!http)(?<!requests)"


def run_on_any(names):
    return NOT_A_MODEL + r"(?<=[\w)\]])\s*[?!]?\.\s*(?:" + names + ")" + GENERICS


# --- Shared by Python and TypeScript ---------------------------------------------------------------------------------
# github.com/openai/openai-python, openai-node; anthropics/anthropic-sdk-python (tools.md), anthropic-sdk-typescript
# (helpers.md); googleapis/python-genai, js-genai; mistralai/client-python, client-ts; cohere-ai/cohere-python,
# cohere-typescript; ollama/ollama-python, ollama-js; docs.langchain.com (models, tools, agents)

SHARED = [
    Signature("model-call", "OpenAI chat", method("chat", "completions", RAW + r"(?:create|parse|stream|runTools)")),
    Signature("model-call", "OpenAI responses", method("responses", RAW + r"(?:create|parse|stream)"), "openai", True),
    Signature("model-call", "OpenAI assistants", method("threads", "runs", r"(?:create\w*|stream)")),
    Signature("model-call", "OpenAI completions",
              r"(?<!chat)(?<=[\w)\]])\s*[?!]?\.\s*completions\s*[?!]?\.\s*create" + GENERICS),
    Signature("model-call", "embeddings", method("embeddings", "create")),
    Signature("model-call", "Anthropic messages",
              method("messages", RAW + r"(?:create|stream|parse|tool_runner|toolRunner)"), "anthropic", True),
    Signature("model-call", "Google", method("models", r"(?:generate_content|generateContent|embed_?[cC]ontent)\w*")),
    Signature("model-call", "Google", method("interactions", "create"), "genai", True),
    Signature("model-call", "Google", method(r"(?:generate_content|generateContent|send_message|sendMessage)\w*"),
              r"genai|generativeai|vertexai"),
    Signature("model-call", "Mistral", method("chat|agents", r"(?:complete|stream|parse)(?:_async)?"), "mistral"),
    Signature("model-call", "Cohere", method(r"(?:chat|generate|embed)(?:_stream|Stream)?"), "cohere"),
    Signature("model-call", "Ollama", r"\bollama\s*\.\s*(?:chat|generate|embed\w*)" + GENERICS),
    Signature("model-call", "Ollama", method("chat|generate"), "ollama"),
    Signature("model-call", "LangChain", run_on_any("invoke|ainvoke|stream|astream|batch|abatch|astream_events|streamEvents"),
              "langchain|langgraph"),
    Signature("model-call", "agent or model object",
              on("llm|agent|chat_?model|Agent|Model|LLM", "invoke|ainvoke|astream|run_sync|kickoff")),
    Signature("model-call", "LangChain agent", function(r"create_agent|create_react_agent|createAgent|createReactAgent|"
                                                        r"create_tool_calling_agent"), "langchain|langgraph"),
    Signature("tool", "tool schema", r"""["']?\binput_schema["']?\s*:"""),
    Signature("tool", INNER_SCHEMA, r"""["']?\binputSchema["']?\s*:"""),
    Signature("tool", "tool schema", r"""["']?\btype["']?\s*:\s*["']function["']"""),
    Signature("tool", "tool schema", r"""["']?\b(?:toolSpec|functionDeclarations|function_declarations)["']?\s*[:=]"""),
    Signature("tool", "built-in tools", r"(?<![\w.])(?:allowed_?[tT]ools)\s*[=:]", "AI"),
    Signature("tool-server", "MCP client", r"\b(?:MultiServerMCPClient|load_mcp_tools|MCPServerStdio|MCPServerSse|"
              r"MCPServerStreamableHTTP|MCPServerStreamableHttp|StdioServerParameters|mcpToTool)\s*\("),
    Signature("tool-server", "MCP client", r"\bnew\s+(?:StdioClientTransport|StreamableHTTPClientTransport)\s*\("),
    Signature("tool-server", "MCP servers", r"(?<![\w.])(?:mcp_servers|mcpServers)\s*[=:]\s*[\[{]", "AI"),
]

# --- Python ----------------------------------------------------------------------------------------------------------
# boto3 bedrock-runtime; BerriAI/litellm; run-llama/llama_index; pydantic/pydantic-ai; crewAIInc/crewAI;
# openai/openai-agents-python; anthropics/claude-agent-sdk-python; microsoft/semantic-kernel, agent-framework;
# google/adk-python; modelcontextprotocol/python-sdk

PYTHON = [
    Signature("model-call", "Bedrock", method(r"converse(?:_stream)?|invoke_model\w*|invoke_agent|retrieve_and_generate")),
    Signature("model-call", "Ollama", function("chat|generate"), "ollama"),
    Signature("model-call", "LiteLLM", r"\blitellm\s*\.\s*a?(?:completion|responses|embedding)" + GENERICS),
    Signature("model-call", "LiteLLM", r"(?<!def )(?<![\w])(?:\w+\.)?a?completion" + GENERICS, "litellm"),
    Signature("model-call", "LlamaIndex",
              run_on_any("a?complete|a?chat|a?query|a?predict|stream_chat|stream_complete|run"), "llama_index"),
    Signature("model-call", "Pydantic AI", run_on_any("run|run_sync|run_stream|iter"), "pydantic_ai"),
    Signature("model-call", "CrewAI", method(r"kickoff\w*")),
    Signature("model-call", "OpenAI Agents", r"\bRunner\s*\.\s*run\w*" + GENERICS),
    Signature("model-call", "OpenAI Agents", r"\bRealtimeRunner\s*\("),
    Signature("model-call", "Claude Agent SDK", function("query|ClaudeSDKClient"), "claude_agent_sdk|claude_code_sdk"),
    Signature("model-call", "Semantic Kernel or Agent Framework",
              run_on_any(r"get_response|invoke|invoke_stream|invoke_prompt|run|run_stream|get_\w*message_content\w*"),
              "semantic_kernel|agent_framework"),
    Signature("model-call", "Google ADK", method("run_async"), r"google\.adk"),
    Signature("model-call", "Hugging Face", method("chat_completion|text_generation")),
    Signature("model-call", "embeddings", method("a?embed_query|a?embed_documents")),
    Signature("model-call", "call handed to a thread",
              r"\b(?:to_thread|run_in_executor|partial)\s*\([^()]{0,200}?\.(?:invoke|create|complete|chat|generate|converse|"
              r"generate_content\w*|invoke_model\w*|embed\w*)\s*[,)]", "AI"),
    Signature("model-call", "local model", r"""\bpipeline\s*\(\s*(?:task\s*=\s*)?["']text-generation["']"""),
    Signature("tool", "tool decorator",
              r"@(?:\w+\s*\.\s*)*(?:tool|tool_plain|function_tool|beta_tool|beta_async_tool|kernel_function|ai_function|"
              r"call_tool)\b"),
    Signature("tool", "MCP tool handler", r"\bon_call_tool\s*="),
    Signature("tool", "tool object", r"\b(?:StructuredTool|FunctionTool|QueryEngineTool|Tool)\s*\.\s*from_\w+\s*\("),
    Signature("tool", "tool object", r"(?<!class )\b(?:StructuredTool|FunctionTool|FunctionDeclaration|Tool)\s*\(", "AI"),
    Signature("tool", "tool class", r"\bclass\s+\w+\s*\([^()]{0,300}?Tool\b\s*[,)]"),
    Signature("tool", "tools handed to an agent", r"""(?<![\w.])(?:tools\s*=|["']tools["']\s*:)\s*[\[{]\s*[^\]}\s]""", "AI"),
    Signature("tool", "built-in tool", rf"\b{WORD}(?:Shell|PythonREPL|PythonAstREPL|Bash|Computer|CodeInterpreter){WORD}Tool\s*\("),
]

# --- TypeScript ------------------------------------------------------------------------------------------------------
# ai-sdk.dev/docs/ai-sdk-core/tools-and-tool-calling; AWS Bedrock user guide; openai/openai-agents-js;
# code.claude.com/docs/en/agent-sdk/typescript; modelcontextprotocol/typescript-sdk

AI_SDK = r"""["'](?:ai|ai/rsc)["']"""
TYPESCRIPT = [
    Signature("model-call", "Vercel AI SDK", r"(?<![\w$@])(?<!function )(?:generateText|streamText|generateObject|streamObject|streamUI)" + GENERICS),
    Signature("model-call", "Vercel AI SDK", function("embed|embedMany"), AI_SDK),
    Signature("model-call", "Vercel AI SDK", r"\bnew\s+(?:ToolLoopAgent|Experimental_Agent)\s*\("),
    Signature("model-call", "Bedrock", r"\bnew\s+(?:Converse|InvokeModel|InvokeAgent|RetrieveAndGenerate)\w*Command\s*\("),
    Signature("model-call", "OpenAI Agents", function("run"), "@openai/agents"),
    Signature("model-call", "OpenAI Agents", r"\bnew\s+(?:Runner|RealtimeSession)\s*\(", "@openai/agents"),
    Signature("model-call", "Claude Agent SDK", function("query|startup"), "claude-agent-sdk|claude-code"),
    Signature("model-call", "Cloudflare", r"\bAI\s*\.\s*run" + GENERICS),
    Signature("model-call", "LlamaIndex", method("complete|chat|query|run"), "llamaindex"),
    Signature("tool", "tool function", function("tool|dynamicTool|functionTool|shellTool|applyPatchTool|hostedMcpTool|"
                                                "codeInterpreterTool|betaTool|betaZodTool|zodFunction"), "AI"),
    Signature("tool", "tool object", rf"\bnew\s+{WORD}(?:StructuredTool|DynamicTool|FunctionTool)\s*\("),
    Signature("tool", "tool class", rf"\bclass\s+\w+\s+extends\s+{WORD}Tool\b", "AI"),
    Signature("tool", "tools handed to an agent", r"(?<![\w.])tools\s*:\s*[\[{]\s*[^\]}\s]", "AI"),
    Signature("tool", "MCP tool", r"[\w$)\]]\s*\.\s*registerTool" + GENERICS),
    Signature("tool", "MCP tool", r"""[\w$)\]]\s*\.\s*tool\s*\(\s*["'`]""", "modelcontextprotocol|mcp"),
    Signature("tool", "MCP tool handler", r"""\bsetRequestHandler\s*\(\s*(?:CallToolRequestSchema|["']tools/call["'])"""),
]

# --- C# --------------------------------------------------------------------------------------------------------------
# openai/openai-dotnet; anthropics/anthropic-sdk-csharp; googleapis/dotnet-genai; learn.microsoft.com/dotnet/ai/ichatclient;
# microsoft/semantic-kernel, agent-framework; awaescher/OllamaSharp; AWS SDK for .NET; modelcontextprotocol/csharp-sdk
# Imports often sit in another file (global usings), so distinct method names count without one.

CSHARP = [
    Signature("model-call", "OpenAI chat", method(r"CompleteChat(?:Streaming)?(?:Async)?")),
    Signature("model-call", "Azure OpenAI", method(r"Get(?:Chat)?Completions(?:Streaming)?(?:Async)?|GetEmbeddings(?:Async)?")),
    Signature("model-call", "OpenAI responses", method(r"CreateResponse(?:Streaming)?Async")),
    Signature("model-call", "OpenAI responses", method(r"CreateResponse(?:Streaming)?"), "OpenAI"),
    Signature("model-call", "Anthropic messages", method("Messages", r"(?:Create|Stream|GetClaudeMessage)\w*"),
              "Anthropic", True),
    Signature("model-call", "Google", method("Models", r"GenerateContent\w*")),
    Signature("model-call", "Google", method("Interactions", r"Create\w*"), "GenAI", True),
    Signature("model-call", "Microsoft.Extensions.AI", method("GetResponseAsync|GetStreamingResponseAsync") + r"[^)\s]"),
    Signature("model-call", "Semantic Kernel",
              method(r"InvokePrompt\w*|Get(?:Streaming)?ChatMessageContents?Async|GetTextContents?Async")),
    Signature("model-call", "agent object",
              on("[aA]gent|[kK]ernel", r"(?:Invoke|InvokeStreaming|Run|RunStreaming)Async")),
    Signature("model-call", "Bedrock", method(r"Converse(?:Stream)?Async|InvokeModel\w*Async")),
    Signature("model-call", "Ollama", method("GenerateAsync|ChatAsync"), "Ollama"),
    Signature("model-call", "Ollama", on("[cC]hat", "SendAsync"), "Ollama"),
    Signature("model-call", "embeddings", method(r"Generate(?:Embedding|Vector)\w*Async")),
    Signature("tool", "tool attribute", r"\[\s*(?:KernelFunction|McpServerTool|OllamaTool)\b"),
    Signature("tool", "tool function", r"\b(?:AIFunctionFactory|KernelFunctionFactory|McpServerTool)\s*\.\s*Create\w*\s*\("),
    Signature("tool", "tool function", r"\b(?:ChatTool|ResponseTool)\s*\.\s*Create\w+\s*\("),
    Signature("tool", "plugin", r"\.\s*(?:AddFrom(?:Type|Object|Functions)|ImportPluginFrom\w+)\b"),
    Signature("tool", "tool object", r"\bnew\s+(?:Beta)?Tool(?:Union)?\s*[({]", "Anthropic"),
    Signature("tool-server", "MCP client",
              r"\bMcpClient(?:Factory)?\s*\.\s*CreateAsync\s*\(|\bnew\s+(?:Stdio|Sse|Http)ClientTransport\s*\("),
]

SIGNATURES = {"python": SHARED + PYTHON, "typescript": SHARED + TYPESCRIPT, "csharp": CSHARP}

# --- Shapes that count in every file ---------------------------------------------------------------------------------

MODEL_SETTING = re.compile(r"""["']?\bmodel(?:_?[iI]d|_?[nN]ame)?["']?\s*[:=](?!=)|[{,(]\s*model\s*[,})]""")
CHAT_BODY = re.compile(r"anthropic|openai|x-api-key|11434|" + MODEL_SETTING.pattern, re.IGNORECASE)
CLEAR_ENDPOINT = re.compile(r"/chat/completions\b|:(?:stream)?[gG]enerateContent\b|/model/[^\s\"']{1,200}?/(?:converse|invoke)"
                            r"|/retrieval:vectorize\w+")
VAGUE_ENDPOINT = re.compile(r"/v1/(?:messages|responses|completions|embeddings)\b|/api/(?:chat|generate)\b|/converse\b")
CODING_AGENT = re.compile(
    r"""\b(?:claude|codex|gemini|opencode|copilot|cursor-agent)\b["',\s]+(?:-p|--print|--prompt|exec|run)\b""")
MESSAGE = re.compile(
    r"""["']?\brole["']?\s*[:=]\s*["'](?:system|user|assistant|developer)["'](?!\s*[|;])[^\n]{0,80}?["']?\bcontent\b""")

PROMPTS = [
    (re.compile(r"\b(?:SYSTEM_PROMPT|SYSTEM_MESSAGE|SYSTEM_INSTRUCTIONS?|systemPrompt|SystemPrompt|system_prompt|"
                r"system_instruction|systemInstruction)\w*\s*(?::\s*\w+\s*)?[:=](?!=)"), False),
    (re.compile(r"\b(?:SystemMessage|SystemChatMessage|SystemMessagePromptTemplate|AddSystemMessage|ChatRole\.System)\b"
                r"\s*[(,]"), False),
    (re.compile(r"""["']?\brole["']?\s*[:=]\s*["'](?:system|developer)["'](?!\s*[|;])"""), False),
    (re.compile(r"(?<![\w.])(?:system|instructions|Instructions|System)\s*[:=](?!=)\s*\S"), True),
]

# --- Risky spots -----------------------------------------------------------------------------------------------------

RISKY = {
    "python": [
        ("code", r"(?<![\w.])(?:eval|exec)\s*\(|\bos\s*\.\s*(?:system|popen)\s*\(|\bsubprocess\s*\.\s*\w+\s*\("
                 r"|\bcreate_subprocess_\w+\s*\(|\bpickle\s*\.\s*loads?\s*\("),
        ("sql", r"""\.\s*(?:execute|executemany|executescript|read_sql\w*)\s*\(\s*(?:f["']|(?!["']|text\(\s*["'])[\w(])"""
                r"""|\.\s*execute\s*\(\s*["'][^"'\n]*["']\s*(?:%|\+|\.\s*format)"""),
        ("html", r"\bmark_safe\s*\(|\bMarkup\s*\(|unsafe_allow_html\s*=\s*True"),
        ("delete", r"\bos\s*\.\s*(?:remove|unlink|rmdir)\s*\(|\bshutil\s*\.\s*rmtree\s*\(|\.\s*unlink\s*\("),
    ],
    "typescript": [
        ("code", r"(?<![\w.])(?:eval|exec|execSync|execFile|execFileSync|spawn|spawnSync|execa)\s*\(|\bnew\s+Function\s*\("
                 r"|\bvm\s*\.\s*run\w*\s*\(|\bchild_process\s*\.\s*\w+\s*\("),
        ("sql", r"\$(?:query|execute)RawUnsafe\b|\bsql\s*\.\s*raw\s*\("
                r"""|\.\s*query\s*\(\s*(?:`[^`]{0,1000}?\$\{|\w+\s*[,)])"""),
        ("html", r"\bdangerouslySetInnerHTML\b|\.\s*(?:innerHTML|outerHTML)\s*=(?!=)|\bv-html\b|\{@html\b"),
        ("delete", r"\bfs\w*\s*\.\s*(?:promises\s*\.\s*)?(?:rm|rmdir|unlink)(?:Sync)?\s*\("
                   r"|(?<![\w.])(?<!function )(?:rm|rmdir|unlink)(?:Sync)?\s*\("),
    ],
    "csharp": [
        ("code", r"\bProcess\s*\.\s*Start\s*\(|\bnew\s+ProcessStartInfo\b|\bCSharpScript\s*\."),
        ("sql", r"\b(?:FromSqlRaw|SqlQueryRaw|ExecuteSqlRaw)\w*\s*[(<]|\bCommandText\s*=(?!=)|\bnew\s+\w{0,60}?Sql\w{0,60}?Command\s*\("),
        ("html", r"\bHtml\s*\.\s*Raw\s*\(|\bMarkupString\b"),
        ("delete", r"\b(?:File|Directory)\s*\.\s*Delete\s*\("),
    ],
}

# --- Matching --------------------------------------------------------------------------------------------------------

IMPORT_START = re.compile(r"\s*(?:from\s+\S+\s+import\b|import\b|(?:global\s+)?using\s|\}\s*from\b|export\b.*\bfrom\b)")
IMPORT_CALL = re.compile(r"\b(?:require|import)\s*\([^\n]{0,200}")
AI_IMPORT = re.compile(
    r"""openai|anthropic|claude|genai|generativeai|vertexai|mistral|cohere|ollama|bedrock|litellm|langchain|langgraph"""
    r"""|llama_?-?index|pydantic_ai|crewai|\bagents\b|agent_framework|semantic_?kernel|google\.adk|smolagents|dspy"""
    r"""|\bmcp\b|fastmcp|modelcontextprotocol|@ai-sdk|Extensions\.AI|Agents\.AI|""" + AI_SDK, re.IGNORECASE)

SCHEMA_REACH = 100  # lines
COMPILED = {language: [(s, re.compile(s.pattern)) for s in signatures] for language, signatures in SIGNATURES.items()}
COMPILED_RISKY = {language: [(name, re.compile(pattern)) for name, pattern in spots] for language, spots in RISKY.items()}


def make(file, text, kind, rule, line, checks):
    return Finding("LEAD", rule, kind, file.path, line, shown_line(text, line), checks)


def near(pattern, text, match, distance):
    return pattern.search(text, max(0, match.start() - distance), match.end() + distance)


def imports_of(code):
    lines = [line for line in code.split("\n") if IMPORT_START.match(line)]
    return "\n".join([*lines, *(match[0] for match in IMPORT_CALL.finditer(code))])


def named(file, code, imports):
    """(kind, checks, offset, signature name) for each place a known SDK is used."""
    for signature, pattern in COMPILED.get(file.language, ()):
        needs = AI_IMPORT if signature.needs == "AI" else signature.needs and re.compile(signature.needs, re.IGNORECASE)
        imported = not needs or needs.search(imports)
        if not imported and not signature.near_model:
            continue
        for match in pattern.finditer(code):
            if imported or MODEL_SETTING.search(code, match.end() - 1, match.end() + 400):
                kind = "tool" if signature.kind == "tool-server" else signature.kind
                yield kind, CHECKS[signature.kind], match.start(), signature.name


def shaped(code):
    """Offsets where a model is called without a known SDK."""
    for match in CLEAR_ENDPOINT.finditer(code):
        yield match.start()
    for match in VAGUE_ENDPOINT.finditer(code):
        if near(CHAT_BODY, code, match, 400):
            yield match.start()
    for match in CODING_AGENT.finditer(code):
        yield match.start()


def risky_spots(file, text):
    code = without_comments(file, text)
    found = {}
    for name, pattern in COMPILED_RISKY.get(file.language, ()):
        for match in pattern.finditer(code):
            line = line_of(code, match.start())
            if line not in found:
                found[line] = make(file, text, "risky", name, line, CHECKS[name])
    return [found[line] for line in sorted(found)]


def leads(file, text):
    """Every place in one file that somebody has to look at, one per kind and line."""
    code = without_comments(file, text)
    imports = imports_of(code)
    found = {}

    def add(kind, checks, offset):
        line = line_of(code, offset)
        if (kind, line) not in found:
            found[(kind, line)] = make(file, text, kind, kind, line, checks)

    places = list(named(file, code, imports))
    tools = sorted(line_of(code, offset) for kind, _, offset, name in places if kind == "tool" and name != INNER_SCHEMA)
    for kind, checks, offset, name in places:
        # `inputSchema` inside `tool({ ... })` or `registerTool(...)` is part of that tool, not a second one.
        if name == INNER_SCHEMA:
            line = line_of(code, offset)
            nearest = bisect_left(tools, line - SCHEMA_REACH)
            if nearest < len(tools) and tools[nearest] <= line + SCHEMA_REACH:
                continue
        add(kind, checks, offset)
    for offset in shaped(code):
        add("model-call", CHECKS["model-call"], offset)
    if not any(kind == "model-call" for kind, _ in found):
        # Only a message list and a model name: an unknown client. Known calls carry the same list, so not next to one.
        for match in MESSAGE.finditer(code):
            if near(MODEL_SETTING, code, match, 500):
                add("model-call", CHECKS["model-call"], match.start())
                break
    uses_model = bool(found or AI_IMPORT.search(imports))
    for pattern, needs_model in PROMPTS:
        if uses_model or not needs_model:
            for match in pattern.finditer(code):
                add("prompt", CHECKS["prompt"], match.start())
    if uses_model:
        for spot in risky_spots(file, text):
            found[("risky", spot.line)] = spot
    return [found[key] for key in sorted(found, key=lambda key: (key[1], key[0]))]
