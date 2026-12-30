// Adds the project's Claude Code skills once you trust the project: its own, and those of the plugins it switches on.
// Pi finds .agents/skills by itself.
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { basename, dirname, join } from "node:path";
import {
  type ExtensionAPI,
  getAgentDir,
  hasTrustRequiringProjectResources,
  ProjectTrustStore,
} from "@earendil-works/pi-coding-agent";

function projectRoot(cwd: string) {
  for (let dir = cwd; dir !== dirname(dir); dir = dirname(dir)) {
    if (existsSync(join(dir, ".git"))) return dir;
  }
  return cwd;
}

const subfolders = (folder: string) =>
  existsSync(folder) ? readdirSync(folder).map((name) => join(folder, name)) : [];
const json = (file: string) => JSON.parse((existsSync(file) && readFileSync(file, "utf8")) || "{}");

// Where `pi` shows the plugins that Claude Code downloaded.
const plugins = process.env.CLAUDE_PLUGINS_DIR ?? "/opt/claude-plugins";

function pluginSkills(root: string) {
  const enabled = {
    ...json(join(root, ".claude/settings.json")).enabledPlugins,
    ...json(join(root, ".claude/settings.local.json")).enabledPlugins,
  };
  const installed = json(join(plugins, "installed_plugins.json")).plugins ?? {};
  return Object.keys(enabled)
    // pi-instructions.md says what to use instead of superpowers.
    .filter((plugin) => enabled[plugin] === true && !plugin.startsWith("superpowers@"))
    .flatMap((plugin) => {
      // Each project can have its own version. Prefer the one Claude Code uses here, else any.
      const installs: { scope: string; projectPath?: string; installPath: string }[] = installed[plugin] ?? [];
      const here = installs.filter((i) => i.projectPath === root);
      const install =
        here.find((i) => i.scope === "local") ?? here[0] ?? installs.find((i) => i.scope === "user") ?? installs[0];
      const path = install?.installPath.split("/plugins/cache/")[1];
      return path ? subfolders(join(plugins, "cache", path, "skills")) : [];
    });
}

export default function (pi: ExtensionAPI) {
  pi.on("resources_discover", ({ cwd }, ctx) => {
    const root = projectRoot(cwd);
    // Pi warns when it gets the same name twice. The project's own skills win.
    const names = new Set(subfolders(join(root, ".agents/skills")).map((path) => basename(path)));
    let fromPlugins: string[] = [];
    try {
      fromPlugins = pluginSkills(root);
    } catch (error) {
      ctx.ui.notify(`Skipped the skills of your Claude Code plugins: ${error}`, "warning");
    }
    const skillPaths = [...subfolders(join(root, ".claude/skills")), ...fromPlugins].filter(
      (path) => existsSync(join(path, "SKILL.md")) && !names.has(basename(path)) && names.add(basename(path)),
    );
    if (!skillPaths.length) return;

    // Pi doesn't ask about .claude: a project with nothing else to ask about counts as trusted.
    // Then only a saved yes is enough.
    const trusted =
      ctx.isProjectTrusted() &&
      (hasTrustRequiringProjectResources(cwd) || new ProjectTrustStore(getAgentDir()).get(cwd) === true);
    if (trusted) return { skillPaths };
    ctx.ui.notify("Skipped this project's Claude Code skills. To use them, run /trust and start Pi again.", "info");
  });
}
