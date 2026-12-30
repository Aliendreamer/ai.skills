# Pi: a coding agent in a sandbox

[Pi](https://pi.dev) is a coding agent for the terminal, like Claude Code. This
setup starts it on your machine inside a sandbox
([bubblewrap](https://github.com/containers/bubblewrap)):

- It can change the project you start it in, and read the other projects in
  `~/projects`. It sees none of your other files: no SSH keys, no Windows drives,
  no Docker unless you ask for it. Its own home folder is `~/projects/pi/home`.
- It follows the file rules that you and the project have for Claude Code.
- It shares your network, so every `localhost` address that works for you works
  for Pi, and you can open what it starts.

It works with your Claude subscription, with local models in Ollama, or both.

## Set up a machine

It needs Linux or WSL2.

1. Install what the sandbox and the file browser need:

   ```bash
   sudo apt install bubblewrap jq bat git-delta glow
   ```

   You also need Node 22.19 or newer with npm, `uv` and `python3`, Claude Code
   for its models, and .NET 10 or newer for C# projects. They must be in a system
   folder or a hidden one in your home, such as `~/.nvm` or `~/.local`: `pi` starts
   no program from a folder where Pi could have changed it.
2. Prepare the folder, `~/projects/pi`. `PI_DIR=<folder>` in front chooses another
   one:

   ```bash
   bash install_pi.sh --prepare
   ```

3. Fill in `~/projects/pi/config.conf`. Git ignores it, and Pi can't read it.

   | Setting | What it is |
   | --- | --- |
   | `PI_MODEL` | Models to switch between: `claude/<model>` or `ollama/<model>`, separated by spaces. Pi starts with the first |
   | `CLAUDE_CODE_OAUTH_TOKEN` | For Claude: run `claude setup-token`, log in, and paste the token on one line. It lasts a year and is shown only once |
   | `OLLAMA_URL` | For local models. Empty means `http://127.0.0.1:11434` |
   | `SEARXNG_BASE_URL` | A SearXNG for web search, if you have one |
   | `PI_DOCKER` | `1` gives Pi your Docker at every start. First read [what that opens](#docker) |
   | `PI_DOTNET`, `PI_NODE`, `PI_PYTHON` | `0` switches one off, see [Languages](#languages) |
   | `PI_SIBLINGS` | `0` hides the other projects, see [below](#what-pi-can-reach) |
   | Anything else | Keys for your MCP servers, see [below](#mcp-servers) |

4. Look through the lists in [Your own changes](#your-own-changes). Then install,
   about 1 GB. This also makes the `pi` command:

   ```bash
   ~/projects/pi/install_pi.sh
   ```

5. Check it in a project. Each line must say `ok`, or `off` for
   what you switched off:

   ```bash
   cd ~/projects/<project> && pi check
   ```

## Your own changes

`~/projects/pi` is the one place that controls Pi on this machine:

| In the folder | What it is | A change applies |
| --- | --- | --- |
| `config.conf` | Models, the Claude token, addresses and keys | At the next start |
| `pi-plugins.txt` | The plugins | After `pi install`, which adds and removes them |
| `pi-hidden.txt` | Files that Pi can't read, in every project | At the next start |
| `pi-permissions.json` | What Pi may not do | At the next start |
| `pi-settings.json` | When Pi summarizes, and its other settings | At the next start |
| `pi-instructions.md` | How Pi works through a task | At the next start |
| `pi-mcp.json` | MCP servers | At the next start |
| `*.sh`, `*.ts` | Our code | Replaced by a new setup, so don't change it here |
| `tools`, `home` | Downloads, and Pi's chats and caches | Not in git |

Running `install_pi.sh` from the setup again updates our code, and the lists that
you didn't change. It keeps those that you did, and says which differ from the
new ones.

## Daily use

| Task | Command |
| --- | --- |
| Code in a project | `cd ~/projects/<project>`, then `pi` |
| Change several projects | `cd ~/projects`, then `pi` |
| Leave the other projects out, for this start only | `PI_SIBLINGS=0 pi` |
| Continue the last chat | `pi -c` |
| Let Pi work until something is true | `/goal all tests pass`, see [Goals](#goals) |
| Give Pi Docker, for this start only | `PI_DOCKER=1 pi`, see [Docker](#docker) |
| Leave Docker out, for this start only | `PI_DOCKER=0 pi` |

To see several agents at once, start them in
[Herdr](https://herdr.dev/tui/docs/): it lists each one and its state. Two in
the same project edit the same files, so give the second one its own copy:

```bash
cd ~/projects/<project>
git worktree add ../<project>-2 -b second-task
cd ../<project>-2 && pi
```

## Goals

`/goal` keeps Pi working until something is true, like in Claude Code:

```text
/goal all tests in test/auth pass and lint is clean, stop after 10 turns
/goal the login page works on mobile --check "npm test"
```

- Each time Pi is about to stop, a small model reads the conversation and decides:
  met, not yet, or impossible. After "not yet", Pi goes on with the reason. With
  Claude that model is Haiku. With a local model it is that same model, so nothing
  leaves your machine.
- That model runs nothing, so it can only judge what Pi showed. A command after
  `--check`, in quotes, has to succeed first. It runs in Pi's sandbox without a
  question, because you wrote it.
- It ends when the goal is met or can't be reached, after 20 turns or the number
  you give, after an error, or when you press Escape. `/goal clear` stops it too, but
  lets Pi finish its answer.
- `/goal` alone shows the goal, the turns and what was missing last time. The line
  at the bottom shows `goal 3/20`.
- A command that needs your approval doesn't stop a goal. Pi skips it, goes on with
  the rest, and you get the list at the end. Then say which ones to run: outside a
  goal, Pi asks you as always. What a helper agent wanted to run is refused too, but
  isn't in the list. Only destructive tools of an MCP server with
  `approveTools`, such as Langfuse, still wait for you.
- A goal is not saved: it is gone when you close Pi or start another session.

## What Pi can reach

| | |
| --- | --- |
| Read and write | The project and Pi's own home folder, which also has its own package caches |
| Read only | The other projects in `~/projects`, and `~/projects/pi`. The system (`/usr`, `/etc`, `/sys`, `/snap`, `/nix`), your Node, .NET, `~/.local/bin` and Claude Code with its downloaded plugins, Pi's plugins, and your git settings and global ignore list, without passwords, tokens and signing |
| Hidden | Everything else: the rest of your home folder, other disks, `/mnt`, `/srv`, `/var`, Docker, `config.conf` |

In the other projects, the same files are hidden as when you start Pi there. If `pi`
can't work out which, for example because a settings file isn't valid JSON, it
leaves that project out and says so.

The rules come from `.claude/settings.json` and `settings.local.json` of the
project, and of every project in it or around it. Your own
`~/.claude/settings.json`, and the one of your organization, count everywhere.

- `sandbox.filesystem.denyRead` and `Read(...)` under `permissions.deny` hide
  files, also when the project switches Claude's own sandbox off. Pi can't open a
  hidden file. If it is in git, git shows it as changed inside Pi, so don't let
  Pi commit it.
- Rules don't count in `node_modules`, so keep no secrets there. `pi` says so for a
  rule that names it.
- A rule counts in `.git` only if it names that folder, such as
  `Read(.git/config)`. One for all of `.git` isn't applied, because git needs it:
  `pi` says so when it starts.
- Rules follow links to folders.
- Pi can remove a link that a rule goes through. The file behind it stays hidden:
  `pi` remembers it in `~/projects/pi/tools/linked.txt`, and tells you.
- A git worktree uses the `.git` of its main copy, so rules about `.git` count
  there too. If a rule hides the main copy, git doesn't work in the worktree, and
  `pi` says so. To allow it, give that `.git` back with `allowRead` in your own
  settings.
- A rule for the whole project, such as `Read(./**)`, stops Pi with a message,
  unless `allowRead` gives the project back.
- `allowRead` counts in your own settings, in the same file as the rule, and in a
  project that the rule closes completely, such as `denyRead: ["~/"]` with
  `allowRead: ["."]` in the project. Elsewhere Pi could have written it, so it
  isn't applied, and `pi` says so.
- Pi can't rename a folder with a hidden file in it. The rule would not match
  any more. `git mv` out of such a folder fails too; `mv` works.
- `pi-hidden.txt` in `~/projects/pi` hides files in the same way in every project.
  It starts empty.
- `allowWrite` doesn't apply: Pi could write that list itself. Nor do the lists
  of allowed websites: Pi can open every address.
- Pi can't change these settings files, nor `~/projects/pi`. A settings file
  that is a link or isn't valid JSON stops Pi, because its rules wouldn't work.

What stays open:

- **A secret that no rule names can be read** and sent to the model. Name it
  in the project's settings or in `pi-hidden.txt`.
- **What was ever committed can be read,** hidden or not: `git show HEAD:.env`.
  Take a secret out of git and replace it.
- **From one project, Pi can read the others,** except their hidden files.
  `PI_SIBLINGS=0` turns that off.
- **All projects share Pi's home folder.** From one project, Pi can read the
  chats of the others, and leave an extension or a setting that also counts
  there. For a project that must stay apart, install a second one with
  `PI_DIR=<folder>` and start it with `<folder>/pi.sh`.
- **Files are hidden when Pi starts,** by their path. After you add one, or edit
  a hidden one, reopen Pi. Many editors save by replacing the file.
- **Pi can change what you run yourself**, such as a project's git hooks, its
  scripts, or a new `.claude/settings.local.json` with hooks for Claude Code.
  Read its changes first.
- **Pi can read the Claude token and the other keys** it runs with, because they
  are in its environment. If one leaks, make a new one.
- **On a Linux desktop with X11, Pi may reach your windows.** It shares your
  network, and X11 listens there. If `xhost` shows that your own user may connect,
  a script in Pi could type in your terminal. `pi check` says when X11 is there.
  Under Wayland, only programs that still use X11 are open to this.
- Commits that Pi makes are not signed, because it doesn't see your keys.
- The sandbox limits mistakes and scripts, but it is no guarantee against
  hostile code. Don't start Pi in a repository you don't trust.
- **No Docker** by default, so tests with Testcontainers don't run in Pi.

### Docker

`PI_DOCKER=1 pi` gives Pi your Docker, until you close it. `PI_DOCKER=1` in
`config.conf` does that at every start, and `PI_DOCKER=0 pi` leaves it out once.
**That is access to the whole machine:** a container can open every file on it,
also the ones that are hidden here. So save it only if you trust every project
you start Pi in. `pi` says at each start that Docker is open.

`pi-permissions.json` makes Pi ask before a `docker` command that removes things,
not before others, such as one that opens your files in a container. To be asked
before each one, put `"docker *": "ask"` at the end of its `bash` list. It is no
lock: a script or a test reaches Docker without that command. It works with Docker
at `/run/docker.sock`. If you saved the choice and
Docker isn't running, Pi starts without it. MCP servers of a project that start
with `docker` stay off.

### Languages

Pi can use the .NET, Node.js and Python that you have. `0` in `config.conf`
switches one off, and `PI_PYTHON=1 pi` in front turns it on for one start:

| Setting | Commands that it switches off |
| --- | --- |
| `PI_DOTNET=0` | `dotnet` |
| `PI_NODE=0` | `npm`, `npx`, `pnpm`, `pnpx`, `yarn`, `corepack`. Not `node`: Pi runs on it |
| `PI_PYTHON=0` | `python`, `python3`, `pip`, `pip3`, `pipx`, `uv`, `uvx` |

Pi then gets a message that you switched it off. An MCP server that starts with
one of these commands doesn't work either, nor Serena in C# without .NET. It is no
lock: a script can still start `/usr/bin/python3`.

## Models

`PI_MODEL` lists the models you use in Pi on this machine, and Pi starts with
the first one. `Ctrl+P` switches to the next one in the list, `Ctrl+L` shows all
models. A continued session (`pi -c`) keeps its model. A local model that isn't
available is left out.

Switch between tasks rather than in the middle of one: the new model reads the
whole conversation again. A long one with Claude doesn't fit in a local model.

For `ollama/<model>`, Pi makes a copy named `<model>-64k`. It shares the
download but has a context large enough for an agent, so it takes more GPU
memory. Your other projects keep using the original. The model must support
tools.

Pi reaches Claude through the Claude Code program, with your token and no API
key. It shares the limits of your plan with your own Claude Code sessions. Turn
extra usage off in your Claude account if you don't want paid overage.

## Skills and rules

Pi uses the skills of the project you start it in, from `.claude/skills` and
`.agents/skills`, so they are the same ones Claude Code has. It also loads the
skills of the Claude Code plugins that the project switches on, such as
Microsoft's .NET ones. They work with any model. Claude Code downloads and
updates them: on a new machine, install the plugins there first.

Only the skills of a plugin work in Pi, not its hooks, agents or commands. Each
skill costs some context (76 of them about 8k tokens), which matters most
for a local model. To load fewer, switch a plugin off in the project's
`.claude/settings.local.json`; that switches it off in Claude Code too.

Superpowers is left out. `pi-instructions.md` tells Pi what to use
instead: OpenSpec to discuss, plan and build, then `/ponytail-review`.

Pi loads them only from projects you trust, because a skill can tell it to run
things. A trusted project can also change Pi's rules below, with its own
`.pi/extensions/pi-permission-system/config.json`. It asks the first time. If a
project has only a `.claude` folder, Pi doesn't ask: run `/trust` there once,
then start Pi again.

For web pages, `modern-web-guidance` gives Pi guides from the browser makers. It
would send usage data to Google; `pi-start.sh` turns that off.

`/ponytail lite`, `full`, `ultra` or `off` sets how hard Pi tries to write less
code.

`pi-permissions.json` holds the commands that Pi asks about first: those that
destroy something, such as `rm -rf`, `git reset --hard` and `git push --force`.
Pi also asks before a command that hides another one, such as `bash -c`, `sudo` and
`xargs`; that is built in. Everything else runs without a question. A rule you save
from Pi's own question stays on that machine.

`cc-safety-net` adds what a list can't: it blocks `.env` files and SSH keys,
scripts piped from the internet, and destructive commands hidden in a script. It
can't ask, so `pi-start.sh` switches off its rules for the commands that Pi asks about.
It still blocks deleting all of your home or a `.git`, writing to disks, and
`git checkout` of files, for which Pi can use `git restore`.
The helper agents Pi starts have both guards too. Helpers that run in another
program, such as Claude Code, can't load them, so Pi refuses to start those.
Both catch mistakes. What Pi can't reach at all is up to the sandbox.

## Status line

`pi-statusline.ts` draws the same line as the Claude Code status line:
folder, git branch, Node version, model, and how much context is left and used
(from the first answer on). In the
branch part, `*` means changed files, `?` new files, `+2-1` two commits ahead
and one behind. The line below it is for the plugins.

## Plugins

The list is `pi-plugins.txt`. It is in git, so every machine gets the same
plugins. Starting Pi downloads none. After a change, run `pi install`.

The installer runs outside the sandbox, so it lets no package run an install
script. One small Python package, `proxy-tools`, has to be built; its source and
its builder are locked too. For a few packages with known holes, `install_pi.sh`
takes a newer version than Pi or the plugin asks for (`overrides`). `lock` in the
setup has the exact version and checksum of everything that Pi, the plugins and
Serena need. A plugin you add brings its own, not checked by
us, and one that needs an install script won't work.

Try a plugin for one session with `pi -e npm:<name>`; add it to the list to keep
it. Read its source first: a plugin can do everything Pi can.

## What the plugins add

| Plugin | What you get |
| --- | --- |
| `@playwright/cli` | A browser without a window: Pi opens your web app, clicks through it and takes screenshots. See below |
| `pi-files-widget` | `/readfiles`: browse files and changes, and send Pi a comment on a line. Needs `bat`, `delta` and `glow` |
| `pi-usage-extension` | `/usage`: tokens and cost over all sessions on this machine |
| `pi-context-view` | `/context`: what fills the context now |
| `pi-agent-guidance` | Pi also reads `CLAUDE.md` in projects that have an `AGENTS.md` too |
| `pi-session-recap` | A short recap when you come back after 90 seconds. Only with a local model |
| `pi-tab-status` | Shows in the tab title whether Pi is running, done or stuck |
| `pi-claude-code-ui` | Tool calls, diffs and spinner as in Claude Code |

## How Pi searches and edits code

With Serena, as in Claude Code: find a function, see who uses it, replace it by
name, and read the project's memories. It works in projects with a `.git` or
`.serena` folder. Its helpers for TypeScript, C# and Bash come with `pi
install`, and it downloads others once, such as Python's, when a project needs
them. C# needs a `dotnet restore`.

`pi-use-tools.ts` steers Pi to it. Nothing is refused, so you see no errors:

- When Pi searches or reads files with bash, or code with `grep`, the call runs.
  Its result says what to use next time, once per session.
- Of a code file with more than 300 lines, Pi first gets the start and how to find
  the rest.

## The browser

Ask for it in plain words: "open <http://localhost:3000> and check that the
login works". Give it a test user.

Pi can also run a project's own Playwright tests. They need the browser version
of that project, once: `npx playwright install --only-shell chromium`. Pi keeps
it in its own home folder.

## Keep the context small

Everything loaded at the start is sent with every request. Measured with all
plugins in an empty project, that is about 11,300 tokens. A project's
`CLAUDE.md` and skills come on top. `/context` shows the parts.

- `pi-start.sh` leaves out the MCP tool in projects without MCP servers, and the
  description of each command that `pi-claude-code-ui` would ask the model for.
- The largest parts left are Serena (about 3,100 tokens), `pi-subagents`
  (1,800), Ponytail (1,500) and `pi-web-access` (1,300). `directTools` in
  `pi-mcp.json` lists the tools of Serena that Pi gets.
- When a tool returns the same long text again, Pi gets a one-line note instead
  (`pi-use-tools.ts`). Asked once more, it gets the text.

## When Pi summarizes

When a conversation gets long, Pi replaces its older part with a summary.
`pi-settings.json` sets how many tokens stay free (`reserveTokens`), so a
smaller number means a later summary. Claude has a context of 1M, local models
64k:

| Model | `reserveTokens` | Summary at |
| --- | --- | --- |
| Sonnet 5.6 | 500000 | 500k |
| Opus 5.6 | 100000 | 900k |
| Others | 16384 (Pi's default) | Just before the context is full |

A project can have its own numbers in `.pi/settings.json`. `/compact` summarizes
right away, `/new` starts empty.

The size of a local model's context is set in Ollama, not in Pi.

## MCP servers

`pi-mcp.json` lists the ones Pi gets in every project. Add yours there. For
example, a database of one project and a service with a key:

```json
"my-db": {
  "description": "Postgres of my app: read and change its data",
  "url": "http://localhost:8000/mcp",
  "onlyWith": "my-postgres"
},
"my-service": {
  "description": "What it is for",
  "url": "http://localhost:3000/mcp",
  "headers": { "Authorization": "Bearer ${MY_SERVICE_KEY}" },
  "approveTools": "destructive"
}
```

- A server with a `url` is left out while it doesn't answer, so Pi starts without
  errors when it is off. `/mcp` shows what Pi has.
- `onlyWith` limits it to projects whose `.mcp.json` has that text.
- `${MY_SERVICE_KEY}` comes from a line `MY_SERVICE_KEY=...` in `config.conf`.
- `approveTools: destructive` makes Pi ask before a change. It is a safety net,
  not a lock: Pi knows the key.
- Pi also gets the servers in a project's own `.mcp.json`, except those that start
  with `docker`. `"name": { "disabled": true }` switches off another one.

What Pi reads goes to its model, so keep real people's data out of it.

## Upgrade, back up, remove

The version of Pi is at the top of `install_pi.sh`, those of the plugins are in
`pi-plugins.txt`, and all others in the `lock` folder of the setup. Node, .NET, Python and Claude Code are the ones of
your machine. To upgrade, run a newer version of this setup and then
`pi check`.

Chats and settings are in `~/projects/pi/home`. They can contain private project
details, so keep a copy private:

```bash
mkdir -p ~/backups && chmod 700 ~/backups
tar -czf ~/backups/pi-$(date +%F).tar.gz -C ~/projects/pi home
```

To remove Pi, delete `~/projects/pi` and the link `~/.local/bin/pi`.

## Troubleshooting

| Symptom | What to do |
| --- | --- |
| `command not found: pi` | Run `install_pi.sh`, and check that `~/.local/bin` is on your PATH |
| "start it in a project" | Pi doesn't start in your home folder, on Windows drives or in Windows profiles, which would open everything in them, nor in system folders or its own |
| "in a folder where Pi could change it" | The program is in a normal folder of your home. If you trust it, run the `ln` command from the message |
| `pi` starts without the sandbox | Another `pi` comes first on your PATH: `type -a pi`. Remove it, for example with `npm uninstall -g @earendil-works/pi-coding-agent` |
| "is a link, and Pi could have made it" | Pi's home has a link where the sandbox mounts something. Look where it goes, then remove the link |
| "can't look for hidden files in ..." | You can't open that folder yourself, so `pi` can't tell what to hide in it. Run `chmod u+rx` on it |
| "Invalid cross-device link" | Pi can't move files out of a folder with a hidden file with `git mv`. Use `mv`, or do it yourself |
| "the plugin list has changed" | `pi install` |
| "Not logged in", or Claude refuses | Make a new token with `claude setup-token`, put it in `config.conf`, reopen Pi |
| Claude limit reached | Wait for the reset, or switch to a local model |
| `Ollama doesn't answer` | Start it, or correct `OLLAMA_URL` in `config.conf` |
| `can't use <model>` | `ollama pull <model>`, then start Pi again |
| A local model is missing in `/model` | It needs tool support and the large context. Add it to `PI_MODEL` and start Pi again |
| A local model is very slow | It doesn't fit on the GPU with 64k context. Choose a smaller one |
| An MCP server is missing | It must answer when Pi starts. With `onlyWith`, the project's `.mcp.json` must have that text |
| Pi can't write in another project | It can only read there. Start Pi in the folder above both |
| "starts without ..." another project | The line above it says why. Fix that, or start Pi there to see it again |
| "Package not found" outside Pi, after Pi built a .NET project | Run `dotnet restore`: Pi keeps its packages in its own home folder |

Read more about Pi:
[quickstart](https://docs.earendil.com/pi/latest/quickstart),
[security](https://docs.earendil.com/pi/latest/security), [Claude
plugin](https://pi.dev/packages/@pi-plugins/claude-cli).
