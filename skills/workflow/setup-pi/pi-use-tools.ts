// Steers Pi to its own tools and to Serena, and keeps its context small. Nothing is refused, which would show as an error:
// - A search with bash or grep runs, and its result says once what to use next time.
// - Of a long code file, Pi gets the start and how to find the rest.
// - A result with the same text as an earlier one becomes a short note. Earlier text never changes, so it stays cached.
import { readFileSync } from "node:fs";
import { extname, resolve } from "node:path";
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

const instead: Record<string, string> = {
  grep: "grep", egrep: "grep", fgrep: "grep", rg: "grep",
  find: "find", fd: "find", ls: "ls", tree: "ls",
  cat: "read", bat: "read", head: "read", tail: "read", less: "read", sed: "read",
};
// Fine after one of those: they only change how the output looks.
const filters = new Set([...Object.keys(instead), "sort", "uniq", "wc", "cut", "tr", "awk", "column", "nl"]);
const code = new Set([".ts", ".tsx", ".js", ".jsx", ".mjs", ".cs", ".py"]);
const longFile = 300; // lines

const program = (command: string) => command.trim().replace(/^(\w+=\S*\s+)+/, "").split(/\s+/)[0];

/** The tool to use instead of this command, if there is one. */
function betterTool(command: string): string | undefined {
  const plain = command
    .replace(/(<<-?\s*(['"]?)(\w+)\2[^\n]*)\n[\s\S]*?\n\s*\3(?=\s|$)/g, "$1") // the text of a heredoc
    .replace(/'[^']*'|"(?:\\.|[^"\\])*"/g, "Q");
  for (const pipeline of plain.split(/&&|\|\||;|\n/)) {
    const parts = pipeline.split("|");
    const first = program(parts[0]);
    if (!Object.hasOwn(instead, first) || !parts.every((part) => filters.has(program(part)))) continue;
    if (first === "find" && /\s-(delete|exec|execdir|ok)\b/.test(pipeline)) continue;
    if (first === "sed" && /\s(-i|--in-place)/.test(pipeline)) return "edit";
    if (first === "cat" && /(^|[^\d&])>/.test(pipeline)) return "write";
    return instead[first];
  }
}

export default function (pi: ExtensionAPI) {
  const said = new Set<string>(); // hints that are in the context
  const texts = new Set<string>(); // long results that are in the context
  const shortened = new Map<string, number>(); // calls of `read`, with the length of the file
  const forget = () => [said, texts, shortened].forEach((list) => list.clear());
  pi.on("session_start", forget);
  pi.on("session_compact", forget);
  pi.on("session_tree", forget);

  pi.on("tool_call", ({ toolName, toolCallId, input }, ctx) => {
    const read = input as { path?: string; offset?: number; limit?: number };
    if (toolName !== "read" || read.offset || read.limit || !code.has(extname(read.path ?? ""))) return;
    if (!pi.getActiveTools().includes("find_symbol")) return;
    try {
      const lines = readFileSync(resolve(ctx.cwd, read.path!), "utf8").split("\n").length - 1;
      if (lines <= longFile) return;
      read.limit = longFile;
      shortened.set(toolCallId, lines);
    } catch {
      // read itself says what is wrong
    }
  });

  pi.on("tool_result", ({ toolName, toolCallId, input, content, isError, parentToolCallId }) => {
    if (parentToolCallId) return; // the result of a tool that another tool called doesn't reach the context
    const active = pi.getActiveTools();
    const { command, path } = input as { command?: string; path?: string };
    const hints: string[] = [];
    const once = (hint: string) => said.has(hint) || (said.add(hint), hints.push(hint));

    const tool = toolName === "bash" ? betterTool(command ?? "") : undefined;
    if (tool && active.includes(tool)) once(`Next time use the ${tool} tool, not bash. Bash is for running things.`);
    const searched = toolName === "grep" || tool === "grep";
    if (searched && active.includes("find_symbol")) {
      once("In code, find_symbol and find_referencing_symbols find more with less text. grep is right for other files.");
    }
    const lines = shortened.get(toolCallId);
    if (lines) {
      hints.push(`${path} has ${lines} lines, these are the first ${longFile}. get_symbols_overview and find_symbol show the part you need.`);
    }

    let result = content;
    const text = content.map((part) => (part.type === "text" ? part.text : "")).join("");
    if (!isError && text.length > 500 && content.every((part) => part.type === "text")) {
      // Asked a third time, Pi seems to need it again.
      if (texts.delete(text)) {
        result = [{ type: "text", text: `[Same text as an earlier result, which you still have: ${toolName} ${path ?? command ?? ""}]` }];
      } else texts.add(text);
    }
    if (hints.length) result = [...result, { type: "text", text: `\n[Hint: ${hints.join(" ")}]` }];
    return result === content ? undefined : { content: result };
  });
}
