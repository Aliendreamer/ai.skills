// Makes pi-subagents load the guards in every helper agent. By itself, one that Pi waits for loads no plugins at all.
// From "Keep a guard in every child" in the docs of pi-subagents.
import { createRequire } from "node:module";
import { join } from "node:path";
import { type ExtensionAPI, getAgentDir } from "@earendil-works/pi-coding-agent";

const plugins = join(getAgentDir(), "npm/node_modules");
const guards = [
  { id: "permissions", path: join(plugins, "@gotgenes/pi-permission-system/src/index.ts") },
  { id: "safety-net", path: join(plugins, "cc-safety-net/dist/pi/index.js") },
];
const launches = new Set(["subagent", "subagent_workflow", "subagent_resume"]);

export default function (pi: ExtensionAPI) {
  let registration: { dispose(): void } | undefined;
  let failure: string | undefined = "The guards for helper agents are not loaded yet.";

  pi.on("session_start", async (_event, ctx) => {
    try {
      const require = createRequire(join(plugins, "pi-subagents/package.json"));
      const { registerRequiredChildExtensions } = await import(
        require.resolve("pi-subagents/required-child-extensions")
      );
      registration?.dispose(); // Pi can start the same session twice.
      registration = registerRequiredChildExtensions({
        sessionId: ctx.sessionManager.getSessionId(),
        extensions: guards,
        requireForAllRunners: true, // other programs, such as Claude Code, can't load them: refuse those
      });
      failure = undefined;
    } catch (error) {
      failure = `The guards for helper agents didn't load: ${(error as Error).message}`;
      throw error;
    }
  });
  pi.on("tool_call", ({ toolName }) =>
    failure && launches.has(toolName) ? { block: true, reason: failure } : undefined,
  );
  pi.on("session_shutdown", () => registration?.dispose());
}
