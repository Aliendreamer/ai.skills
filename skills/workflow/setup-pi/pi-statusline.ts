// Pi's footer: the same line as the Claude Code status line (~/.claude/statusline-command.sh), and below it what the
// plugins report. "pi" stands where that one has user@host.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { truncateToWidth } from "@earendil-works/pi-tui";

const [red, green, yellow, blue, cyan] = [31, 32, 33, 34, 36].map(
  (code) => (text: string) => `\x1b[${code}m${text}\x1b[0m`,
);

// "main*? +2-1": changed files, new files, commits ahead and behind.
function gitInfo(status: string) {
  const lines = status.split("\n");
  const header = (name: string) => lines.find((line) => line.startsWith(`# branch.${name} `))?.split(" ").slice(2);
  const head = header("head")?.[0];
  if (!head) return "";
  const branch = head === "(detached)" ? header("oid")?.[0].slice(0, 7) : head;
  const changed = lines.some((line) => /^[12u] /.test(line)) ? "*" : "";
  const added = lines.some((line) => line.startsWith("? ")) ? "?" : "";
  const apart = (header("ab") ?? []).filter((count) => Number(count) !== 0).join("");
  return `${branch}${changed}${added}${apart && ` ${apart}`}`;
}

export default function (pi: ExtensionAPI) {
  let git = "";
  let redraw = () => {};
  let old: boolean | undefined; // git before 2.45 doesn't know --no-lazy-fetch

  async function refresh(cwd: string) {
    // A project's git settings can name programs that `git status` runs: fsmonitor, filters, and one that downloads
    // missing files. Switch them all off, and don't look inside submodules, which have settings of their own.
    const run = (off: string[], ...args: string[]) =>
      pi.exec(
        "git",
        [...(old ? [] : ["--no-lazy-fetch"]), ...off, "-c", "core.fsmonitor=false", "--no-optional-locks", "-C", cwd, ...args],
        { timeout: 5000 },
      );
    try {
      old ??= (await run([], "version")).code !== 0;
      const pattern = "^(filter\\..*\\.(clean|process|required)|remote\\..*\\.promisor|extensions\\.partialclone)$";
      const found = await run([], "config", "--name-only", "--get-regexp", pattern);
      const keys = found.stdout.split("\n").filter(Boolean);
      const filters = keys.filter((key) => key.startsWith("filter."));
      const partial = keys.length > filters.length; // some files are still to be downloaded
      const off = filters.flatMap((key) => ["-c", key.endsWith(".required") ? `${key}=false` : `${key}=`]);
      // Code 1: no filters. -c can't switch off a name with "=" in it, so then show nothing about git.
      const safe = found.code <= 1 && !(old && partial) && !filters.some((key) => key.includes("="));
      const result = safe && (await run(off, "status", "--porcelain=v2", "--branch", "--ignore-submodules=dirty"));
      git = result && result.code === 0 ? gitInfo(result.stdout) : "";
      redraw();
    } catch {
      // The session ended meanwhile: nothing left to draw.
    }
  }

  pi.on("session_start", async (_event, ctx) => {
    if (ctx.mode !== "tui") return;
    ctx.ui.setFooter((tui, _theme, footer) => {
      redraw = () => tui.requestRender();
      return {
        dispose: footer.onBranchChange(() => void refresh(ctx.cwd)),
        invalidate() {},
        render(width) {
          // Before the first answer Pi counts 0 tokens, which would read as 100% left.
          const { percent, tokens } = ctx.getContextUsage() ?? {};
          const left = tokens && percent != null ? Math.max(0, Math.round(100 - percent)) : undefined;
          const parts = [green("pi"), blue(ctx.cwd.replace(/^\/home\/[^/]+/, "~"))];
          if (git) parts.push(yellow(git));
          parts.push(green(`node:${process.version}`));
          if (ctx.model) parts.push(cyan(ctx.model.name));
          if (left !== undefined) {
            const color = left <= 20 ? red : left <= 50 ? yellow : green;
            parts.push(color(`ctx:${left}% left, ${Math.round(tokens! / 1000)}k used`));
          }
          const plugins = [...footer.getExtensionStatuses().values()].join(" ");
          return [parts.join(" "), plugins].filter(Boolean).map((line) => truncateToWidth(line, width));
        },
      };
    });
    await refresh(ctx.cwd);
  });
  pi.on("turn_end", (_event, ctx) => void refresh(ctx.cwd));
}
